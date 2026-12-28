import Foundation
import SwiftUI
import Observation

// MARK: - 个人校园身份画像（用于 AI 精准过滤全校通知与 Excel 大表格）
public struct CampusProfile: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var university: String
    public var college: String
    public var major: String
    public var grade: String
    public var className: String
    public var campus: String
    public var identityTags: String

    public init(
        isEnabled: Bool = true,
        university: String = "",
        college: String = "",
        major: String = "",
        grade: String = "",
        className: String = "",
        campus: String = "",
        identityTags: String = ""
    ) {
        self.isEnabled = isEnabled
        self.university = university
        self.college = college
        self.major = major
        self.grade = grade
        self.className = className
        self.campus = campus
        self.identityTags = identityTags
    }

    public var isConfigured: Bool {
        ![university, college, major, grade, className, campus, identityTags]
            .allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public var promptDescription: String {
        var parts: [String] = []
        if !university.isEmpty { parts.append("学校：\(university)") }
        if !college.isEmpty { parts.append("学院：\(college)") }
        if !major.isEmpty { parts.append("专业：\(major)") }
        if !grade.isEmpty { parts.append("年级：\(grade)") }
        if !className.isEmpty { parts.append("班级：\(className)") }
        if !campus.isEmpty { parts.append("所在校区：\(campus)") }
        if !identityTags.isEmpty { parts.append("个人身份标签：\(identityTags)") }
        return parts.joined(separator: "；")
    }
}

// MARK: - 外观与课表个性化配置
public enum NonCurrentWeekDisplayMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case dimmed = "dimmed"
    case hidden = "hidden"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .dimmed: return "半透明虚化展示"
        case .hidden: return "完全隐藏非本周课程"
        }
    }
}

public enum ThemeModePreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色模式"
        case .dark: return "深色模式"
        }
    }

    public var swiftUIColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

public struct AppearanceSettings: Codable, Equatable, Sendable {
    public var themeMode: ThemeModePreference
    public var paletteStyle: CoursePaletteStyle
    public var showWeekend: Bool
    public var nonCurrentWeekMode: NonCurrentWeekDisplayMode
    public var wallpaperFilename: String?
    public var wallpaperBlur: Double
    public var cardOpacity: Double

    public init(
        themeMode: ThemeModePreference = .system,
        paletteStyle: CoursePaletteStyle = .morandi,
        showWeekend: Bool = true,
        nonCurrentWeekMode: NonCurrentWeekDisplayMode = .dimmed,
        wallpaperFilename: String? = nil,
        wallpaperBlur: Double = 6.0,
        cardOpacity: Double = 0.88
    ) {
        self.themeMode = themeMode
        self.paletteStyle = paletteStyle
        self.showWeekend = showWeekend
        self.nonCurrentWeekMode = nonCurrentWeekMode
        self.wallpaperFilename = wallpaperFilename
        self.wallpaperBlur = wallpaperBlur
        self.cardOpacity = cardOpacity
    }
}

// MARK: - 智能本地通知设置
public struct NotificationPreferences: Codable, Equatable, Sendable {
    public var enableCourseReminder: Bool
    public var courseMinutesBefore: Int
    public var enableDDLReminder: Bool
    public var enableEveningBrief: Bool
    public var eveningBriefHour: Int
    public var eveningBriefMinute: Int

    public init(
        enableCourseReminder: Bool = true,
        courseMinutesBefore: Int = 15,
        enableDDLReminder: Bool = true,
        enableEveningBrief: Bool = true,
        eveningBriefHour: Int = 21,
        eveningBriefMinute: Int = 30
    ) {
        self.enableCourseReminder = enableCourseReminder
        self.courseMinutesBefore = courseMinutesBefore
        self.enableDDLReminder = enableDDLReminder
        self.enableEveningBrief = enableEveningBrief
        self.eveningBriefHour = eveningBriefHour
        self.eveningBriefMinute = eveningBriefMinute
    }
}

// MARK: - 超星学习通作业 DDL 只读同步偏好（默认严格关闭，保障用户知情拒绝权与账号安全）
public struct ChaoxingPreferences: Codable, Equatable, Sendable {
    /// 默认关闭：未开启前绝不向超星服务器发送任何请求
    public var isEnabled: Bool
    /// 用户是否明确选择了“拒绝使用并隐藏待办页快捷入口”（避免反复打扰）
    public var hasExplicitlyDeclined: Bool
    /// 默认仅扫描与当前学期课表同名的活跃课程，避免扫历史旧课触发风控
    public var onlyScanCurrentSemesterCourses: Bool
    /// 同步时若检测到之前导入的作业在学习通已变为“已提交/已完成”，自动勾选本地待办完成
    public var autoCompleteSubmittedTasks: Bool
    public var lastSyncedAt: Date?

    public init(
        isEnabled: Bool = false,
        hasExplicitlyDeclined: Bool = false,
        onlyScanCurrentSemesterCourses: Bool = true,
        autoCompleteSubmittedTasks: Bool = true,
        lastSyncedAt: Date? = nil
    ) {
        self.isEnabled = isEnabled
        self.hasExplicitlyDeclined = hasExplicitlyDeclined
        self.onlyScanCurrentSemesterCourses = onlyScanCurrentSemesterCourses
        self.autoCompleteSubmittedTasks = autoCompleteSubmittedTasks
        self.lastSyncedAt = lastSyncedAt
    }
}

// MARK: - 全局配置中心（预留未来付费账号 App Group 无缝共享能力）
@Observable
public final class AppSettingsStore {
    public static let shared = AppSettingsStore()

    /// 预留 App Group ID：当前免费自签默认使用标准 UserDefaults.standard；
    /// 未来升级付费开发者账号启用 WidgetKit 时，仅需将 appGroupSuiteName 设为 "group.com.dallying.chronocampus" 即可共享存储。
    public static let reservedAppGroupIdentifier: String? = nil

    private let defaults: UserDefaults

    public var campusProfile: CampusProfile {
        didSet { save(campusProfile, forKey: Keys.campusProfile) }
    }

    public var appearance: AppearanceSettings {
        didSet { save(appearance, forKey: Keys.appearance) }
    }

    public var notifications: NotificationPreferences {
        didSet { save(notifications, forKey: Keys.notifications) }
    }

    public var chaoxing: ChaoxingPreferences {
        didSet { save(chaoxing, forKey: Keys.chaoxing) }
    }

    public var providers: [LLMProviderConfig] {
        didSet { save(providers, forKey: Keys.providers) }
    }

    public var activeProviderId: UUID? {
        didSet {
            if let id = activeProviderId {
                defaults.set(id.uuidString, forKey: Keys.activeProviderId)
            } else {
                defaults.removeObject(forKey: Keys.activeProviderId)
            }
        }
    }

    private enum Keys {
        static let campusProfile = "cc.campusProfile.v1"
        static let appearance = "cc.appearance.v1"
        static let notifications = "cc.notifications.v1"
        static let chaoxing = "cc.chaoxing.v1"
        static let providers = "cc.llmProviders.v1"
        static let activeProviderId = "cc.activeProviderId.v1"
    }

    public init() {
        let store: UserDefaults
        if let suite = Self.reservedAppGroupIdentifier, let groupDefaults = UserDefaults(suiteName: suite) {
            store = groupDefaults
        } else {
            store = .standard
        }
        self.defaults = store

        self.campusProfile = Self.load(CampusProfile.self, from: store, key: Keys.campusProfile) ?? CampusProfile()
        self.appearance = Self.load(AppearanceSettings.self, from: store, key: Keys.appearance) ?? AppearanceSettings()
        self.notifications = Self.load(NotificationPreferences.self, from: store, key: Keys.notifications) ?? NotificationPreferences()
        self.chaoxing = Self.load(ChaoxingPreferences.self, from: store, key: Keys.chaoxing) ?? ChaoxingPreferences()

        let loadedProviders = Self.load([LLMProviderConfig].self, from: store, key: Keys.providers) ?? [
            LLMProviderConfig(vendor: .deepseek),
            LLMProviderConfig(vendor: .zhipu),
            LLMProviderConfig(vendor: .qwen),
            LLMProviderConfig(vendor: .siliconflow)
        ]
        self.providers = loadedProviders

        if let idStr = store.string(forKey: Keys.activeProviderId), let uuid = UUID(uuidString: idStr),
           loadedProviders.contains(where: { $0.id == uuid }) {
            self.activeProviderId = uuid
        } else {
            self.activeProviderId = loadedProviders.first?.id
        }
    }

    public var activeProvider: LLMProviderConfig? {
        if let id = activeProviderId, let match = providers.first(where: { $0.id == id }) {
            return match
        }
        return providers.first
    }

    public func upsertProvider(_ config: LLMProviderConfig) {
        if let idx = providers.firstIndex(where: { $0.id == config.id }) {
            providers[idx] = config
        } else {
            providers.append(config)
        }
        if activeProviderId == nil {
            activeProviderId = config.id
        }
    }

    public func deleteProvider(id: UUID) {
        KeychainHelper.deleteAPIKey(for: id)
        providers.removeAll { $0.id == id }
        if activeProviderId == id {
            activeProviderId = providers.first?.id
        }
    }

    public static var wallpapersDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Wallpapers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public var wallpaperFileURL: URL? {
        guard let name = appearance.wallpaperFilename, !name.isEmpty else { return nil }
        let url = Self.wallpapersDirectory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func save<T: Encodable>(_ value: T, forKey key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private static func load<T: Decodable>(_ type: T.Type, from defaults: UserDefaults, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
