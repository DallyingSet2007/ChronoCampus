import 'dart:convert';
import 'package:intl/intl.dart';
import '../../models/academic_models.dart';
import '../../models/schedule_models.dart';
import '../../models/ai_and_settings_models.dart';
import '../app_state.dart';
import '../schedule_engine.dart';
import '../importers/import_models.dart';
import 'domestic_llm_client.dart';

// MARK: - AI 日程 Agent 核心引擎 & “一键读懂垃圾话通知”专项编排器 & AI 文本导课器
class ScheduleAgentService {
  static String buildSystemPrompt(AppState state) {
    final now = DateTime.now();
    final fullFmt = DateFormat('yyyy-MM-dd HH:mm');
    final dayFmt = DateFormat('yyyy-MM-dd');
    final hmFmt = DateFormat('HH:mm');
    final sem = state.currentSemester;

    final sb = StringBuffer();
    sb.writeln('你是「知时课表」手机端内置的智能校园日程助手。请始终用清晰、亲切、简洁的简体中文回答。');
    sb.writeln('当前时间：${fullFmt.format(now)} (${weekdayChinese(now.weekday)})');

    if (sem != null) {
      final w = ScheduleEngine.academicWeekForDate(now, sem);
      sb.writeln('当前学期：${sem.name}（第 $w / 共 ${sem.totalWeeks} 教学周）');
    } else {
      sb.writeln('当前学期：暂未导入课表');
    }

    if (state.campusProfile.isEnabled && state.campusProfile.isConfigured) {
      sb.writeln('用户校园身份画像：${state.campusProfile.promptDescription}');
    }

    sb.writeln('\n【未来 7 天课程、日程与空闲时间段概览】');
    for (int offset = 0; offset < 7; offset++) {
      final d = startOfDay(now).add(Duration(days: offset));
      final sum = ScheduleEngine.summarizeDay(
        date: d,
        semester: sem,
        allEvents: state.events,
        allTasks: state.tasks,
        allExams: state.exams,
      );
      final items = <String>[];
      if (sum.isHolidayPaused) {
        items.add('[放假停课]');
      } else {
        for (final c in sum.courses) {
          final loc = c.location.isEmpty ? '' : '@${c.location}';
          items.add(
            '课:${c.course.name}(第${c.startPeriod}-${c.endPeriod}节 ${hmFmt.format(c.startTime)}-${hmFmt.format(c.endTime)}$loc)',
          );
        }
      }
      for (final ev in sum.events) {
        items.add(
          '日程[id:${ev.id}]:${ev.title}(${hmFmt.format(ev.startTime)}-${hmFmt.format(ev.endTime)})',
        );
      }
      final freeSlots = ScheduleEngine.findFreeTimeSlots(
        date: d,
        semester: sem,
        allEvents: state.events,
      );
      final freeStr = freeSlots
          .map((s) => '${hmFmt.format(s.start)}-${hmFmt.format(s.end)}')
          .join(',');
      sb.writeln(
        '- ${dayFmt.format(d)} ${weekdayChinese(d.weekday)}：'
        '${items.isEmpty ? "无排课日程" : items.join("；")} | 空闲时段：${freeStr.isEmpty ? "无" : freeStr}',
      );
    }

    final pendingTasks = state.tasks.where((t) => !t.isCompleted).take(20).toList();
    if (pendingTasks.isNotEmpty) {
      sb.writeln('\n【当前未完成待办 DDL】');
      for (final t in pendingTasks) {
        final due = t.dueDate != null ? fullFmt.format(t.dueDate!) : '无截止时间';
        sb.writeln(
          '- [id:${t.id}] ${t.title}（优先级:${t.priority.displayName}，截止:$due，子步骤:${t.completedStepCount}/${t.subSteps.length}）',
        );
      }
    }

    final upcomingExams = state.exams.where((e) => e.daysRemaining(now) >= 0).take(10).toList();
    if (upcomingExams.isNotEmpty) {
      sb.writeln('\n【近期考试安排】');
      for (final ex in upcomingExams) {
        sb.writeln(
          '- ${ex.title}：${fullFmt.format(ex.examDate)} @ ${ex.location} ${ex.seatNumber}（剩 ${ex.daysRemaining(now)} 天）',
        );
      }
    }

    sb.writeln('''

【日程与待办操作工具规范（重要）】
当用户希望新增/修改/删除普通日程、新增/完成/删除待办事项(DDL)、添加考试倒数日，或对某门课程进行单次临时调课/停课时：
1. 先用自然中文向用户说明你的安排建议；
2. 在回复的最末尾附带一个 `<schedule_actions>` JSON 数组块（系统不会静默改库，而是渲染为气泡内“预览确认卡片”，用户点确认后才落库）：
<schedule_actions>
[
  {
    "kind": "add_event | update_event | delete_event | add_todo | complete_todo | delete_todo | add_exam | course_override",
    "title": "事项或课程名称",
    "startDateISO": "2026-12-30T14:30:00",
    "endDateISO": "2026-12-30T16:00:00",
    "location": "可选地点或新教室",
    "notes": "可选备注",
    "priority": "high | medium | low",
    "subSteps": ["步骤1", "步骤2"],
    "courseName": "可选绑定的课程名",
    "targetId": "修改或删除已有日程/待办时填入其 id",
    "overrideWeek": 18,
    "originalWeekday": 3,
    "originalStartPeriod": 1,
    "isCancelledCourse": false,
    "newStartPeriod": 5,
    "newEndPeriod": 6
  }
]
</schedule_actions>
若仅普通咨询无需修改数据，请不要输出 `<schedule_actions>` 标签。''');

    final custom = state.activeProvider?.customSystemPrompt.trim() ?? '';
    if (custom.isNotEmpty) {
      sb.writeln('\n【用户附加指令】\n$custom');
    }
    return sb.toString();
  }

  // MARK: - “一键读懂垃圾话通知”专项 Prompt 构建
  static List<LlmChatTurn> buildNoticeDecodeTurns({
    required String rawNoticeText,
    String? attachmentName,
    required CampusProfile profile,
    String? currentSemesterName,
  }) {
    final nowStr = DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now());
    final profileCtx = (profile.isEnabled && profile.isConfigured)
        ? '当前学生身份画像：${profile.promptDescription}。\n请务必优先在通知正文或多学院 Excel 表格中精准查找属于该学生学院、专业、年级、校区或身份标签的行与时间节点，过滤无关学院的干扰信息！'
        : '用户尚未配置具体学院年级画像，请面向普通本科生提炼关键要求并标注适用条件。';

    final sys = '''
你是专门帮中国大学生“一键读懂学校垃圾话通知”的校园公文翻译与分步骤待办拆解专家。
当前时间：$nowStr（${currentSemesterName ?? "本学期"}）
$profileCtx

请严格按以下三段结构输出：
第一部分：用一两句直白亲切的中文给出结论。
第二部分：输出 `<notice_report>` JSON 块：
<notice_report>
{
  "noticeTitle": "提炼后的简短标题",
  "relevanceLevel": "高度相关 或 需核对条件 或 与你无关",
  "relevanceExplanation": "解释为何与该生相关/无关（若从表格查到了专属行请点明）",
  "plainSummary": ["人话重点1（到底要干嘛）", "人话重点2（关键时间/地点/名额）"],
  "requiredMaterials": ["需交的材料/表格/命名格式（无则填 []）"],
  "pitfallsAndTips": ["避坑提醒，如逾期不候、纸质+电子双交、签字盖章等"]
}
</notice_report>
第三部分：若有需执行的行动项，输出 `<schedule_actions>` JSON 数组，将流程拆解为带 `subSteps` 分步骤的 `add_todo`（固定时段的宣讲/答辩/考试用 `add_event` 或 `add_exam`）：
<schedule_actions>
[
  {
    "kind": "add_todo",
    "title": "主待办标题",
    "startDateISO": "2026-12-31T17:00:00",
    "priority": "high",
    "notes": "来自学校通知解读",
    "subSteps": ["第一步：...", "第二步：...", "第三步：..."]
  }
]
</schedule_actions>''';

    const maxChars = 28000;
    final clipped = rawNoticeText.length > maxChars
        ? '${rawNoticeText.substring(0, maxChars)}\n\n[注：原文档较长，已截取前 $maxChars 字]'
        : rawNoticeText;

    final header = attachmentName != null ? '附件文件名：《$attachmentName》\n' : '';
    return [
      LlmChatTurn(role: 'system', content: sys),
      LlmChatTurn(
        role: 'user',
        content: '请帮我一键读懂下面这份学校通知/文件，翻译成白话并自动拆解待办步骤：\n\n$header--- 原文开始 ---\n$clipped\n--- 原文结束 ---',
      ),
    ];
  }

  // MARK: - 从模型回复中剥离结构化报告卡与预览确认卡
  static ({
    String cleanContent,
    List<ScheduleActionProposal> proposals,
    NoticeDecodeReport? noticeReport,
  }) extractStructuredOutput(String rawContent) {
    var display = rawContent;
    NoticeDecodeReport? report;
    final proposals = <ScheduleActionProposal>[];

    final nrReg = RegExp(r'<notice_report>([\s\S]*?)</notice_report>');
    final nrMatch = nrReg.firstMatch(display);
    if (nrMatch != null) {
      display = display.replaceRange(nrMatch.start, nrMatch.end, '');
      final inner = stripCodeFence(nrMatch.group(1)!);
      try {
        report = NoticeDecodeReport.fromJson(
          Map<String, dynamic>.from(jsonDecode(inner) as Map),
        );
      } catch (_) {}
    }

    final saReg = RegExp(r'<schedule_actions>([\s\S]*?)</schedule_actions>');
    final saMatch = saReg.firstMatch(display);
    if (saMatch != null) {
      display = display.replaceRange(saMatch.start, saMatch.end, '');
      final inner = stripCodeFence(saMatch.group(1)!);
      try {
        final list = jsonDecode(inner) as List;
        for (final item in list) {
          if (item is Map) {
            final p = ScheduleActionProposal.fromJson(Map<String, dynamic>.from(item));
            if (p.title.trim().isNotEmpty) proposals.add(p);
          }
        }
      } catch (_) {}
    }

    for (final tag in ['<schedule_actions', '<notice_report']) {
      final idx = display.indexOf(tag);
      if (idx >= 0) {
        display = display.substring(0, idx);
      }
    }

    return (
      cleanContent: display.trim(),
      proposals: proposals,
      noticeReport: report,
    );
  }

  // MARK: - 用户在气泡卡片点击“确认写入”后落库
  static void applyProposal(ScheduleActionProposal p, AppState state) {
    final courses = state.currentSemester?.courses ?? <Course>[];
    final palette = state.appearance.paletteStyle;

    Course? matchCourse(String? name) {
      if (name == null || name.trim().isEmpty) return null;
      final n = name.trim().toLowerCase();
      for (final c in courses) {
        final cl = c.name.toLowerCase();
        if (cl == n || cl.contains(n) || n.contains(cl)) return c;
      }
      return null;
    }

    switch (p.kind) {
      case ScheduleActionKind.addEvent:
        final st = _parseFlexDate(p.startDateIso) ?? DateTime.now().add(const Duration(hours: 1));
        final et = _parseFlexDate(p.endDateIso) ?? st.add(const Duration(hours: 1));
        state.events.add(CalendarEvent(
          title: p.title,
          startTime: st,
          endTime: et,
          isAllDay: p.isAllDay ?? false,
          location: p.location ?? '',
          notes: p.notes ?? '',
          colorHex: palette.colorHexAt(state.events.length),
        ));
        break;

      case ScheduleActionKind.updateEvent:
        final idx = state.events.indexWhere(
          (e) => e.id == p.targetId || e.title.contains(p.title),
        );
        if (idx >= 0) {
          final ev = state.events[idx];
          if (p.title.isNotEmpty) ev.title = p.title;
          final st = _parseFlexDate(p.startDateIso);
          final et = _parseFlexDate(p.endDateIso);
          if (st != null) ev.startTime = st;
          if (et != null) ev.endTime = et;
          if (p.location != null) ev.location = p.location!;
          if (p.notes != null) ev.notes = p.notes!;
        }
        break;

      case ScheduleActionKind.deleteEvent:
        state.events.removeWhere((e) => e.id == p.targetId || e.title == p.title);
        break;

      case ScheduleActionKind.addTodo:
        final due = _parseFlexDate(p.startDateIso) ?? _parseFlexDate(p.endDateIso);
        final linked = matchCourse(p.courseName);
        state.tasks.add(TodoTask(
          title: p.title,
          details: p.notes ?? '',
          dueDate: due,
          priority: TaskPriority.fromKey(p.priority?.toLowerCase()),
          subSteps: p.subSteps
              .where((s) => s.trim().isNotEmpty)
              .map((s) => TodoSubStep(title: s.trim()))
              .toList(),
          sourceNoticeSummary: p.notes,
          linkedCourseId: linked?.id,
        ));
        break;

      case ScheduleActionKind.completeTodo:
        for (final t in state.tasks) {
          if (t.id == p.targetId || t.title.contains(p.title)) {
            t.isCompleted = true;
            t.completedAt = DateTime.now();
            break;
          }
        }
        break;

      case ScheduleActionKind.deleteTodo:
        state.tasks.removeWhere((t) => t.id == p.targetId || t.title == p.title);
        break;

      case ScheduleActionKind.addExam:
        final exDate =
            _parseFlexDate(p.startDateIso) ?? DateTime.now().add(const Duration(days: 7));
        final linked = matchCourse(p.courseName ?? p.title);
        state.exams.add(ExamCountdown(
          title: p.title,
          examDate: exDate,
          endTime: _parseFlexDate(p.endDateIso),
          location: p.location ?? '',
          notes: p.notes ?? '',
          colorHex: linked?.colorHex ?? '#C87D74',
          linkedCourseId: linked?.id,
        ));
        break;

      case ScheduleActionKind.courseOverride:
        final sem = state.currentSemester;
        final targetCourse = matchCourse(p.courseName ?? p.title);
        if (sem != null && targetCourse != null && targetCourse.meetings.isNotEmpty) {
          final week = p.overrideWeek ?? ScheduleEngine.academicWeekForDate(DateTime.now(), sem);
          CourseMeeting meeting = targetCourse.meetings.first;
          for (final m in targetCourse.meetings) {
            if ((p.originalWeekday == null || m.weekday == p.originalWeekday) &&
                (p.originalStartPeriod == null || m.startPeriod == p.originalStartPeriod)) {
              meeting = m;
              break;
            }
          }
          targetCourse.overrides.add(CourseOverride(
            meetingId: meeting.id,
            originalWeek: week,
            kind: (p.isCancelledCourse == true)
                ? CourseOverrideKind.cancelled
                : CourseOverrideKind.rescheduled,
            newDate: _parseFlexDate(p.startDateIso),
            newStartPeriod: p.newStartPeriod,
            newEndPeriod: p.newEndPeriod,
            newLocation: p.location,
            reason: p.notes ?? 'AI 助手临时调课',
          ));
        }
        break;
    }

    state.commitChanges();
  }

  // MARK: - AI 智能文本导课提取
  static Future<ImportedSchedulePayload> parseScheduleTextViaAi({
    required String rawText,
    required LLMProviderConfig provider,
    required String apiKey,
  }) async {
    const sys = '''
你是高校课表结构化提取器。请从用户粘贴的教务网页文本或课表文字中提取所有排课信息，并仅输出纯 JSON：
{
  "semesterName": "可选学期名称",
  "courses": [
    {
      "courseName": "课程名",
      "teacher": "教师",
      "location": "教室",
      "weekday": 1,
      "startPeriod": 1,
      "endPeriod": 2,
      "weeks": [1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16],
      "credit": 2.0,
      "remark": ""
    }
  ]
}
weekday 取值 1(周一) 到 7(周日)。''';

    final clipped = rawText.length > 15000 ? rawText.substring(0, 15000) : rawText;
    final resp = await DomesticLlmClient.instance.completeOnce(
      config: provider,
      apiKey: apiKey,
      messages: [
        const LlmChatTurn(role: 'system', content: sys),
        LlmChatTurn(role: 'user', content: clipped),
      ],
    );

    final clean = stripCodeFence(resp);
    final first = clean.indexOf('{');
    final last = clean.lastIndexOf('}');
    if (first < 0 || last <= first) {
      throw Exception('AI 未返回有效的 JSON 课表结构');
    }
    final obj = jsonDecode(clean.substring(first, last + 1)) as Map<String, dynamic>;
    final arr = (obj['courses'] as List?) ?? [];
    final drafts = <ImportedCourseDraft>[];

    for (final raw in arr) {
      if (raw is! Map) continue;
      final name = (raw['courseName']?.toString() ?? '').trim();
      if (name.isEmpty) continue;
      drafts.add(ImportedCourseDraft(
        courseName: name,
        teacher: raw['teacher']?.toString() ?? '',
        location: raw['location']?.toString() ?? '',
        weekday: (raw['weekday'] as num?)?.toInt() ?? 1,
        startPeriod: (raw['startPeriod'] as num?)?.toInt() ?? 1,
        endPeriod: (raw['endPeriod'] as num?)?.toInt() ?? 2,
        weeks: ((raw['weeks'] as List?) ?? List.generate(18, (i) => i + 1))
            .map((e) => (e as num).toInt())
            .toList(),
        credit: (raw['credit'] as num?)?.toDouble() ?? 2.0,
        remark: raw['remark']?.toString() ?? '',
      ));
    }
    if (drafts.isEmpty) throw Exception('未从文本中识别出任何课程');
    return ImportedSchedulePayload(
      sourceName: 'AI 智能文本导课',
      semesterName: obj['semesterName']?.toString(),
      courses: drafts,
    );
  }

  static String stripCodeFence(String s) {
    var out = s.trim();
    if (out.startsWith('```')) {
      final nl = out.indexOf('\n');
      if (nl >= 0) out = out.substring(nl + 1);
      if (out.endsWith('```')) out = out.substring(0, out.length - 3);
    }
    return out.trim();
  }

  static DateTime? _parseFlexDate(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final clean = raw.trim();
    final dt = DateTime.tryParse(clean);
    if (dt != null) return dt.toLocal();
    for (final fmt in ['yyyy-MM-dd HH:mm:ss', 'yyyy-MM-dd HH:mm', 'yyyy-MM-dd']) {
      try {
        return DateFormat(fmt).parse(clean);
      } catch (_) {}
    }
    return null;
  }
}
