import SwiftUI
import SwiftData
import UniformTypeIdentifiers

// MARK: - 板块四：「AI 助手」多会话对话窗（兼容独立大屏页、iPhone 半屏透视抽屉与 iPad 右侧常驻分栏）
struct AIChatContainerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettingsStore.self) private var settings
    @Environment(AppUICoordinator.self) private var coordinator

    @Query private var semesters: [Semester]
    @Query(sort: \ChatSession.updatedAt, order: .reverse) private var sessions: [ChatSession]

    let isCompactDrawer: Bool

    @State private var activeSession: ChatSession?
    @State private var inputText: String = ""
    @State private var attachedDoc: LocalDocumentExtractor.ExtractedDocument?
    @State private var showAttachmentPicker = false
    @State private var showSessionHistorySheet = false

    // 流式输出实时状态
    @State private var isStreaming = false
    @State private var streamingContent = ""
    @State private var streamingReasoning = ""
    @State private var streamingTask: Task<Void, Never>?
    @State private var errorBannerText: String?

    private var currentSemester: Semester? {
        semesters.first(where: \.isCurrent) ?? semesters.first
    }

    private var sortedMessages: [ChatMessage] {
        (activeSession?.messages ?? []).sorted { $0.createdAt < $1.createdAt }
    }

    var body: some View {
        VStack(spacing: 0) {
            topProviderAndSessionBar

            Divider()

            if let err = errorBannerText {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(err)
                        .font(.caption)
                    Spacer()
                    Button("配置 API") {
                        coordinator.isAICompanionPresented = false
                        coordinator.selectedTab = .settings
                    }
                    .font(.caption.bold())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.12))
            }

            messagesScrollList

            Divider()

            composerBar
        }
        .navigationTitle(isCompactDrawer ? "AI 排程助手" : (activeSession?.title ?? "AI 助手"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            ensureActiveSession()
            consumePendingNoticeIfNeeded()
        }
        .onChange(of: coordinator.pendingNoticeSubmission?.id) { _, _ in
            consumePendingNoticeIfNeeded()
        }
        .fileImporter(
            isPresented: $showAttachmentPicker,
            allowedContentTypes: [.pdf, .plainText, .commaSeparatedText, .data, .item],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                Task {
                    do {
                        attachedDoc = try await LocalDocumentExtractor.extract(from: url)
                    } catch {
                        errorBannerText = error.localizedDescription
                    }
                }
            }
        }
        .sheet(isPresented: $showSessionHistorySheet) {
            ChatSessionHistorySheet(
                sessions: sessions,
                activeSession: $activeSession,
                onCreateNew: { createNewSession(title: "新对话", isNotice: false) }
            )
        }
    }

    // MARK: - 顶部国产模型切换与历史会话控制栏
    private var topProviderAndSessionBar: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(settings.providers) { p in
                    Button {
                        settings.activeProviderId = p.id
                    } label: {
                        HStack {
                            Text("\(p.name) (\(p.modelId))")
                            if settings.activeProvider?.id == p.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "cpu")
                        .font(.caption)
                    Text(settings.activeProvider.map { "\($0.name)" } ?? "选择国产模型")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(uiColor: .secondarySystemFill), in: Capsule())
            }

            Button {
                coordinator.openNoticeDecoder()
            } label: {
                Label("读懂通知", systemImage: "doc.text.magnifyingglass")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                createNewSession(title: "新对话", isNotice: false)
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.subheadline)
            }

            Button {
                showSessionHistorySheet = true
            } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.subheadline)
            }

            if isCompactDrawer {
                Button {
                    coordinator.isAICompanionPresented = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - 消息流列表（含折叠思维链、白话通知报告卡、交互式预览确认卡片）
    private var messagesScrollList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    if sortedMessages.isEmpty && !isStreaming {
                        emptyWelcomeGuide
                    }

                    ForEach(sortedMessages) { msg in
                        ChatMessageBubbleView(
                            message: msg,
                            currentSemester: currentSemester
                        )
                        .id(msg.id)
                    }

                    if isStreaming {
                        StreamingAssistantBubble(
                            reasoning: streamingReasoning,
                            rawContent: streamingContent
                        )
                        .id("streaming-bottom")
                    }
                }
                .padding(12)
            }
            .onChange(of: streamingContent) { _, _ in
                proxy.scrollTo("streaming-bottom", anchor: .bottom)
            }
            .onChange(of: sortedMessages.count) { _, _ in
                if let lastId = sortedMessages.last?.id {
                    withAnimation { proxy.scrollTo(lastId, anchor: .bottom) }
                }
            }
        }
    }

    private var emptyWelcomeGuide: some View {
        VStack(spacing: 14) {
            Image(systemName: "sparkles.rectangle.stack.fill")
                .font(.system(size: 36))
                .foregroundStyle(Color.accentColor)
                .padding(.top, 20)

            Text("你好！我是你的校园日程 AI 助手")
                .font(.headline)

            Text("我已实时连接你的课表、日程、待办与校园身份画像。所有增删改操作都会先生成“预览确认卡片”，经你点确认后才写入日程库。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)

            VStack(spacing: 8) {
                quickSuggestionButton("📄 一键读懂学校垃圾话通知 / PDF / Excel") {
                    coordinator.openNoticeDecoder()
                }
                quickSuggestionButton("🕒 帮我看看今天和明天有哪些整块空闲时间？") {
                    sendUserMessage("帮我看看今天和明天有哪些整块空闲时间，顺便给我安排两个 90 分钟的期末复习日程。")
                }
                quickSuggestionButton("📌 帮我创建一个分步骤的期末复习待办清单") {
                    sendUserMessage("根据我近期的课程和考试，帮我拆解创建一份分步骤的期末备考待办清单。")
                }
            }
            .padding(.top, 4)
        }
        .padding(.vertical, 12)
    }

    private func quickSuggestionButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label)
                    .font(.caption.weight(.medium))
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.caption2)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 底部输入与文档附件栏
    private var composerBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let doc = attachedDoc {
                HStack(spacing: 6) {
                    Image(systemName: "doc.fill")
                        .foregroundStyle(Color.accentColor)
                    Text("\(doc.fileName)（已离线提取 \(doc.characterCount) 字）")
                        .font(.caption)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        attachedDoc = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack(alignment: .bottom, spacing: 8) {
                Button {
                    showAttachmentPicker = true
                } label: {
                    Image(systemName: "paperclip.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }

                TextField("输入排程需求，或附带 PDF/Word/Excel 提问…", text: $inputText, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 18))

                if isStreaming {
                    Button {
                        streamingTask?.cancel()
                        isStreaming = false
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.red)
                    }
                } else {
                    Button {
                        sendUserMessage(inputText)
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                            .foregroundStyle(canSend ? Color.accentColor : .secondary)
                    }
                    .disabled(!canSend)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var canSend: Bool {
        !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || attachedDoc != nil
    }

    // MARK: - 会话与发送编排逻辑

    private func ensureActiveSession() {
        if activeSession == nil {
            if let first = sessions.first {
                activeSession = first
            } else {
                createNewSession(title: "日常排程助手", isNotice: false)
            }
        }
    }

    private func createNewSession(title: String, isNotice: Bool) {
        let s = ChatSession(title: title, isNoticeSession: isNotice)
        modelContext.insert(s)
        try? modelContext.save()
        activeSession = s
    }

    private func consumePendingNoticeIfNeeded() {
        guard let req = coordinator.pendingNoticeSubmission else { return }
        coordinator.pendingNoticeSubmission = nil

        let session = ChatSession(title: "通知解读：\(req.titleHint)", isNoticeSession: true)
        modelContext.insert(session)
        activeSession = session

        let userDisplay = req.attachmentName != nil
            ? "请帮我一键读懂附件《\(req.attachmentName!)》，翻译成白话并拆解待办步骤。"
            : "请帮我一键读懂下面这条学校通知：\n\(String(req.extractedText.prefix(300)))\(req.extractedText.count > 300 ? "…" : "")"

        let userMsg = ChatMessage(
            role: .user,
            content: userDisplay,
            attachmentName: req.attachmentName,
            session: session
        )
        modelContext.insert(userMsg)
        try? modelContext.save()

        let turns = NoticeDecoderService.buildNoticeDecodePrompts(
            rawNoticeText: req.extractedText,
            attachmentName: req.attachmentName,
            campusProfile: settings.campusProfile,
            currentSemesterName: currentSemester?.name
        )
        streamLLMResponse(turns: turns, into: session)
    }

    private func sendUserMessage(_ rawInput: String) {
        ensureActiveSession()
        guard let session = activeSession else { return }

        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let doc = attachedDoc
        inputText = ""
        attachedDoc = nil
        errorBannerText = nil

        let displayPrompt = trimmed.isEmpty ? "请帮我分析这份文档并提取相关日程或待办事项" : trimmed
        let userMsg = ChatMessage(
            role: .user,
            content: displayPrompt,
            attachmentName: doc?.fileName,
            session: session
        )
        modelContext.insert(userMsg)
        if session.messages.count <= 1 {
            session.title = String(displayPrompt.prefix(16))
        }
        session.updatedAt = Date()
        try? modelContext.save()

        // 组装多轮对话上下文
        let sysPrompt = ScheduleAgentService.buildSystemPrompt(
            context: modelContext,
            currentSemester: currentSemester,
            settings: settings
        )
        var turns: [LLMChatTurn] = [LLMChatTurn(role: .system, content: sysPrompt)]

        let history = session.messages.sorted { $0.createdAt < $1.createdAt }.suffix(12)
        for m in history.dropLast() {
            turns.append(LLMChatTurn(role: m.role, content: m.content))
        }

        var latestUserPayload = displayPrompt
        if let doc {
            latestUserPayload += "\n\n【附加文档：《\(doc.fileName)》提取内容】\n\(String(doc.extractedText.prefix(24_000)))"
        }
        turns.append(LLMChatTurn(role: .user, content: latestUserPayload))

        streamLLMResponse(turns: turns, into: session)
    }

    private func streamLLMResponse(turns: [LLMChatTurn], into session: ChatSession) {
        guard let provider = settings.activeProvider else {
            errorBannerText = LLMClientError.missingProvider.localizedDescription
            return
        }

        isStreaming = true
        streamingContent = ""
        streamingReasoning = ""
        errorBannerText = nil

        streamingTask?.cancel()
        streamingTask = Task { @MainActor in
            do {
                try await DomesticLLMClient.shared.streamChat(config: provider, messages: turns) { chunk in
                    await MainActor.run {
                        streamingContent += chunk.contentDelta
                        streamingReasoning += chunk.reasoningDelta
                    }
                }

                let extracted = ScheduleAgentService.extractStructuredOutput(from: streamingContent)
                let assistantMsg = ChatMessage(
                    role: .assistant,
                    content: extracted.cleanDisplayContent.isEmpty ? "已为你整理好以下操作建议，请核对确认：" : extracted.cleanDisplayContent,
                    reasoningContent: streamingReasoning.trimmingCharacters(in: .whitespacesAndNewlines),
                    proposals: extracted.proposals,
                    noticeReport: extracted.noticeReport,
                    session: session
                )
                modelContext.insert(assistantMsg)
                session.updatedAt = Date()
                try? modelContext.save()
            } catch is CancellationError {
                // 用户手动中止
            } catch {
                errorBannerText = error.localizedDescription
            }
            isStreaming = false
            streamingContent = ""
            streamingReasoning = ""
        }
    }
}

// MARK: - 单条消息气泡（支持深度思考折叠、通知白话报告卡、日程读写预览确认卡）
private struct ChatMessageBubbleView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettingsStore.self) private var settings

    @Bindable var message: ChatMessage
    let currentSemester: Semester?
    @State private var showReasoning = false

    var body: some View {
        let isUser = message.role == .user

        HStack(alignment: .top) {
            if isUser { Spacer(minLength: 36) }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 8) {
                if let att = message.attachmentName {
                    Label(att, systemImage: "doc.text.fill")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }

                // 深度思考（思维链）折叠框
                if !isUser && !message.reasoningContent.isEmpty {
                    DisclosureGroup(isExpanded: $showReasoning) {
                        Text(message.reasoningContent)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    } label: {
                        Label("深度思考过程（点击展开）", systemImage: "brain")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                }

                // 气泡正文
                if !message.content.isEmpty {
                    Text(LocalizedStringKey(message.content))
                        .font(.subheadline)
                        .foregroundStyle(isUser ? .white : .primary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .background(
                            isUser ? Color.accentColor : Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                }

                // “一键读懂垃圾话通知”白话报告卡片
                if let report = message.noticeReport {
                    NoticeDecodeReportCard(report: report)
                }

                // 交互式日程 / 待办 / 调课预览确认卡片
                if !message.proposals.isEmpty {
                    ActionProposalsConfirmationCard(
                        message: message,
                        currentSemester: currentSemester
                    )
                }
            }

            if !isUser { Spacer(minLength: 24) }
        }
    }
}

private struct StreamingAssistantBubble: View {
    let reasoning: String
    let rawContent: String
    @State private var expandThink = true

    var body: some View {
        let previewClean = ScheduleAgentService.extractStructuredOutput(from: rawContent).cleanDisplayContent

        HStack {
            VStack(alignment: .leading, spacing: 8) {
                if !reasoning.isEmpty {
                    DisclosureGroup("正在深度思考…", isExpanded: $expandThink) {
                        Text(reasoning)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption.bold())
                    .padding(10)
                    .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                }

                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(previewClean.isEmpty ? "正在生成回应与日程卡片…" : previewClean)
                        .font(.subheadline)
                }
                .padding(12)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            }
            Spacer(minLength: 24)
        }
    }
}

// MARK: - 「通知白话解读报告」卡片
private struct NoticeDecodeReportCard: View {
    let report: NoticeDecodeReport

    private var badgeColor: Color {
        if report.relevanceLevel.contains("无关") { return .secondary }
        if report.relevanceLevel.contains("核对") { return .orange }
        return .green
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "megaphone.fill")
                    .foregroundStyle(Color.accentColor)
                Text(report.noticeTitle)
                    .font(.subheadline.bold())
                Spacer()
                Text(report.relevanceLevel)
                    .font(.caption2.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(badgeColor.opacity(0.18), in: Capsule())
                    .foregroundStyle(badgeColor)
            }

            Text(report.relevanceExplanation)
                .font(.caption)
                .foregroundStyle(.secondary)

            if !report.plainSummary.isEmpty {
                Divider()
                Text("💡 大白话重点提炼")
                    .font(.caption.bold())
                ForEach(report.plainSummary, id: \.self) { pt in
                    Text("• \(pt)")
                        .font(.caption)
                }
            }

            if !report.requiredMaterials.isEmpty {
                Divider()
                Text("📎 需准备材料")
                    .font(.caption.bold())
                ForEach(report.requiredMaterials, id: \.self) { mat in
                    Text("• \(mat)")
                        .font(.caption)
                }
            }

            if !report.pitfallsAndTips.isEmpty {
                Divider()
                Text("⚠️ 避坑与注意细节")
                    .font(.caption.bold())
                    .foregroundStyle(.orange)
                ForEach(report.pitfallsAndTips, id: \.self) { tip in
                    Text("• \(tip)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 1)
        )
    }
}

// MARK: - 聊天气泡内的「预览确认卡片」（勾选并点击确认后才真正写入数据库）
private struct ActionProposalsConfirmationCard: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettingsStore.self) private var settings

    @Bindable var message: ChatMessage
    let currentSemester: Semester?

    var body: some View {
        let items = message.proposals
        let pendingSelectedCount = items.filter { !$0.isApplied && $0.isSelected }.count
        let allApplied = items.allSatisfy(\.isApplied)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("日程 / 待办变更预览确认", systemImage: "checkmark.shield.fill")
                    .font(.caption.bold())
                    .foregroundStyle(Color.accentColor)
                Spacer()
                Text(allApplied ? "全部已落库 ✓" : "待确认 \(items.filter { !$0.isApplied }.count) 项")
                    .font(.caption2.bold())
                    .foregroundStyle(allApplied ? .green : .secondary)
            }

            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 8) {
                        Button {
                            guard !item.isApplied else { return }
                            var copy = message.proposals
                            copy[idx].isSelected.toggle()
                            message.proposals = copy
                            try? modelContext.save()
                        } label: {
                            Image(systemName: item.isApplied ? "checkmark.seal.fill" : (item.isSelected ? "checkmark.circle.fill" : "circle"))
                                .foregroundStyle(item.isApplied ? .green : (item.isSelected ? Color.accentColor : .secondary))
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(item.kind.displayBadge)
                                    .font(.system(size: 10, weight: .bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(item.kind.isDestructive ? Color.red.opacity(0.16) : Color.accentColor.opacity(0.15), in: Capsule())
                                    .foregroundStyle(item.kind.isDestructive ? .red : Color.accentColor)

                                Text(item.title)
                                    .font(.caption.bold())
                            }

                            if let startISO = item.startDateISO {
                                Text("🕒 \(startISO)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if let loc = item.location, !loc.isEmpty {
                                Text("📍 \(loc)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if let steps = item.subSteps, !steps.isEmpty {
                                VStack(alignment: .leading, spacing: 2) {
                                    ForEach(steps, id: \.self) { st in
                                        Text("  ↳ \(st)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
            }

            if !allApplied {
                Button {
                    applySelectedProposals()
                } label: {
                    Text(pendingSelectedCount > 0 ? "确认写入已勾选的 \(pendingSelectedCount) 项" : "请先勾选要执行的项目")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .disabled(pendingSelectedCount == 0)
            }
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.accentColor.opacity(0.3), lineWidth: 1)
        )
    }

    private func applySelectedProposals() {
        var copy = message.proposals
        for idx in copy.indices where copy[idx].isSelected && !copy[idx].isApplied {
            if (try? ScheduleAgentService.applyProposal(
                copy[idx],
                in: modelContext,
                currentSemester: currentSemester,
                settings: settings
            )) != nil {
                copy[idx].isApplied = true
            }
        }
        message.proposals = copy
        try? modelContext.save()
    }
}

// MARK: - 历史会话管理弹窗
private struct ChatSessionHistorySheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let sessions: [ChatSession]
    @Binding var activeSession: ChatSession?
    let onCreateNew: () -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(sessions) { session in
                    Button {
                        activeSession = session
                        dismiss()
                    } label: {
                        HStack {
                            Image(systemName: session.isNoticeSession ? "doc.text.magnifyingglass" : "bubble.left.and.bubble.right")
                                .foregroundStyle(session.isNoticeSession ? .indigo : Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.title)
                                    .font(.subheadline.weight(.medium))
                                Text("\(session.messages.count) 条对话")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if activeSession?.id == session.id {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                    .tint(.primary)
                    .swipeActions {
                        Button("删除", role: .destructive) {
                            let deletingActive = (activeSession?.id == session.id)
                            modelContext.delete(session)
                            try? modelContext.save()
                            if deletingActive {
                                activeSession = sessions.first { $0.id != session.id }
                            }
                        }
                    }
                }
            }
            .navigationTitle("对话历史记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("新建对话") {
                        onCreateNew()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
