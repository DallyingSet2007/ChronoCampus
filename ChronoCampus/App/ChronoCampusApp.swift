import SwiftUI
import SwiftData
import Observation

// MARK: - 全局 UI 导航与混合双形态 AI 窗口协调器
public enum MainTab: String, CaseIterable, Identifiable {
    case today = "today"
    case timetable = "timetable"
    case tasks = "tasks"
    case ai = "ai"
    case settings = "settings"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .today: return "今日"
        case .timetable: return "课表/日历"
        case .tasks: return "待办/考试"
        case .ai: return "AI 助手"
        case .settings: return "设置"
        }
    }

    public var iconName: String {
        switch self {
        case .today: return "sun.max.fill"
        case .timetable: return "calendar"
        case .tasks: return "checklist"
        case .ai: return "sparkles.bubble.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

@Observable
@MainActor
public final class AppUICoordinator {
    public var selectedTab: MainTab = .today
    /// 混合双形态第 2 形态：在今日/课表/待办页同屏呼出的 AI 对话面板（iPhone 半屏可透视抽屉 / iPad 右侧常驻分栏）
    public var isAICompanionPresented: Bool = false
    /// 全局快捷弹窗
    public var isNoticeDecoderPresented: Bool = false
    public var isImportHubPresented: Bool = false
    /// 待发送给 AI 助手的预设任务（例如从“一键读懂通知”提交后跳转展示流式输出）
    public var pendingNoticeSubmission: PendingNoticeRequest?

    public struct PendingNoticeRequest: Identifiable {
        public let id = UUID()
        public let titleHint: String
        public let extractedText: String
        public let attachmentName: String?
    }

    public init() {}

    public func openNoticeDecoder() {
        isNoticeDecoderPresented = true
    }

    public func openImportHub() {
        isImportHubPresented = true
    }

    public func toggleAICompanion() {
        if selectedTab == .ai {
            isAICompanionPresented = false
        } else {
            isAICompanionPresented.toggle()
        }
    }
}

// MARK: - App 入口
@main
struct ChronoCampusApp: App {
    @State private var settings = AppSettingsStore.shared
    @State private var coordinator = AppUICoordinator()

    let sharedModelContainer: ModelContainer = {
        let schema = Schema([
            Semester.self,
            Course.self,
            CourseMeeting.self,
            CourseOverride.self,
            DayScheduleOverride.self,
            CalendarEvent.self,
            TodoTask.self,
            ExamCountdown.self,
            ChatSession.self,
            ChatMessage.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            fatalError("初始化 SwiftData 数据库容器失败: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            MainRootView()
                .environment(settings)
                .environment(coordinator)
                .preferredColorScheme(settings.appearance.themeMode.swiftUIColorScheme)
                .onAppear {
                    seedDefaultSemesterIfNeeded()
                }
        }
        .modelContainer(sharedModelContainer)
    }

    @MainActor
    private func seedDefaultSemesterIfNeeded() {
        let context = sharedModelContainer.mainContext
        let existing = (try? context.fetch(FetchDescriptor<Semester>())) ?? []
        guard existing.isEmpty else { return }

        // 默认按安财校历自动匹配当前日期所在或最近的学期
        let cal = Calendar.mondayFirst
        let defaultStart = cal.date(from: DateComponents(year: 2026, month: 8, day: 31)) ?? cal.mondayOfWeek(for: Date())
        let sem = Semester(
            name: "2026-2027学年第一学期",
            firstWeekMonday: defaultStart,
            totalWeeks: 18,
            isCurrent: true,
            periodSlots: PeriodSlot.aufeOfficialSlots()
        )
        context.insert(sem)
        try? context.save()
    }
}
