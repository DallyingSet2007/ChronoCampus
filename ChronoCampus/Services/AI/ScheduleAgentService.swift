import Foundation
import SwiftData

// MARK: - AI 日程助手 Agent 核心服务（上下文构建 + 读写工具提案解析 + 确认落库执行器）
public enum ScheduleAgentService {

    /// 构建注入给国产大模型的实时日程与校园画像 System Prompt
    @MainActor
    public static func buildSystemPrompt(
        context: ModelContext,
        currentSemester: Semester?,
        settings: AppSettingsStore
    ) -> String {
        let now = Date()
        let cal = Calendar.mondayFirst
        let dfFull = DateFormatter()
        dfFull.locale = Locale(identifier: "zh_CN")
        dfFull.dateFormat = "yyyy-MM-dd HH:mm (EEEE)"

        let dfDay = DateFormatter()
        dfDay.dateFormat = "yyyy-MM-dd"
        let dfHM = DateFormatter()
        dfHM.dateFormat = "HH:mm"

        let allEvents = (try? context.fetch(FetchDescriptor<CalendarEvent>())) ?? []
        let allTasks = (try? context.fetch(FetchDescriptor<TodoTask>())) ?? []
        let allExams = (try? context.fetch(FetchDescriptor<ExamCountdown>())) ?? []

        var lines: [String] = []
        lines.append("你是「知时课表」内置的智能校园日程助手。请始终用清晰、亲切、简洁的简体中文回答。")
        lines.append("当前时间：\(dfFull.string(from: now))")

        if let sem = currentSemester {
            let curWeek = ScheduleEngine.academicWeek(for: now, in: sem, calendar: cal)
            lines.append("当前学期：\(sem.name)（当前处于第 \(curWeek) / 共 \(sem.totalWeeks) 教学周）")
        } else {
            lines.append("当前学期：尚未导入学期课表")
        }

        // 注入个人校园身份画像（若开启）
        if settings.campusProfile.isEnabled && settings.campusProfile.isConfigured {
            lines.append("用户校园身份画像：\(settings.campusProfile.promptDescription)")
        }

        // 汇总未来 7 天的课程、日程与空闲时间块
        lines.append("\n【未来 7 天日程与空闲时间概览】")
        for offset in 0..<7 {
            guard let d = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now)) else { continue }
            let dayStr = dfDay.string(from: d)
            let wName = CourseMeeting.weekdayName(cal.isoWeekday(for: d))
            let summary = ScheduleEngine.summarizeDay(
                date: d,
                semester: currentSemester,
                allEvents: allEvents,
                allTasks: allTasks,
                allExams: allExams,
                calendar: cal
            )

            var items: [String] = []
            if summary.isHolidayPaused {
                items.append("[放假停课]")
            } else {
                for c in summary.courses {
                    let loc = c.location.isEmpty ? "" : "@\(c.location)"
                    items.append("课:\(c.course.name)(第\(c.startPeriod)-\(c.endPeriod)节 \(dfHM.string(from: c.startTime))-\(dfHM.string(from: c.endTime))\(loc))")
                }
            }
            for ev in summary.events {
                items.append("日程[id:\(ev.id.uuidString)]:\(ev.title)(\(dfHM.string(from: ev.startTime))-\(dfHM.string(from: ev.endTime)))")
            }
            let freeSlots = ScheduleEngine.findFreeTimeSlots(on: d, semester: currentSemester, allEvents: allEvents, calendar: cal)
            let freeDesc = freeSlots.map { "\(dfHM.string(from: $0.start))-\(dfHM.string(from: $0.end))" }.joined(separator: ",")
            lines.append("- \(dayStr) \(wName)：\(items.isEmpty ? "无课程日程" : items.joined(separator: "；")) | 空闲时段：\(freeDesc.isEmpty ? "无" : freeDesc)")
        }

        // 未完成待办与近期考试
        let pendingTasks = allTasks.filter { !$0.isCompleted }.prefix(20)
        if !pendingTasks.isEmpty {
            lines.append("\n【当前未完成待办 DDL】")
            for t in pendingTasks {
                let dueStr = t.dueDate.map { dfFull.string(from: $0) } ?? "无截止时间"
                lines.append("- [id:\(t.id.uuidString)] \(t.title)（优先级:\(t.priority.displayName)，截止:\(dueStr)，子步骤:\(t.completedStepCount)/\(t.subSteps.count)）")
            }
        }

        let upcomingExams = allExams.filter { $0.daysRemaining(from: now) >= 0 }.sorted { $0.examDate < $1.examDate }.prefix(10)
        if !upcomingExams.isEmpty {
            lines.append("\n【近期考试倒计时】")
            for ex in upcomingExams {
                lines.append("- \(ex.title)：\(dfFull.string(from: ex.examDate)) @ \(ex.location) \(ex.seatNumber)（剩 \(ex.daysRemaining(from: now)) 天）")
            }
        }

        // 结构化操作提案协议说明（兼容所有国产常规模型与推理模型）
        lines.append("""

        【日程与待办操作工具规范（极其重要）】
        当用户希望新增/修改/删除普通日程、添加/完成/删除待办事项(DDL)、添加考试安排，或对某门课程做单次临时调课/停课时：
        1. 先用自然中文向用户说明你的安排建议；
        2. 在回复的最末尾，严格附带一个 `<schedule_actions>` JSON 数组标签（所有写操作不会直接改库，系统会将其渲染为交互式“预览确认卡片”由用户点击确认后落库）。格式如下：
        <schedule_actions>
        [
          {
            "kind": "add_event | update_event | delete_event | add_todo | complete_todo | delete_todo | add_exam | course_override",
            "title": "事项或课程名称",
            "startDateISO": "2026-12-29T14:30:00+08:00（add_todo 时填截止时间 dueDate）",
            "endDateISO": "2026-12-29T16:00:00+08:00",
            "location": "可选地点或新教室",
            "notes": "可选备注",
            "priority": "high | medium | low",
            "subSteps": ["步骤1", "步骤2"],
            "courseName": "可选绑定的课程名",
            "targetId": "修改或删除已有日程/待办时填入上面列表中的 id",
            "overrideWeek": 18,
            "originalWeekday": 3,
            "originalStartPeriod": 1,
            "isCancelledCourse": false,
            "newStartPeriod": 5,
            "newEndPeriod": 6
          }
        ]
        </schedule_actions>
        如果用户只是普通问答或咨询，不需要修改任何数据，则不要输出 `<schedule_actions>` 标签。
        """)

        if !settings.activeProvider.map({ $0.customSystemPrompt }).unwrapOrEmpty.isEmpty,
           let addon = settings.activeProvider?.customSystemPrompt {
            lines.append("\n【用户附加指令】\n\(addon)")
        }

        return lines.joined(separator: "\n")
    }

    /// 从模型完整输出中剥离 `<schedule_actions>` 与 `<notice_report>` 结构化块，返回纯净正文、操作提案卡片与通知白话报告
    public static func extractStructuredOutput(from rawContent: String) -> (
        cleanDisplayContent: String,
        proposals: [ScheduleActionProposal],
        noticeReport: NoticeDecodeReport?
    ) {
        var display = rawContent
        var proposals: [ScheduleActionProposal] = []
        var report: NoticeDecodeReport?

        // 1. 解析 <notice_report>...</notice_report>
        if let nrRange = display.range(of: #"<notice_report>[\s\S]*?</notice_report>"#, options: .regularExpression) {
            let block = String(display[nrRange])
            display.removeSubrange(nrRange)
            let inner = block
                .replacingOccurrences(of: "<notice_report>", with: "")
                .replacingOccurrences(of: "</notice_report>", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedJSON = stripMarkdownCodeFence(inner)
            if let data = cleanedJSON.data(using: .utf8) {
                report = try? JSONDecoder().decode(NoticeDecodeReport.self, from: data)
            }
        }

        // 2. 解析 <schedule_actions>...</schedule_actions>
        if let saRange = display.range(of: #"<schedule_actions>[\s\S]*?</schedule_actions>"#, options: .regularExpression) {
            let block = String(display[saRange])
            display.removeSubrange(saRange)
            let inner = block
                .replacingOccurrences(of: "<schedule_actions>", with: "")
                .replacingOccurrences(of: "</schedule_actions>", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedJSON = stripMarkdownCodeFence(inner)
            if let data = cleanedJSON.data(using: .utf8),
               let rawArray = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                proposals = rawArray.compactMap(Self.parseProposalDict)
            }
        }

        // 流式输出尚未闭合时的隐藏处理：若末尾已开始输出 <schedule_actions 或 <notice_report，先从气泡正文隐藏半截标签
        for openTag in ["<schedule_actions", "<notice_report"] {
            if let idx = display.range(of: openTag) {
                display = String(display[..<idx.lowerBound])
            }
        }

        return (display.trimmingCharacters(in: .whitespacesAndNewlines), proposals, report)
    }

    /// 用户在聊天气泡内点击“确认写入”后，将选中的 Proposal 真正写入 SwiftData 数据库
    @MainActor
    public static func applyProposal(
        _ proposal: ScheduleActionProposal,
        in context: ModelContext,
        currentSemester: Semester?,
        settings: AppSettingsStore
    ) throws {
        let courses = currentSemester?.courses ?? []

        switch proposal.kind {
        case .addEvent:
            let start = parseFlexibleDate(proposal.startDateISO) ?? Date().addingTimeInterval(3600)
            let end = parseFlexibleDate(proposal.endDateISO) ?? start.addingTimeInterval(3600)
            let event = CalendarEvent(
                title: proposal.title,
                startTime: start,
                endTime: max(start, end),
                isAllDay: proposal.isAllDay ?? false,
                location: proposal.location ?? "",
                notes: proposal.notes ?? "",
                colorHex: settings.appearance.paletteStyle.colorHex(at: Int.random(in: 0..<8))
            )
            context.insert(event)

        case .updateEvent:
            let allEvents = (try? context.fetch(FetchDescriptor<CalendarEvent>())) ?? []
            if let target = findEvent(idStr: proposal.targetId, title: proposal.title, in: allEvents) {
                if !proposal.title.isEmpty { target.title = proposal.title }
                if let s = parseFlexibleDate(proposal.startDateISO) { target.startTime = s }
                if let e = parseFlexibleDate(proposal.endDateISO) { target.endTime = max(target.startTime, e) }
                if let loc = proposal.location { target.location = loc }
                if let notes = proposal.notes { target.notes = notes }
            }

        case .deleteEvent:
            let allEvents = (try? context.fetch(FetchDescriptor<CalendarEvent>())) ?? []
            if let target = findEvent(idStr: proposal.targetId, title: proposal.title, in: allEvents) {
                context.delete(target)
            }

        case .addTodo:
            let due = parseFlexibleDate(proposal.startDateISO) ?? parseFlexibleDate(proposal.endDateISO)
            let prio = TaskPriority(rawValue: (proposal.priority ?? "medium").lowercased()) ?? .medium
            let steps = (proposal.subSteps ?? []).filter { !$0.isEmpty }.map { TodoSubStep(title: $0) }
            let linked = matchCourse(named: proposal.courseName, in: courses)
            let task = TodoTask(
                title: proposal.title,
                details: proposal.notes ?? "",
                dueDate: due,
                priority: prio,
                subSteps: steps,
                sourceNoticeSummary: proposal.notes,
                linkedCourse: linked
            )
            context.insert(task)

        case .completeTodo:
            let allTasks = (try? context.fetch(FetchDescriptor<TodoTask>())) ?? []
            if let target = findTask(idStr: proposal.targetId, title: proposal.title, in: allTasks) {
                target.isCompleted = true
                target.completedAt = Date()
            }

        case .deleteTodo:
            let allTasks = (try? context.fetch(FetchDescriptor<TodoTask>())) ?? []
            if let target = findTask(idStr: proposal.targetId, title: proposal.title, in: allTasks) {
                context.delete(target)
            }

        case .addExam:
            let examDate = parseFlexibleDate(proposal.startDateISO) ?? Date().addingTimeInterval(86400 * 7)
            let endDate = parseFlexibleDate(proposal.endDateISO)
            let linked = matchCourse(named: proposal.courseName ?? proposal.title, in: courses)
            let exam = ExamCountdown(
                title: proposal.title,
                examDate: examDate,
                endTime: endDate,
                location: proposal.location ?? "",
                notes: proposal.notes ?? "",
                colorHex: linked?.colorHex ?? "#C87D74",
                linkedCourse: linked
            )
            context.insert(exam)

        case .courseOverride:
            guard let sem = currentSemester,
                  let targetCourse = matchCourse(named: proposal.courseName ?? proposal.title, in: courses) else {
                break
            }
            let week = proposal.overrideWeek ?? ScheduleEngine.academicWeek(for: Date(), in: sem)
            let matchedMeeting = targetCourse.meetings.first { m in
                if let wd = proposal.originalWeekday, m.weekday != wd { return false }
                if let sp = proposal.originalStartPeriod, m.startPeriod != sp { return false }
                return true
            } ?? targetCourse.meetings.first

            if let meeting = matchedMeeting {
                let kind: CourseOverrideKind = (proposal.isCancelledCourse == true) ? .cancelled : .rescheduled
                let newDate = parseFlexibleDate(proposal.startDateISO)
                let ov = CourseOverride(
                    meetingID: meeting.id,
                    originalWeek: week,
                    kind: kind,
                    newDate: newDate,
                    newStartPeriod: proposal.newStartPeriod,
                    newEndPeriod: proposal.newEndPeriod,
                    newLocation: proposal.location,
                    reason: proposal.notes ?? "AI 助手临时调课",
                    course: targetCourse
                )
                context.insert(ov)
            }
        }

        try context.save()
        BackupSnapshotService.shared.writeAutoSnapshot(context: context, settings: settings)
    }

    // MARK: - 内部解析辅助

    private static func parseProposalDict(_ dict: [String: Any]) -> ScheduleActionProposal? {
        guard let kindStr = dict["kind"] as? String,
              let kind = ScheduleActionKind(rawValue: kindStr) else {
            return nil
        }
        let title = (dict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { return nil }

        let subSteps: [String]? = (dict["subSteps"] as? [Any])?.compactMap { item in
            if let s = item as? String { return s }
            if let obj = item as? [String: Any] { return obj["title"] as? String }
            return nil
        }

        return ScheduleActionProposal(
            kind: kind,
            title: title,
            startDateISO: dict["startDateISO"] as? String,
            endDateISO: dict["endDateISO"] as? String,
            isAllDay: dict["isAllDay"] as? Bool,
            location: dict["location"] as? String,
            notes: dict["notes"] as? String,
            priority: dict["priority"] as? String,
            subSteps: subSteps,
            courseName: dict["courseName"] as? String,
            targetId: dict["targetId"] as? String,
            overrideWeek: dict["overrideWeek"] as? Int,
            originalWeekday: dict["originalWeekday"] as? Int,
            originalStartPeriod: dict["originalStartPeriod"] as? Int,
            isCancelledCourse: dict["isCancelledCourse"] as? Bool,
            newStartPeriod: dict["newStartPeriod"] as? Int,
            newEndPeriod: dict["newEndPeriod"] as? Int
        )
    }

    public static func stripMarkdownCodeFence(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            if let firstNewline = s.firstIndex(of: "\n") {
                s = String(s[s.index(after: firstNewline)...])
            }
            if s.hasSuffix("```") {
                s = String(s.dropLast(3))
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func parseFlexibleDate(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let iso1 = ISO8601DateFormatter()
        iso1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso1.date(from: raw) { return d }

        let iso2 = ISO8601DateFormatter()
        iso2.formatOptions = [.withInternetDateTime]
        if let d = iso2.date(from: raw) { return d }

        let formats = ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"]
        for fmt in formats {
            let df = DateFormatter()
            df.dateFormat = fmt
            df.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
            if let d = df.date(from: raw) { return d }
        }
        return nil
    }

    private static func matchCourse(named name: String?, in courses: [Course]) -> Course? {
        guard let n = name?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty else { return nil }
        return courses.first { $0.name == n }
            ?? courses.first { $0.name.localizedCaseInsensitiveContains(n) || n.localizedCaseInsensitiveContains($0.name) }
    }

    private static func findEvent(idStr: String?, title: String, in list: [CalendarEvent]) -> CalendarEvent? {
        if let idStr, let uuid = UUID(uuidString: idStr), let exact = list.first(where: { $0.id == uuid }) {
            return exact
        }
        return list.first { $0.title.localizedCaseInsensitiveContains(title) }
    }

    private static func findTask(idStr: String?, title: String, in list: [TodoTask]) -> TodoTask? {
        if let idStr, let uuid = UUID(uuidString: idStr), let exact = list.first(where: { $0.id == uuid }) {
            return exact
        }
        return list.first { $0.title.localizedCaseInsensitiveContains(title) }
    }
}

private extension Optional where Wrapped == String {
    var unwrapOrEmpty: String { self ?? "" }
}
