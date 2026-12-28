import Foundation

// MARK: - “一键读懂垃圾话通知”专项编排服务 & AI 文本智能导课服务
public enum NoticeDecoderService {

    /// 构建针对高校官方红头文件 / 群长通知 / Excel 大表格的白话解读与分步骤待办拆解 Prompt
    public static func buildNoticeDecodePrompts(
        rawNoticeText: String,
        attachmentName: String?,
        campusProfile: CampusProfile,
        currentSemesterName: String?
    ) -> [LLMChatTurn] {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "yyyy-MM-dd HH:mm (EEEE)"
        let nowStr = df.string(from: Date())

        let profileContext: String
        if campusProfile.isEnabled && campusProfile.isConfigured {
            profileContext = "当前学生身份画像：\(campusProfile.promptDescription)。\n请务必优先在通知正文或 Excel 表格中精准检索属于该学生学院、专业、年级、校区或身份标签的行与时间节点，过滤掉与其他学院/年级无关的干扰项！"
        } else {
            profileContext = "用户暂未填写具体学院年级画像，请面向普通本科生提炼全部关键要求，并标注不同人群的区分条件。"
        }

        let systemPrompt = """
        你是专门帮中国大学生“一键读懂学校垃圾话通知”的校园公文翻译与待办拆解专家。
        当前时间：\(nowStr)
        当前学期：\(currentSemesterName ?? "本学期")
        \(profileContext)

        你的任务：
        1. 把冗长官僚的学校通知/文件/表格翻译成直白清晰的人话；
        2. 明确判断该通知与当前学生是否相关；
        3. 自动把需要学生动手做的事拆解成**按先后顺序排列的分步骤待办事项（带截止时间与子步骤清单）**或具体日程/考试。

        请严格按以下三段结构输出：
        第一部分：用简短友好的中文给出一句话结论。
        第二部分：输出一个 `<notice_report>` JSON 块（不要省略任何键）：
        <notice_report>
        {
          "noticeTitle": "提炼后的简短通知标题",
          "relevanceLevel": "高度相关 或 需核对条件 或 与你无关",
          "relevanceExplanation": "一两句话解释为什么与该生相关/无关（若从表格查到了专属行请直接点明）",
          "plainSummary": [
            "人话重点 1（直奔主题：到底要干嘛）",
            "人话重点 2（关键时间、地点或名额限制）"
          ],
          "requiredMaterials": [
            "需提交的材料/表格/命名格式要求（若无则填 []）"
          ],
          "pitfallsAndTips": [
            "容易踩坑的细节提醒，如逾期不候、纸质+电子双交、签字盖章要求等"
          ]
        }
        </notice_report>
        第三部分：如果通知中有需要执行的行动项，输出 `<schedule_actions>` JSON 数组块，把复杂流程拆解为带 `subSteps` 分步骤的 `add_todo`（以及有固定时间段的宣讲/答辩/考试用 `add_event` 或 `add_exam`）：
        <schedule_actions>
        [
          {
            "kind": "add_todo",
            "title": "主待办标题（例如：提交国家励志奖学金申请材料）",
            "startDateISO": "2026-12-30T17:00:00+08:00",
            "priority": "high",
            "notes": "来自通知解读摘要",
            "subSteps": [
              "第一步：下载并填写《申请审批表》（注意正反面打印）",
              "第二步：准备成绩单与获奖证书复印件",
              "第三步：周三 17:00 前交至学院辅导员办公室并发送电子版至指定邮箱"
            ]
          }
        ]
        </schedule_actions>
        """

        // 防止超大 Excel 撑爆小窗口模型，保留前 28000 字符并在截断时提示
        let maxChars = 28_000
        let clippedText: String
        if rawNoticeText.count > maxChars {
            clippedText = String(rawNoticeText.prefix(maxChars)) + "\n\n[注：原文档较长，已截取前 \(maxChars) 字核心内容]"
        } else {
            clippedText = rawNoticeText
        }

        let sourceHeader = attachmentName.map { "附件文件名：《\($0)》\n" } ?? ""
        let userContent = """
        请帮我一键读懂下面这份学校通知/文件内容，翻译成大白话并自动拆解待办步骤：

        \(sourceHeader)--- 原文开始 ---
        \(clippedText)
        --- 原文结束 ---
        """

        return [
            LLMChatTurn(role: .system, content: systemPrompt),
            LLMChatTurn(role: .user, content: userContent)
        ]
    }
}

// MARK: - AI 乱序文本智能导课器（备用导课通道）
public enum AITextScheduleImporter {
    public static func parseRawScheduleText(
        _ rawText: String,
        using provider: LLMProviderConfig
    ) async throws -> ImportedSchedulePayload {
        let sys = """
        你是高校课表结构化提取器。请从用户粘贴的教务网页文本或课表文字中提取所有课程排课信息，并仅输出纯 JSON（不要任何解释文字或 Markdown 代码块）：
        {
          "semesterName": "可选学期名称",
          "courses": [
            {
              "courseName": "课程名称",
              "teacher": "教师姓名（未知填空字符串）",
              "location": "教室地点（未知填空字符串）",
              "weekday": 1,
              "startPeriod": 1,
              "endPeriod": 2,
              "weeks": [1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16],
              "credit": 2.0,
              "remark": ""
            }
          ]
        }
        注意：weekday 范围为 1(周一) 到 7(周日)；单周填奇数数组，双周填偶数数组。
        """

        let response = try await DomesticLLMClient.shared.completeOnce(
            config: provider,
            messages: [
                LLMChatTurn(role: .system, content: sys),
                LLMChatTurn(role: .user, content: String(rawText.prefix(15_000)))
            ]
        )

        let cleaned = ScheduleAgentService.stripMarkdownCodeFence(response)
        // 提取首个 { 到最后一个 } 之间的 JSON
        guard let firstBrace = cleaned.firstIndex(of: "{"),
              let lastBrace = cleaned.lastIndex(of: "}") else {
            throw NSError(domain: "AIScheduleImporter", code: 1, userInfo: [NSLocalizedDescriptionKey: "模型未返回有效的 JSON 课表结构"])
        }
        let jsonSlice = String(cleaned[firstBrace...lastBrace])
        guard let data = jsonSlice.data(using: .utf8),
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["courses"] as? [[String: Any]] else {
            throw NSError(domain: "AIScheduleImporter", code: 2, userInfo: [NSLocalizedDescriptionKey: "解析 AI 返回的课程列表失败"])
        }

        var drafts: [ImportedCourseDraft] = []
        for item in arr {
            let name = (item["courseName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let teacher = item["teacher"] as? String ?? ""
            let location = item["location"] as? String ?? ""
            let weekday = (item["weekday"] as? Int) ?? 1
            let sp = (item["startPeriod"] as? Int) ?? 1
            let ep = (item["endPeriod"] as? Int) ?? max(1, sp + 1)
            let weeks = (item["weeks"] as? [Int]) ?? Array(1...18)
            let credit = (item["credit"] as? Double) ?? 2.0
            let remark = item["remark"] as? String ?? ""
            drafts.append(ImportedCourseDraft(
                courseName: name,
                teacher: teacher,
                location: location,
                weekday: weekday,
                startPeriod: sp,
                endPeriod: ep,
                weeks: weeks,
                credit: credit,
                remark: remark
            ))
        }

        guard !drafts.isEmpty else {
            throw NSError(domain: "AIScheduleImporter", code: 3, userInfo: [NSLocalizedDescriptionKey: "未从文本中识别出任何课程"])
        }

        return ImportedSchedulePayload(
            sourceName: "AI 智能文本导课",
            semesterName: obj["semesterName"] as? String,
            courses: drafts
        )
    }
}
