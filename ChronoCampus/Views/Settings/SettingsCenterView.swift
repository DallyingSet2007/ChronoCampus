import SwiftUI
import SwiftData
import PhotosUI
import UniformTypeIdentifiers
import UIKit

// MARK: - 板块五：「设置、模型 API、校园画像与防丢备份」中心
struct SettingsCenterView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettingsStore.self) private var settings
    @Environment(AppUICoordinator.self) private var coordinator

    @Query private var semesters: [Semester]
    @Query private var allEvents: [CalendarEvent]
    @Query private var allTasks: [TodoTask]
    @Query private var allExams: [ExamCountdown]

    @State private var showChaoxingSheet = false

    private var currentSemester: Semester? {
        semesters.first(where: \.isCurrent) ?? semesters.first
    }

    var body: some View {
        @Bindable var store = settings

        Form {
            // 1. 国产大模型 API 配置
            Section {
                NavigationLink {
                    LLMProvidersManagementView()
                } label: {
                    HStack {
                        Label("国产大模型 API 配置", systemImage: "cpu.fill")
                        Spacer()
                        Text(settings.activeProvider?.name ?? "未配置")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("AI 大模型与个人画像")
            } footer: {
                Text("支持 DeepSeek、通义千问、豆包、智谱 GLM、Kimi、硅基流动、腾讯混元及任意兼容接口，API Key 仅加密保存在 iOS 系统 Keychain。")
            }

            // 2. 个人校园身份画像
            Section {
                NavigationLink {
                    CampusProfileEditorView()
                } label: {
                    HStack {
                        Label("我的校园身份画像", systemImage: "person.text.rectangle")
                        Spacer()
                        Text(settings.campusProfile.isConfigured ? (settings.campusProfile.isEnabled ? "已启用" : "已暂停") : "去填写")
                            .font(.caption)
                            .foregroundStyle(settings.campusProfile.isConfigured ? .green : .orange)
                    }
                }
            } footer: {
                Text("用于「一键读懂垃圾话通知」自动在全校公文与多学院 Excel 大表中定位与你相关的条款和时间节点。")
            }

            // 3. 学期、导课与作息时间
            Section("学期、导课与作息设置") {
                Button {
                    coordinator.openImportHub()
                } label: {
                    Label("打开导课中心（安财教务直连 / .ics / CSV / AI）", systemImage: "graduationcap.fill")
                }

                Button {
                    showChaoxingSheet = true
                } label: {
                    HStack {
                        Label("超星学习通作业截止同步（可选）", systemImage: "clock.arrow.2.circlepath")
                        Spacer()
                        Text(settings.chaoxing.isEnabled ? "已开启只读同步" : (settings.chaoxing.hasExplicitlyDeclined ? "已拒绝并隐藏" : "默认关闭"))
                            .font(.caption)
                            .foregroundStyle(settings.chaoxing.isEnabled ? .green : .secondary)
                    }
                }

                NavigationLink {
                    SemesterAndPeriodsConfigView()
                } label: {
                    HStack {
                        Label("学期管理与每节课上下课时间", systemImage: "clock.badge.checkmark")
                        Spacer()
                        Text(currentSemester?.name ?? "默认学期")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // 4. 外观个性化
            Section("课表外观与个性化") {
                NavigationLink {
                    AppearanceCustomizationView(currentSemester: currentSemester)
                } label: {
                    Label("主题、莫兰迪色盘与课表壁纸毛玻璃", systemImage: "paintpalette.fill")
                }

                Toggle("课表网格显示周六、周日", isOn: $store.appearance.showWeekend)

                Picker("非本周课程显示方式", selection: $store.appearance.nonCurrentWeekMode) {
                    ForEach(NonCurrentWeekDisplayMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
            }

            // 5. 智能本地通知
            Section("智能本地通知提醒") {
                Toggle("上课前自动推送课名与教室", isOn: $store.notifications.enableCourseReminder)
                if settings.notifications.enableCourseReminder {
                    Stepper(
                        "提前 \(settings.notifications.courseMinutesBefore) 分钟提醒",
                        value: $store.notifications.courseMinutesBefore,
                        in: 5...60,
                        step: 5
                    )
                }

                Toggle("待办 DDL 多节点倒计时提醒（前24h + 前2h）", isOn: $store.notifications.enableDDLReminder)
                Toggle("每晚推送「明日课程与早八提醒晚报」", isOn: $store.notifications.enableEveningBrief)

                if settings.notifications.enableEveningBrief {
                    HStack {
                        Text("晚报推送时间")
                        Spacer()
                        Picker("时", selection: $store.notifications.eveningBriefHour) {
                            ForEach(18...23, id: \.self) { h in Text("\(h)时").tag(h) }
                        }
                        .labelsHidden()
                        Picker("分", selection: $store.notifications.eveningBriefMinute) {
                            ForEach([0, 15, 30, 45], id: \.self) { m in Text(String(format: "%02d分", m)).tag(m) }
                        }
                        .labelsHidden()
                    }
                }

                Button("立即刷新本地通知队列") {
                    Task {
                        await NotificationManager.shared.refreshUpcomingNotifications(
                            semester: currentSemester,
                            events: allEvents,
                            tasks: allTasks,
                            exams: allExams,
                            preferences: settings.notifications
                        )
                    }
                }
                .font(.footnote)
            }

            // 6. 防自签过期备份与分享
            Section {
                NavigationLink {
                    BackupAndRestoreSettingsView()
                } label: {
                    Label("防过期自动快照、全量备份与 .ics 导出", systemImage: "externaldrive.fill.badge.checkmark")
                }
            } header: {
                Text("数据安全与导出")
            } footer: {
                Text("已开启 iOS「文件」App 共享目录：每次课表或日程改动都会自动在「我的 iPhone -> 知时课表 -> Backups」保存最新快照，哪怕 7 天免费自签过期也能直接取出备份无损恢复。")
            }

            Section("关于知时课表") {
                LabeledContent("版本", value: "1.0.0 (iOS / iPadOS 17+)")
                LabeledContent("教务协议致谢", value: "Sibuxiangx/LoveACE (Apache-2.0)")
                LabeledContent("学习通DDL参考", value: "DanMo661/xuexitong-cli (MIT)")
            }
        }
        .navigationTitle("设置")
        .sheet(isPresented: $showChaoxingSheet) {
            ChaoxingHomeworkSyncSheet()
        }
    }
}

// MARK: - 1. 国产大模型 API 配置管理子页
struct LLMProvidersManagementView: View {
    @Environment(AppSettingsStore.self) private var settings
    @State private var editingConfig: LLMProviderConfig?
    @State private var showCreateSheet = false

    var body: some View {
        List {
            Section("已配置的模型渠道（点击切换当前默认模型）") {
                ForEach(settings.providers) { provider in
                    let isActive = settings.activeProvider?.id == provider.id
                    let hasKey = KeychainHelper.hasAPIKey(for: provider.id)

                    HStack {
                        Button {
                            settings.activeProviderId = provider.id
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isActive ? Color.accentColor : .secondary)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(provider.name)
                                            .font(.subheadline.bold())
                                            .foregroundStyle(.primary)
                                        Text(hasKey ? "已填 Key" : "未填 Key")
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(hasKey ? Color.green.opacity(0.16) : Color.orange.opacity(0.16), in: Capsule())
                                            .foregroundStyle(hasKey ? .green : .orange)
                                    }
                                    Text("\(provider.modelId.isEmpty ? "未填模型名" : provider.modelId) · \(provider.baseURL)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Button("配置") {
                            editingConfig = provider
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .swipeActions {
                        if settings.providers.count > 1 {
                            Button("删除", role: .destructive) {
                                settings.deleteProvider(id: provider.id)
                            }
                        }
                    }
                }
            }

            Section("快速添加国产厂商预设") {
                ForEach(DomesticVendorPreset.allCases) { vendor in
                    Button {
                        editingConfig = LLMProviderConfig(vendor: vendor)
                    } label: {
                        HStack {
                            Text(vendor.displayName)
                            Spacer()
                            Image(systemName: "plus.circle")
                        }
                    }
                }
            }
        }
        .navigationTitle("国产大模型 API")
        .sheet(item: $editingConfig) { cfg in
            EditLLMProviderSheet(initialConfig: cfg)
        }
    }
}

struct EditLLMProviderSheet: View {
    @Environment(AppSettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var config: LLMProviderConfig
    @State private var apiKeyInput: String = ""
    @State private var fetchedModels: [String] = []
    @State private var isFetchingModels = false
    @State private var statusMessage: String?

    init(initialConfig: LLMProviderConfig) {
        _config = State(initialValue: initialConfig)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("厂商与接口地址") {
                    Picker("厂商预设", selection: $config.vendor) {
                        ForEach(DomesticVendorPreset.allCases) { v in
                            Text(v.displayName).tag(v)
                        }
                    }
                    .onChange(of: config.vendor) { _, newVendor in
                        config.name = newVendor.displayName
                        config.baseURL = newVendor.defaultBaseURL
                        if !newVendor.defaultModelId.isEmpty {
                            config.modelId = newVendor.defaultModelId
                        }
                    }

                    TextField("配置显示名称", text: $config.name)
                    TextField("Base URL", text: $config.baseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Text(config.vendor.configurationTip)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section("API Key（加密存入系统 Keychain）") {
                    SecureField("粘贴该平台的 API Key (sk-...)", text: $apiKeyInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section("模型选择与连通性测试") {
                    TextField("模型 ID（或豆包 ep-xxxx 接入点）", text: $config.modelId)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    if !config.vendor.recommendedModels.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(config.vendor.recommendedModels, id: \.self) { m in
                                    Button(m) {
                                        config.modelId = m
                                    }
                                    .font(.caption2)
                                    .buttonStyle(.bordered)
                                    .tint(config.modelId == m ? .accentColor : .secondary)
                                }
                            }
                        }
                    }

                    Button {
                        Task { await loadRemoteModels() }
                    } label: {
                        HStack {
                            if isFetchingModels { ProgressView().padding(.trailing, 6) }
                            Label("一键从接口拉取可用模型列表 / 测试连接", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    .disabled(isFetchingModels || apiKeyInput.trimmingCharacters(in: .whitespaces).isEmpty)

                    if !fetchedModels.isEmpty {
                        Picker("从拉取到的模型中选择", selection: $config.modelId) {
                            if !config.modelId.isEmpty && !fetchedModels.contains(config.modelId) {
                                Text(config.modelId).tag(config.modelId)
                            }
                            ForEach(fetchedModels, id: \.self) { m in
                                Text(m).tag(m)
                            }
                        }
                    }

                    if let msg = statusMessage {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(msg.contains("成功") ? .green : .orange)
                    }
                }

                Section("高级生成参数") {
                    HStack {
                        Text("采样温度 (\(String(format: "%.1f", config.temperature)))")
                        Slider(value: $config.temperature, in: 0.0...1.2, step: 0.1)
                    }
                    TextField("附加个性化 System Prompt（选填）", text: $config.customSystemPrompt, axis: .vertical)
                        .lineLimit(2...5)
                }
            }
            .navigationTitle("配置模型渠道")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                apiKeyInput = KeychainHelper.readAPIKey(for: config.id) ?? ""
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存并启用") {
                        KeychainHelper.saveAPIKey(apiKeyInput, for: config.id)
                        settings.upsertProvider(config)
                        settings.activeProviderId = config.id
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
        }
    }

    private func loadRemoteModels() async {
        isFetchingModels = true
        statusMessage = nil
        do {
            let list = try await DomesticLLMClient.shared.fetchAvailableModels(
                config: config,
                apiKeyOverride: apiKeyInput
            )
            fetchedModels = list
            if config.modelId.isEmpty, let first = list.first {
                config.modelId = first
            }
            statusMessage = "连接成功！共获取到 \(list.count) 个模型。"
        } catch {
            statusMessage = error.localizedDescription
        }
        isFetchingModels = false
    }
}

// MARK: - 2. 个人校园身份画像编辑页
struct CampusProfileEditorView: View {
    @Environment(AppSettingsStore.self) private var settings

    var body: some View {
        @Bindable var store = settings

        Form {
            Section {
                Toggle("在 AI 对话与“读懂通知”中启用画像", isOn: $store.campusProfile.isEnabled)
            } footer: {
                Text("开启后，AI 解析全校红头文件或包含十几个学院的 Excel 表格时，会自动过滤无关内容，直接提取属于你的截止日期与待办。")
            }

            Section("校园身份字段（选填需要的项即可）") {
                TextField("学校（如：安徽财经大学）", text: $store.campusProfile.university)
                TextField("学院（如：金融学院 / 统计与应用数学学院）", text: $store.campusProfile.college)
                TextField("专业（如：金融工程）", text: $store.campusProfile.major)
                TextField("年级（如：2025级）", text: $store.campusProfile.grade)
                TextField("班级（如：25金工1班）", text: $store.campusProfile.className)
                TextField("所在校区（如：龙湖东校区 / 龙湖西校区）", text: $store.campusProfile.campus)
                TextField("身份标签（如：共青团员、班长、住宿生、拟申报奖学金）", text: $store.campusProfile.identityTags, axis: .vertical)
                    .lineLimit(2...4)
            }
        }
        .navigationTitle("我的校园身份画像")
    }
}

// MARK: - 3. 学期管理与每节课起止时间自定义页
struct SemesterAndPeriodsConfigView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var semesters: [Semester]
    @State private var showNewSemesterAlert = false
    @State private var newSemesterName = ""

    private var currentSemester: Semester? {
        semesters.first(where: \.isCurrent) ?? semesters.first
    }

    var body: some View {
        Form {
            Section("多学期切换") {
                ForEach(semesters) { sem in
                    HStack {
                        Button {
                            for s in semesters { s.isCurrent = (s.id == sem.id) }
                            try? modelContext.save()
                        } label: {
                            HStack {
                                Image(systemName: sem.isCurrent ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(sem.isCurrent ? Color.accentColor : .secondary)
                                Text(sem.name)
                                    .foregroundStyle(.primary)
                                Text("(\(sem.courses.count)门课)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                    .swipeActions {
                        if semesters.count > 1 {
                            Button("删除", role: .destructive) {
                                modelContext.delete(sem)
                                if let first = semesters.first(where: { $0.id != sem.id }) {
                                    first.isCurrent = true
                                }
                                try? modelContext.save()
                            }
                        }
                    }
                }

                Button {
                    newSemesterName = "2026-2027学年第二学期"
                    showNewSemesterAlert = true
                } label: {
                    Label("新建空白学期", systemImage: "plus.circle")
                }
            }

            if let sem = currentSemester {
                CurrentSemesterDetailSection(semester: sem)
            }
        }
        .navigationTitle("学期与作息时间")
        .alert("新建学期", isPresented: $showNewSemesterAlert) {
            TextField("学期名称", text: $newSemesterName)
            Button("取消", role: .cancel) {}
            Button("创建并设为当前") {
                for s in semesters { s.isCurrent = false }
                let created = Semester(
                    name: newSemesterName.isEmpty ? "新学期" : newSemesterName,
                    firstWeekMonday: Calendar.mondayFirst.mondayOfWeek(for: Date()),
                    totalWeeks: 18,
                    isCurrent: true
                )
                modelContext.insert(created)
                try? modelContext.save()
            }
        }
    }
}

private struct CurrentSemesterDetailSection: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var semester: Semester

    var body: some View {
        Section("当前学期校历校准") {
            TextField("当前学期名称", text: $semester.name)
            DatePicker(
                "第 1 周周一日期",
                selection: Binding(
                    get: { semester.firstWeekMonday },
                    set: {
                        semester.firstWeekMonday = Calendar.mondayFirst.mondayOfWeek(for: $0)
                        try? modelContext.save()
                    }
                ),
                displayedComponents: .date
            )
            Stepper("总教学周数：\(semester.totalWeeks) 周", value: $semester.totalWeeks, in: 10...28)
        }

        Section("一键套用作息模板") {
            Button("套用安徽财经大学官方 10 节作息（45分钟/节，第3节10:10起）") {
                semester.periodSlots = PeriodSlot.aufeOfficialSlots()
                try? modelContext.save()
            }
            Button("套用通用高校 12 节作息模板") {
                semester.periodSlots = PeriodSlot.general12Slots()
                try? modelContext.save()
            }
        }

        Section("每日各节上下课时间明细") {
            let slots = semester.periodSlots
            ForEach(slots) { slot in
                NavigationLink {
                    SinglePeriodSlotEditor(semester: semester, slotNumber: slot.number)
                } label: {
                    HStack {
                        Text("第 \(slot.number) 节")
                            .font(.subheadline.bold())
                        Spacer()
                        Text("\(slot.startTimeText) - \(slot.endTimeText)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private struct SinglePeriodSlotEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var semester: Semester
    let slotNumber: Int

    @State private var startDate = Date()
    @State private var endDate = Date()

    var body: some View {
        Form {
            DatePicker("上课时间", selection: $startDate, displayedComponents: .hourAndMinute)
            DatePicker("下课时间", selection: $endDate, displayedComponents: .hourAndMinute)
        }
        .navigationTitle("编辑第 \(slotNumber) 节时间")
        .onAppear {
            if let s = semester.periodSlots.first(where: { $0.number == slotNumber }) {
                startDate = s.startDate(on: Date())
                endDate = s.endDate(on: Date())
            }
        }
        .onChange(of: startDate) { _, _ in saveBack() }
        .onChange(of: endDate) { _, _ in saveBack() }
    }

    private func saveBack() {
        let cal = Calendar.mondayFirst
        var all = semester.periodSlots
        if let idx = all.firstIndex(where: { $0.number == slotNumber }) {
            all[idx].startHour = cal.component(.hour, from: startDate)
            all[idx].startMinute = cal.component(.minute, from: startDate)
            all[idx].endHour = cal.component(.hour, from: endDate)
            all[idx].endMinute = cal.component(.minute, from: endDate)
            semester.periodSlots = all
            try? modelContext.save()
        }
    }
}

// MARK: - 4. 主题、色盘与壁纸毛玻璃定制页
struct AppearanceCustomizationView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettingsStore.self) private var settings

    let currentSemester: Semester?
    @State private var pickedPhotoItem: PhotosPickerItem?

    var body: some View {
        @Bindable var store = settings

        Form {
            Section("深浅色外观") {
                Picker("外观模式", selection: $store.appearance.themeMode) {
                    ForEach(ThemeModePreference.allCases) { m in
                        Text(m.displayName).tag(m)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("课程配色方案") {
                Picker("预设色盘", selection: $store.appearance.paletteStyle) {
                    ForEach(CoursePaletteStyle.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }

                HStack(spacing: 8) {
                    ForEach(settings.appearance.paletteStyle.hexColors.prefix(8), id: \.self) { hex in
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 24, height: 24)
                    }
                }

                if let sem = currentSemester, !sem.courses.isEmpty {
                    Button("按当前色盘一键刷新现有 \(sem.courses.count) 门课程颜色") {
                        for (idx, course) in sem.courses.enumerated() {
                            course.colorHex = settings.appearance.paletteStyle.colorHex(at: idx)
                        }
                        try? modelContext.save()
                    }
                }
            }

            Section("自定义课表背景图与毛玻璃效果") {
                PhotosPicker(selection: $pickedPhotoItem, matching: .images) {
                    Label("从相册选择课表背景图片", systemImage: "photo.on.rectangle.angled")
                }
                .onChange(of: pickedPhotoItem) { _, newItem in
                    guard let newItem else { return }
                    Task {
                        if let data = try? await newItem.loadTransferable(type: Data.self),
                           let img = UIImage(data: data),
                           let jpg = img.jpegData(compressionQuality: 0.82) {
                            let fileName = "wallpaper_\(Int(Date().timeIntervalSince1970)).jpg"
                            let dest = AppSettingsStore.wallpapersDirectory.appendingPathComponent(fileName)
                            if let old = settings.wallpaperFileURL {
                                try? FileManager.default.removeItem(at: old)
                            }
                            try? jpg.write(to: dest, options: .atomic)
                            await MainActor.run {
                                settings.appearance.wallpaperFilename = fileName
                            }
                        }
                    }
                }

                if settings.wallpaperFileURL != nil {
                    Button("移除当前自定义背景图", role: .destructive) {
                        if let old = settings.wallpaperFileURL {
                            try? FileManager.default.removeItem(at: old)
                        }
                        settings.appearance.wallpaperFilename = nil
                    }
                }

                VStack(alignment: .leading) {
                    Text("背景毛玻璃模糊度：\(Int(settings.appearance.wallpaperBlur))")
                        .font(.caption)
                    Slider(value: $store.appearance.wallpaperBlur, in: 0...20, step: 1)
                }

                VStack(alignment: .leading) {
                    Text("课程卡片不透明度：\(Int(settings.appearance.cardOpacity * 100))%")
                        .font(.caption)
                    Slider(value: $store.appearance.cardOpacity, in: 0.55...1.0, step: 0.03)
                }
            }
        }
        .navigationTitle("外观与壁纸定制")
    }
}

// MARK: - 5. 防过期自动快照、手动全量备份与 .ics 导出页
struct ExportTextFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .calendarEvent, .plainText] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct BackupAndRestoreSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettingsStore.self) private var settings

    @Query private var semesters: [Semester]
    @Query private var allEvents: [CalendarEvent]
    @Query private var allExams: [ExamCountdown]

    @State private var includeAPIKeysOnExport = false
    @State private var restoreMode: BackupRestoreMode = .merge
    @State private var exportDoc: ExportTextFileDocument?
    @State private var exportContentType: UTType = .json
    @State private var exportFilename: String = "ChronoCampus_Backup.json"
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var statusBanner: String?

    private var currentSemester: Semester? {
        semesters.first(where: \.isCurrent) ?? semesters.first
    }

    var body: some View {
        let localSnapshots = BackupSnapshotService.shared.listLocalSnapshotFiles()

        Form {
            if let banner = statusBanner {
                Section {
                    Text(banner)
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }

            Section {
                Button("立即在「文件」App 目录生成一份最新快照") {
                    BackupSnapshotService.shared.writeAutoSnapshot(context: modelContext, settings: settings)
                    statusBanner = "已更新最新快照至「我的 iPhone -> 知时课表 -> Backups」！"
                }

                ForEach(localSnapshots, id: \.path) { fileURL in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(fileURL.lastPathComponent)
                                .font(.caption.bold())
                            Text("点击右侧即可从该本地快照恢复")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("恢复") {
                            if let data = try? Data(contentsOf: fileURL) {
                                try? BackupSnapshotService.shared.restoreArchive(
                                    from: data,
                                    into: modelContext,
                                    settings: settings,
                                    mode: restoreMode
                                )
                                statusBanner = "已从《\(fileURL.lastPathComponent)》成功恢复数据！"
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            } header: {
                Text("系统「文件」App 自动快照 (\(localSnapshots.count))")
            } footer: {
                Text("免费自签满 7 天未续签导致无法打开 App 时，你依然可以在 iOS「文件 -> 我的 iPhone -> 知时课表 -> Backups」里把上面的 JSON 文件拷出来，重装后导入即可 100% 满血恢复。")
            }

            Section("手动全量 JSON 备份与恢复") {
                Toggle("导出备份时包含模型 API Key（谨慎分享）", isOn: $includeAPIKeysOnExport)

                Button {
                    if let data = try? BackupSnapshotService.shared.exportJSONData(
                        context: modelContext,
                        settings: settings,
                        includeProviders: true,
                        includePlainAPIKeys: includeAPIKeysOnExport
                    ) {
                        exportDoc = ExportTextFileDocument(data: data)
                        exportContentType = .json
                        exportFilename = "知时课表全量备份.json"
                        isExporting = true
                    }
                } label: {
                    Label("导出全量 JSON 备份到任意位置 / iCloud 云盘", systemImage: "square.and.arrow.up")
                }

                Picker("导入恢复策略", selection: $restoreMode) {
                    ForEach(BackupRestoreMode.allCases) { m in
                        Text(m.displayName).tag(m)
                    }
                }

                Button {
                    isImporting = true
                } label: {
                    Label("从外部 JSON 备份文件恢复数据", systemImage: "square.and.arrow.down.on.square")
                }
            }

            Section("标准日历 (.ics) 导出与分享") {
                Button {
                    let icsString = ICSAndCSVImportAdapter.exportToICS(
                        semester: currentSemester,
                        events: allEvents,
                        exams: allExams
                    )
                    if let data = icsString.data(using: .utf8) {
                        exportDoc = ExportTextFileDocument(data: data)
                        exportContentType = .calendarEvent
                        exportFilename = "\(currentSemester?.name ?? "知时课表").ics"
                        isExporting = true
                    }
                } label: {
                    Label("导出整学期课表与考试为标准 .ics 文件", systemImage: "calendar.badge.checkmark")
                }
            }
        }
        .navigationTitle("数据备份与导出")
        .fileExporter(
            isPresented: $isExporting,
            document: exportDoc,
            contentType: exportContentType,
            defaultFilename: exportFilename
        ) { result in
            if case .success = result {
                statusBanner = "文件《\(exportFilename)》已成功导出！"
            }
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.json, .plainText, .data],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    do {
                        try BackupSnapshotService.shared.restoreArchive(
                            from: data,
                            into: modelContext,
                            settings: settings,
                            mode: restoreMode
                        )
                        statusBanner = "外部备份恢复成功！"
                    } catch {
                        statusBanner = "恢复失败：\(error.localizedDescription)"
                    }
                }
            }
        }
    }
}
