import SwiftUI
import SwiftData

// MARK: - 自适应根布局（iPhone TabBar + 半屏透视 AI 抽屉 / iPad 侧边栏 + 右侧常驻 AI Inspector 分栏）
struct MainRootView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettingsStore.self) private var settings
    @Environment(AppUICoordinator.self) private var coordinator

    @Query private var semesters: [Semester]
    @Query private var events: [CalendarEvent]
    @Query private var tasks: [TodoTask]
    @Query private var exams: [ExamCountdown]

    private var currentSemester: Semester? {
        semesters.first(where: \.isCurrent) ?? semesters.first
    }

    private var isRegularWide: Bool {
        horizontalSizeClass == .regular
    }

    var body: some View {
        @Bindable var nav = coordinator

        Group {
            if isRegularWide {
                iPadSplitLayout
            } else {
                iPhoneTabLayout
            }
        }
        // iPhone 半屏/全屏可透视交互抽屉：边滑课表边跟 AI 聊！
        .sheet(isPresented: Binding(
            get: { !isRegularWide && coordinator.isAICompanionPresented && coordinator.selectedTab != .ai },
            set: { coordinator.isAICompanionPresented = $0 }
        )) {
            NavigationStack {
                AIChatContainerView(isCompactDrawer: true)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        // 全局「一键读懂垃圾话通知」快捷工作台
        .sheet(isPresented: $nav.isNoticeDecoderPresented) {
            NoticeDecoderSheet()
        }
        // 全局「导课中心（含安财教务直连）」
        .sheet(isPresented: $nav.isImportHubPresented) {
            CourseImportHubView()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background || newPhase == .active {
                BackupSnapshotService.shared.writeAutoSnapshot(context: modelContext, settings: settings)
                Task {
                    await NotificationManager.shared.refreshUpcomingNotifications(
                        semester: currentSemester,
                        events: events,
                        tasks: tasks,
                        exams: exams,
                        preferences: settings.notifications
                    )
                }
            }
        }
    }

    // MARK: - iPhone 底部 Tab 布局 + 右下角可呼出 AI 悬浮胶囊
    private var iPhoneTabLayout: some View {
        @Bindable var nav = coordinator

        return ZStack(alignment: .bottomTrailing) {
            TabView(selection: $nav.selectedTab) {
                NavigationStack {
                    TodayOverviewView()
                }
                .tabItem { Label(MainTab.today.title, systemImage: MainTab.today.iconName) }
                .tag(MainTab.today)

                NavigationStack {
                    TimetableCalendarContainerView()
                }
                .tabItem { Label(MainTab.timetable.title, systemImage: MainTab.timetable.iconName) }
                .tag(MainTab.timetable)

                NavigationStack {
                    TasksAndExamsView()
                }
                .tabItem { Label(MainTab.tasks.title, systemImage: MainTab.tasks.iconName) }
                .tag(MainTab.tasks)

                NavigationStack {
                    AIChatContainerView(isCompactDrawer: false)
                }
                .tabItem { Label(MainTab.ai.title, systemImage: MainTab.ai.iconName) }
                .tag(MainTab.ai)

                NavigationStack {
                    SettingsCenterView()
                }
                .tabItem { Label(MainTab.settings.title, systemImage: MainTab.settings.iconName) }
                .tag(MainTab.settings)
            }

            // 在课表/今日/待办页面提供轻量悬浮 AI 呼出按钮（不遮挡底部 Tab）
            if coordinator.selectedTab != .ai && coordinator.selectedTab != .settings && !coordinator.isAICompanionPresented {
                Button {
                    coordinator.toggleAICompanion()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.subheadline.weight(.semibold))
                        Text("AI 排程")
                            .font(.footnote.weight(.semibold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.thinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                }
                .padding(.trailing, 16)
                .padding(.bottom, 64)
            }
        }
    }

    // MARK: - iPadOS 自适应分栏布局 + 右侧常驻可折叠 AI 对话栏
    private var iPadSplitLayout: some View {
        @Bindable var nav = coordinator

        return NavigationSplitView {
            List(MainTab.allCases, selection: $nav.selectedTab) { tab in
                Label(tab.title, systemImage: tab.iconName)
                    .tag(tab)
            }
            .navigationTitle("知时课表")
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    Button {
                        coordinator.openNoticeDecoder()
                    } label: {
                        Label("一键读懂通知", systemImage: "doc.text.magnifyingglass")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        coordinator.openImportHub()
                    } label: {
                        Label("教务/文件导课", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .padding()
                .background(.ultraThinMaterial)
            }
        } detail: {
            NavigationStack {
                Group {
                    switch coordinator.selectedTab {
                    case .today:
                        TodayOverviewView()
                    case .timetable:
                        TimetableCalendarContainerView()
                    case .tasks:
                        TasksAndExamsView()
                    case .ai:
                        AIChatContainerView(isCompactDrawer: false)
                    case .settings:
                        SettingsCenterView()
                    }
                }
            }
            .inspector(isPresented: Binding(
                get: { coordinator.isAICompanionPresented && coordinator.selectedTab != .ai },
                set: { coordinator.isAICompanionPresented = $0 }
            )) {
                AIChatContainerView(isCompactDrawer: true)
                    .inspectorColumnWidth(min: 340, ideal: 390, max: 480)
            }
        }
    }
}
