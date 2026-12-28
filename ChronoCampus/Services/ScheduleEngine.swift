import Foundation
import SwiftData

// MARK: - 单节排课解析实例
public struct ResolvedCourseInstance: Identifiable, Equatable {
    public var id: String
    public var course: Course
    public var meeting: CourseMeeting?
    public var date: Date
    public var weekday: Int
    public var startPeriod: Int
    public var endPeriod: Int
    public var startTime: Date
    public var endTime: Date
    public var location: String
    public var isActiveInWeek: Bool
    public var isCancelled: Bool
    public var badgeText: String?

    public static func == (lhs: ResolvedCourseInstance, rhs: ResolvedCourseInstance) -> Bool {
        lhs.id == rhs.id &&
        lhs.startPeriod == rhs.startPeriod &&
        lhs.endPeriod == rhs.endPeriod &&
        lhs.location == rhs.location &&
        lhs.isActiveInWeek == rhs.isActiveInWeek &&
        lhs.isCancelled == rhs.isCancelled
    }
}

// MARK: - 周网格叠课单元格
public struct WeekGridSlotGroup: Identifiable {
    public var id: String
    public var weekday: Int
    public var startPeriod: Int
    public var endPeriod: Int
    public var primary: ResolvedCourseInstance
    public var allStacked: [ResolvedCourseInstance]

    public var hasStackedCourses: Bool {
        allStacked.count > 1
    }
}

// MARK: - 单日全量日程融合结果
public struct DayScheduleSummary {
    public var date: Date
    public var academicWeek: Int?
    public var dayOverride: DayScheduleOverride?
    public var courses: [ResolvedCourseInstance]
    public var events: [CalendarEvent]
    public var dueTasks: [TodoTask]
    public var exams: [ExamCountdown]

    public var isHolidayPaused: Bool {
        dayOverride?.kind == .holiday
    }
}

// MARK: - 核心排课与日程融合计算引擎
public enum ScheduleEngine {
    /// 计算指定日期属于当前学期的第几周（第一周周一为 1）
    public static func academicWeek(for date: Date, in semester: Semester, calendar: Calendar = .mondayFirst) -> Int {
        let startMonday = calendar.mondayOfWeek(for: semester.firstWeekMonday)
        let targetDay = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: startMonday, to: targetDay).day ?? 0
        if days >= 0 {
            return (days / 7) + 1
        } else {
            return ((days + 1) / 7) - 1
        }
    }

    /// 计算某学期第 N 周周一至周日的 7 天日期数组
    public static func datesForWeek(_ week: Int, in semester: Semester, calendar: Calendar = .mondayFirst) -> [Date] {
        let startMonday = calendar.mondayOfWeek(for: semester.firstWeekMonday)
        let weekMonday = calendar.date(byAdding: .day, value: (week - 1) * 7, to: startMonday) ?? startMonday
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekMonday) }
    }

    /// 解析某一自然日的课程（完整支持：离散周次、单次停课/调课、法定节假日放假、整日调休补课）
    public static func resolveCourses(
        on date: Date,
        in semester: Semester?,
        includeNonCurrentWeek: Bool = false,
        calendar: Calendar = .mondayFirst
    ) -> (instances: [ResolvedCourseInstance], dayOverride: DayScheduleOverride?) {
        guard let semester else { return ([], nil) }
        let targetDay = calendar.startOfDay(for: date)
        let naturalWeek = academicWeek(for: targetDay, in: semester, calendar: calendar)
        let naturalWeekday = calendar.isoWeekday(for: targetDay)
        let slots = semester.periodSlots

        // 检查当天是否有法定节假日整日调休配置
        let matchedDayOverride = semester.dayOverrides.first {
            calendar.isDate($0.targetDate, inSameDayAs: targetDay)
        }

        if let dayOv = matchedDayOverride, dayOv.kind == .holiday {
            // 当天整日放假停课
            return ([], dayOv)
        }

        // 若当天为“调休补课”（例如周日按第 5 周周二课表上课），映射目标教学周与星期
        let effectiveWeek: Int
        let effectiveWeekday: Int
        let makeupBadge: String?
        if let dayOv = matchedDayOverride, dayOv.kind == .makeup,
           let srcWeekday = dayOv.sourceWeekday {
            effectiveWeek = dayOv.sourceWeek ?? naturalWeek
            effectiveWeekday = srcWeekday
            makeupBadge = dayOv.title.isEmpty ? "调休补\(CourseMeeting.weekdayName(srcWeekday))" : dayOv.title
        } else {
            effectiveWeek = naturalWeek
            effectiveWeekday = naturalWeekday
            makeupBadge = nil
        }

        var results: [ResolvedCourseInstance] = []

        for course in semester.courses {
            // 1. 常规排课规则匹配
            for meeting in course.meetings where meeting.weekday == effectiveWeekday {
                let scheduledInWeek = meeting.weeks.contains(effectiveWeek)
                if !scheduledInWeek && !includeNonCurrentWeek {
                    continue
                }

                // 查找该周针对此 meeting 的单次临时调课或停课记录
                let singleOverride = course.overrides.first {
                    $0.meetingID == meeting.id && $0.originalWeek == effectiveWeek
                }

                if let ov = singleOverride {
                    if ov.kind == .cancelled {
                        // 本周单次停课：若在周课表中需要提示也可保留标记，默认时间线不作为有效上课
                        continue
                    } else if ov.kind == .rescheduled {
                        // 若调到了其他日期，则原日期不再显示该课
                        if let newDate = ov.newDate, !calendar.isDate(newDate, inSameDayAs: targetDay) {
                            continue
                        }
                        let sp = ov.newStartPeriod ?? meeting.startPeriod
                        let ep = ov.newEndPeriod ?? meeting.endPeriod
                        let loc = (ov.newLocation?.isEmpty == false) ? ov.newLocation! : meeting.location
                        let (st, et) = periodTimeRange(startPeriod: sp, endPeriod: ep, on: targetDay, slots: slots)
                        results.append(ResolvedCourseInstance(
                            id: "\(course.id)-\(meeting.id)-ov-\(effectiveWeek)",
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
                            isCancelled: false,
                            badgeText: "调课"
                        ))
                        continue
                    }
                }

                let (st, et) = periodTimeRange(
                    startPeriod: meeting.startPeriod,
                    endPeriod: meeting.endPeriod,
                    on: targetDay,
                    slots: slots
                )
                let badge = makeupBadge ?? (scheduledInWeek ? nil : "非本周")
                results.append(ResolvedCourseInstance(
                    id: "\(course.id)-\(meeting.id)-w\(effectiveWeek)",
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
                    isCancelled: false,
                    badgeText: badge
                ))
            }

            // 2. 从其他日期临时调课改到今天（targetDay）的记录
            for ov in course.overrides where ov.kind == .rescheduled {
                guard let newDate = ov.newDate,
                      calendar.isDate(newDate, inSameDayAs: targetDay) else { continue }
                let origMeeting = course.meetings.first { $0.id == ov.meetingID }
                // 避免与上面同日改节次重复添加
                if let origMeeting,
                   origMeeting.weekday == effectiveWeekday,
                   ov.originalWeek == effectiveWeek {
                    continue
                }
                let sp = ov.newStartPeriod ?? origMeeting?.startPeriod ?? 1
                let ep = ov.newEndPeriod ?? origMeeting?.endPeriod ?? max(1, sp + 1)
                let loc = (ov.newLocation?.isEmpty == false) ? ov.newLocation! : (origMeeting?.location ?? "")
                let (st, et) = periodTimeRange(startPeriod: sp, endPeriod: ep, on: targetDay, slots: slots)
                results.append(ResolvedCourseInstance(
                    id: "\(course.id)-movedin-\(ov.id)",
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
                    isCancelled: false,
                    badgeText: "调课"
                ))
            }
        }

        results.sort {
            if $0.startPeriod != $1.startPeriod { return $0.startPeriod < $1.startPeriod }
            if $0.isActiveInWeek != $1.isActiveInWeek { return $0.isActiveInWeek && !$1.isActiveInWeek }
            return $0.course.name < $1.course.name
        }

        return (results, matchedDayOverride)
    }

    /// 构建周课表网格所需的单元格（自动聚合同一时间槽重叠的“叠课”并将本周课程置顶）
    public static func buildWeekGridGroups(
        week: Int,
        in semester: Semester,
        nonCurrentMode: NonCurrentWeekDisplayMode,
        showWeekend: Bool,
        calendar: Calendar = .mondayFirst
    ) -> [WeekGridSlotGroup] {
        let weekDates = datesForWeek(week, in: semester, calendar: calendar)
        let includeNonCurrent = (nonCurrentMode == .dimmed)
        var groups: [WeekGridSlotGroup] = []

        for (index, dayDate) in weekDates.enumerated() {
            let weekday = index + 1
            if !showWeekend && weekday > 5 { continue }

            let (instances, _) = resolveCourses(
                on: dayDate,
                in: semester,
                includeNonCurrentWeek: includeNonCurrent,
                calendar: calendar
            )

            // 按节次区间交集聚类叠课
            var clusters: [[ResolvedCourseInstance]] = []
            for item in instances {
                if let matchIdx = clusters.firstIndex(where: { cluster in
                    cluster.contains { existing in
                        max(existing.startPeriod, item.startPeriod) <= min(existing.endPeriod, item.endPeriod)
                    }
                }) {
                    clusters[matchIdx].append(item)
                } else {
                    clusters.append([item])
                }
            }

            for cluster in clusters {
                let sorted = cluster.sorted { a, b in
                    if a.isActiveInWeek != b.isActiveInWeek { return a.isActiveInWeek && !b.isActiveInWeek }
                    return a.startPeriod < b.startPeriod
                }
                guard let primary = sorted.first else { continue }
                groups.append(WeekGridSlotGroup(
                    id: "d\(weekday)-p\(primary.startPeriod)-\(primary.id)",
                    weekday: weekday,
                    startPeriod: primary.startPeriod,
                    endPeriod: primary.endPeriod,
                    primary: primary,
                    allStacked: sorted
                ))
            }
        }
        return groups
    }

    /// 判断普通日程在指定自然日是否生效（含重复规则）
    public static func eventsOccurring(
        on date: Date,
        from allEvents: [CalendarEvent],
        calendar: Calendar = .mondayFirst
    ) -> [CalendarEvent] {
        let dayStart = calendar.startOfDay(for: date)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return [] }

        return allEvents.filter { event in
            let eventStartDay = calendar.startOfDay(for: event.startTime)
            if dayStart < eventStartDay { return false }

            switch event.repeatRule {
            case .none:
                return event.startTime < dayEnd && event.endTime >= dayStart
            case .daily:
                return true
            case .weekly:
                return calendar.isoWeekday(for: event.startTime) == calendar.isoWeekday(for: dayStart)
            case .monthly:
                return calendar.component(.day, from: event.startTime) == calendar.component(.day, from: dayStart)
            }
        }
        .sorted { $0.startTime < $1.startTime }
    }

    /// 汇总某天的全部课程、日程、到期 DDL 与考试安排
    public static func summarizeDay(
        date: Date,
        semester: Semester?,
        allEvents: [CalendarEvent],
        allTasks: [TodoTask],
        allExams: [ExamCountdown],
        calendar: Calendar = .mondayFirst
    ) -> DayScheduleSummary {
        let targetDay = calendar.startOfDay(for: date)
        let week = semester.map { academicWeek(for: targetDay, in: $0, calendar: calendar) }
        let (courses, dayOverride) = resolveCourses(
            on: targetDay,
            in: semester,
            includeNonCurrentWeek: false,
            calendar: calendar
        )
        let dayEvents = eventsOccurring(on: targetDay, from: allEvents, calendar: calendar)
        let dayTasks = allTasks.filter { task in
            guard let due = task.dueDate else { return false }
            return calendar.isDate(due, inSameDayAs: targetDay)
        }
        let dayExams = allExams.filter { exam in
            calendar.isDate(exam.examDate, inSameDayAs: targetDay)
        }

        return DayScheduleSummary(
            date: targetDay,
            academicWeek: week,
            dayOverride: dayOverride,
            courses: courses,
            events: dayEvents,
            dueTasks: dayTasks,
            exams: dayExams
        )
    }

    /// 查找指定日期在 08:00 - 22:00 之间的空闲时间段（>= 30 分钟），供 AI 智能排程调用
    public static func findFreeTimeSlots(
        on date: Date,
        semester: Semester?,
        allEvents: [CalendarEvent],
        startHour: Int = 8,
        endHour: Int = 22,
        calendar: Calendar = .mondayFirst
    ) -> [(start: Date, end: Date)] {
        let dayStart = calendar.startOfDay(for: date)
        guard let windowStart = calendar.date(bySettingHour: startHour, minute: 0, second: 0, of: dayStart),
              let windowEnd = calendar.date(bySettingHour: endHour, minute: 0, second: 0, of: dayStart) else {
            return []
        }

        var busyIntervals: [(start: Date, end: Date)] = []

        let (courses, _) = resolveCourses(on: dayStart, in: semester, includeNonCurrentWeek: false, calendar: calendar)
        for c in courses where !c.isCancelled {
            busyIntervals.append((c.startTime, c.endTime))
        }

        for ev in eventsOccurring(on: dayStart, from: allEvents, calendar: calendar) where !ev.isAllDay {
            let timeCompsStart = calendar.dateComponents([.hour, .minute], from: ev.startTime)
            let timeCompsEnd = calendar.dateComponents([.hour, .minute], from: ev.endTime)
            if let s = calendar.date(bySettingHour: timeCompsStart.hour ?? 9, minute: timeCompsStart.minute ?? 0, second: 0, of: dayStart),
               let e = calendar.date(bySettingHour: timeCompsEnd.hour ?? 10, minute: timeCompsEnd.minute ?? 0, second: 0, of: dayStart) {
                busyIntervals.append((s, max(s, e)))
            }
        }

        let sortedBusy = busyIntervals
            .map { (start: max(windowStart, $0.start), end: min(windowEnd, $0.end)) }
            .filter { $0.end > $0.start }
            .sorted { $0.start < $1.start }

        var freeSlots: [(start: Date, end: Date)] = []
        var cursor = windowStart

        for interval in sortedBusy {
            if interval.start.timeIntervalSince(cursor) >= 1800 {
                freeSlots.append((cursor, interval.start))
            }
            if interval.end > cursor {
                cursor = interval.end
            }
        }

        if windowEnd.timeIntervalSince(cursor) >= 1800 {
            freeSlots.append((cursor, windowEnd))
        }

        return freeSlots
    }

    public static func periodTimeRange(
        startPeriod: Int,
        endPeriod: Int,
        on day: Date,
        slots: [PeriodSlot]
    ) -> (Date, Date) {
        let firstSlot = slots.first(where: { $0.number == startPeriod })
            ?? PeriodSlot(number: startPeriod, startHour: 8 + (startPeriod - 1), startMinute: 0, endHour: 8 + (startPeriod - 1), endMinute: 45)
        let lastSlot = slots.first(where: { $0.number == endPeriod }) ?? firstSlot
        return (firstSlot.startDate(on: day), lastSlot.endDate(on: day))
    }
}
