import '../models/academic_models.dart';
import '../models/schedule_models.dart';
import '../models/ai_and_settings_models.dart';

// MARK: - 单节排课解析实例
class ResolvedCourseInstance {
  final String id;
  final Course course;
  final CourseMeeting? meeting;
  final DateTime date;
  final int weekday;
  final int startPeriod;
  final int endPeriod;
  final DateTime startTime;
  final DateTime endTime;
  final String location;
  final bool isActiveInWeek;
  final String? badgeText;

  ResolvedCourseInstance({
    required this.id,
    required this.course,
    this.meeting,
    required this.date,
    required this.weekday,
    required this.startPeriod,
    required this.endPeriod,
    required this.startTime,
    required this.endTime,
    required this.location,
    required this.isActiveInWeek,
    this.badgeText,
  });
}

// MARK: - 周课表网格叠课聚合组
class WeekGridSlotGroup {
  final String id;
  final int weekday;
  final int startPeriod;
  final int endPeriod;
  final ResolvedCourseInstance primary;
  final List<ResolvedCourseInstance> allStacked;

  WeekGridSlotGroup({
    required this.id,
    required this.weekday,
    required this.startPeriod,
    required this.endPeriod,
    required this.primary,
    required this.allStacked,
  });

  bool get hasStackedCourses => allStacked.length > 1;
}

// MARK: - 单日全量汇总
class DayScheduleSummary {
  final DateTime date;
  final int? academicWeek;
  final DayScheduleOverride? dayOverride;
  final List<ResolvedCourseInstance> courses;
  final List<CalendarEvent> events;
  final List<TodoTask> dueTasks;
  final List<ExamCountdown> exams;

  DayScheduleSummary({
    required this.date,
    this.academicWeek,
    this.dayOverride,
    required this.courses,
    required this.events,
    required this.dueTasks,
    required this.exams,
  });

  bool get isHolidayPaused => dayOverride?.kind == DayOverrideKind.holiday;
}

// MARK: - 核心排课与日程融合引擎
class ScheduleEngine {
  static int academicWeekForDate(DateTime date, Semester semester) {
    final startMon = mondayOfWeek(semester.firstWeekMonday);
    final target = startOfDay(date);
    final days = target.difference(startMon).inDays;
    return days >= 0 ? (days ~/ 7) + 1 : ((days + 1) ~/ 7) - 1;
  }

  static List<DateTime> datesForWeek(int week, Semester semester) {
    final startMon = mondayOfWeek(semester.firstWeekMonday);
    final weekMon = startMon.add(Duration(days: (week - 1) * 7));
    return List.generate(7, (i) => weekMon.add(Duration(days: i)));
  }

  static ({List<ResolvedCourseInstance> instances, DayScheduleOverride? dayOverride})
      resolveCoursesOnDate({
    required DateTime date,
    required Semester? semester,
    bool includeNonCurrentWeek = false,
  }) {
    if (semester == null) return (instances: const [], dayOverride: null);
    final targetDay = startOfDay(date);
    final naturalWeek = academicWeekForDate(targetDay, semester);
    final naturalWeekday = targetDay.weekday;
    final slots = semester.periodSlots;

    DayScheduleOverride? matchedDayOverride;
    for (final ov in semester.dayOverrides) {
      if (isSameDay(ov.targetDate, targetDay)) {
        matchedDayOverride = ov;
        break;
      }
    }

    if (matchedDayOverride?.kind == DayOverrideKind.holiday) {
      return (instances: const [], dayOverride: matchedDayOverride);
    }

    int effectiveWeek = naturalWeek;
    int effectiveWeekday = naturalWeekday;
    String? makeupBadge;
    if (matchedDayOverride != null &&
        matchedDayOverride.kind == DayOverrideKind.makeup &&
        matchedDayOverride.sourceWeekday != null) {
      effectiveWeek = matchedDayOverride.sourceWeek ?? naturalWeek;
      effectiveWeekday = matchedDayOverride.sourceWeekday!;
      makeupBadge = matchedDayOverride.title.isEmpty
          ? '补${weekdayChinese(effectiveWeekday)}'
          : matchedDayOverride.title;
    }

    final results = <ResolvedCourseInstance>[];

    for (final course in semester.courses) {
      // 1. 常规排课匹配
      for (final meeting in course.meetings) {
        if (meeting.weekday != effectiveWeekday) continue;
        final scheduledInWeek = meeting.weeks.contains(effectiveWeek);
        if (!scheduledInWeek && !includeNonCurrentWeek) continue;

        CourseOverride? singleOv;
        for (final ov in course.overrides) {
          if (ov.meetingId == meeting.id && ov.originalWeek == effectiveWeek) {
            singleOv = ov;
            break;
          }
        }

        if (singleOv != null) {
          if (singleOv.kind == CourseOverrideKind.cancelled) {
            continue;
          } else {
            if (singleOv.newDate != null && !isSameDay(singleOv.newDate!, targetDay)) {
              continue;
            }
            final sp = singleOv.newStartPeriod ?? meeting.startPeriod;
            final ep = singleOv.newEndPeriod ?? meeting.endPeriod;
            final loc = (singleOv.newLocation != null && singleOv.newLocation!.isNotEmpty)
                ? singleOv.newLocation!
                : meeting.location;
            final (st, et) = periodTimeRange(sp, ep, targetDay, slots);
            results.add(ResolvedCourseInstance(
              id: '${course.id}-${meeting.id}-ov-$effectiveWeek',
              course: course,
              meeting: meeting,
              date: targetDay,
              weekday: naturalWeekday,
              startPeriod: sp,
              endPeriod: ep,
              startTime: st,
              endTime: et,
              location: loc,
              isActiveInWeek: true,
              badgeText: '调课',
            ));
            continue;
          }
        }

        final (st, et) =
            periodTimeRange(meeting.startPeriod, meeting.endPeriod, targetDay, slots);
        results.add(ResolvedCourseInstance(
          id: '${course.id}-${meeting.id}-w$effectiveWeek',
          course: course,
          meeting: meeting,
          date: targetDay,
          weekday: naturalWeekday,
          startPeriod: meeting.startPeriod,
          endPeriod: meeting.endPeriod,
          startTime: st,
          endTime: et,
          location: meeting.location,
          isActiveInWeek: scheduledInWeek,
          badgeText: makeupBadge ?? (scheduledInWeek ? null : '非本周'),
        ));
      }

      // 2. 从其他日期临时调课移到当天的记录
      for (final ov in course.overrides) {
        if (ov.kind != CourseOverrideKind.rescheduled || ov.newDate == null) continue;
        if (!isSameDay(ov.newDate!, targetDay)) continue;

        CourseMeeting? origMeeting;
        for (final m in course.meetings) {
          if (m.id == ov.meetingId) {
            origMeeting = m;
            break;
          }
        }
        if (origMeeting != null &&
            origMeeting.weekday == effectiveWeekday &&
            ov.originalWeek == effectiveWeek) {
          continue;
        }
        final sp = ov.newStartPeriod ?? origMeeting?.startPeriod ?? 1;
        final ep = ov.newEndPeriod ?? origMeeting?.endPeriod ?? (sp + 1);
        final loc = (ov.newLocation != null && ov.newLocation!.isNotEmpty)
            ? ov.newLocation!
            : (origMeeting?.location ?? '');
        final (st, et) = periodTimeRange(sp, ep, targetDay, slots);
        results.add(ResolvedCourseInstance(
          id: '${course.id}-movedin-${ov.id}',
          course: course,
          meeting: origMeeting,
          date: targetDay,
          weekday: naturalWeekday,
          startPeriod: sp,
          endPeriod: ep,
          startTime: st,
          endTime: et,
          location: loc,
          isActiveInWeek: true,
          badgeText: '调课',
        ));
      }
    }

    results.sort((a, b) {
      if (a.startPeriod != b.startPeriod) return a.startPeriod.compareTo(b.startPeriod);
      if (a.isActiveInWeek != b.isActiveInWeek) return a.isActiveInWeek ? -1 : 1;
      return a.course.name.compareTo(b.course.name);
    });

    return (instances: results, dayOverride: matchedDayOverride);
  }

  static List<WeekGridSlotGroup> buildWeekGridGroups({
    required int week,
    required Semester semester,
    required NonCurrentWeekMode nonCurrentMode,
    required bool showWeekend,
  }) {
    final weekDates = datesForWeek(week, semester);
    final includeNonCurrent = nonCurrentMode == NonCurrentWeekMode.dimmed;
    final groups = <WeekGridSlotGroup>[];

    for (int i = 0; i < weekDates.length; i++) {
      final weekday = i + 1;
      if (!showWeekend && weekday > 5) continue;

      final res = resolveCoursesOnDate(
        date: weekDates[i],
        semester: semester,
        includeNonCurrentWeek: includeNonCurrent,
      );

      final clusters = <List<ResolvedCourseInstance>>[];
      for (final item in res.instances) {
        int? matchIdx;
        for (int cIdx = 0; cIdx < clusters.length; cIdx++) {
          final overlaps = clusters[cIdx].any((existing) {
            final maxStart =
                existing.startPeriod > item.startPeriod ? existing.startPeriod : item.startPeriod;
            final minEnd =
                existing.endPeriod < item.endPeriod ? existing.endPeriod : item.endPeriod;
            return maxStart <= minEnd;
          });
          if (overlaps) {
            matchIdx = cIdx;
            break;
          }
        }
        if (matchIdx != null) {
          clusters[matchIdx].add(item);
        } else {
          clusters.add([item]);
        }
      }

      for (final cluster in clusters) {
        cluster.sort((a, b) {
          if (a.isActiveInWeek != b.isActiveInWeek) return a.isActiveInWeek ? -1 : 1;
          return a.startPeriod.compareTo(b.startPeriod);
        });
        final primary = cluster.first;
        groups.add(WeekGridSlotGroup(
          id: 'd$weekday-p${primary.startPeriod}-${primary.id}',
          weekday: weekday,
          startPeriod: primary.startPeriod,
          endPeriod: primary.endPeriod,
          primary: primary,
          allStacked: cluster,
        ));
      }
    }
    return groups;
  }

  static List<CalendarEvent> eventsOccurringOn(DateTime date, List<CalendarEvent> allEvents) {
    final dayStart = startOfDay(date);
    final dayEnd = dayStart.add(const Duration(days: 1));

    final filtered = allEvents.where((ev) {
      final evStartDay = startOfDay(ev.startTime);
      if (dayStart.isBefore(evStartDay)) return false;
      switch (ev.repeatRule) {
        case EventRepeatRule.none:
          return ev.startTime.isBefore(dayEnd) && !ev.endTime.isBefore(dayStart);
        case EventRepeatRule.daily:
          return true;
        case EventRepeatRule.weekly:
          return ev.startTime.weekday == dayStart.weekday;
        case EventRepeatRule.monthly:
          return ev.startTime.day == dayStart.day;
      }
    }).toList();

    filtered.sort((a, b) => a.startTime.compareTo(b.startTime));
    return filtered;
  }

  static DayScheduleSummary summarizeDay({
    required DateTime date,
    required Semester? semester,
    required List<CalendarEvent> allEvents,
    required List<TodoTask> allTasks,
    required List<ExamCountdown> allExams,
  }) {
    final targetDay = startOfDay(date);
    final week = semester != null ? academicWeekForDate(targetDay, semester) : null;
    final courseRes = resolveCoursesOnDate(date: targetDay, semester: semester);
    final dayEvents = eventsOccurringOn(targetDay, allEvents);
    final dayTasks =
        allTasks.where((t) => t.dueDate != null && isSameDay(t.dueDate!, targetDay)).toList();
    final dayExams = allExams.where((e) => isSameDay(e.examDate, targetDay)).toList();

    return DayScheduleSummary(
      date: targetDay,
      academicWeek: week,
      dayOverride: courseRes.dayOverride,
      courses: courseRes.instances,
      events: dayEvents,
      dueTasks: dayTasks,
      exams: dayExams,
    );
  }

  static List<({DateTime start, DateTime end})> findFreeTimeSlots({
    required DateTime date,
    required Semester? semester,
    required List<CalendarEvent> allEvents,
    int startHour = 8,
    int endHour = 22,
  }) {
    final day = startOfDay(date);
    final winStart = DateTime(day.year, day.month, day.day, startHour, 0);
    final winEnd = DateTime(day.year, day.month, day.day, endHour, 0);

    final busy = <({DateTime start, DateTime end})>[];
    final courseRes = resolveCoursesOnDate(date: day, semester: semester);
    for (final c in courseRes.instances) {
      busy.add((start: c.startTime, end: c.endTime));
    }
    for (final ev in eventsOccurringOn(day, allEvents)) {
      if (ev.isAllDay) continue;
      final s = DateTime(day.year, day.month, day.day, ev.startTime.hour, ev.startTime.minute);
      final e = DateTime(day.year, day.month, day.day, ev.endTime.hour, ev.endTime.minute);
      busy.add((start: s, end: e.isAfter(s) ? e : s.add(const Duration(minutes: 30))));
    }

    final clipped = busy
        .map((b) => (
              start: b.start.isBefore(winStart) ? winStart : b.start,
              end: b.end.isAfter(winEnd) ? winEnd : b.end,
            ))
        .where((b) => b.end.isAfter(b.start))
        .toList()
      ..sort((a, b) => a.start.compareTo(b.start));

    final free = <({DateTime start, DateTime end})>[];
    var cursor = winStart;
    for (final interval in clipped) {
      if (interval.start.difference(cursor).inMinutes >= 30) {
        free.add((start: cursor, end: interval.start));
      }
      if (interval.end.isAfter(cursor)) {
        cursor = interval.end;
      }
    }
    if (winEnd.difference(cursor).inMinutes >= 30) {
      free.add((start: cursor, end: winEnd));
    }
    return free;
  }

  static (DateTime, DateTime) periodTimeRange(
    int startPeriod,
    int endPeriod,
    DateTime day,
    List<PeriodSlot> slots,
  ) {
    final first = slots.firstWhere(
      (s) => s.number == startPeriod,
      orElse: () => PeriodSlot(
        number: startPeriod,
        startHour: 8 + (startPeriod - 1),
        startMinute: 0,
        endHour: 8 + (startPeriod - 1),
        endMinute: 45,
      ),
    );
    final last = slots.firstWhere((s) => s.number == endPeriod, orElse: () => first);
    return (first.startDateOn(day), last.endDateOn(day));
  }
}
