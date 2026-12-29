import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

// MARK: - 颜色与日期辅助
Color colorFromHex(String hex) {
  final cleaned = hex.replaceAll('#', '').trim();
  if (cleaned.length == 6) {
    final val = int.tryParse('FF$cleaned', radix: 16);
    if (val != null) return Color(val);
  } else if (cleaned.length == 8) {
    final val = int.tryParse(cleaned, radix: 16);
    if (val != null) return Color(val);
  }
  return const Color(0xFF5B7DB1);
}

DateTime startOfDay(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

DateTime mondayOfWeek(DateTime dt) {
  final day = startOfDay(dt);
  // Dart DateTime.weekday: Monday = 1 ... Sunday = 7
  return day.subtract(Duration(days: day.weekday - 1));
}

bool isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String weekdayChinese(int weekday) {
  const names = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  return names[(weekday - 1).clamp(0, 6)];
}

// MARK: - 课程色盘方案（改色后三端完全同步）
enum CoursePaletteStyle {
  morandi('morandi', '莫兰迪柔和', [
    '#5B7DB1',
    '#6D9886',
    '#C87D74',
    '#8E7AB5',
    '#C49A6C',
    '#5C9EAD',
    '#A27B5C',
    '#7C99AC',
    '#B06E8B',
    '#6E85B7',
  ]),
  macaron('macaron', '清新马卡龙', [
    '#6EA8FE',
    '#63C7B2',
    '#FF9AA2',
    '#B590F7',
    '#FFB77D',
    '#58C4DC',
    '#95D5B2',
    '#F4A261',
    '#F28482',
    '#84A59D',
  ]),
  vitality('vitality', '高对比活力', [
    '#3B6FE8',
    '#10A37F',
    '#E5534B',
    '#7C4DFF',
    '#F59E0B',
    '#0891B2',
    '#DB2777',
    '#4F46E5',
    '#059669',
    '#EA580C',
  ]);

  final String key;
  final String displayName;
  final List<String> hexColors;
  const CoursePaletteStyle(this.key, this.displayName, this.hexColors);

  String colorHexAt(int index) => hexColors[index.abs() % hexColors.length];

  static CoursePaletteStyle fromKey(String? k) =>
      CoursePaletteStyle.values.firstWhere(
        (e) => e.key == k,
        orElse: () => CoursePaletteStyle.morandi,
      );
}

// MARK: - 每日节次时间槽
class PeriodSlot {
  int number;
  int startHour;
  int startMinute;
  int endHour;
  int endMinute;

  PeriodSlot({
    required this.number,
    required this.startHour,
    required this.startMinute,
    required this.endHour,
    required this.endMinute,
  });

  String get startTimeText =>
      '${startHour.toString().padLeft(2, '0')}:${startMinute.toString().padLeft(2, '0')}';

  String get endTimeText =>
      '${endHour.toString().padLeft(2, '0')}:${endMinute.toString().padLeft(2, '0')}';

  DateTime startDateOn(DateTime day) =>
      DateTime(day.year, day.month, day.day, startHour, startMinute);

  DateTime endDateOn(DateTime day) =>
      DateTime(day.year, day.month, day.day, endHour, endMinute);

  Map<String, dynamic> toJson() => {
        'number': number,
        'startHour': startHour,
        'startMinute': startMinute,
        'endHour': endHour,
        'endMinute': endMinute,
      };

  factory PeriodSlot.fromJson(Map<String, dynamic> json) => PeriodSlot(
        number: (json['number'] as num?)?.toInt() ?? 1,
        startHour: (json['startHour'] as num?)?.toInt() ?? 8,
        startMinute: (json['startMinute'] as num?)?.toInt() ?? 0,
        endHour: (json['endHour'] as num?)?.toInt() ?? 8,
        endMinute: (json['endMinute'] as num?)?.toInt() ?? 45,
      );

  /// 安徽财经大学（AUFE）官方教务 10 节作息时间表（每节 45 分钟，第 3 节 10:10 起）
  static List<PeriodSlot> aufeOfficialSlots() => [
        PeriodSlot(number: 1, startHour: 8, startMinute: 0, endHour: 8, endMinute: 45),
        PeriodSlot(number: 2, startHour: 8, startMinute: 55, endHour: 9, endMinute: 40),
        PeriodSlot(number: 3, startHour: 10, startMinute: 10, endHour: 10, endMinute: 55),
        PeriodSlot(number: 4, startHour: 11, startMinute: 5, endHour: 11, endMinute: 50),
        PeriodSlot(number: 5, startHour: 14, startMinute: 0, endHour: 14, endMinute: 45),
        PeriodSlot(number: 6, startHour: 14, startMinute: 55, endHour: 15, endMinute: 40),
        PeriodSlot(number: 7, startHour: 16, startMinute: 10, endHour: 16, endMinute: 55),
        PeriodSlot(number: 8, startHour: 17, startMinute: 5, endHour: 17, endMinute: 50),
        PeriodSlot(number: 9, startHour: 19, startMinute: 0, endHour: 19, endMinute: 45),
        PeriodSlot(number: 10, startHour: 19, startMinute: 55, endHour: 20, endMinute: 40),
      ];

  /// 通用高校 12 节作息时间模板
  static List<PeriodSlot> general12Slots() => [
        PeriodSlot(number: 1, startHour: 8, startMinute: 0, endHour: 8, endMinute: 45),
        PeriodSlot(number: 2, startHour: 8, startMinute: 55, endHour: 9, endMinute: 40),
        PeriodSlot(number: 3, startHour: 10, startMinute: 0, endHour: 10, endMinute: 45),
        PeriodSlot(number: 4, startHour: 10, startMinute: 55, endHour: 11, endMinute: 40),
        PeriodSlot(number: 5, startHour: 14, startMinute: 0, endHour: 14, endMinute: 45),
        PeriodSlot(number: 6, startHour: 14, startMinute: 55, endHour: 15, endMinute: 40),
        PeriodSlot(number: 7, startHour: 16, startMinute: 0, endHour: 16, endMinute: 45),
        PeriodSlot(number: 8, startHour: 16, startMinute: 55, endHour: 17, endMinute: 40),
        PeriodSlot(number: 9, startHour: 19, startMinute: 0, endHour: 19, endMinute: 45),
        PeriodSlot(number: 10, startHour: 19, startMinute: 55, endHour: 20, endMinute: 40),
        PeriodSlot(number: 11, startHour: 20, startMinute: 50, endHour: 21, endMinute: 35),
        PeriodSlot(number: 12, startHour: 21, startMinute: 40, endHour: 22, endMinute: 25),
      ];
}

// MARK: - 课程排课时段规则
class CourseMeeting {
  String id;
  int weekday; // 1 = 周一 ... 7 = 周日
  int startPeriod;
  int endPeriod;
  String location;
  List<int> weeks;

  CourseMeeting({
    String? id,
    required this.weekday,
    required this.startPeriod,
    required this.endPeriod,
    this.location = '',
    required List<int> weeks,
  })  : id = id ?? _uuid.v4(),
        weeks = (weeks.toSet().toList()..sort());

  String get weeksSummary => formatWeeksSummary(weeks);

  static String formatWeeksSummary(List<int> rawWeeks) {
    final sorted = rawWeeks.toSet().toList()..sort();
    if (sorted.isEmpty) return '未设周次';
    if (sorted.length == 1) return '第${sorted.first}周';
    final first = sorted.first;
    final last = sorted.last;

    if (sorted.length == last - first + 1) {
      return '$first-$last周';
    }
    final step2 = <int>[];
    for (int w = first; w <= last; w += 2) {
      step2.add(w);
    }
    if (sorted.length == step2.length &&
        List.generate(sorted.length, (i) => sorted[i] == step2[i]).every((x) => x)) {
      return first.isOdd ? '$first-$last单周' : '$first-$last双周';
    }

    final ranges = <String>[];
    int rangeStart = first;
    int prev = first;
    for (final w in sorted.skip(1)) {
      if (w == prev + 1) {
        prev = w;
      } else {
        ranges.add(rangeStart == prev ? '$rangeStart' : '$rangeStart-$prev');
        rangeStart = w;
        prev = w;
      }
    }
    ranges.add(rangeStart == prev ? '$rangeStart' : '$rangeStart-$prev');
    return '${ranges.join(', ')}周';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'weekday': weekday,
        'startPeriod': startPeriod,
        'endPeriod': endPeriod,
        'location': location,
        'weeks': weeks,
      };

  factory CourseMeeting.fromJson(Map<String, dynamic> json) => CourseMeeting(
        id: json['id'] as String?,
        weekday: ((json['weekday'] as num?)?.toInt() ?? 1).clamp(1, 7),
        startPeriod: (json['startPeriod'] as num?)?.toInt() ?? 1,
        endPeriod: (json['endPeriod'] as num?)?.toInt() ?? 2,
        location: (json['location'] as String?) ?? '',
        weeks: ((json['weeks'] as List?) ?? []).map((e) => (e as num).toInt()).toList(),
      );
}

// MARK: - 单次临时调课 / 停课
enum CourseOverrideKind {
  cancelled('cancelled', '单次停课'),
  rescheduled('rescheduled', '临时调课/换教室');

  final String key;
  final String displayName;
  const CourseOverrideKind(this.key, this.displayName);

  static CourseOverrideKind fromKey(String? k) =>
      k == 'rescheduled' ? CourseOverrideKind.rescheduled : CourseOverrideKind.cancelled;
}

class CourseOverride {
  String id;
  String meetingId;
  int originalWeek;
  CourseOverrideKind kind;
  DateTime? newDate;
  int? newStartPeriod;
  int? newEndPeriod;
  String? newLocation;
  String reason;

  CourseOverride({
    String? id,
    required this.meetingId,
    required this.originalWeek,
    required this.kind,
    this.newDate,
    this.newStartPeriod,
    this.newEndPeriod,
    this.newLocation,
    this.reason = '',
  }) : id = id ?? _uuid.v4();

  Map<String, dynamic> toJson() => {
        'id': id,
        'meetingId': meetingId,
        'originalWeek': originalWeek,
        'kind': kind.key,
        'newDate': newDate?.toIso8601String(),
        'newStartPeriod': newStartPeriod,
        'newEndPeriod': newEndPeriod,
        'newLocation': newLocation,
        'reason': reason,
      };

  factory CourseOverride.fromJson(Map<String, dynamic> json) => CourseOverride(
        id: json['id'] as String?,
        meetingId: (json['meetingId'] as String?) ?? '',
        originalWeek: (json['originalWeek'] as num?)?.toInt() ?? 1,
        kind: CourseOverrideKind.fromKey(json['kind'] as String?),
        newDate: json['newDate'] != null ? DateTime.tryParse(json['newDate'] as String) : null,
        newStartPeriod: (json['newStartPeriod'] as num?)?.toInt(),
        newEndPeriod: (json['newEndPeriod'] as num?)?.toInt(),
        newLocation: json['newLocation'] as String?,
        reason: (json['reason'] as String?) ?? '',
      );
}

// MARK: - 法定节假日放假 / 整日调休补课
enum DayOverrideKind {
  holiday('holiday', '放假停课'),
  makeup('makeup', '调休补课');

  final String key;
  final String displayName;
  const DayOverrideKind(this.key, this.displayName);

  static DayOverrideKind fromKey(String? k) =>
      k == 'makeup' ? DayOverrideKind.makeup : DayOverrideKind.holiday;
}

class DayScheduleOverride {
  String id;
  DateTime targetDate;
  DayOverrideKind kind;
  int? sourceWeek;
  int? sourceWeekday;
  String title;

  DayScheduleOverride({
    String? id,
    required DateTime targetDate,
    required this.kind,
    this.sourceWeek,
    this.sourceWeekday,
    this.title = '',
  })  : id = id ?? _uuid.v4(),
        targetDate = startOfDay(targetDate);

  Map<String, dynamic> toJson() => {
        'id': id,
        'targetDate': targetDate.toIso8601String(),
        'kind': kind.key,
        'sourceWeek': sourceWeek,
        'sourceWeekday': sourceWeekday,
        'title': title,
      };

  factory DayScheduleOverride.fromJson(Map<String, dynamic> json) => DayScheduleOverride(
        id: json['id'] as String?,
        targetDate: DateTime.tryParse((json['targetDate'] as String?) ?? '') ?? DateTime.now(),
        kind: DayOverrideKind.fromKey(json['kind'] as String?),
        sourceWeek: (json['sourceWeek'] as num?)?.toInt(),
        sourceWeekday: (json['sourceWeekday'] as num?)?.toInt(),
        title: (json['title'] as String?) ?? '',
      );
}

// MARK: - 课程模型
class Course {
  String id;
  String name;
  String teacher;
  String colorHex;
  double credit;
  String notes;
  List<CourseMeeting> meetings;
  List<CourseOverride> overrides;

  Course({
    String? id,
    required this.name,
    this.teacher = '',
    this.colorHex = '#5B7DB1',
    this.credit = 2.0,
    this.notes = '',
    List<CourseMeeting>? meetings,
    List<CourseOverride>? overrides,
  })  : id = id ?? _uuid.v4(),
        meetings = meetings ?? [],
        overrides = overrides ?? [];

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'teacher': teacher,
        'colorHex': colorHex,
        'credit': credit,
        'notes': notes,
        'meetings': meetings.map((e) => e.toJson()).toList(),
        'overrides': overrides.map((e) => e.toJson()).toList(),
      };

  factory Course.fromJson(Map<String, dynamic> json) => Course(
        id: json['id'] as String?,
        name: (json['name'] as String?) ?? '',
        teacher: (json['teacher'] as String?) ?? '',
        colorHex: (json['colorHex'] as String?) ?? '#5B7DB1',
        credit: (json['credit'] as num?)?.toDouble() ?? 2.0,
        notes: (json['notes'] as String?) ?? '',
        meetings: ((json['meetings'] as List?) ?? [])
            .map((e) => CourseMeeting.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        overrides: ((json['overrides'] as List?) ?? [])
            .map((e) => CourseOverride.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

// MARK: - 学期模型
class Semester {
  String id;
  String name;
  DateTime firstWeekMonday;
  int totalWeeks;
  bool isCurrent;
  List<PeriodSlot> periodSlots;
  List<Course> courses;
  List<DayScheduleOverride> dayOverrides;

  Semester({
    String? id,
    required this.name,
    required DateTime firstWeekMonday,
    this.totalWeeks = 18,
    this.isCurrent = true,
    List<PeriodSlot>? periodSlots,
    List<Course>? courses,
    List<DayScheduleOverride>? dayOverrides,
  })  : id = id ?? _uuid.v4(),
        firstWeekMonday = mondayOfWeek(firstWeekMonday),
        periodSlots = periodSlots ?? PeriodSlot.aufeOfficialSlots(),
        courses = courses ?? [],
        dayOverrides = dayOverrides ?? [];

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'firstWeekMonday': firstWeekMonday.toIso8601String(),
        'totalWeeks': totalWeeks,
        'isCurrent': isCurrent,
        'periodSlots': periodSlots.map((e) => e.toJson()).toList(),
        'courses': courses.map((e) => e.toJson()).toList(),
        'dayOverrides': dayOverrides.map((e) => e.toJson()).toList(),
      };

  factory Semester.fromJson(Map<String, dynamic> json) => Semester(
        id: json['id'] as String?,
        name: (json['name'] as String?) ?? '2026-2027学年第一学期',
        firstWeekMonday:
            DateTime.tryParse((json['firstWeekMonday'] as String?) ?? '') ?? DateTime(2026, 8, 31),
        totalWeeks: (json['totalWeeks'] as num?)?.toInt() ?? 18,
        isCurrent: (json['isCurrent'] as bool?) ?? true,
        periodSlots: ((json['periodSlots'] as List?) ?? [])
            .map((e) => PeriodSlot.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        courses: ((json['courses'] as List?) ?? [])
            .map((e) => Course.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        dayOverrides: ((json['dayOverrides'] as List?) ?? [])
            .map((e) => DayScheduleOverride.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}
