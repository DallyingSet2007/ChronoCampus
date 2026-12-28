import Foundation
import SwiftData

// MARK: - 导课统一中间数据格式（插件化导课核心 DTO）
public struct ImportedSchedulePayload: Identifiable, Codable, Sendable {
    public var id: String { "\(sourceName)-\(semesterCode ?? "")-\(courses.count)" }
    public var sourceName: String
    public var semesterCode: String?
    public var semesterName: String?
    public var firstWeekMonday: Date?
    public var totalWeeks: Int?
    public var recommendedSlots: [PeriodSlot]?
    public var courses: [ImportedCourseDraft]
    public var exams: [ImportedExamDraft]
    public var detectedMajor: String?
    public var detectedGrade: String?
    public var detectedUniversity: String?

    public init(
        sourceName: String,
        semesterCode: String? = nil,
        semesterName: String? = nil,
        firstWeekMonday: Date? = nil,
        totalWeeks: Int? = nil,
        recommendedSlots: [PeriodSlot]? = nil,
        courses: [ImportedCourseDraft] = [],
        exams: [ImportedExamDraft] = [],
        detectedMajor: String? = nil,
        detectedGrade: String? = nil,
        detectedUniversity: String? = nil
    ) {
        self.sourceName = sourceName
        self.semesterCode = semesterCode
        self.semesterName = semesterName
        self.firstWeekMonday = firstWeekMonday
        self.totalWeeks = totalWeeks
        self.recommendedSlots = recommendedSlots
        self.courses = courses
        self.exams = exams
        self.detectedMajor = detectedMajor
        self.detectedGrade = detectedGrade
        self.detectedUniversity = detectedUniversity
    }
}

public struct ImportedCourseDraft: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var courseName: String
    public var teacher: String
    public var location: String
    public var weekday: Int
    public var startPeriod: Int
    public var endPeriod: Int
    public var weeks: [Int]
    public var credit: Double
    public var remark: String
    public var isSelected: Bool

    public init(
        id: UUID = UUID(),
        courseName: String,
        teacher: String = "",
        location: String = "",
        weekday: Int,
        startPeriod: Int,
        endPeriod: Int,
        weeks: [Int],
        credit: Double = 2.0,
        remark: String = "",
        isSelected: Bool = true
    ) {
        self.id = id
        self.courseName = courseName
        self.teacher = teacher
        self.location = location
        self.weekday = min(max(weekday, 1), 7)
        self.startPeriod = max(1, startPeriod)
        self.endPeriod = max(startPeriod, endPeriod)
        self.weeks = Array(Set(weeks)).sorted()
        self.credit = credit
        self.remark = remark
        self.isSelected = isSelected
    }
}

public struct ImportedExamDraft: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var courseName: String
    public var examDateText: String // yyyy-MM-dd 或原文
    public var examTimeText: String // HH:mm-HH:mm 或原文
    public var location: String
    public var seatNumber: String
    public var examType: String
    public var note: String
    public var isSelected: Bool

    public init(
        id: UUID = UUID(),
        courseName: String,
        examDateText: String,
        examTimeText: String = "",
        location: String = "",
        seatNumber: String = "",
        examType: String = "考试",
        note: String = "",
        isSelected: Bool = true
    ) {
        self.id = id
        self.courseName = courseName
        self.examDateText = examDateText
        self.examTimeText = examTimeText
        self.location = location
        self.seatNumber = seatNumber
        self.examType = examType
        self.note = note
        self.isSelected = isSelected
    }
}

public enum ScheduleImportCommitMode: String, CaseIterable, Identifiable {
    case overwriteCurrentSemester = "overwrite"
    case mergeIntoCurrentSemester = "merge"
    case createNewSemester = "new_semester"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .overwriteCurrentSemester: return "覆盖当前学期课表"
        case .mergeIntoCurrentSemester: return "合并到当前学期（自动去重）"
        case .createNewSemester: return "新建独立学期并设为当前"
        }
    }
}

// MARK: - 插件化导课适配器协议
public protocol CourseImportAdapter {
    var adapterId: String { get }
    var displayName: String { get }
    var subtitle: String { get }
}

// MARK: - 导课预览确认后的统一入库提交器
public enum ScheduleImportCommitter {
    @MainActor
    public static func commit(
        payload: ImportedSchedulePayload,
        into context: ModelContext,
        currentSemester: Semester?,
        mode: ScheduleImportCommitMode,
        importExams: Bool,
        applyDetectedProfile: Bool,
        settings: AppSettingsStore
    ) throws -> Semester {
        let palette = settings.appearance.paletteStyle
        let targetSemester: Semester

        switch mode {
        case .createNewSemester:
            let existing = (try? context.fetch(FetchDescriptor<Semester>())) ?? []
            for s in existing { s.isCurrent = false }
            let sem = Semester(
                name: payload.semesterName ?? "导入学期",
                firstWeekMonday: payload.firstWeekMonday ?? Calendar.mondayFirst.mondayOfWeek(for: Date()),
                totalWeeks: payload.totalWeeks ?? 18,
                isCurrent: true,
                periodSlots: payload.recommendedSlots ?? PeriodSlot.defaultUniversitySlots()
            )
            context.insert(sem)
            targetSemester = sem

        case .overwriteCurrentSemester:
            if let currentSemester {
                for oldCourse in currentSemester.courses {
                    context.delete(oldCourse)
                }
                if let name = payload.semesterName, !name.isEmpty {
                    currentSemester.name = name
                }
                if let start = payload.firstWeekMonday {
                    currentSemester.firstWeekMonday = Calendar.mondayFirst.mondayOfWeek(for: start)
                }
                if let weeks = payload.totalWeeks {
                    currentSemester.totalWeeks = weeks
                }
                if let slots = payload.recommendedSlots, !slots.isEmpty {
                    currentSemester.periodSlots = slots
                }
                targetSemester = currentSemester
            } else {
                let sem = Semester(
                    name: payload.semesterName ?? "2026-2027学年第一学期",
                    firstWeekMonday: payload.firstWeekMonday ?? Calendar.mondayFirst.mondayOfWeek(for: Date()),
                    totalWeeks: payload.totalWeeks ?? 18,
                    isCurrent: true,
                    periodSlots: payload.recommendedSlots ?? PeriodSlot.defaultUniversitySlots()
                )
                context.insert(sem)
                targetSemester = sem
            }

        case .mergeIntoCurrentSemester:
            if let currentSemester {
                targetSemester = currentSemester
            } else {
                let sem = Semester(
                    name: payload.semesterName ?? "2026-2027学年第一学期",
                    firstWeekMonday: payload.firstWeekMonday ?? Calendar.mondayFirst.mondayOfWeek(for: Date()),
                    totalWeeks: payload.totalWeeks ?? 18,
                    isCurrent: true,
                    periodSlots: payload.recommendedSlots ?? PeriodSlot.defaultUniversitySlots()
                )
                context.insert(sem)
                targetSemester = sem
            }
        }

        // 若导入课程包含超过 10 节的晚课（如第 11-12 节），自动扩展作息槽至 12 节避免越界
        let maxImportedPeriod = payload.courses.filter(\.isSelected).map(\.endPeriod).max() ?? 10
        if maxImportedPeriod > targetSemester.periodSlots.count && targetSemester.periodSlots.count < 12 {
            targetSemester.periodSlots = PeriodSlot.general12Slots()
        }

        // 将同名+同教师的排课时段聚合到同一门 Course 实体下
        var courseMap: [String: Course] = [:]
        for existingCourse in targetSemester.courses {
            let key = "\(existingCourse.name.trimmingCharacters(in: .whitespaces))|\(existingCourse.teacher.trimmingCharacters(in: .whitespaces))"
            courseMap[key] = existingCourse
        }

        var colorIndex = courseMap.count
        for draft in payload.courses where draft.isSelected {
            let cleanName = draft.courseName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty else { continue }
            let cleanTeacher = draft.teacher.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = "\(cleanName)|\(cleanTeacher)"

            let course: Course
            if let existing = courseMap[key] {
                course = existing
            } else {
                let newCourse = Course(
                    name: cleanName,
                    teacher: cleanTeacher,
                    colorHex: palette.colorHex(at: colorIndex),
                    credit: draft.credit,
                    notes: draft.remark,
                    semester: targetSemester
                )
                context.insert(newCourse)
                courseMap[key] = newCourse
                course = newCourse
                colorIndex += 1
            }

            // 合并去重：若已存在相同星期+起止节次+教室，则合并周次
            if let sameSlot = course.meetings.first(where: {
                $0.weekday == draft.weekday &&
                $0.startPeriod == draft.startPeriod &&
                $0.endPeriod == draft.endPeriod &&
                $0.location == draft.location
            }) {
                sameSlot.weeks = Array(Set(sameSlot.weeks + draft.weeks)).sorted()
            } else {
                let meeting = CourseMeeting(
                    weekday: draft.weekday,
                    startPeriod: draft.startPeriod,
                    endPeriod: draft.endPeriod,
                    location: draft.location,
                    weeks: draft.weeks.isEmpty ? Array(1...(targetSemester.totalWeeks)) : draft.weeks,
                    course: course
                )
                context.insert(meeting)
            }
        }

        // 同步导入教务考试安排与座位号
        if importExams {
            let existingExams = (try? context.fetch(FetchDescriptor<ExamCountdown>())) ?? []
            for examDraft in payload.exams where examDraft.isSelected {
                guard let parsedDates = parseExamDateTime(dateText: examDraft.examDateText, timeText: examDraft.examTimeText) else {
                    continue
                }
                let duplicate = existingExams.contains {
                    $0.title == examDraft.courseName &&
                    Calendar.mondayFirst.isDate($0.examDate, inSameDayAs: parsedDates.start)
                }
                guard !duplicate else { continue }

                let matchedCourse = targetSemester.courses.first { $0.name == examDraft.courseName }
                let exam = ExamCountdown(
                    title: examDraft.courseName,
                    examDate: parsedDates.start,
                    endTime: parsedDates.end,
                    location: examDraft.location,
                    seatNumber: examDraft.seatNumber,
                    notes: [examDraft.examType, examDraft.note].filter { !$0.isEmpty }.joined(separator: " · "),
                    isPinned: true,
                    colorHex: matchedCourse?.colorHex ?? "#C87D74",
                    linkedCourse: matchedCourse
                )
                context.insert(exam)
            }
        }

        // 自动补充个人校园身份画像（学校、专业、年级）
        if applyDetectedProfile {
            var profile = settings.campusProfile
            if let uni = payload.detectedUniversity, !uni.isEmpty, profile.university.isEmpty {
                profile.university = uni
            }
            if let major = payload.detectedMajor, !major.isEmpty, profile.major.isEmpty {
                profile.major = major
            }
            if let grade = payload.detectedGrade, !grade.isEmpty, profile.grade.isEmpty {
                profile.grade = grade.hasSuffix("级") ? grade : "\(grade)级"
            }
            settings.campusProfile = profile
        }

        try context.save()
        BackupSnapshotService.shared.writeAutoSnapshot(context: context, settings: settings)
        return targetSemester
    }

    private static func parseExamDateTime(dateText: String, timeText: String) -> (start: Date, end: Date?)? {
        let parts = dateText.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let cal = Calendar.mondayFirst

        // 匹配形如 "14:00-16:00"
        let pattern = #"(\d{1,2}):(\d{2})\s*[-~～至]\s*(\d{1,2}):(\d{2})"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: timeText, range: NSRange(timeText.startIndex..., in: timeText)),
           match.numberOfRanges >= 5,
           let r1 = Range(match.range(at: 1), in: timeText),
           let r2 = Range(match.range(at: 2), in: timeText),
           let r3 = Range(match.range(at: 3), in: timeText),
           let r4 = Range(match.range(at: 4), in: timeText),
           let sh = Int(timeText[r1]), let sm = Int(timeText[r2]),
           let eh = Int(timeText[r3]), let em = Int(timeText[r4]),
           let start = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: sh, minute: sm)),
           let end = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: eh, minute: em)) {
            return (start, end)
        }

        guard let dayOnly = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 9, minute: 0)) else {
            return nil
        }
        return (dayOnly, nil)
    }
}
