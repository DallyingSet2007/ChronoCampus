import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/academic_models.dart';
import '../models/schedule_models.dart';
import '../services/app_state.dart';
import '../services/schedule_engine.dart';
import 'import_hub_sheet.dart';
import 'notice_decoder_sheet.dart';
import 'schedule_editors.dart';

// MARK: - 板块一：手机端「今日总览」页面
class TodayScreen extends StatelessWidget {
  const TodayScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final sem = state.currentSemester;
    final summary = ScheduleEngine.summarizeDay(
      date: now,
      semester: sem,
      allEvents: state.events,
      allTasks: state.tasks,
      allExams: state.exams,
    );

    final pinnedExams = state.exams
        .where((e) => e.isPinned && e.daysRemaining(now) >= 0)
        .toList()
      ..sort((a, b) => a.examDate.compareTo(b.examDate));

    final urgentTasks = state.tasks.where((t) => !t.isCompleted).toList()
      ..sort((a, b) {
        if (a.dueDate != null && b.dueDate != null) {
          return a.dueDate!.compareTo(b.dueDate!);
        }
        if (a.dueDate != null) return -1;
        if (b.dueDate != null) return 1;
        return b.priority.sortWeight.compareTo(a.priority.sortWeight);
      });

    return Scaffold(
      appBar: AppBar(
        title: const Text('今日总览', style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            tooltip: '教务/文件导课',
            icon: const Icon(Icons.download_for_offline_outlined),
            onPressed: () => openImportHubSheet(context),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.add_circle_outline),
            onSelected: (v) {
              if (v == 'event') {
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => const EventEditorSheet(),
                );
              } else if (v == 'todo') {
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => const TodoEditorSheet(),
                );
              } else if (v == 'notice') {
                openNoticeDecoderSheet(context);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'event', child: Text('🗓 新建普通日程')),
              PopupMenuItem(value: 'todo', child: Text('📌 新建待办 / DDL')),
              PopupMenuItem(value: 'notice', child: Text('📄 一键读懂垃圾话通知')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 92),
        children: [
          _buildHeaderCard(context, now, sem, summary, urgentTasks.length, cs),
          const SizedBox(height: 14),
          _buildNoticeDecoderHero(context, cs),
          if (pinnedExams.isNotEmpty) ...[
            const SizedBox(height: 18),
            _buildExamStrip(context, state, pinnedExams, cs),
          ],
          const SizedBox(height: 18),
          _buildTodayTimeline(context, state, summary, now, cs),
          const SizedBox(height: 18),
          _buildUrgentTasksSection(context, state, urgentTasks, cs),
        ],
      ),
    );
  }

  Widget _buildHeaderCard(
    BuildContext context,
    DateTime now,
    Semester? sem,
    DayScheduleSummary summary,
    int pendingTaskCount,
    ColorScheme cs,
  ) {
    final dateStr = '${now.month}月${now.day}日 · ${weekdayChinese(now.weekday)}';
    final dayOv = summary.dayOverride;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withOpacity(0.55),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      dateStr,
                      style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      sem != null && summary.academicWeek != null
                          ? '${sem.name} · 第 ${summary.academicWeek} 周'
                          : '点击右上角下载图标即可直连安财教务导课',
                      style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (dayOv != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: dayOv.kind == DayOverrideKind.holiday
                        ? Colors.green.withOpacity(0.16)
                        : Colors.orange.withOpacity(0.18),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    dayOv.kind == DayOverrideKind.holiday
                        ? '休 · ${dayOv.title.isEmpty ? "放假" : dayOv.title}'
                        : '补 · ${dayOv.title.isEmpty ? "调休" : dayOv.title}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: dayOv.kind == DayOverrideKind.holiday
                          ? Colors.green.shade700
                          : Colors.orange.shade800,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _statBadge(Icons.menu_book_rounded, Colors.blue, '今日课程', '${summary.courses.length} 节'),
              _statBadge(Icons.event_note_rounded, Colors.teal, '今日日程', '${summary.events.length} 项'),
              _statBadge(Icons.flag_rounded, Colors.deepOrange, '待完成DDL', '$pendingTaskCount 项'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statBadge(IconData icon, Color color, String label, String value) {
    return Expanded(
      child: Row(
        children: [
          Icon(icon, size: 17, color: color),
          const SizedBox(width: 6),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 11, color: Colors.grey)),
              Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNoticeDecoderHero(BuildContext context, ColorScheme cs) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => openNoticeDecoderSheet(context),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [cs.primaryContainer, cs.secondaryContainer.withOpacity(0.75)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: cs.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.find_in_page_rounded, color: cs.onPrimary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '一键读懂学校“垃圾话”通知',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: cs.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '导入红头 PDF / Word / Excel 或粘贴群消息，按你的学院年级翻译人话并自动拆解分步骤待办',
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onPrimaryContainer.withOpacity(0.8),
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: cs.onPrimaryContainer),
          ],
        ),
      ),
    );
  }

  Widget _buildExamStrip(
    BuildContext context,
    AppState state,
    List<ExamCountdown> exams,
    ColorScheme cs,
  ) {
    final fmt = DateFormat('MM-dd HH:mm');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('🎯 近期考试 / 倒数日',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            TextButton(
              onPressed: () => state.switchTab(2),
              child: const Text('全部'),
            ),
          ],
        ),
        SizedBox(
          height: 94,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: exams.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, idx) {
              final ex = exams[idx];
              final days = ex.daysRemaining();
              return Container(
                width: 215,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: cs.outlineVariant.withOpacity(0.5)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            ex.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: days <= 3
                                ? Colors.red.withOpacity(0.15)
                                : cs.primary.withOpacity(0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            days == 0 ? '今天' : '剩 $days 天',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: days <= 3 ? Colors.red : cs.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      fmt.format(ex.examDate),
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                    Text(
                      '📍 ${ex.location.isEmpty ? "待定" : ex.location}'
                      '${ex.seatNumber.isEmpty ? "" : " · 座位 ${ex.seatNumber}"}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildTodayTimeline(
    BuildContext context,
    AppState state,
    DayScheduleSummary summary,
    DateTime now,
    ColorScheme cs,
  ) {
    final hm = DateFormat('HH:mm');
    final items = <({
      DateTime start,
      DateTime end,
      String title,
      String sub,
      String loc,
      String badge,
      Color color,
      bool ongoing,
      Course? course,
    })>[];

    for (final c in summary.courses) {
      final ongoing = !now.isBefore(c.startTime) && !now.isAfter(c.endTime);
      items.add((
        start: c.startTime,
        end: c.endTime,
        title: c.course.name,
        sub: '第${c.startPeriod}-${c.endPeriod}节'
            '${c.course.teacher.isEmpty ? "" : " · ${c.course.teacher}"}',
        loc: c.location,
        badge: ongoing ? '正在上课' : (c.badgeText ?? '课程'),
        color: colorFromHex(c.course.colorHex),
        ongoing: ongoing,
        course: c.course,
      ));
    }

    for (final ev in summary.events) {
      final ongoing = !ev.isAllDay && !now.isBefore(ev.startTime) && !now.isAfter(ev.endTime);
      items.add((
        start: ev.startTime,
        end: ev.endTime,
        title: ev.title,
        sub: ev.isAllDay ? '全天日程' : ev.notes,
        loc: ev.location,
        badge: ongoing ? '进行中' : '日程',
        color: colorFromHex(ev.colorHex),
        ongoing: ongoing,
        course: null,
      ));
    }
    items.sort((a, b) => a.start.compareTo(b.start));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('🕒 今日时间线',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            if ((state.currentSemester?.courses.isEmpty ?? true))
              TextButton(
                onPressed: () => openImportHubSheet(context),
                child: const Text('去导课'),
              ),
          ],
        ),
        if (summary.isHolidayPaused)
          _emptyBox('☀️ 今日放假停课', summary.dayOverride?.title ?? '好好休息吧～', cs)
        else if (items.isEmpty)
          _emptyBox('☕ 今天没有排课与日程', '点击右下角「AI 排程」让助手帮你规划空闲时间吧', cs)
        else
          ...items.map(
            (row) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: row.course != null
                    ? () => showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          useSafeArea: true,
                          builder: (_) => CourseDetailSheet(
                            course: row.course!,
                            currentWeek: summary.academicWeek ?? 1,
                          ),
                        )
                    : null,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: row.ongoing ? Colors.green : cs.outlineVariant.withOpacity(0.45),
                      width: row.ongoing ? 1.6 : 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 48,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(hm.format(row.start),
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 13)),
                            Text(hm.format(row.end),
                                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        width: 4,
                        height: 40,
                        decoration: BoxDecoration(
                          color: row.color,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    row.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold, fontSize: 14),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: row.ongoing
                                        ? Colors.green.withOpacity(0.16)
                                        : row.color.withOpacity(0.15),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    row.badge,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: row.ongoing ? Colors.green : row.color,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              [
                                if (row.loc.isNotEmpty) '📍 ${row.loc}',
                                if (row.sub.isNotEmpty) row.sub,
                              ].join('  '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildUrgentTasksSection(
    BuildContext context,
    AppState state,
    List<TodoTask> tasks,
    ColorScheme cs,
  ) {
    final fmt = DateFormat('MM-dd HH:mm');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('📌 待办与作业 DDL',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            TextButton(
              onPressed: () => state.switchTab(2),
              child: const Text('管理全部'),
            ),
          ],
        ),
        if (tasks.isEmpty)
          _emptyBox('🎉 暂无未完成待办', '收到学校通知时可点上方卡片一键拆解待办步骤', cs)
        else
          ...tasks.take(5).map((task) {
            final overdue = task.dueDate != null && task.dueDate!.isBefore(DateTime.now());
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              decoration: BoxDecoration(
                color: cs.surfaceContainerLow,
                borderRadius: BorderRadius.circular(13),
              ),
              child: Row(
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      task.isCompleted ? Icons.check_circle : Icons.radio_button_unchecked,
                      color: task.priority == TaskPriority.high ? Colors.red : cs.primary,
                    ),
                    onPressed: () {
                      task.isCompleted = !task.isCompleted;
                      task.completedAt = task.isCompleted ? DateTime.now() : null;
                      state.commitChanges();
                    },
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          task.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                        ),
                        Row(
                          children: [
                            if (task.dueDate != null)
                              Text(
                                '截止：${fmt.format(task.dueDate!)}  ',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: overdue ? Colors.red : cs.onSurfaceVariant,
                                ),
                              ),
                            if (task.subSteps.isNotEmpty)
                              Text(
                                '步骤 ${task.completedStepCount}/${task.subSteps.length}',
                                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _emptyBox(String title, String sub, ColorScheme cs) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
          const SizedBox(height: 4),
          Text(sub,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        ],
      ),
    );
  }
}
