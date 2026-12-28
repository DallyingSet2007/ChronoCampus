import SwiftUI
import SwiftData

// MARK: - 超星学习通作业截止同步弹窗（含显式知情同意/拒绝门禁 + 课程范围控制 + 预览入库 + 一键停用擦除）
struct ChaoxingHomeworkSyncSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @Query private var semesters: [Semester]

    @State private var phone: String = ChaoxingCredentialVault.savedPhone
    @State private var password: String = ChaoxingCredentialVault.loadPassword()
    @State private var rememberInKeychain: Bool = true

    @State private var enrolledCourses: [ChaoxingCourseItem] = []
    @State private var scannedDrafts: [ChaoxingHomeworkDraft] = []
    @State private var isLoading: Bool = false
    @State private var progressText: String = ""
    @State private var feedbackMessage: String?
    @State private var isErrorFeedback: Bool = false

    private var currentSemester: Semester? {
        semesters.first(where: \.isCurrent) ?? semesters.first
    }

    private var currentSemesterCourseNames: Set<String> {
        Set((currentSemester?.courses ?? []).map(\.name))
    }

    var body: some View {
        NavigationStack {
            Group {
                if !settings.chaoxing.isEnabled {
                    consentAndRefusalGateView
                } else {
                    activeSyncWorkbenchView
                }
            }
            .navigationTitle("学习通作业截止同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    // MARK: - 第一层：知情同意与拒绝权门禁页（未开启前零网络请求）
    private var consentAndRefusalGateView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                        .font(.system(size: 38))
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("可选实验功能 · 账号安全知情确认")
                            .font(.headline)
                        Text("未获你明确同意前，本应用绝不会向超星学习通发送任何网络请求。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))

                VStack(alignment: .leading, spacing: 12) {
                    Label("功能作用与只读边界", systemImage: "checkmark.seal.fill")
                        .font(.subheadline.bold())
                        .foregroundStyle(.green)

                    Text("• 仅以只读方式读取你的学习通**课程名称、未交作业标题、提交状态与截止时间（DDL）**，并同步进本地待办清单。\n• **绝不包含**刷视频、自动答题、代签到等任何修改学习通数据的违规行为。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Divider()

                    Label("内置防风控与防封号保护机制", systemImage: "lock.shield.fill")
                        .font(.subheadline.bold())
                        .foregroundStyle(Color.accentColor)

                    Text("• **零后台轮询**：仅在你手动点击同步按钮时发起请求，内置冷却间隔。\n• **最小范围扫描**：默认只匹配并勾选你「本学期课表」里的活跃课程，不扫历史旧课。\n• **Cookie 复用与风控熔断**：复用登录会话避免频繁重登；一旦检测到 HTTP 403/429 或人机验证提示立即熔断停机，绝不自动重试。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Divider()

                    Label("潜在风险提示与你的拒绝权", systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.bold())
                        .foregroundStyle(.orange)

                    Text("由于超星学习通并未提供官方开放接口，任何第三方网页会话读取工具均存在触发平台人机验证或风控限制的潜在可能。你完全可以选择拒绝此功能，仅用手动录入或 AI 通知解读管理作业。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))

                VStack(spacing: 12) {
                    Button {
                        // 用户行使拒绝权：彻底保持关闭、擦除任何残留并在待办页隐藏快捷提示
                        settings.chaoxing.isEnabled = false
                        settings.chaoxing.hasExplicitlyDeclined = true
                        Task { await ChaoxingHomeworkClient.shared.disconnectAndPurge() }
                        dismiss()
                    } label: {
                        Label("拒绝使用此功能（保持关闭并隐藏快捷入口）", systemImage: "hand.raised.fill")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                    .tint(.secondary)

                    Button {
                        settings.chaoxing.isEnabled = true
                        settings.chaoxing.hasExplicitlyDeclined = false
                    } label: {
                        Label("我已知晓风险，自愿开启只读作业同步", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding()
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    // MARK: - 第二层：已授权后的只读作业同步工作台
    private var activeSyncWorkbenchView: some View {
        @Bindable var store = settings

        return Form {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("学习通只读同步已开启")
                            .font(.subheadline.bold())
                        Text("随时可点击右侧按钮停用并擦除本机密码与 Cookie")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("停用并擦除", role: .destructive) {
                        disableAndPurge()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            Section("第一步：学习通账号与防风控范围") {
                TextField("学习通绑定手机号", text: $phone)
                    .keyboardType(.phonePad)
                SecureField("学习通密码", text: $password)

                Toggle("在系统 Keychain 安全保存密码与会话 Cookie", isOn: $rememberInKeychain)
                Toggle("默认仅勾选与本学期课表同名的课程（强烈建议）", isOn: $store.chaoxing.onlyScanCurrentSemesterCourses)
                Toggle("学习通上已交的作业自动在本地待办打勾完成", isOn: $store.chaoxing.autoCompleteSubmittedTasks)

                Button {
                    Task { await loginAndLoadCourses() }
                } label: {
                    HStack {
                        if isLoading && enrolledCourses.isEmpty {
                            ProgressView().padding(.trailing, 6)
                        }
                        Text(enrolledCourses.isEmpty ? "登录并读取课程列表" : "刷新课程列表")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(isLoading || phone.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
            }

            if let msg = feedbackMessage {
                Section {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(isErrorFeedback ? .red : .green)
                }
            }

            if !enrolledCourses.isEmpty {
                let selectedCount = enrolledCourses.filter(\.isSelected).count
                Section("第二步：勾选要检查作业的课程（已选 \(selectedCount) 门，越少越安全）") {
                    HStack {
                        Button("仅选本学期课表课程") {
                            for idx in enrolledCourses.indices {
                                let name = enrolledCourses[idx].name
                                enrolledCourses[idx].isSelected = currentSemesterCourseNames.contains {
                                    name.localizedCaseInsensitiveContains($0) || $0.localizedCaseInsensitiveContains(name)
                                }
                            }
                        }
                        Spacer()
                        Button("全不选") {
                            for idx in enrolledCourses.indices { enrolledCourses[idx].isSelected = false }
                        }
                    }
                    .font(.caption)

                    ForEach($enrolledCourses) { $course in
                        HStack {
                            Button {
                                course.isSelected.toggle()
                            } label: {
                                Image(systemName: course.isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(course.isSelected ? Color.accentColor : .secondary)
                            }
                            .buttonStyle(.plain)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(course.name)
                                    .font(.subheadline)
                                if !course.teacher.isEmpty {
                                    Text(course.teacher)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    Button {
                        Task { await scanDeadlines() }
                    } label: {
                        HStack {
                            if isLoading {
                                ProgressView().tint(.white).padding(.trailing, 6)
                            }
                            Text(isLoading ? progressText : "按需扫描这 \(selectedCount) 门课的作业截止时间")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isLoading || selectedCount == 0)
                }
            }

            if !scannedDrafts.isEmpty {
                let pendingSelected = scannedDrafts.filter { $0.isPending && $0.isSelected }.count
                Section("第三步：预览并导入待办 DDL（未交已选 \(pendingSelected) 项）") {
                    ForEach($scannedDrafts) { $draft in
                        HStack(alignment: .top, spacing: 10) {
                            if draft.isPending {
                                Button {
                                    draft.isSelected.toggle()
                                } label: {
                                    Image(systemName: draft.isSelected ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(draft.isSelected ? Color.accentColor : .secondary)
                                }
                                .buttonStyle(.plain)
                            } else {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundStyle(.green)
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text("【\(draft.courseName)】\(draft.title)")
                                    .font(.subheadline.weight(.medium))
                                HStack(spacing: 8) {
                                    Text(draft.statusText)
                                        .foregroundStyle(draft.isPending ? .orange : .green)
                                    if let rawDL = draft.rawDeadlineText {
                                        Text("截止：\(rawDL)")
                                            .foregroundStyle(.secondary)
                                    } else if draft.isPending {
                                        Text("无明确截止时间")
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .font(.caption)
                            }
                        }
                    }

                    Button {
                        commitToLocalTodos()
                    } label: {
                        Label("确认同步至本地「待办与 DDL」", systemImage: "tray.and.arrow.down.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    // MARK: - 交互动作

    private func disableAndPurge() {
        settings.chaoxing.isEnabled = false
        enrolledCourses = []
        scannedDrafts = []
        phone = ""
        password = ""
        Task {
            await ChaoxingHomeworkClient.shared.disconnectAndPurge()
        }
    }

    private func loginAndLoadCourses() async {
        isLoading = true
        feedbackMessage = nil
        do {
            try await ChaoxingHomeworkClient.shared.ensureAuthenticated(
                phone: phone,
                password: password,
                isEnabled: settings.chaoxing.isEnabled
            )
            if rememberInKeychain {
                ChaoxingCredentialVault.saveCredentials(phone: phone.trimmingCharacters(in: .whitespaces), password: password)
            }
            let list = try await ChaoxingHomeworkClient.shared.fetchEnrolledCourses(
                matchingSemesterCourseNames: currentSemesterCourseNames,
                onlySelectMatched: settings.chaoxing.onlyScanCurrentSemesterCourses,
                isEnabled: settings.chaoxing.isEnabled
            )
            enrolledCourses = list
            isErrorFeedback = false
            feedbackMessage = "成功读取 \(list.count) 门课程，已自动为你优先勾选本学期匹配的 \(list.filter(\.isSelected).count) 门课程。"
        } catch {
            isErrorFeedback = true
            feedbackMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func scanDeadlines() async {
        isLoading = true
        feedbackMessage = nil
        progressText = "准备读取作业…"
        do {
            let drafts = try await ChaoxingHomeworkClient.shared.scanHomeworkDeadlines(
                for: enrolledCourses,
                isEnabled: settings.chaoxing.isEnabled
            ) { msg in
                await MainActor.run { progressText = msg }
            }
            scannedDrafts = drafts
            let pendingCount = drafts.filter(\.isPending).count
            isErrorFeedback = false
            feedbackMessage = "扫描完成！共发现 \(pendingCount) 项待交作业（另有 \(drafts.count - pendingCount) 项已交）。"
        } catch {
            isErrorFeedback = true
            feedbackMessage = error.localizedDescription
        }
        isLoading = false
        progressText = ""
    }

    private func commitToLocalTodos() {
        do {
            let stats = try ChaoxingHomeworkClient.commitHomeworkDrafts(
                scannedDrafts,
                into: modelContext,
                currentSemester: currentSemester,
                settings: settings
            )
            isErrorFeedback = false
            feedbackMessage = "同步成功：新增 \(stats.inserted) 项待办，更新 \(stats.updated) 项截止时间，自动勾完已交作业 \(stats.autoCompleted) 项！"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                dismiss()
            }
        } catch {
            isErrorFeedback = true
            feedbackMessage = "写入本地数据库失败：\(error.localizedDescription)"
        }
    }
}
