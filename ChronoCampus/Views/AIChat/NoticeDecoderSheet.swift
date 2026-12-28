import SwiftUI
import UniformTypeIdentifiers
import UIKit

// MARK: - 「一键读懂学校“垃圾话”通知」快捷工作台（支持纯文字 + .pdf / .doc / .docx / .xls / .xlsx）
struct NoticeDecoderSheet: View {
    @Environment(AppSettingsStore.self) private var settings
    @Environment(AppUICoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss

    @State private var rawText: String = ""
    @State private var extractedDoc: LocalDocumentExtractor.ExtractedDocument?
    @State private var isExtractingFile = false
    @State private var showDocumentPicker = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                // 个人校园身份画像联动状态
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "person.text.rectangle.fill")
                            .font(.title3)
                            .foregroundStyle(settings.campusProfile.isEnabled && settings.campusProfile.isConfigured ? .green : .orange)

                        VStack(alignment: .leading, spacing: 2) {
                            if settings.campusProfile.isEnabled && settings.campusProfile.isConfigured {
                                Text("已启用校园身份画像自动过滤")
                                    .font(.subheadline.bold())
                                Text(settings.campusProfile.promptDescription)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            } else {
                                Text("建议在设置中填写你的学院、专业与年级")
                                    .font(.subheadline.bold())
                                Text("填写后，AI 遇到全校多学院 Excel 排表或红头文件会自动筛选只与你有关的那一行！")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                // 方式一：上传学校通知文件（PDF / Word / Excel）
                Section("方式一：选择学校公文或附件 (.pdf / .doc / .docx / .xls / .xlsx)") {
                    Button {
                        showDocumentPicker = true
                    } label: {
                        HStack {
                            if isExtractingFile {
                                ProgressView().padding(.trailing, 6)
                            }
                            Label(
                                extractedDoc == nil ? "从「文件」导入通知 PDF / Word / Excel" : "重新选择通知文件",
                                systemImage: "doc.badge.plus"
                            )
                        }
                    }

                    if let doc = extractedDoc {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label(doc.fileName, systemImage: "checkmark.seal.fill")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.green)
                                Spacer()
                                Text("\(doc.fileTypeDescription) · \(doc.characterCount) 字")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(String(doc.extractedText.prefix(260)) + (doc.extractedText.count > 260 ? "…" : ""))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(4)
                        }
                    }
                }

                // 方式二：直接粘贴通知文字（可与附件补充结合）
                Section("方式二：粘贴班级群通知长文本（或对上面附件做补充说明）") {
                    TextEditor(text: $rawText)
                        .frame(minHeight: 150)
                        .overlay(alignment: .topLeading) {
                            if rawText.isEmpty {
                                Text("把辅导员发在 QQ / 微信群里的几千字通知直接粘贴到这里……")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 8)
                                    .padding(.leading, 4)
                                    .allowsHitTesting(false)
                            }
                        }

                    HStack {
                        Button("一键粘贴剪贴板") {
                            if let clip = UIPasteboard.general.string {
                                rawText = clip
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        if !rawText.isEmpty {
                            Button("清空文字", role: .destructive) {
                                rawText = ""
                            }
                            .font(.caption)
                        }
                    }
                }

                if let err = errorMessage {
                    Section {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        submitToAIDecoder()
                    } label: {
                        Label("开始翻译人话 + 自动拆解分步骤待办", systemImage: "sparkles")
                            .font(.headline)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(combinedContent.isEmpty || isExtractingFile)
                }
            }
            .navigationTitle("一键读懂垃圾话通知")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showDocumentPicker,
                allowedContentTypes: [.pdf, .plainText, .commaSeparatedText, .spreadsheet, .data, .item],
                allowsMultipleSelection: false
            ) { result in
                handlePickedDocument(result)
            }
        }
    }

    private var combinedContent: String {
        var parts: [String] = []
        if !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(rawText.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let doc = extractedDoc {
            parts.append(doc.extractedText)
        }
        return parts.joined(separator: "\n\n")
    }

    private func handlePickedDocument(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let err):
            errorMessage = err.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            isExtractingFile = true
            errorMessage = nil
            Task {
                do {
                    extractedDoc = try await LocalDocumentExtractor.extract(from: url)
                } catch {
                    errorMessage = error.localizedDescription
                }
                isExtractingFile = false
            }
        }
    }

    private func submitToAIDecoder() {
        let titleHint = extractedDoc?.fileName ?? String(rawText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(12))
        coordinator.pendingNoticeSubmission = .init(
            titleHint: titleHint.isEmpty ? "群通知" : titleHint,
            extractedText: combinedContent,
            attachmentName: extractedDoc?.fileName
        )
        dismiss()
        if coordinator.selectedTab != .ai {
            coordinator.selectedTab = .ai
        }
    }
}
