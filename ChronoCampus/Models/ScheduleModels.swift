import Foundation
import SwiftData

// MARK: - 普通日程重复规则
public enum EventRepeatRule: String, Codable, CaseIterable, Identifiable, Sendable {
    case none = "none"
    case daily = "daily"
    case weekly = "weekly"
    case monthly = "monthly"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "不重复"
        case .daily: return "每天"
        case .weekly: return "每周"
        case .monthly: return "每月"
        }
    }
}

// MARK: - 普通日程模型
@Model
public final class CalendarEvent {
    public var id: UUID = UUID()
    public var title: String = ""
    public var startTime: Date = Date()
    public var endTime: Date = Date()
    public var isAllDay: Bool = false
    public var location: String = ""
    public var notes: String = ""
    public var repeatRuleRaw: String = EventRepeatRule.none.rawValue
    public var reminderMinutesBefore: Int?
    public var colorHex: String = "#5C9EAD"

    public init(
        id: UUID = UUID(),
        title: String,
        startTime: Date,
        endTime: Date,
        isAllDay: Bool = false,
        location: String = "",
        notes: String = "",
        repeatRule: EventRepeatRule = .none,
        reminderMinutesBefore: Int? = 15,
        colorHex: String = "#5C9EAD"
    ) {
        self.id = id
        self.title = title
        self.startTime = startTime
        self.endTime = max(startTime, endTime)
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.repeatRuleRaw = repeatRule.rawValue
        self.reminderMinutesBefore = reminderMinutesBefore
        self.colorHex = colorHex
    }

    public var repeatRule: EventRepeatRule {
        get { EventRepeatRule(rawValue: repeatRuleRaw) ?? .none }
        set { repeatRuleRaw = newValue.rawValue }
    }
}

// MARK: - 待办优先级与分步骤子任务
public enum TaskPriority: String, Codable, CaseIterable, Identifiable, Sendable {
    case high = "high"
    case medium = "medium"
    case low = "low"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .high: return "紧急重要"
        case .medium: return "普通"
        case .low: return "低优"
        }
    }

    public var sortWeight: Int {
        switch self {
        case .high: return 3
        case .medium: return 2
        case .low: return 1
        }
    }
}

public struct TodoSubStep: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var isCompleted: Bool
    public var dueHint: String?

    public init(id: UUID = UUID(), title: String, isCompleted: Bool = false, dueHint: String? = nil) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.dueHint = dueHint
    }
}

// MARK: - 待办事项 / DDL 模型（支持通知拆解的多步骤父子任务）
@Model
public final class TodoTask {
    public var id: UUID = UUID()
    public var title: String = ""
    public var details: String = ""
    public var dueDate: Date?
    public var isCompleted: Bool = false
    public var completedAt: Date?
    public var priorityRaw: String = TaskPriority.medium.rawValue
    public var subStepsJSON: String = "[]"
    public var sourceNoticeSummary: String?
    /// 多节点提醒偏移分钟数组，例如 [1440, 120] 代表截止前 24 小时和前 2 小时提醒
    public var reminderOffsetsJSON: String = "[1440, 120]"
    public var createdAt: Date = Date()

    public var linkedCourse: Course?

    public init(
        id: UUID = UUID(),
        title: String,
        details: String = "",
        dueDate: Date? = nil,
        isCompleted: Bool = false,
        priority: TaskPriority = .medium,
        subSteps: [TodoSubStep] = [],
        sourceNoticeSummary: String? = nil,
        reminderOffsetsMinutes: [Int] = [1440, 120],
        linkedCourse: Course? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.details = details
        self.dueDate = dueDate
        self.isCompleted = isCompleted
        self.completedAt = isCompleted ? Date() : nil
        self.priorityRaw = priority.rawValue
        self.subStepsJSON = Self.encodeJSON(subSteps)
        self.sourceNoticeSummary = sourceNoticeSummary
        self.reminderOffsetsJSON = Self.encodeJSON(reminderOffsetsMinutes)
        self.linkedCourse = linkedCourse
        self.createdAt = createdAt
    }

    public var priority: TaskPriority {
        get { TaskPriority(rawValue: priorityRaw) ?? .medium }
        set { priorityRaw = newValue.rawValue }
    }

    public var subSteps: [TodoSubStep] {
        get {
            guard let data = subStepsJSON.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([TodoSubStep].self, from: data) else {
                return []
            }
            return decoded
        }
        set {
            subStepsJSON = Self.encodeJSON(newValue)
        }
    }

    public var reminderOffsetsMinutes: [Int] {
        get {
            guard let data = reminderOffsetsJSON.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([Int].self, from: data) else {
                return [1440, 120]
            }
            return decoded
        }
        set {
            reminderOffsetsJSON = Self.encodeJSON(newValue)
        }
    }

    public var completedStepCount: Int {
        subSteps.filter(\.isCompleted).count
    }

    private static func encodeJSON<T: Encodable>(_ value: T) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let str = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return str
    }
}

// MARK: - 考试安排 / 倒数日模型
@Model
public final class ExamCountdown {
    public var id: UUID = UUID()
    public var title: String = ""
    public var examDate: Date = Date()
    public var endTime: Date?
    public var location: String = ""
    public var seatNumber: String = ""
    public var notes: String = ""
    public var isPinned: Bool = true
    public var colorHex: String = "#C87D74"

    public var linkedCourse: Course?

    public init(
        id: UUID = UUID(),
        title: String,
        examDate: Date,
        endTime: Date? = nil,
        location: String = "",
        seatNumber: String = "",
        notes: String = "",
        isPinned: Bool = true,
        colorHex: String = "#C87D74",
        linkedCourse: Course? = nil
    ) {
        self.id = id
        self.title = title
        self.examDate = examDate
        self.endTime = endTime
        self.location = location
        self.seatNumber = seatNumber
        self.notes = notes
        self.isPinned = isPinned
        self.colorHex = colorHex
        self.linkedCourse = linkedCourse
    }

    public func daysRemaining(from reference: Date = Date(), calendar: Calendar = .mondayFirst) -> Int {
        let startRef = calendar.startOfDay(for: reference)
        let startExam = calendar.startOfDay(for: examDate)
        return calendar.dateComponents([.day], from: startRef, to: startExam).day ?? 0
    }
}
