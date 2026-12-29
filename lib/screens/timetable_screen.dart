import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/academic_models.dart';
import '../services/app_state.dart';
import '../services/schedule_engine.dart';
import 'import_hub_sheet.dart';
import 'schedule_editors.dart';

// MARK: - 板块二：手机端「课表与日历」（节次网格周课表 / 融合时间轴 / 月历三视图切换）
class TimetableScreen extends StatefulWidget {
  const TimetableScreen({super.key});

  @override
  State<TimetableScreen> createState() => _TimetableScreenState();
}

class _TimetableScreenState extends State<TimetableScreen> {
  int _modeIndex = 0; // 0=课表网格, 1=融合时间轴, 2=月历
  int? _displayedWeek;
  DateTime _selectedDate = DateTime.now();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final sem = state.currentSemester;
    final cs = Theme.of(context).colorScheme;

    final naturalWeek = sem != null
        ? ScheduleEngine.academicWeekForDate(DateTime.now(), sem).clamp(1, sem.totalWeeks)
        : 1;
    final activeWeek = (_displayedWeek ?? naturalWeek).clamp(1, sem?.totalWeeks ?? 20);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          sem?.name ?? '课表与日历',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: '导入课表',
            icon: const Icon(Icons.download_for_offline_outlined),
            onPressed: () => openImportHubSheet(context),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.add_circle_outline),
            onSelected: (v) {
              if (v == 'course') {
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => const CourseEditorSheet(),
                );
              } else if (v == 'event') {
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => EventEditorSheet(initialDate: _selectedDate),
                );
              } else if (v == 'holiday' && sem != null) {
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => HolidayMakeupSheet(
                    semester: sem,
                    initialDate: _selectedDate,
                  ),
                );
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'course', child: Text('📘 手动添加课程')),
              PopupMenuItem(value: 'event', child: Text('🗓 新建普通日程')),
              PopupMenuItem(value: 'holiday', child: Text('🏖 节假日放假 / 整日调休补课')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Column(
              children: [
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 0, label: Text('课表网格')),
                      ButtonSegment(value: 1, label: Text('时间轴')),
                      ButtonSegment(value: 2, label: Text('月历')),
                    ],
                    selected: {_modeIndex},
                    onSelectionChanged: (s) => setState(() => _modeIndex = s.first),
                  ),
                ),
                if (_modeIndex == 0 && sem != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: activeWeek > 1
                            ? () => setState(() => _displayedWeek = activeWeek - 1)
                            : null,
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      Row(
                        children: [
                          DropdownButton<int>(
                            value: activeWeek,
                            underline: const SizedBox.shrink(),
                            items: List.generate(
                              sem.totalWeeks,
                              (i) => DropdownMenuItem(
                                value: i + 1,
                                child: Text(
                                  i + 1 == naturalWeek
                                      ? '第 ${i + 1} 周（本周）'
                                      : '第 ${i + 1} 周',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                              ),
                            ),
                            onChanged: (v) {
                              if (v != null) setState(() => _displayedWeek = v);
                            },
                          ),
                          if (activeWeek != naturalWeek)
                            Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                ),
                                onPressed: () => setState(() => _displayedWeek = naturalWeek),
                                child: const Text('回本周', style: TextStyle(fontSize: 11)),
                              ),
                            ),
                        ],
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: activeWeek < sem.totalWeeks
                            ? () => setState(() => _displayedWeek = activeWeek + 1)
                            : null,
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _modeIndex == 0
                ? _buildWeekGrid(context, state, sem, activeWeek, cs)
                : (_modeIndex == 1
                    ? _buildMergedTimeline(context, state, sem, cs)
                    : _buildMonthCalendar(context, state, sem, cs)),
          ),
        ],
      ),
    );
  }

  // MARK: - 1. 经典高校节次周课表网格（支持壁纸毛玻璃、叠课角标、非本周虚化、调休角标）
  Widget _buildWeekGrid(
    BuildContext context,
    AppState state,
    Semester? sem,
    int week,
    ColorScheme cs,
  ) {
    if (sem == null) {
      return const Center(child: Text('暂无学期数据'));
    }

    final showWeekend = state.appearance.showWeekend;
    final colCount = showWeekend ? 7 : 5;
    final weekDates = ScheduleEngine.datesForWeek(week, sem).take(colCount).toList();
    final slots = sem.periodSlots;
    final groups = ScheduleEngine.buildWeekGridGroups(
      week: week,
      semester: sem,
      nonCurrentMode: state.appearance.nonCurrentWeekMode,
      showWeekend: showWeekend,
    );

    const leftAxisWidth = 44.0;
    const rowHeight = 64.0;
    final wpFile = state.wallpaperFile;

    return Stack(
      fit: StackFit.expand,
      children: [
        if (wpFile != null)
          ImageFiltered(
            imageFilter: ImageFilter.blur(
              sigmaX: state.appearance.wallpaperBlur,
              sigmaY: state.appearance.wallpaperBlur,
            ),
            child: Image.file(wpFile, fit: BoxFit.cover),
          ),
        if (wpFile != null)
          Container(color: cs.surface.withOpacity(0.32)),
        LayoutBuilder(
          builder: (context, constraints) {
            final dayWidth = (constraints.maxWidth - leftAxisWidth) / colCount;

            return Column(
              children: [
                // 星期表头
                Container(
                  height: 46,
                  color: cs.surface.withOpacity(0.76),
                  child: Row(
                    children: [
                      SizedBox(
                        width: leftAxisWidth,
                        child: Center(
                          child: Text(
                            '${weekDates.first.month}月',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      ...List.generate(colCount, (idx) {
                        final d = weekDates[idx];
                        final isToday = isSameDay(d, DateTime.now());
                        DayScheduleOverride? dayOv;
                        for (final o in sem.dayOverrides) {
                          if (isSameDay(o.targetDate, d)) {
                            dayOv = o;
                            break;
                          }
                        }
                        final hasEv =
                            ScheduleEngine.eventsOccurringOn(d, state.events).isNotEmpty;

                        return GestureDetector(
                          onTap: () => setState(() {
                            _selectedDate = d;
                            _modeIndex = 1;
                          }),
                          child: Container(
                            width: dayWidth,
                            decoration: BoxDecoration(
                              color: isToday ? cs.primary.withOpacity(0.15) : null,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      weekdayChinese(idx + 1).replaceAll('周', ''),
                                      style: const TextStyle(
                                          fontSize: 12, fontWeight: FontWeight.bold),
                                    ),
                                    if (dayOv != null)
                                      Container(
                                        margin: const EdgeInsets.only(left: 2),
                                        padding: const EdgeInsets.symmetric(horizontal: 3),
                                        decoration: BoxDecoration(
                                          color: dayOv.kind == DayOverrideKind.holiday
                                              ? Colors.green
                                              : Colors.orange,
                                          borderRadius: BorderRadius.circular(3),
                                        ),
                                        child: Text(
                                          dayOv.kind == DayOverrideKind.holiday ? '休' : '补',
                                          style: const TextStyle(
                                            fontSize: 9,
                                            color: Colors.white,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text('${d.day}', style: const TextStyle(fontSize: 10)),
                                    if (hasEv)
                                      Container(
                                        margin: const EdgeInsets.only(left: 2),
                                        width: 4,
                                        height: 4,
                                        decoration: BoxDecoration(
                                          color: cs.primary,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
                // 课程节次滚动区
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(bottom: 84),
                    child: SizedBox(
                      height: slots.length * rowHeight,
                      child: Stack(
                        children: [
                          // 背景节次横线与左轴
                          Column(
                            children: slots.map((slot) {
                              return Container(
                                height: rowHeight,
                                decoration: BoxDecoration(
                                  border: Border(
                                    bottom: BorderSide(
                                      color: cs.outlineVariant.withOpacity(0.28),
                                      width: 0.5,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: leftAxisWidth,
                                      color: cs.surface.withOpacity(0.55),
                                      child: Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          Text(
                                            '${slot.number}',
                                            style: const TextStyle(
                                                fontSize: 12, fontWeight: FontWeight.bold),
                                          ),
                                          Text(slot.startTimeText,
                                              style: TextStyle(
                                                  fontSize: 9, color: cs.onSurfaceVariant)),
                                          Text(slot.endTimeText,
                                              style: TextStyle(
                                                  fontSize: 9,
                                                  color: cs.onSurfaceVariant.withOpacity(0.7))),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                          // 课程色块卡片
                          ...groups.map((g) {
                            final inst = g.primary;
                            final span =
                                (g.endPeriod - g.startPeriod + 1).clamp(1, slots.length);
                            final left = leftAxisWidth + (g.weekday - 1) * dayWidth + 1.5;
                            final top = (g.startPeriod - 1) * rowHeight + 1.5;
                            final width = (dayWidth - 3).clamp(32.0, 400.0);
                            final height = (span * rowHeight - 3).clamp(40.0, 900.0);
                            final baseColor = colorFromHex(inst.course.colorHex);

                            return Positioned(
                              left: left,
                              top: top,
                              width: width,
                              height: height,
                              child: GestureDetector(
                                onTap: () {
                                  if (g.hasStackedCourses) {
                                    _showStackedSheet(context, g, week);
                                  } else {
                                    showModalBottomSheet(
                                      context: context,
                                      isScrollControlled: true,
                                      useSafeArea: true,
                                      builder: (_) => CourseDetailSheet(
                                        course: inst.course,
                                        currentWeek: week,
                                      ),
                                    );
                                  }
                                },
                                child: Container(
                                  padding: const EdgeInsets.all(4.5),
                                  decoration: BoxDecoration(
                                    color: inst.isActiveInWeek
                                        ? baseColor.withOpacity(state.appearance.cardOpacity)
                                        : cs.surfaceContainerHighest.withOpacity(0.7),
                                    borderRadius: BorderRadius.circular(9),
                                    border: Border.all(
                                      color: inst.isActiveInWeek
                                          ? Colors.white.withOpacity(0.22)
                                          : cs.outline.withOpacity(0.35),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      if (inst.badgeText != null)
                                        Container(
                                          margin: const EdgeInsets.only(bottom: 2),
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 4, vertical: 0.5),
                                          decoration: BoxDecoration(
                                            color: Colors.black.withOpacity(0.2),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            inst.badgeText!,
                                            style: TextStyle(
                                              fontSize: 8.5,
                                              fontWeight: FontWeight.bold,
                                              color: inst.isActiveInWeek
                                                  ? Colors.white
                                                  : cs.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                      Text(
                                        inst.course.name,
                                        maxLines: span >= 2 ? 3 : 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          height: 1.18,
                                          color: inst.isActiveInWeek
                                              ? Colors.white
                                              : cs.onSurfaceVariant,
                                        ),
                                      ),
                                      if (inst.location.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 2),
                                          child: Text(
                                            '@${inst.location}',
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              color: inst.isActiveInWeek
                                                  ? Colors.white.withOpacity(0.92)
                                                  : cs.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                      const Spacer(),
                                      if (g.hasStackedCourses)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 4, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: Colors.black.withOpacity(0.28),
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            '叠课${g.allStacked.length}',
                                            style: const TextStyle(
                                              fontSize: 8.5,
                                              color: Colors.white,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  void _showStackedSheet(BuildContext context, WeekGridSlotGroup group, int week) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                '${weekdayChinese(group.weekday)} 第${group.startPeriod}-${group.endPeriod}节 叠课列表 (${group.allStacked.length})',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
            ),
            ...group.allStacked.map((inst) => ListTile(
                  leading: CircleAvatar(
                    radius: 8,
                    backgroundColor: colorFromHex(inst.course.colorHex),
                  ),
                  title: Text(inst.course.name),
                  subtitle: Text(
                      '${inst.isActiveInWeek ? "本周上课" : "非本周"} · ${inst.location} · ${inst.meeting?.weeksSummary ?? ""}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.pop(ctx);
                    showModalBottomSheet(
                      context: context,
                      isScrollControlled: true,
                      useSafeArea: true,
                      builder: (_) => CourseDetailSheet(
                        course: inst.course,
                        currentWeek: week,
                      ),
                    );
                  },
                )),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  // MARK: - 2. 融合时间轴视图（展示课程 + 普通日程 + 空闲时段）
  Widget _buildMergedTimeline(
    BuildContext context,
    AppState state,
    Semester? sem,
    ColorScheme cs,
  ) {
    final weekMon = mondayOfWeek(_selectedDate);
    final weekDays = List.generate(7, (i) => weekMon.add(Duration(days: i)));
    final summary = ScheduleEngine.summarizeDay(
      date: _selectedDate,
      semester: sem,
      allEvents: state.events,
      allTasks: state.tasks,
      allExams: state.exams,
    );
    final freeSlots = ScheduleEngine.findFreeTimeSlots(
      date: _selectedDate,
      semester: sem,
      allEvents: state.events,
    );
    final hm = DateFormat('HH:mm');

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          color: cs.surfaceContainerLow,
          child: Row(
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.chevron_left),
                onPressed: () => setState(
                    () => _selectedDate = _selectedDate.subtract(const Duration(days: 7))),
              ),
              ...List.generate(7, (i) {
                final d = weekDays[i];
                final sel = isSameDay(d, _selectedDate);
                return Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _selectedDate = d),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(
                        color: sel ? cs.primary : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        children: [
                          Text(
                            weekdayChinese(i + 1).replaceAll('周', ''),
                            style: TextStyle(
                              fontSize: 11,
                              color: sel ? cs.onPrimary : cs.onSurfaceVariant,
                            ),
                          ),
                          Text(
                            '${d.day}',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: sel ? cs.onPrimary : cs.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.chevron_right),
                onPressed: () =>
                    setState(() => _selectedDate = _selectedDate.add(const Duration(days: 7))),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 88),
            children: [
              const Text('课程与日程安排', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              if (summary.courses.isEmpty && summary.events.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('当天暂无排课与普通日程', style: TextStyle(color: Colors.grey)),
                ),
              ...summary.courses.map((c) => Card(
                    child: ListTile(
                      leading: Text(
                          '${hm.format(c.startTime)}\n${hm.format(c.endTime)}',
                          style: const TextStyle(fontSize: 12)),
                      title: Text('【课】${c.course.name}',
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text('第${c.startPeriod}-${c.endPeriod}节 · ${c.location}'),
                      onTap: () => showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        useSafeArea: true,
                        builder: (_) => CourseDetailSheet(
                          course: c.course,
                          currentWeek: summary.academicWeek ?? 1,
                        ),
                      ),
                    ),
                  )),
              ...summary.events.map((ev) => Card(
                    child: ListTile(
                      leading: Text(
                        ev.isAllDay
                            ? '全天'
                            : '${hm.format(ev.startTime)}\n${hm.format(ev.endTime)}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      title: Text(ev.title),
                      subtitle: ev.location.isEmpty ? null : Text('📍 ${ev.location}'),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline, size: 19),
                        onPressed: () {
                          state.events.removeWhere((e) => e.id == ev.id);
                          state.commitChanges();
                        },
                      ),
                      onTap: () => showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        useSafeArea: true,
                        builder: (_) => EventEditorSheet(existingEvent: ev),
                      ),
                    ),
                  )),
              const SizedBox(height: 16),
              const Text('✨ 可用空闲时间块（>= 30 分钟）',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              ...freeSlots.map((s) {
                final mins = s.end.difference(s.start).inMinutes;
                return ListTile(
                  dense: true,
                  leading: const Icon(Icons.auto_awesome, color: Colors.teal, size: 18),
                  title: Text('${hm.format(s.start)} - ${hm.format(s.end)}'),
                  trailing: Text('空闲 ${mins ~/ 60}h ${mins % 60}m',
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                );
              }),
            ],
          ),
        ),
      ],
    );
  }

  // MARK: - 3. 月历视图
  Widget _buildMonthCalendar(
    BuildContext context,
    AppState state,
    Semester? sem,
    ColorScheme cs,
  ) {
    final firstDay = DateTime(_selectedDate.year, _selectedDate.month, 1);
    final daysInMonth = DateTime(_selectedDate.year, _selectedDate.month + 1, 0).day;
    final leadingBlanks = firstDay.weekday - 1;
    final summary = ScheduleEngine.summarizeDay(
      date: _selectedDate,
      semester: sem,
      allEvents: state.events,
      allTasks: state.tasks,
      allExams: state.exams,
    );

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left),
                onPressed: () => setState(() => _selectedDate =
                    DateTime(_selectedDate.year, _selectedDate.month - 1, 1)),
              ),
              Text('${_selectedDate.year}年 ${_selectedDate.month}月',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              IconButton(
                icon: const Icon(Icons.chevron_right),
                onPressed: () => setState(() => _selectedDate =
                    DateTime(_selectedDate.year, _selectedDate.month + 1, 1)),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: GridView.count(
            crossAxisCount: 7,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 1.08,
            children: [
              ...['一', '二', '三', '四', '五', '六', '日'].map((w) => Center(
                    child: Text(w,
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: cs.onSurfaceVariant)),
                  )),
              ...List.generate(leadingBlanks, (_) => const SizedBox.shrink()),
              ...List.generate(daysInMonth, (i) {
                final d = DateTime(_selectedDate.year, _selectedDate.month, i + 1);
                final sel = isSameDay(d, _selectedDate);
                final today = isSameDay(d, DateTime.now());
                final ds = ScheduleEngine.summarizeDay(
                  date: d,
                  semester: sem,
                  allEvents: state.events,
                  allTasks: state.tasks,
                  allExams: state.exams,
                );
                return GestureDetector(
                  onTap: () => setState(() => _selectedDate = d),
                  child: Container(
                    margin: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: sel
                          ? cs.primary
                          : (today ? cs.primary.withOpacity(0.14) : Colors.transparent),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '${i + 1}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: sel || today ? FontWeight.bold : FontWeight.normal,
                            color: sel ? cs.onPrimary : cs.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (ds.courses.isNotEmpty) _dot(Colors.blue),
                            if (ds.events.isNotEmpty) _dot(Colors.teal),
                            if (ds.dueTasks.isNotEmpty || ds.exams.isNotEmpty) _dot(Colors.red),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
        const Divider(),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 84),
            children: [
              Text(
                '${_selectedDate.month}月${_selectedDate.day}日安排（${summary.courses.length}节课 · ${summary.events.length}项日程）',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 6),
              ...summary.courses.map((c) => ListTile(
                    dense: true,
                    title: Text('📘 第${c.startPeriod}-${c.endPeriod}节 ${c.course.name}'),
                    subtitle: c.location.isEmpty ? null : Text('@${c.location}'),
                  )),
              ...summary.events.map((ev) => ListTile(
                    dense: true,
                    title: Text('🗓 ${ev.title}'),
                    subtitle: ev.location.isEmpty ? null : Text('@${ev.location}'),
                  )),
              ...summary.exams.map((ex) => ListTile(
                    dense: true,
                    title: Text('🎯 【考试】${ex.title}',
                        style: const TextStyle(color: Colors.red)),
                    subtitle: Text('${ex.location} ${ex.seatNumber}'),
                  )),
              ...summary.dueTasks.map((t) => ListTile(
                    dense: true,
                    title: Text('📌 【DDL】${t.title}'),
                  )),
            ],
          ),
        ),
      ],
    );
  }

  Widget _dot(Color c) => Container(
        margin: const EdgeInsets.symmetric(horizontal: 1),
        width: 4,
        height: 4,
        decoration: BoxDecoration(color: c, shape: BoxShape.circle),
      );
}
