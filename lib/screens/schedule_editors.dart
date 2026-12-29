import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/academic_models.dart';
import '../models/schedule_models.dart';
import '../services/app_state.dart';
import '../services/schedule_engine.dart';

// MARK: - 课程聚合详情页（关联作业 DDL + 关联考试 + 单次临时调课/停课）
class CourseDetailSheet extends StatelessWidget {
  final Course course;
  final int currentWeek;

  const CourseDetailSheet({
    super.key,
    required this.course,
    required this.currentWeek,
  });

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final linkedTasks = state.tasks.where((t) => t.linkedCourseId == course.id).toList();
    final linkedExams = state.exams.where((e) => e.linkedCourseId == course.id).toList();

    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      maxChildSize: 0.94,
      minChildSize: 0.5,
      expand: false,
      builder: (_, scrollCtrl) => Scaffold(
        appBar: AppBar(
          title: Text(course.name),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
          actions: [
            TextButton(
              onPressed: () {
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => CourseEditorSheet(existingCourse: course),
                );
              },
              child: const Text('编辑'),
            ),
          ],
        ),
        body: ListView(
          controller: scrollCtrl,
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('任课教师：${course.teacher.isEmpty ? "未填" : course.teacher}'),
                    const SizedBox(height: 4),
                    Text('学分：${course.credit}'),
                    if (course.notes.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('备注：${course.notes}'),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text('排课时段（可针对第 $currentWeek 周单次临时调课/停课）',
                style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            ...course.meetings.map((m) => Card(
                  child: ListTile(
                    title: Text('${weekdayChinese(m.weekday)} 第${m.startPeriod}-${m.endPeriod}节'),
                    subtitle: Text(
                        '📍 ${m.location.isEmpty ? "未填教室" : m.location} · ${m.weeksSummary}'),
                    trailing: OutlinedButton(
                      onPressed: () => showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        useSafeArea: true,
                        builder: (_) => SingleCourseOverrideSheet(
                          course: course,
                          meeting: m,
                          initialWeek: currentWeek,
                        ),
                      ),
                      child: const Text('本周调课', style: TextStyle(fontSize: 12)),
                    ),
                  ),
                )),
            if (course.overrides.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text('已生效的单次调课 / 停课',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              ...course.overrides.map((ov) => ListTile(
                    dense: true,
                    title: Text('原第 ${ov.originalWeek} 周 · ${ov.kind.displayName}'),
                    subtitle: ov.kind == CourseOverrideKind.rescheduled
                        ? Text(
                            '新节次：第${ov.newStartPeriod}-${ov.newEndPeriod}节 @ ${ov.newLocation ?? "原教室"}')
                        : null,
                    trailing: TextButton(
                      onPressed: () {
                        course.overrides.removeWhere((x) => x.id == ov.id);
                        state.commitChanges();
                      },
                      child: const Text('撤销', style: TextStyle(color: Colors.red)),
                    ),
                  )),
            ],
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('关联作业与 DDL (${linkedTasks.length})',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                TextButton.icon(
                  onPressed: () => showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    builder: (_) => TodoEditorSheet(preselectedCourseId: course.id),
                  ),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('记作业'),
                ),
              ],
            ),
            if (linkedTasks.isEmpty)
              const Text('暂无关联作业', style: TextStyle(fontSize: 12, color: Colors.grey))
            else
              ...linkedTasks.map((t) => CheckboxListTile(
                    dense: true,
                    value: t.isCompleted,
                    title: Text(t.title),
                    onChanged: (v) {
                      t.isCompleted = v ?? false;
                      state.commitChanges();
                    },
                  )),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('关联考试安排 (${linkedExams.length})',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                TextButton.icon(
                  onPressed: () => showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    builder: (_) => ExamEditorSheet(
                      preselectedCourseId: course.id,
                      defaultTitle: course.name,
                    ),
                  ),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('加考试'),
                ),
              ],
            ),
            ...linkedExams.map((ex) => ListTile(
                  dense: true,
                  title: Text('${ex.title}（剩 ${ex.daysRemaining()} 天）'),
                  subtitle: Text('${ex.location} ${ex.seatNumber}'),
                )),
            const SizedBox(height: 24),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
              onPressed: () {
                state.currentSemester?.courses.removeWhere((c) => c.id == course.id);
                state.commitChanges();
                Navigator.pop(context);
              },
              icon: const Icon(Icons.delete_outline),
              label: const Text('删除整门课程'),
            ),
          ],
        ),
      ),
    );
  }
}

// MARK: - 单次临时调课 / 停课表单
class SingleCourseOverrideSheet extends StatefulWidget {
  final Course course;
  final CourseMeeting meeting;
  final int initialWeek;

  const SingleCourseOverrideSheet({
    super.key,
    required this.course,
    required this.meeting,
    required this.initialWeek,
  });

  @override
  State<SingleCourseOverrideSheet> createState() => _SingleCourseOverrideSheetState();
}

class _SingleCourseOverrideSheetState extends State<SingleCourseOverrideSheet> {
  late int _week;
  CourseOverrideKind _kind = CourseOverrideKind.rescheduled;
  DateTime _newDate = DateTime.now();
  late int _newStart;
  late int _newEnd;
  late TextEditingController _locCtrl;
  final _reasonCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _week = widget.initialWeek;
    _newStart = widget.meeting.startPeriod;
    _newEnd = widget.meeting.endPeriod;
    _locCtrl = TextEditingController(text: widget.meeting.location);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('单次临时调课：${widget.course.name}',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              SegmentedButton<CourseOverrideKind>(
                segments: const [
                  ButtonSegment(value: CourseOverrideKind.rescheduled, label: Text('临时调课/换教室')),
                  ButtonSegment(value: CourseOverrideKind.cancelled, label: Text('仅本周停课')),
                ],
                selected: {_kind},
                onSelectionChanged: (s) => setState(() => _kind = s.first),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('目标教学周：第 $_week 周'),
                  Row(
                    children: [
                      IconButton(
                          onPressed: _week > 1 ? () => setState(() => _week--) : null,
                          icon: const Icon(Icons.remove_circle_outline)),
                      IconButton(
                          onPressed: () => setState(() => _week++),
                          icon: const Icon(Icons.add_circle_outline)),
                    ],
                  ),
                ],
              ),
              if (_kind == CourseOverrideKind.rescheduled) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('调至日期'),
                  trailing: Text(DateFormat('yyyy-MM-dd').format(_newDate)),
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _newDate,
                      firstDate: DateTime(2024),
                      lastDate: DateTime(2030),
                    );
                    if (picked != null) setState(() => _newDate = picked);
                  },
                ),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        value: _newStart,
                        decoration: const InputDecoration(labelText: '开始节次'),
                        items: List.generate(
                            12, (i) => DropdownMenuItem(value: i + 1, child: Text('第${i + 1}节'))),
                        onChanged: (v) {
                          if (v != null) {
                            setState(() {
                              _newStart = v;
                              if (_newEnd < v) _newEnd = v;
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        value: _newEnd,
                        decoration: const InputDecoration(labelText: '结束节次'),
                        items: List.generate(
                            12, (i) => DropdownMenuItem(value: i + 1, child: Text('第${i + 1}节'))),
                        onChanged: (v) {
                          if (v != null && v >= _newStart) setState(() => _newEnd = v);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _locCtrl,
                  decoration: const InputDecoration(labelText: '新教室'),
                ),
              ],
              const SizedBox(height: 8),
              TextField(
                controller: _reasonCtrl,
                decoration: const InputDecoration(labelText: '备注原因（选填）'),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () {
                    widget.course.overrides.removeWhere(
                      (o) => o.meetingId == widget.meeting.id && o.originalWeek == _week,
                    );
                    widget.course.overrides.add(CourseOverride(
                      meetingId: widget.meeting.id,
                      originalWeek: _week,
                      kind: _kind,
                      newDate: _kind == CourseOverrideKind.rescheduled ? _newDate : null,
                      newStartPeriod: _kind == CourseOverrideKind.rescheduled ? _newStart : null,
                      newEndPeriod: _kind == CourseOverrideKind.rescheduled ? _newEnd : null,
                      newLocation:
                          _kind == CourseOverrideKind.rescheduled ? _locCtrl.text.trim() : null,
                      reason: _reasonCtrl.text.trim(),
                    ));
                    state.commitChanges();
                    Navigator.pop(context);
                  },
                  child: const Text('保存单次变更'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// MARK: - 法定节假日放假 / 整日调休补课管理表单
class HolidayMakeupSheet extends StatefulWidget {
  final Semester semester;
  final DateTime initialDate;
  const HolidayMakeupSheet({super.key, required this.semester, required this.initialDate});

  @override
  State<HolidayMakeupSheet> createState() => _HolidayMakeupSheetState();
}

class _HolidayMakeupSheetState extends State<HolidayMakeupSheet> {
  late DateTime _targetDate;
  DayOverrideKind _kind = DayOverrideKind.holiday;
  final _titleCtrl = TextEditingController();
  int _srcWeek = 1;
  int _srcWeekday = 1;

  @override
  void initState() {
    super.initState();
    _targetDate = widget.initialDate;
    _srcWeek = ScheduleEngine.academicWeekForDate(_targetDate, widget.semester).clamp(1, 25);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final df = DateFormat('yyyy-MM-dd');

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      expand: false,
      builder: (_, ctrl) => Scaffold(
        appBar: AppBar(title: const Text('节假日放假与调休补课')),
        body: ListView(
          controller: ctrl,
          padding: const EdgeInsets.all(16),
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('目标自然日'),
              trailing: Text(df.format(_targetDate)),
              onTap: () async {
                final d = await showDatePicker(
                  context: context,
                  initialDate: _targetDate,
                  firstDate: DateTime(2024),
                  lastDate: DateTime(2030),
                );
                if (d != null) setState(() => _targetDate = d);
              },
            ),
            SegmentedButton<DayOverrideKind>(
              segments: const [
                ButtonSegment(value: DayOverrideKind.holiday, label: Text('放假停课')),
                ButtonSegment(value: DayOverrideKind.makeup, label: Text('整日调休补课')),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() => _kind = s.first),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _titleCtrl,
              decoration: InputDecoration(
                labelText: _kind == DayOverrideKind.holiday ? '假期名称（如：元旦放假）' : '调休说明（如：补周二课）',
              ),
            ),
            if (_kind == DayOverrideKind.makeup) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      value: _srcWeek,
                      decoration: const InputDecoration(labelText: '映射周次'),
                      items: List.generate(
                        widget.semester.totalWeeks,
                        (i) => DropdownMenuItem(value: i + 1, child: Text('第${i + 1}周')),
                      ),
                      onChanged: (v) => setState(() => _srcWeek = v ?? 1),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      value: _srcWeekday,
                      decoration: const InputDecoration(labelText: '按周几上课'),
                      items: List.generate(
                        7,
                        (i) => DropdownMenuItem(
                            value: i + 1, child: Text(weekdayChinese(i + 1))),
                      ),
                      onChanged: (v) => setState(() => _srcWeekday = v ?? 1),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () {
                widget.semester.dayOverrides
                    .removeWhere((o) => isSameDay(o.targetDate, _targetDate));
                widget.semester.dayOverrides.add(DayScheduleOverride(
                  targetDate: _targetDate,
                  kind: _kind,
                  sourceWeek: _kind == DayOverrideKind.makeup ? _srcWeek : null,
                  sourceWeekday: _kind == DayOverrideKind.makeup ? _srcWeekday : null,
                  title: _titleCtrl.text.trim().isEmpty
                      ? _kind.displayName
                      : _titleCtrl.text.trim(),
                ));
                state.commitChanges();
                _titleCtrl.clear();
              },
              child: const Text('保存当日调休规则'),
            ),
            const Divider(height: 28),
            Text('已配置的放假 / 调休 (${widget.semester.dayOverrides.length})',
                style: const TextStyle(fontWeight: FontWeight.bold)),
            ...widget.semester.dayOverrides.map((ov) => ListTile(
                  title: Text('${df.format(ov.targetDate)} · ${ov.title}'),
                  subtitle: Text(ov.kind == DayOverrideKind.holiday
                      ? '全天课程暂停'
                      : '按第${ov.sourceWeek}周${weekdayChinese(ov.sourceWeekday ?? 1)}上课'),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.red),
                    onPressed: () {
                      widget.semester.dayOverrides.removeWhere((x) => x.id == ov.id);
                      state.commitChanges();
                    },
                  ),
                )),
          ],
        ),
      ),
    );
  }
}

// MARK: - 添加 / 编辑课程表单（含单双周及离散周次点选网格）
class CourseEditorSheet extends StatefulWidget {
  final Course? existingCourse;
  const CourseEditorSheet({super.key, this.existingCourse});

  @override
  State<CourseEditorSheet> createState() => _CourseEditorSheetState();
}

class _CourseEditorSheetState extends State<CourseEditorSheet> {
  final _nameCtrl = TextEditingController();
  final _teacherCtrl = TextEditingController();
  final _locCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  double _credit = 2.0;
  String _colorHex = '#5B7DB1';
  int _weekday = 1;
  int _startPeriod = 1;
  int _endPeriod = 2;
  Set<int> _selectedWeeks = {for (int i = 1; i <= 18; i++) i};

  @override
  void initState() {
    super.initState();
    final c = widget.existingCourse;
    if (c != null) {
      _nameCtrl.text = c.name;
      _teacherCtrl.text = c.teacher;
      _notesCtrl.text = c.notes;
      _credit = c.credit;
      _colorHex = c.colorHex;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final totalWeeks = state.currentSemester?.totalWeeks ?? 18;
    final palette = state.appearance.paletteStyle;

    return DraggableScrollableSheet(
      initialChildSize: 0.86,
      maxChildSize: 0.95,
      expand: false,
      builder: (_, ctrl) => Scaffold(
        appBar: AppBar(
          title: Text(widget.existingCourse == null ? '手动添加课程' : '编辑课程'),
          actions: [
            TextButton(
              onPressed: () {
                final name = _nameCtrl.text.trim();
                if (name.isEmpty) return;
                if (widget.existingCourse != null) {
                  final c = widget.existingCourse!;
                  c.name = name;
                  c.teacher = _teacherCtrl.text.trim();
                  c.notes = _notesCtrl.text.trim();
                  c.credit = _credit;
                  c.colorHex = _colorHex;
                } else {
                  final newC = Course(
                    name: name,
                    teacher: _teacherCtrl.text.trim(),
                    colorHex: _colorHex,
                    credit: _credit,
                    notes: _notesCtrl.text.trim(),
                    meetings: [
                      CourseMeeting(
                        weekday: _weekday,
                        startPeriod: _startPeriod,
                        endPeriod: _endPeriod < _startPeriod ? _startPeriod : _endPeriod,
                        location: _locCtrl.text.trim(),
                        weeks: _selectedWeeks.toList(),
                      ),
                    ],
                  );
                  state.currentSemester?.courses.add(newC);
                }
                state.commitChanges();
                Navigator.pop(context);
              },
              child: const Text('保存', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        body: ListView(
          controller: ctrl,
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: '课程名称（必填）'),
            ),
            TextField(
              controller: _teacherCtrl,
              decoration: const InputDecoration(labelText: '任课教师'),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              children: palette.hexColors.map((hex) {
                final sel = _colorHex == hex;
                return GestureDetector(
                  onTap: () => setState(() => _colorHex = hex),
                  child: CircleAvatar(
                    radius: 14,
                    backgroundColor: colorFromHex(hex),
                    child: sel ? const Icon(Icons.check, size: 15, color: Colors.white) : null,
                  ),
                );
              }).toList(),
            ),
            if (widget.existingCourse == null) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      value: _weekday,
                      decoration: const InputDecoration(labelText: '星期'),
                      items: List.generate(
                          7,
                          (i) => DropdownMenuItem(
                              value: i + 1, child: Text(weekdayChinese(i + 1)))),
                      onChanged: (v) => setState(() => _weekday = v ?? 1),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      value: _startPeriod,
                      decoration: const InputDecoration(labelText: '开始节'),
                      items: List.generate(
                          12, (i) => DropdownMenuItem(value: i + 1, child: Text('第${i + 1}节'))),
                      onChanged: (v) => setState(() => _startPeriod = v ?? 1),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      value: _endPeriod,
                      decoration: const InputDecoration(labelText: '结束节'),
                      items: List.generate(
                          12, (i) => DropdownMenuItem(value: i + 1, child: Text('第${i + 1}节'))),
                      onChanged: (v) => setState(() => _endPeriod = v ?? 2),
                    ),
                  ),
                ],
              ),
              TextField(
                controller: _locCtrl,
                decoration: const InputDecoration(labelText: '上课教室（如：博学楼A204）'),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('点选上课周次', style: TextStyle(fontWeight: FontWeight.bold)),
                  Wrap(
                    spacing: 4,
                    children: [
                      ActionChip(
                        label: const Text('全周', style: TextStyle(fontSize: 11)),
                        onPressed: () => setState(() =>
                            _selectedWeeks = {for (int i = 1; i <= totalWeeks; i++) i}),
                      ),
                      ActionChip(
                        label: const Text('单周', style: TextStyle(fontSize: 11)),
                        onPressed: () => setState(() => _selectedWeeks = {
                              for (int i = 1; i <= totalWeeks; i++)
                                if (i.isOdd) i
                            }),
                      ),
                      ActionChip(
                        label: const Text('双周', style: TextStyle(fontSize: 11)),
                        onPressed: () => setState(() => _selectedWeeks = {
                              for (int i = 1; i <= totalWeeks; i++)
                                if (i.isEven) i
                            }),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: List.generate(totalWeeks, (idx) {
                  final w = idx + 1;
                  final active = _selectedWeeks.contains(w);
                  return FilterChip(
                    label: Text('$w'),
                    selected: active,
                    onSelected: (v) => setState(() {
                      if (v) {
                        _selectedWeeks.add(w);
                      } else {
                        _selectedWeeks.remove(w);
                      }
                    }),
                  );
                }),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// MARK: - 普通日程、待办与考试表单
class EventEditorSheet extends StatefulWidget {
  final CalendarEvent? existingEvent;
  final DateTime? initialDate;
  const EventEditorSheet({super.key, this.existingEvent, this.initialDate});

  @override
  State<EventEditorSheet> createState() => _EventEditorSheetState();
}

class _EventEditorSheetState extends State<EventEditorSheet> {
  final _titleCtrl = TextEditingController();
  final _locCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  late DateTime _start;
  late DateTime _end;
  bool _allDay = false;
  EventRepeatRule _repeat = EventRepeatRule.none;

  @override
  void initState() {
    super.initState();
    final ev = widget.existingEvent;
    if (ev != null) {
      _titleCtrl.text = ev.title;
      _locCtrl.text = ev.location;
      _notesCtrl.text = ev.notes;
      _start = ev.startTime;
      _end = ev.endTime;
      _allDay = ev.isAllDay;
      _repeat = ev.repeatRule;
    } else {
      final base = widget.initialDate ?? DateTime.now();
      _start = DateTime(base.year, base.month, base.day, DateTime.now().hour + 1, 0);
      _end = _start.add(const Duration(hours: 1));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final fmt = DateFormat('yyyy-MM-dd HH:mm');

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(widget.existingEvent == null ? '新建普通日程' : '编辑日程',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              TextField(
                  controller: _titleCtrl,
                  decoration: const InputDecoration(labelText: '日程标题')),
              TextField(
                  controller: _locCtrl,
                  decoration: const InputDecoration(labelText: '地点（选填）')),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('全天日程'),
                value: _allDay,
                onChanged: (v) => setState(() => _allDay = v),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('开始时间'),
                trailing: Text(fmt.format(_start)),
                onTap: () async {
                  final dt = await _pickDateTime(context, _start);
                  if (dt != null) {
                    setState(() {
                      _start = dt;
                      if (_end.isBefore(_start)) {
                        _end = _start.add(const Duration(hours: 1));
                      }
                    });
                  }
                },
              ),
              if (!_allDay)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('结束时间'),
                  trailing: Text(fmt.format(_end)),
                  onTap: () async {
                    final dt = await _pickDateTime(context, _end);
                    if (dt != null) setState(() => _end = dt);
                  },
                ),
              DropdownButtonFormField<EventRepeatRule>(
                value: _repeat,
                decoration: const InputDecoration(labelText: '重复规则'),
                items: EventRepeatRule.values
                    .map((r) => DropdownMenuItem(value: r, child: Text(r.displayName)))
                    .toList(),
                onChanged: (v) => setState(() => _repeat = v ?? EventRepeatRule.none),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () {
                    final t = _titleCtrl.text.trim();
                    if (t.isEmpty) return;
                    if (widget.existingEvent != null) {
                      final ev = widget.existingEvent!;
                      ev.title = t;
                      ev.location = _locCtrl.text.trim();
                      ev.notes = _notesCtrl.text.trim();
                      ev.startTime = _start;
                      ev.endTime = _end;
                      ev.isAllDay = _allDay;
                      ev.repeatRule = _repeat;
                    } else {
                      state.events.add(CalendarEvent(
                        title: t,
                        startTime: _start,
                        endTime: _end,
                        isAllDay: _allDay,
                        location: _locCtrl.text.trim(),
                        notes: _notesCtrl.text.trim(),
                        repeatRule: _repeat,
                      ));
                    }
                    state.commitChanges();
                    Navigator.pop(context);
                  },
                  child: const Text('保存日程'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class TodoEditorSheet extends StatefulWidget {
  final TodoTask? existingTask;
  final String? preselectedCourseId;
  const TodoEditorSheet({super.key, this.existingTask, this.preselectedCourseId});

  @override
  State<TodoEditorSheet> createState() => _TodoEditorSheetState();
}

class _TodoEditorSheetState extends State<TodoEditorSheet> {
  final _titleCtrl = TextEditingController();
  final _detailsCtrl = TextEditingController();
  final _stepCtrl = TextEditingController();
  bool _hasDue = true;
  DateTime _dueDate = DateTime.now().add(const Duration(days: 1));
  TaskPriority _priority = TaskPriority.medium;
  String? _courseId;
  List<TodoSubStep> _steps = [];

  @override
  void initState() {
    super.initState();
    final t = widget.existingTask;
    if (t != null) {
      _titleCtrl.text = t.title;
      _detailsCtrl.text = t.details;
      _hasDue = t.dueDate != null;
      if (t.dueDate != null) _dueDate = t.dueDate!;
      _priority = t.priority;
      _courseId = t.linkedCourseId;
      _steps = t.subSteps
          .map((s) => TodoSubStep(id: s.id, title: s.title, isCompleted: s.isCompleted))
          .toList();
    } else {
      _courseId = widget.preselectedCourseId;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final courses = state.currentSemester?.courses ?? <Course>[];

    return DraggableScrollableSheet(
      initialChildSize: 0.82,
      expand: false,
      builder: (_, ctrl) => Scaffold(
        appBar: AppBar(
          title: Text(widget.existingTask == null ? '新建待办 / DDL' : '编辑待办'),
          actions: [
            TextButton(
              onPressed: () {
                final title = _titleCtrl.text.trim();
                if (title.isEmpty) return;
                if (widget.existingTask != null) {
                  final t = widget.existingTask!;
                  t.title = title;
                  t.details = _detailsCtrl.text.trim();
                  t.dueDate = _hasDue ? _dueDate : null;
                  t.priority = _priority;
                  t.linkedCourseId = _courseId;
                  t.subSteps = _steps;
                } else {
                  state.tasks.add(TodoTask(
                    title: title,
                    details: _detailsCtrl.text.trim(),
                    dueDate: _hasDue ? _dueDate : null,
                    priority: _priority,
                    subSteps: _steps,
                    linkedCourseId: _courseId,
                  ));
                }
                state.commitChanges();
                Navigator.pop(context);
              },
              child: const Text('保存', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        body: ListView(
          controller: ctrl,
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
                controller: _titleCtrl,
                decoration: const InputDecoration(labelText: '待办 / 作业标题')),
            const SizedBox(height: 10),
            DropdownButtonFormField<TaskPriority>(
              value: _priority,
              decoration: const InputDecoration(labelText: '优先级'),
              items: TaskPriority.values
                  .map((p) => DropdownMenuItem(value: p, child: Text(p.displayName)))
                  .toList(),
              onChanged: (v) => setState(() => _priority = v ?? TaskPriority.medium),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String?>(
              value: courses.any((c) => c.id == _courseId) ? _courseId : null,
              decoration: const InputDecoration(labelText: '关联课程（可选）'),
              items: [
                const DropdownMenuItem(value: null, child: Text('不绑定课程')),
                ...courses.map((c) => DropdownMenuItem(value: c.id, child: Text(c.name))),
              ],
              onChanged: (v) => setState(() => _courseId = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('设置截止时间 (DDL)'),
              value: _hasDue,
              onChanged: (v) => setState(() => _hasDue = v),
            ),
            if (_hasDue)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('截止时间'),
                trailing: Text(DateFormat('yyyy-MM-dd HH:mm').format(_dueDate)),
                onTap: () async {
                  final dt = await _pickDateTime(context, _dueDate);
                  if (dt != null) setState(() => _dueDate = dt);
                },
              ),
            const Divider(),
            const Text('分步骤执行清单（子任务）',
                style: TextStyle(fontWeight: FontWeight.bold)),
            ..._steps.asMap().entries.map((entry) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(entry.value.title),
                  trailing: IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => setState(() => _steps.removeAt(entry.key)),
                  ),
                )),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _stepCtrl,
                    decoration: const InputDecoration(hintText: '输入子步骤名称…'),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    final s = _stepCtrl.text.trim();
                    if (s.isEmpty) return;
                    setState(() {
                      _steps.add(TodoSubStep(title: s));
                      _stepCtrl.clear();
                    });
                  },
                  child: const Text('添加步骤'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _detailsCtrl,
              maxLines: 3,
              decoration: const InputDecoration(labelText: '详细备注'),
            ),
          ],
        ),
      ),
    );
  }
}

class ExamEditorSheet extends StatefulWidget {
  final ExamCountdown? existingExam;
  final String? preselectedCourseId;
  final String? defaultTitle;

  const ExamEditorSheet({
    super.key,
    this.existingExam,
    this.preselectedCourseId,
    this.defaultTitle,
  });

  @override
  State<ExamEditorSheet> createState() => _ExamEditorSheetState();
}

class _ExamEditorSheetState extends State<ExamEditorSheet> {
  final _titleCtrl = TextEditingController();
  final _locCtrl = TextEditingController();
  final _seatCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  DateTime _examDate = DateTime.now().add(const Duration(days: 7));
  bool _pinned = true;
  String? _courseId;

  @override
  void initState() {
    super.initState();
    final ex = widget.existingExam;
    if (ex != null) {
      _titleCtrl.text = ex.title;
      _locCtrl.text = ex.location;
      _seatCtrl.text = ex.seatNumber;
      _notesCtrl.text = ex.notes;
      _examDate = ex.examDate;
      _pinned = ex.isPinned;
      _courseId = ex.linkedCourseId;
    } else {
      _courseId = widget.preselectedCourseId;
      _titleCtrl.text = widget.defaultTitle ?? '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(widget.existingExam == null ? '添加考试 / 倒数日' : '编辑考试',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              TextField(
                  controller: _titleCtrl,
                  decoration: const InputDecoration(labelText: '考试科目或重要日期名称')),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('考试日期与时间'),
                trailing: Text(DateFormat('yyyy-MM-dd HH:mm').format(_examDate)),
                onTap: () async {
                  final dt = await _pickDateTime(context, _examDate);
                  if (dt != null) setState(() => _examDate = dt);
                },
              ),
              TextField(
                  controller: _locCtrl,
                  decoration: const InputDecoration(labelText: '考场地点（如：博学楼B301）')),
              TextField(
                  controller: _seatCtrl,
                  decoration: const InputDecoration(labelText: '座位号（选填）')),
              TextField(
                  controller: _notesCtrl,
                  decoration: const InputDecoration(labelText: '备注（如：开卷/带计算器）')),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('置顶显示在今日总览'),
                value: _pinned,
                onChanged: (v) => setState(() => _pinned = v),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () {
                    final t = _titleCtrl.text.trim();
                    if (t.isEmpty) return;
                    if (widget.existingExam != null) {
                      final ex = widget.existingExam!;
                      ex.title = t;
                      ex.examDate = _examDate;
                      ex.location = _locCtrl.text.trim();
                      ex.seatNumber = _seatCtrl.text.trim();
                      ex.notes = _notesCtrl.text.trim();
                      ex.isPinned = _pinned;
                      ex.linkedCourseId = _courseId;
                    } else {
                      state.exams.add(ExamCountdown(
                        title: t,
                        examDate: _examDate,
                        location: _locCtrl.text.trim(),
                        seatNumber: _seatCtrl.text.trim(),
                        notes: _notesCtrl.text.trim(),
                        isPinned: _pinned,
                        linkedCourseId: _courseId,
                      ));
                    }
                    state.commitChanges();
                    Navigator.pop(context);
                  },
                  child: const Text('保存考试安排'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<DateTime?> _pickDateTime(BuildContext context, DateTime initial) async {
  final d = await showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(2024),
    lastDate: DateTime(2032),
  );
  if (d == null) return null;
  final t = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(initial),
  );
  if (t == null) return DateTime(d.year, d.month, d.day, initial.hour, initial.minute);
  return DateTime(d.year, d.month, d.day, t.hour, t.minute);
}
