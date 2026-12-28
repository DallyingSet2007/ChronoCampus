import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UIKit

// MARK: - 插件化导课中心（安财教务直连 + .ics/CSV 文件导入 + AI 智能文本导课 + 可视化预览校对页）
struct CourseImportHubView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @Query private var semesters: [Semester]

    @State private var selectedChannel: Int = 0 // 0 = 安财教务直连, 1 = 文件导课, 2 = AI文本导课

    // 安财教务直连状态
    @State private var studentId: String = AUFECredentialKeychain.savedStudentId
    @State private var password: String = AUFECredentialKeychain.loadPassword()
    @State private var rememberCredentials: Bool = true
    @State private var captchaImageData: Data?
    @State private var captchaInput: String = ""
    @State private var availableTerms: [AUFETermOption] = []
    @State private var selectedTerm: AUFETermOption?
    @State private var syncExamsWithSeats: Bool = true
    @State private var autoFillCampusProfile: Bool = true
    @State private var isPortalLoading: Bool = false
    @State private var portalStatusMessage: String?

    // 文件与 AI 导课状态
    @State private var showFilePicker = false
    @State private var rawPastedScheduleText: String = ""
    @State private var isAILoading = false
    @State private var errorAlertMessage: String?

    // 统一预览校对页数据包
    @State private var previewPayload: ImportedSchedulePayload?

    private var currentSemester: Semester? {
        semesters.first(where: \.isCurrent) ?? semesters.first
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("导课渠道", selection: $selectedChannel) {
                    Text("安财教务直连").tag(0)
                    Text("文件 (.ics/CSV)").tag(1)
                    Text("AI 文本导课").tag(2)
                }
                .pickerStyle(.segmented)
                .padding()

                if selectedChannel == 0 {
                    aufeDirectLoginForm
                } else if selectedChannel == 1 {
                    fileImportSection
                } else {
                    aiTextImportSection
                }
            }
            .navigationTitle("导入课程表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showFilePicker,
                allowedContentTypes: [.calendarEvent, .commaSeparatedText, .plainText, .data],
                allowsMultipleSelection: false
            ) { result in
                handleImportedFile(result)
            }
            .sheet(item: $previewPayload) { payload in
                ScheduleImportPreviewSheet(
                    initialPayload: payload,
                    currentSemester: currentSemester,
                    defaultSyncExams: syncExamsWithSeats,
                    defaultApplyProfile: autoFillCampusProfile
                ) {
                    previewPayload = nil
                    dismiss()
                }
            }
            .alert("导入提示", isPresented: Binding(
                get: { errorAlertMessage != nil },
                set: { if !$0 { errorAlertMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { errorAlertMessage = nil }
            } message: {
                Text(errorAlertMessage ?? "")
            }
        }
    }

    // MARK: - 渠道 1：安徽财经大学教务直连（免校园网 WebVPN + UAAP 统一认证）
    private var aufeDirectLoginForm: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "graduationcap.circle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("安徽财经大学教务直连")
                            .font(.headline)
                        Text("内置 WebVPN 与统一身份认证加密通道，校内校外网络均可一键拉取课表与考场座位号")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("统一身份认证登录") {
                TextField("学号", text: $studentId)
                    .keyboardType(.asciiCapable)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField("统一身份认证密码", text: $password)

                if let imgData = captchaImageData, let uiImg = UIImage(data: imgData) {
                    HStack(spacing: 12) {
                        TextField("输入右侧图形验证码", text: $captchaInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button {
                            Task { await refreshPortalCaptcha() }
                        } label: {
                            Image(uiImage: uiImg)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 96, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Toggle("在系统 Keychain 安全记住学号密码", isOn: $rememberCredentials)

                if let msg = portalStatusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Button {
                    Task { await performAUFELogin() }
                } label: {
                    HStack {
                        if isPortalLoading && availableTerms.isEmpty {
                            ProgressView().padding(.trailing, 6)
                        }
                        Text(availableTerms.isEmpty ? "登录教务并获取学期列表" : "重新登录刷新会话")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(isPortalLoading || studentId.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
            }

            if !availableTerms.isEmpty {
                Section("选择导入学期与同步项") {
                    Picker("目标学期", selection: $selectedTerm) {
                        ForEach(availableTerms) { term in
                            Text(term.isCurrent ? "\(term.termName)（当前）" : term.termName)
                                .tag(AUFETermOption?.some(term))
                        }
                    }

                    Toggle("同时同步教务考试安排与考场座位号", isOn: $syncExamsWithSeats)
                    Toggle("自动将专业与年级填入“我的校园画像”", isOn: $autoFillCampusProfile)

                    Button {
                        Task { await fetchSelectedTermSchedule() }
                    } label: {
                        HStack {
                            if isPortalLoading {
                                ProgressView().tint(.white).padding(.trailing, 6)
                            }
                            Label("拉取课表并进入可视化预览校对", systemImage: "arrow.down.doc.fill")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isPortalLoading || selectedTerm == nil)
                }
            }
        }
    }

    // MARK: - 渠道 2：标准 .ics 日历文件或 CSV 课表文件导入
    private var fileImportSection: some View {
        Form {
            Section("支持的文件格式") {
                Label("标准日历文件 (.ics) —— 兼容各类课程表与日历导出", systemImage: "calendar")
                Label("CSV / WakeUp 表格 (.csv) —— 表头含课程名称、星期、开始节数、结束节数、老师、地点、周数", systemImage: "tablecells")
            }

            Section {
                Button {
                    showFilePicker = true
                } label: {
                    Label("从系统「文件」选择 .ics 或 .csv 文件", systemImage: "folder.badge.plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 6)
                }
            }
        }
    }

    // MARK: - 渠道 3：AI 智能文本识别导课
    private var aiTextImportSection: some View {
        Form {
            Section("粘贴任意教务网页文字或课程清单") {
                TextEditor(text: $rawPastedScheduleText)
                    .frame(minHeight: 180)
                    .overlay(alignment: .topLeading) {
                        if rawPastedScheduleText.isEmpty {
                            Text("在此粘贴从教务网页、群通知或表格复制出来的任意课表文字，AI 将自动识别课程名、教师、星期、节次、教室与单双周……")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 4)
                                .allowsHitTesting(false)
                        }
                    }

                HStack {
                    Button("粘贴剪贴板") {
                        if let str = UIPasteboard.general.string {
                            rawPastedScheduleText = str
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    if let active = settings.activeProvider {
                        Text("当前模型：\(active.name)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                Button {
                    Task { await runAITextScheduleParse() }
                } label: {
                    HStack {
                        if isAILoading {
                            ProgressView().padding(.trailing, 6)
                        }
                        Label("调用国产大模型提取并预览校对", systemImage: "sparkles")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(isAILoading || rawPastedScheduleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - 导课操作执行逻辑

    private func performAUFELogin() async {
        isPortalLoading = true
        portalStatusMessage = nil
        let cleanId = studentId.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = captchaInput.trimmingCharacters(in: .whitespacesAndNewlines)

        let outcome = await AUFEPortalSession.shared.login(
            studentId: cleanId,
            password: password,
            captchaCode: captchaImageData != nil ? code : nil
        )

        switch outcome {
        case .authenticated(let terms):
            captchaImageData = nil
            captchaInput = ""
            availableTerms = terms
            selectedTerm = terms.first(where: \.isCurrent) ?? terms.first
            portalStatusMessage = "登录成功！已获取 \(terms.count) 个学期。"
            if rememberCredentials {
                AUFECredentialKeychain.save(studentId: cleanId, password: password)
            } else {
                AUFECredentialKeychain.clear()
            }

        case .captchaRequired(let img, let msg):
            captchaImageData = img
            captchaInput = ""
            portalStatusMessage = msg

        case .passwordChangeRequired(let guidance):
            errorAlertMessage = guidance

        case .cooldownActive(let secs):
            portalStatusMessage = "登录失败保护冷却中，请等待 \(secs) 秒后再试。"

        case .failed(let msg):
            portalStatusMessage = msg
        }
        isPortalLoading = false
    }

    private func refreshPortalCaptcha() async {
        let outcome = await AUFEPortalSession.shared.refreshCaptcha(studentId: studentId, password: password)
        if case .captchaRequired(let img, let msg) = outcome {
            captchaImageData = img
            portalStatusMessage = msg
        }
    }

    private func fetchSelectedTermSchedule() async {
        guard let term = selectedTerm else { return }
        isPortalLoading = true
        do {
            let payload = try await AUFEPortalSession.shared.fetchSchedulePayload(
                term: term,
                includeExams: syncExamsWithSeats
            )
            previewPayload = payload
        } catch {
            errorAlertMessage = error.localizedDescription
        }
        isPortalLoading = false
    }

    private func handleImportedFile(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let err):
            errorAlertMessage = err.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let ext = url.pathExtension.lowercased()
                if ext == "ics" {
                    previewPayload = try ICSAndCSVImportAdapter.parseICSData(
                        data,
                        slots: currentSemester?.periodSlots ?? PeriodSlot.defaultUniversitySlots()
                    )
                } else {
                    previewPayload = try ICSAndCSVImportAdapter.parseCSVData(data, fileName: url.lastPathComponent)
                }
            } catch {
                errorAlertMessage = error.localizedDescription
            }
        }
    }

    private func runAITextScheduleParse() async {
        guard let provider = settings.activeProvider else {
            errorAlertMessage = "请先在「设置 -> 国产大模型 API」配置模型与 API Key。"
            return
        }
        isAILoading = true
        do {
            let payload = try await AITextScheduleImporter.parseRawScheduleText(rawPastedScheduleText, using: provider)
            previewPayload = payload
        } catch {
            errorAlertMessage = error.localizedDescription
        }
        isAILoading = false
    }
}

// MARK: - 可视化预览校对与入库策略选择页
struct ScheduleImportPreviewSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var payload: ImportedSchedulePayload
    let currentSemester: Semester?
    @State private var commitMode: ScheduleImportCommitMode = .overwriteCurrentSemester
    @State private var semesterName: String
    @State private var firstWeekMonday: Date
    @State private var totalWeeks: Int
    @State private var importExams: Bool
    @State private var applyProfile: Bool
    let onCommitted: () -> Void

    init(
        initialPayload: ImportedSchedulePayload,
        currentSemester: Semester?,
        defaultSyncExams: Bool,
        defaultApplyProfile: Bool,
        onCommitted: @escaping () -> Void
    ) {
        _payload = State(initialValue: initialPayload)
        self.currentSemester = currentSemester
        _semesterName = State(initialValue: initialPayload.semesterName ?? currentSemester?.name ?? "2026-2027学年第一学期")
        _firstWeekMonday = State(initialValue: initialPayload.firstWeekMonday ?? currentSemester?.firstWeekMonday ?? Calendar.mondayFirst.mondayOfWeek(for: Date()))
        _totalWeeks = State(initialValue: initialPayload.totalWeeks ?? currentSemester?.totalWeeks ?? 18)
        _importExams = State(initialValue: defaultSyncExams && !initialPayload.exams.isEmpty)
        _applyProfile = State(initialValue: defaultApplyProfile)
        self.onCommitted = onCommitted
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("入库方式与学期参数") {
                    LabeledContent("数据来源", value: payload.sourceName)
                    Picker("入库策略", selection: $commitMode) {
                        ForEach(ScheduleImportCommitMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    TextField("学期名称", text: $semesterName)
                    DatePicker("第一周周一日期", selection: $firstWeekMonday, displayedComponents: .date)
                    Stepper("学期总周数：\(totalWeeks) 周", value: $totalWeeks, in: 10...26)
                }

                if let major = payload.detectedMajor {
                    Section("检测到的个人校园画像") {
                        Toggle("自动填入：\(payload.detectedUniversity ?? "") · \(payload.detectedGrade ?? "")级 · \(major)", isOn: $applyProfile)
                    }
                }

                Section("识别到的课程时段（共 \(payload.courses.filter(\.isSelected).count) / \(payload.courses.count) 条已勾选）") {
                    ForEach($payload.courses) { $draft in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Button {
                                    draft.isSelected.toggle()
                                } label: {
                                    Image(systemName: draft.isSelected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(draft.isSelected ? Color.accentColor : .secondary)
                                }
                                .buttonStyle(.plain)

                                TextField("课程名称", text: $draft.courseName)
                                    .font(.subheadline.bold())
                            }

                            HStack {
                                Text("\(CourseMeeting.weekdayName(draft.weekday)) 第\(draft.startPeriod)-\(draft.endPeriod)节 · \(CourseMeeting.formatWeeksSummary(draft.weeks))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                TextField("教室", text: $draft.location)
                                    .font(.caption)
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                    }
                }

                if !payload.exams.isEmpty {
                    Section("同步识别到的考试安排（共 \(payload.exams.count) 场）") {
                        Toggle("一并导入至「考试 / 倒数日」", isOn: $importExams)
                        if importExams {
                            ForEach($payload.exams) { $ex in
                                HStack {
                                    Image(systemName: ex.isSelected ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(ex.isSelected ? Color.accentColor : .secondary)
                                        .onTapGesture { ex.isSelected.toggle() }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(ex.courseName)（\(ex.examType)）")
                                            .font(.subheadline.bold())
                                        Text("\(ex.examDateText) \(ex.examTimeText) · \(ex.location) \(ex.seatNumber.isEmpty ? "" : "座位 \(ex.seatNumber)")")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("导课预览与校对")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回修改") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认导入") {
                        payload.semesterName = semesterName
                        payload.firstWeekMonday = firstWeekMonday
                        payload.totalWeeks = totalWeeks
                        _ = try? ScheduleImportCommitter.commit(
                            payload: payload,
                            into: modelContext,
                            currentSemester: currentSemester,
                            mode: commitMode,
                            importExams: importExams,
                            applyDetectedProfile: applyProfile,
                            settings: settings
                        )
                        onCommitted()
                    }
                    .fontWeight(.bold)
                }
            }
        }
    }
}
