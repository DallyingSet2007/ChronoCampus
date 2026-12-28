import Foundation
import SwiftUI
import SwiftData

// MARK: - 每日节次时间槽
public struct PeriodSlot: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: Int { number }
    public var number: Int
    public var startHour: Int
    public var startMinute: Int
    public var endHour: Int
    public var endMinute: Int

    public init(number: Int, startHour: Int, startMinute: Int, endHour: Int, endMinute: Int) {
        self.number = number
        self.startHour = startHour
        self.startMinute = startMinute
        self.endHour = endHour
        self.endMinute = endMinute
    }

    public var startTimeText: String {
        String(format: "%02d:%02d", startHour, startMinute)
    }

    public var endTimeText: String {
        String(format: "%02d:%02d", endHour, endMinute)
    }

    public func startDate(on day: Date, calendar: Calendar = .mondayFirst) -> Date {
        var comps = calendar.dateComponents([.year, .month, .day], from: day)
        comps.hour = startHour
        comps.minute = startMinute
        comps.second = 0
        return calendar.date(from: comps) ?? day
    }

    public func endDate(on day: Date, calendar: Calendar = .mondayFirst) -> Date {
        var comps = calendar.dateComponents([.year, .month, .day], from: day)
        comps.hour = endHour
        comps.minute = endMinute
        comps.second = 0
        return calendar.date(from: comps) ?? day
    }

    /// 安徽财经大学（AUFE）官方教务 10 节作息时间表（每节 45 分钟）
    public static func defaultUniversitySlots() -> [PeriodSlot] {
        aufeOfficialSlots()
    }

    public static func aufeOfficialSlots() -> [PeriodSlot] {
        [
            PeriodSlot(number: 1, startHour: 8, startMinute: 0, endHour: 8, endMinute: 45),
            PeriodSlot(number: 2, startHour: 8, startMinute: 55, endHour: 9, endMinute: 40),
            PeriodSlot(number: 3, startHour: 10, startMinute: 10, endHour: 10, endMinute: 55),
            PeriodSlot(number: 4, startHour: 11, startMinute: 5, endHour: 11, endMinute: 50),
            PeriodSlot(number: 5, startHour: 14, startMinute: 0, endHour: 14, endMinute: 45),
            PeriodSlot(number: 6, startHour: 14, startMinute: 55, endHour: 15, endMinute: 40),
            PeriodSlot(number: 7, startHour: 16, startMinute: 10, endHour: 16, endMinute: 55),
            PeriodSlot(number: 8, startHour: 17, startMinute: 5, endHour: 17, endMinute: 50),
            PeriodSlot(number: 9, startHour: 19, startMinute: 0, endHour: 19, endMinute: 45),
            PeriodSlot(number: 10, startHour: 19, startMinute: 55, endHour: 20, endMinute: 40)
        ]
    }

    /// 通用高校 12 节作息模板（可在设置中一键切换）
    public static func general12Slots() -> [PeriodSlot] {
        [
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
            PeriodSlot(number: 12, startHour: 21, startMinute: 40, endHour: 22, endMinute: 25)
        ]
    }
}

// MARK: - 颜色色盘与 Hex 转换扩展
public enum CoursePaletteStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case morandi = "morandi"
    case macaron = "macaron"
    case vitality = "vitality"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .morandi: return "莫兰迪柔和"
        case .macaron: return "清新马卡龙"
        case .vitality: return "高对比活力"
        }
    }

    public var hexColors: [String] {
        switch self {
        case .morandi:
            return ["#5B7DB1", "#6D9886", "#C87D74", "#8E7AB5", "#C49A6C", "#5C9EAD", "#A27B5C", "#7C99AC", "#B06E8B", "#6E85B7"]
        case .macaron:
            return ["#6EA8FE", "#63C7B2", "#FF9AA2", "#B590F7", "#FFB77D", "#58C4DC", "#95D5B2", "#F4A261", "#F28482", "#84A59D"]
        case .vitality:
            return ["#3B6FE8", "#10A37F", "#E5534B", "#7C4DFF", "#F59E0B", "#0891B2", "#DB2777", "#4F46E5", "#059669", "#EA580C"]
        }
    }

    public func colorHex(at index: Int) -> String {
        let list = hexColors
        guard !list.isEmpty else { return "#5B7DB1" }
        return list[abs(index) % list.count]
    }
}

extension Color {
    public init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 3:
            (r, g, b) = ((int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (r, g, b) = (int >> 16, int >> 8 & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (91, 125, 177)
        }
        self.init(.sRGB, red: Double(r) / 255.0, green: Double(g) / 255.0, blue: Double(b) / 255.0, opacity: 1.0)
    }
}

extension Calendar {
    public static var mondayFirst: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "zh_CN")
        cal.firstWeekday = 2 // 周一为每周第一天
        return cal
    }

    /// 返回周一=1 ... 周日=7
    public func isoWeekday(for date: Date) -> Int {
        let wd = component(.weekday, from: date) // 周日=1, 周一=2 ... 周六=7
        return wd == 1 ? 7 : (wd - 1)
    }

    public func mondayOfWeek(for date: Date) -> Date {
        let start = startOfDay(for: date)
        let offset = isoWeekday(for: start) - 1
        return self.date(byAdding: .day, value: -offset, to: start) ?? start
    }
}

// MARK: - 学期模型
@Model
public final class Semester {
    public var id: UUID = UUID()
    public var name: String = "2026-2027学年第一学期"
    public var firstWeekMonday: Date = Date()
    public var totalWeeks: Int = 20
    public var isCurrent: Bool = true
    public var periodSlotsJSON: String = "[]"

    @Relationship(deleteRule: .cascade, inverse: \Course.semester)
    public var courses: [Course] = []

    @Relationship(deleteRule: .cascade, inverse: \DayScheduleOverride.semester)
    public var dayOverrides: [DayScheduleOverride] = []

    public init(
        id: UUID = UUID(),
        name: String,
        firstWeekMonday: Date,
        totalWeeks: Int = 20,
        isCurrent: Bool = true,
        periodSlots: [PeriodSlot] = PeriodSlot.defaultUniversitySlots()
    ) {
        self.id = id
        self.name = name
        self.firstWeekMonday = Calendar.mondayFirst.mondayOfWeek(for: firstWeekMonday)
        self.totalWeeks = max(1, totalWeeks)
        self.isCurrent = isCurrent
        self.periodSlotsJSON = Self.encodeSlots(periodSlots)
    }

    public var periodSlots: [PeriodSlot] {
        get {
            guard let data = periodSlotsJSON.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([PeriodSlot].self, from: data),
                  !decoded.isEmpty else {
                return PeriodSlot.defaultUniversitySlots()
            }
            return decoded.sorted { $0.number < $1.number }
        }
        set {
            periodSlotsJSON = Self.encodeSlots(newValue)
        }
    }

    private static func encodeSlots(_ slots: [PeriodSlot]) -> String {
        guard let data = try? JSONEncoder().encode(slots),
              let str = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return str
    }
}

// MARK: - 课程模型
@Model
public final class Course {
    public var id: UUID = UUID()
    public var name: String = ""
    public var teacher: String = ""
    public var colorHex: String = "#5B7DB1"
    public var credit: Double = 2.0
    public var notes: String = ""

    public var semester: Semester?

    @Relationship(deleteRule: .cascade, inverse: \CourseMeeting.course)
    public var meetings: [CourseMeeting] = []

    @Relationship(deleteRule: .cascade, inverse: \CourseOverride.course)
    public var overrides: [CourseOverride] = []

    @Relationship(deleteRule: .nullify, inverse: \TodoTask.linkedCourse)
    public var tasks: [TodoTask] = []

    @Relationship(deleteRule: .nullify, inverse: \ExamCountdown.linkedCourse)
    public var exams: [ExamCountdown] = []

    public init(
        id: UUID = UUID(),
        name: String,
        teacher: String = "",
        colorHex: String = "#5B7DB1",
        credit: Double = 2.0,
        notes: String = "",
        semester: Semester? = nil
    ) {
        self.id = id
        self.name = name
        self.teacher = teacher
        self.colorHex = colorHex
        self.credit = credit
        self.notes = notes
        self.semester = semester
    }
}

// MARK: - 排课规则（周次+星期+节次+教室）
@Model
public final class CourseMeeting {
    public var id: UUID = UUID()
    public var weekday: Int = 1 // 1 = 周一 ... 7 = 周日
    public var startPeriod: Int = 1
    public var endPeriod: Int = 2
    public var location: String = ""
    public var weeksJSON: String = "[]"

    public var course: Course?

    public init(
        id: UUID = UUID(),
        weekday: Int,
        startPeriod: Int,
        endPeriod: Int,
        location: String = "",
        weeks: [Int],
        course: Course? = nil
    ) {
        self.id = id
        self.weekday = min(max(weekday, 1), 7)
        self.startPeriod = max(1, startPeriod)
        self.endPeriod = max(startPeriod, endPeriod)
        self.location = location
        self.weeksJSON = Self.encodeWeeks(weeks)
        self.course = course
    }

    public var weeks: [Int] {
        get {
            guard let data = weeksJSON.data(using: .utf8),
                  let arr = try? JSONDecoder().decode([Int].self, from: data) else {
                return []
            }
            return Array(Set(arr)).sorted()
        }
        set {
            weeksJSON = Self.encodeWeeks(newValue)
        }
    }

    private static func encodeWeeks(_ weeks: [Int]) -> String {
        let unique = Array(Set(weeks)).sorted()
        guard let data = try? JSONEncoder().encode(unique),
              let str = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return str
    }

    public static func weekdayName(_ weekday: Int) -> String {
        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        let idx = min(max(weekday - 1, 0), 6)
        return names[idx]
    }

    public var weeksSummary: String {
        Self.formatWeeksSummary(weeks)
    }

    public static func formatWeeksSummary(_ weeks: [Int]) -> String {
        let sorted = Array(Set(weeks)).sorted()
        guard let first = sorted.first, let last = sorted.last else { return "未设周次" }
        if sorted.count == 1 { return "第\(first)周" }

        // 判断连续周
        if sorted == Array(first...last) {
            return "\(first)-\(last)周"
        }
        // 判断单周
        let oddCandidate = Array(stride(from: first, through: last, by: 2))
        if sorted == oddCandidate && first % 2 == 1 {
            return "\(first)-\(last)单周"
        }
        // 判断双周
        if sorted == oddCandidate && first % 2 == 0 {
            return "\(first)-\(last)双周"
        }
        // 分段合并离散区间，例如 1-4, 7-12, 15周
        var ranges: [String] = []
        var rangeStart = first
        var prev = first
        for w in sorted.dropFirst() {
            if w == prev + 1 {
                prev = w
            } else {
                ranges.append(rangeStart == prev ? "\(rangeStart)" : "\(rangeStart)-\(prev)")
                rangeStart = w
                prev = w
            }
        }
        ranges.append(rangeStart == prev ? "\(rangeStart)" : "\(rangeStart)-\(prev)")
        return ranges.joined(separator: ", ") + "周"
    }
}

// MARK: - 单次临时调课 / 停课模型
public enum CourseOverrideKind: String, Codable, CaseIterable, Sendable {
    case cancelled = "cancelled"
    case rescheduled = "rescheduled"

    public var displayName: String {
        switch self {
        case .cancelled: return "单次停课"
        case .rescheduled: return "临时调课/换教室"
        }
    }
}

@Model
public final class CourseOverride {
    public var id: UUID = UUID()
    public var meetingID: UUID = UUID()
    public var originalWeek: Int = 1
    public var kindRaw: String = CourseOverrideKind.cancelled.rawValue
    public var newDate: Date?
    public var newStartPeriod: Int?
    public var newEndPeriod: Int?
    public var newLocation: String?
    public var reason: String = ""

    public var course: Course?

    public init(
        id: UUID = UUID(),
        meetingID: UUID,
        originalWeek: Int,
        kind: CourseOverrideKind,
        newDate: Date? = nil,
        newStartPeriod: Int? = nil,
        newEndPeriod: Int? = nil,
        newLocation: String? = nil,
        reason: String = "",
        course: Course? = nil
    ) {
        self.id = id
        self.meetingID = meetingID
        self.originalWeek = originalWeek
        self.kindRaw = kind.rawValue
        self.newDate = newDate.map { Calendar.mondayFirst.startOfDay(for: $0) }
        self.newStartPeriod = newStartPeriod
        self.newEndPeriod = newEndPeriod
        self.newLocation = newLocation
        self.reason = reason
        self.course = course
    }

    public var kind: CourseOverrideKind {
        get { CourseOverrideKind(rawValue: kindRaw) ?? .cancelled }
        set { kindRaw = newValue.rawValue }
    }
}

// MARK: - 节假日整日放假 / 整日调休补课模型
public enum DayOverrideKind: String, Codable, CaseIterable, Sendable {
    case holiday = "holiday"
    case makeup = "makeup"

    public var displayName: String {
        switch self {
        case .holiday: return "放假停课"
        case .makeup: return "调休补课"
        }
    }
}

@Model
public final class DayScheduleOverride {
    public var id: UUID = UUID()
    public var targetDate: Date = Date()
    public var kindRaw: String = DayOverrideKind.holiday.rawValue
    public var sourceWeek: Int?
    public var sourceWeekday: Int?
    public var title: String = ""

    public var semester: Semester?

    public init(
        id: UUID = UUID(),
        targetDate: Date,
        kind: DayOverrideKind,
        sourceWeek: Int? = nil,
        sourceWeekday: Int? = nil,
        title: String = "",
        semester: Semester? = nil
    ) {
        self.id = id
        self.targetDate = Calendar.mondayFirst.startOfDay(for: targetDate)
        self.kindRaw = kind.rawValue
        self.sourceWeek = sourceWeek
        self.sourceWeekday = sourceWeekday
        self.title = title
        self.semester = semester
    }

    public var kind: DayOverrideKind {
        get { DayOverrideKind(rawValue: kindRaw) ?? .holiday }
        set { kindRaw = newValue.rawValue }
    }
}
