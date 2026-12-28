import Foundation
import SwiftData

// MARK: - 全量备份归档 DTO（支持系统「文件」App 可见自动快照与手动迁移恢复）
public struct ChronoCampusBackupArchive: Codable, Sendable {
    public var schemaVersion: Int = 1
    public var exportedAt: Date = Date()
    public var appVersion: String = "1.0.0"

    public var semesters: [SemesterDTO]
    public var events: [EventDTO]
    public var standaloneTasks: [TodoDTO]
    public var standaloneExams: [ExamDTO]
    public var campusProfile: CampusProfile?
    public var appearance: AppearanceSettings?
    public var notifications: NotificationPreferences?
    public var providers: [ProviderBackupDTO]?

    public struct SemesterDTO: Codable, Sendable {
        public var id: UUID
        public var name: String
        public var firstWeekMonday: Date
        public var totalWeeks: Int
        public var isCurrent: Bool
        public var periodSlots: [PeriodSlot]
        public var courses: [CourseDTO]
        public var dayOverrides: [DayOverrideDTO]
    }

    public struct CourseDTO: Codable, Sendable {
        public var id: UUID
        public var name: String
        public var teacher: String
        public var colorHex: String
        public var credit: Double
        public var notes: String
        public var meetings: [MeetingDTO]
        public var overrides: [CourseOverrideDTO]
        public var tasks: [TodoDTO]
        public var exams: [ExamDTO]
    }

    public struct MeetingDTO: Codable, Sendable {
        public var id: UUID
        public var weekday: Int
        public var startPeriod: Int
        public var endPeriod: Int
        public var location: String
        public var weeks: [Int]
    }

    public struct CourseOverrideDTO: Codable, Sendable {
        public var id: UUID
        public var meetingID: UUID
        public var originalWeek: Int
        public var kind: CourseOverrideKind
        public var newDate: Date?
        public var newStartPeriod: Int?
        public var newEndPeriod: Int?
        public var newLocation: String?
        public var reason: String
    }

    public struct DayOverrideDTO: Codable, Sendable {
        public var id: UUID
        public var targetDate: Date
        public var kind: DayOverrideKind
        public var sourceWeek: Int?
        public var sourceWeekday: Int?
        public var title: String
    }

    public struct EventDTO: Codable, Sendable {
        public var id: UUID
        public var title: String
        public var startTime: Date
        public var endTime: Date
        public var isAllDay: Bool
        public var location: String
        public var notes: String
        public var repeatRule: EventRepeatRule
        public var reminderMinutesBefore: Int?
        public var colorHex: String
    }

    public struct TodoDTO: Codable, Sendable {
        public var id: UUID
        public var title: String
        public var details: String
        public var dueDate: Date?
        public var isCompleted: Bool
        public var priority: TaskPriority
        public var subSteps: [TodoSubStep]
        public var sourceNoticeSummary: String?
        public var reminderOffsetsMinutes: [Int]
        public var createdAt: Date
    }

    public struct ExamDTO: Codable, Sendable {
        public var id: UUID
        public var title: String
        public var examDate: Date
        public var endTime: Date?
        public var location: String
        public var seatNumber: String
        public var notes: String
        public var isPinned: Bool
        public var colorHex: String
    }

    public struct ProviderBackupDTO: Codable, Sendable {
        public var config: LLMProviderConfig
        public var apiKey: String?
    }
}

public enum BackupRestoreMode: String, CaseIterable, Identifiable {
    case merge = "merge"
    case overwrite = "overwrite"

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .merge: return "合并保留现有数据"
        case .overwrite: return "清空并完全覆盖恢复"
        }
    }
}

// MARK: - 自动快照与备份恢复服务（防 7 天免费自签过期丢数据）
public final class BackupSnapshotService {
    public static let shared = BackupSnapshotService()
    private init() {}

    /// 位于 Documents/Backups，因 Info.plist 开启了 UIFileSharingEnabled，
    /// 即使免费自签 7 天过期无法启动 App，用户依然可在系统「文件 -> 我的 iPhone -> 知时课表 -> Backups」拷出备份文件！
    public var backupsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public var latestAutoSnapshotURL: URL {
        backupsDirectory.appendingPathComponent("ChronoCampus_AutoBackup_Latest.json")
    }

    @MainActor
    public func exportJSONData(
        context: ModelContext,
        settings: AppSettingsStore,
        includeProviders: Bool = true,
        includePlainAPIKeys: Bool = false
    ) throws -> Data {
        let semesters = (try? context.fetch(FetchDescriptor<Semester>())) ?? []
        let events = (try? context.fetch(FetchDescriptor<CalendarEvent>())) ?? []
        let allTasks = (try? context.fetch(FetchDescriptor<TodoTask>())) ?? []
        let allExams = (try? context.fetch(FetchDescriptor<ExamCountdown>())) ?? []

        let semesterDTOs: [ChronoCampusBackupArchive.SemesterDTO] = semesters.map { sem in
            let courseDTOs: [ChronoCampusBackupArchive.CourseDTO] = sem.courses.map { course in
                ChronoCampusBackupArchive.CourseDTO(
                    id: course.id,
                    name: course.name,
                    teacher: course.teacher,
                    colorHex: course.colorHex,
                    credit: course.credit,
                    notes: course.notes,
                    meetings: course.meetings.map {
                        .init(id: $0.id, weekday: $0.weekday, startPeriod: $0.startPeriod, endPeriod: $0.endPeriod, location: $0.location, weeks: $0.weeks)
                    },
                    overrides: course.overrides.map {
                        .init(id: $0.id, meetingID: $0.meetingID, originalWeek: $0.originalWeek, kind: $0.kind, newDate: $0.newDate, newStartPeriod: $0.newStartPeriod, newEndPeriod: $0.newEndPeriod, newLocation: $0.newLocation, reason: $0.reason)
                    },
                    tasks: course.tasks.map(Self.mapTodo),
                    exams: course.exams.map(Self.mapExam)
                )
            }
            let dayOvDTOs = sem.dayOverrides.map {
                ChronoCampusBackupArchive.DayOverrideDTO(
                    id: $0.id,
                    targetDate: $0.targetDate,
                    kind: $0.kind,
                    sourceWeek: $0.sourceWeek,
                    sourceWeekday: $0.sourceWeekday,
                    title: $0.title
                )
            }
            return ChronoCampusBackupArchive.SemesterDTO(
                id: sem.id,
                name: sem.name,
                firstWeekMonday: sem.firstWeekMonday,
                totalWeeks: sem.totalWeeks,
                isCurrent: sem.isCurrent,
                periodSlots: sem.periodSlots,
                courses: courseDTOs,
                dayOverrides: dayOvDTOs
            )
        }

        let standaloneTasks = allTasks.filter { $0.linkedCourse == nil }.map(Self.mapTodo)
        let standaloneExams = allExams.filter { $0.linkedCourse == nil }.map(Self.mapExam)
        let eventDTOs = events.map {
            ChronoCampusBackupArchive.EventDTO(
                id: $0.id,
                title: $0.title,
                startTime: $0.startTime,
                endTime: $0.endTime,
                isAllDay: $0.isAllDay,
                location: $0.location,
                notes: $0.notes,
                repeatRule: $0.repeatRule,
                reminderMinutesBefore: $0.reminderMinutesBefore,
                colorHex: $0.colorHex
            )
        }

        let providerDTOs: [ChronoCampusBackupArchive.ProviderBackupDTO]? = includeProviders ? settings.providers.map { cfg in
            let key = includePlainAPIKeys ? KeychainHelper.readAPIKey(for: cfg.id) : nil
            return .init(config: cfg, apiKey: key)
        } : nil

        let archive = ChronoCampusBackupArchive(
            semesters: semesterDTOs,
            events: eventDTOs,
            standaloneTasks: standaloneTasks,
            standaloneExams: standaloneExams,
            campusProfile: settings.campusProfile,
            appearance: settings.appearance,
            notifications: settings.notifications,
            providers: providerDTOs
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(archive)
    }

    /// 自动写入本地快照（最新快照 + 按日保留最近 7 份历史快照）
    @MainActor
    public func writeAutoSnapshot(context: ModelContext, settings: AppSettingsStore) {
        guard let data = try? exportJSONData(
            context: context,
            settings: settings,
            includeProviders: true,
            includePlainAPIKeys: false
        ) else { return }

        try? data.write(to: latestAutoSnapshotURL, options: .atomic)

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let dailyURL = backupsDirectory.appendingPathComponent("ChronoCampus_AutoBackup_\(df.string(from: Date())).json")
        try? data.write(to: dailyURL, options: .atomic)

        pruneOldDailySnapshots(keepLatest: 7)
    }

    public func listLocalSnapshotFiles() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: backupsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return items
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da > db
            }
    }

    @MainActor
    public func restoreArchive(
        from data: Data,
        into context: ModelContext,
        settings: AppSettingsStore,
        mode: BackupRestoreMode
    ) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let archive = try decoder.decode(ChronoCampusBackupArchive.self, from: data)

        if mode == .overwrite {
            try? context.delete(model: Semester.self)
            try? context.delete(model: CalendarEvent.self)
            try? context.delete(model: TodoTask.self)
            try? context.delete(model: ExamCountdown.self)
            try? context.save()
        }

        let existingSemesterIDs = Set(((try? context.fetch(FetchDescriptor<Semester>())) ?? []).map(\.id))
        let existingEventIDs = Set(((try? context.fetch(FetchDescriptor<CalendarEvent>())) ?? []).map(\.id))
        let existingTaskIDs = Set(((try? context.fetch(FetchDescriptor<TodoTask>())) ?? []).map(\.id))
        let existingExamIDs = Set(((try? context.fetch(FetchDescriptor<ExamCountdown>())) ?? []).map(\.id))

        for semDTO in archive.semesters where !existingSemesterIDs.contains(semDTO.id) {
            let sem = Semester(
                id: semDTO.id,
                name: semDTO.name,
                firstWeekMonday: semDTO.firstWeekMonday,
                totalWeeks: semDTO.totalWeeks,
                isCurrent: semDTO.isCurrent,
                periodSlots: semDTO.periodSlots
            )
            context.insert(sem)

            for ov in semDTO.dayOverrides {
                let dOv = DayScheduleOverride(
                    id: ov.id,
                    targetDate: ov.targetDate,
                    kind: ov.kind,
                    sourceWeek: ov.sourceWeek,
                    sourceWeekday: ov.sourceWeekday,
                    title: ov.title,
                    semester: sem
                )
                context.insert(dOv)
            }

            for cDTO in semDTO.courses {
                let course = Course(
                    id: cDTO.id,
                    name: cDTO.name,
                    teacher: cDTO.teacher,
                    colorHex: cDTO.colorHex,
                    credit: cDTO.credit,
                    notes: cDTO.notes,
                    semester: sem
                )
                context.insert(course)

                for mDTO in cDTO.meetings {
                    let meeting = CourseMeeting(
                        id: mDTO.id,
                        weekday: mDTO.weekday,
                        startPeriod: mDTO.startPeriod,
                        endPeriod: mDTO.endPeriod,
                        location: mDTO.location,
                        weeks: mDTO.weeks,
                        course: course
                    )
                    context.insert(meeting)
                }

                for coDTO in cDTO.overrides {
                    let co = CourseOverride(
                        id: coDTO.id,
                        meetingID: coDTO.meetingID,
                        originalWeek: coDTO.originalWeek,
                        kind: coDTO.kind,
                        newDate: coDTO.newDate,
                        newStartPeriod: coDTO.newStartPeriod,
                        newEndPeriod: coDTO.newEndPeriod,
                        newLocation: coDTO.newLocation,
                        reason: coDTO.reason,
                        course: course
                    )
                    context.insert(co)
                }

                for tDTO in cDTO.tasks where !existingTaskIDs.contains(tDTO.id) {
                    context.insert(Self.instantiateTodo(from: tDTO, course: course))
                }
                for eDTO in cDTO.exams where !existingExamIDs.contains(eDTO.id) {
                    context.insert(Self.instantiateExam(from: eDTO, course: course))
                }
            }
        }

        for evDTO in archive.events where !existingEventIDs.contains(evDTO.id) {
            let ev = CalendarEvent(
                id: evDTO.id,
                title: evDTO.title,
                startTime: evDTO.startTime,
                endTime: evDTO.endTime,
                isAllDay: evDTO.isAllDay,
                location: evDTO.location,
                notes: evDTO.notes,
                repeatRule: evDTO.repeatRule,
                reminderMinutesBefore: evDTO.reminderMinutesBefore,
                colorHex: evDTO.colorHex
            )
            context.insert(ev)
        }

        for tDTO in archive.standaloneTasks where !existingTaskIDs.contains(tDTO.id) {
            context.insert(Self.instantiateTodo(from: tDTO, course: nil))
        }

        for eDTO in archive.standaloneExams where !existingExamIDs.contains(eDTO.id) {
            context.insert(Self.instantiateExam(from: eDTO, course: nil))
        }

        if let profile = archive.campusProfile {
            settings.campusProfile = profile
        }
        if let appearance = archive.appearance {
            settings.appearance = appearance
        }
        if let notify = archive.notifications {
            settings.notifications = notify
        }
        if let providers = archive.providers, !providers.isEmpty {
            for item in providers {
                settings.upsertProvider(item.config)
                if let key = item.apiKey, !key.isEmpty {
                    KeychainHelper.saveAPIKey(key, for: item.config.id)
                }
            }
        }

        try context.save()
    }

    private func pruneOldDailySnapshots(keepLatest: Int) {
        let files = listLocalSnapshotFiles()
            .filter { $0.lastPathComponent != latestAutoSnapshotURL.lastPathComponent }
        guard files.count > keepLatest else { return }
        for oldFile in files.dropFirst(keepLatest) {
            try? FileManager.default.removeItem(at: oldFile)
        }
    }

    private static func mapTodo(_ t: TodoTask) -> ChronoCampusBackupArchive.TodoDTO {
        .init(
            id: t.id,
            title: t.title,
            details: t.details,
            dueDate: t.dueDate,
            isCompleted: t.isCompleted,
            priority: t.priority,
            subSteps: t.subSteps,
            sourceNoticeSummary: t.sourceNoticeSummary,
            reminderOffsetsMinutes: t.reminderOffsetsMinutes,
            createdAt: t.createdAt
        )
    }

    private static func mapExam(_ e: ExamCountdown) -> ChronoCampusBackupArchive.ExamDTO {
        .init(
            id: e.id,
            title: e.title,
            examDate: e.examDate,
            endTime: e.endTime,
            location: e.location,
            seatNumber: e.seatNumber,
            notes: e.notes,
            isPinned: e.isPinned,
            colorHex: e.colorHex
        )
    }

    private static func instantiateTodo(from dto: ChronoCampusBackupArchive.TodoDTO, course: Course?) -> TodoTask {
        TodoTask(
            id: dto.id,
            title: dto.title,
            details: dto.details,
            dueDate: dto.dueDate,
            isCompleted: dto.isCompleted,
            priority: dto.priority,
            subSteps: dto.subSteps,
            sourceNoticeSummary: dto.sourceNoticeSummary,
            reminderOffsetsMinutes: dto.reminderOffsetsMinutes,
            linkedCourse: course,
            createdAt: dto.createdAt
        )
    }

    private static func instantiateExam(from dto: ChronoCampusBackupArchive.ExamDTO, course: Course?) -> ExamCountdown {
        ExamCountdown(
            id: dto.id,
            title: dto.title,
            examDate: dto.examDate,
            endTime: dto.endTime,
            location: dto.location,
            seatNumber: dto.seatNumber,
            notes: dto.notes,
            isPinned: dto.isPinned,
            colorHex: dto.colorHex,
            linkedCourse: course
        )
    }
}
