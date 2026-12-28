import Foundation

// MARK: - 国产大模型网络层（原生适配 7 大国产平台 + 自定义接口 + 深度思考流式解析）
public struct LLMChatTurn: Sendable {
    public let role: ChatRole
    public let content: String

    public init(role: ChatRole, content: String) {
        self.role = role
        self.content = content
    }
}

public struct LLMStreamChunk: Sendable {
    public var contentDelta: String
    public var reasoningDelta: String

    public init(contentDelta: String = "", reasoningDelta: String = "") {
        self.contentDelta = contentDelta
        self.reasoningDelta = reasoningDelta
    }
}

public enum LLMClientError: Error, LocalizedError {
    case missingProvider
    case missingAPIKey(vendorName: String)
    case missingModelId
    case invalidEndpoint(String)
    case httpError(statusCode: Int, message: String)

    public var errorDescription: String? {
        switch self {
        case .missingProvider:
            return "尚未选择 AI 模型配置，请前往「设置 -> 国产大模型 API」完成配置。"
        case .missingAPIKey(let vendor):
            return "尚未填写「\(vendor)」的 API Key，请前往设置页填入密钥。"
        case .missingModelId:
            return "模型名称（或火山引擎推理接入点 ep-xxxx）不能为空。"
        case .invalidEndpoint(let url):
            return "无效的 API 地址：\(url)"
        case .httpError(let code, let msg):
            return "模型接口返回错误 (HTTP \(code))：\(msg)"
        }
    }
}

public final class DomesticLLMClient {
    public static let shared = DomesticLLMClient()
    private init() {}

    /// 自动拼接 /chat/completions 地址（兼容 /v1、火山 /api/v3、智谱 /api/paas/v4 等路径）
    public static func resolveChatCompletionsURL(from rawBaseURL: String) -> URL? {
        var trimmed = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }

        if trimmed.hasSuffix("/chat/completions") {
            return URL(string: trimmed)
        }
        // 若只填了纯域名（无路径），自动补 /v1/chat/completions
        if let comps = URLComponents(string: trimmed), (comps.path.isEmpty || comps.path == "/") {
            return URL(string: trimmed + "/v1/chat/completions")
        }
        return URL(string: trimmed + "/chat/completions")
    }

    public static func resolveModelsURL(from rawBaseURL: String) -> URL? {
        var trimmed = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }

        if trimmed.hasSuffix("/chat/completions") {
            trimmed = String(trimmed.dropLast("/chat/completions".count))
        }
        if trimmed.hasSuffix("/models") {
            return URL(string: trimmed)
        }
        if let comps = URLComponents(string: trimmed), (comps.path.isEmpty || comps.path == "/") {
            return URL(string: trimmed + "/v1/models")
        }
        return URL(string: trimmed + "/models")
    }

    /// 一键拉取厂商支持的可选模型列表（若部分平台不支持 /models 接口则合并内置推荐列表）
    public func fetchAvailableModels(config: LLMProviderConfig, apiKeyOverride: String? = nil) async throws -> [String] {
        let key = (apiKeyOverride ?? KeychainHelper.readAPIKey(for: config.id) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw LLMClientError.missingAPIKey(vendorName: config.name)
        }
        guard let url = Self.resolveModelsURL(from: config.baseURL) else {
            throw LLMClientError.invalidEndpoint(config.baseURL)
        }

        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "GET"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            return config.vendor.recommendedModels
        }
        guard (200...299).contains(http.statusCode) else {
            let errText = Self.extractErrorMessage(from: data)
            throw LLMClientError.httpError(statusCode: http.statusCode, message: errText)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["data"] as? [[String: Any]] else {
            return config.vendor.recommendedModels
        }

        let ids = list.compactMap { $0["id"] as? String }.filter { !$0.isEmpty }
        return ids.isEmpty ? config.vendor.recommendedModels : ids
    }

    /// SSE 流式对话（同时兼容 reasoning_content 字段与 <think>...</think> 内嵌思考标签）
    public func streamChat(
        config: LLMProviderConfig,
        messages: [LLMChatTurn],
        onChunk: @escaping @Sendable (LLMStreamChunk) async -> Void
    ) async throws {
        let key = (KeychainHelper.readAPIKey(for: config.id) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw LLMClientError.missingAPIKey(vendorName: config.name)
        }
        let modelId = config.modelId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelId.isEmpty else {
            throw LLMClientError.missingModelId
        }
        guard let url = Self.resolveChatCompletionsURL(from: config.baseURL) else {
            throw LLMClientError.invalidEndpoint(config.baseURL)
        }

        let isReasoner = modelId.lowercased().contains("reasoner")
            || modelId.lowercased().contains("-r1")
            || modelId.lowercased().contains("qwq")
            || modelId.lowercased().contains("z1")
            || modelId.lowercased().contains("thinking")

        var payload: [String: Any] = [
            "model": modelId,
            "stream": true,
            "messages": messages.map { ["role": $0.role.rawValue, "content": $0.content] }
        ]
        // 部分推理模型（如 deepseek-reasoner）不支持自定义 temperature，仅对常规模型传递
        if !isReasoner {
            payload["temperature"] = config.temperature
        }

        var req = URLRequest(url: url, timeoutInterval: 180)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw LLMClientError.httpError(statusCode: -1, message: "无效响应")
        }

        if !(200...299).contains(http.statusCode) {
            var errData = Data()
            for try await b in bytes {
                errData.append(b)
                if errData.count > 8192 { break }
            }
            throw LLMClientError.httpError(
                statusCode: http.statusCode,
                message: Self.extractErrorMessage(from: errData)
            )
        }

        var insideThinkTag = false

        for try await rawLine in bytes.lines {
            try Task.checkCancellation()
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("data:") else { continue }
            let jsonStr = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if jsonStr == "[DONE]" { break }

            guard let data = jsonStr.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choices = obj["choices"] as? [[String: Any]],
                  let first = choices.first else {
                continue
            }

            let delta = (first["delta"] as? [String: Any]) ?? (first["message"] as? [String: Any]) ?? [:]
            let reasoningPiece = (delta["reasoning_content"] as? String) ?? ""
            var contentPiece = (delta["content"] as? String) ?? ""

            var emittedReasoning = reasoningPiece
            var emittedContent = ""

            // 处理部分国内聚合平台（如硅基流动/自建 vLLM）通过 <think>...</think> 输出的思维链
            if !contentPiece.isEmpty {
                if contentPiece.contains("<think>") {
                    insideThinkTag = true
                    contentPiece = contentPiece.replacingOccurrences(of: "<think>", with: "")
                }
                if insideThinkTag {
                    if let closeRange = contentPiece.range(of: "</think>") {
                        emittedReasoning += String(contentPiece[..<closeRange.lowerBound])
                        emittedContent += String(contentPiece[closeRange.upperBound...])
                        insideThinkTag = false
                    } else {
                        emittedReasoning += contentPiece
                    }
                } else {
                    emittedContent += contentPiece
                }
            }

            if !emittedContent.isEmpty || !emittedReasoning.isEmpty {
                await onChunk(LLMStreamChunk(contentDelta: emittedContent, reasoningDelta: emittedReasoning))
            }
        }
    }

    /// 非流式单次请求（用于 AI 文本导课提取等后台结构化任务）
    public func completeOnce(config: LLMProviderConfig, messages: [LLMChatTurn]) async throws -> String {
        var collected = ""
        try await streamChat(config: config, messages: messages) { chunk in
            collected += chunk.contentDelta
        }
        return collected
    }

    private static func extractErrorMessage(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let errObj = json["error"] as? [String: Any],
               let msg = errObj["message"] as? String, !msg.isEmpty {
                return msg
            }
            if let msg = json["message"] as? String, !msg.isEmpty {
                return msg
            }
            if let msg = json["msg"] as? String, !msg.isEmpty {
                return msg
            }
        }
        let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? "请检查 API Key、余额以及模型名称是否正确" : String(raw.prefix(240))
    }
}
