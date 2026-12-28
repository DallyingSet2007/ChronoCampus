import Foundation
import SwiftData

// MARK: - 国产大模型厂商预设
public enum DomesticVendorPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case deepseek = "deepseek"
    case qwen = "qwen"
    case doubao = "doubao"
    case zhipu = "zhipu"
    case kimi = "kimi"
    case siliconflow = "siliconflow"
    case hunyuan = "hunyuan"
    case custom = "custom"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .deepseek: return "DeepSeek（深度求索）"
        case .qwen: return "阿里云百炼（通义千问）"
        case .doubao: return "火山引擎方舟（豆包）"
        case .zhipu: return "智谱开放平台（GLM）"
        case .kimi: return "月之暗面（Kimi）"
        case .siliconflow: return "硅基流动（SiliconFlow）"
        case .hunyuan: return "腾讯混元（Hunyuan）"
        case .custom: return "自定义兼容接口"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .deepseek: return "https://api.deepseek.com/v1"
        case .qwen: return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .doubao: return "https://ark.cn-beijing.volces.com/api/v3"
        case .zhipu: return "https://open.bigmodel.cn/api/paas/v4"
        case .kimi: return "https://api.moonshot.cn/v1"
        case .siliconflow: return "https://api.siliconflow.cn/v1"
        case .hunyuan: return "https://api.hunyuan.cloud.tencent.com/v1"
        case .custom: return "https://api.example.com/v1"
        }
    }

    public var defaultModelId: String {
        switch self {
        case .deepseek: return "deepseek-chat"
        case .qwen: return "qwen-plus"
        case .doubao: return "doubao-1-5-pro-32k-250115"
        case .zhipu: return "glm-4-flash"
        case .kimi: return "moonshot-v1-32k"
        case .siliconflow: return "Qwen/Qwen2.5-72B-Instruct"
        case .hunyuan: return "hunyuan-turbo"
        case .custom: return ""
        }
    }

    public var recommendedModels: [String] {
        switch self {
        case .deepseek:
            return ["deepseek-chat", "deepseek-reasoner"]
        case .qwen:
            return ["qwen-plus", "qwen-max", "qwen-turbo", "qwq-32b"]
        case .doubao:
            return ["doubao-1-5-pro-32k-250115", "doubao-1-5-thinking-pro-250415"]
        case .zhipu:
            return ["glm-4-flash", "glm-4-plus", "glm-4-air", "glm-z1-flash"]
        case .kimi:
            return ["kimi-k2-0711-preview", "moonshot-v1-32k", "moonshot-v1-128k"]
        case .siliconflow:
            return ["Qwen/Qwen2.5-72B-Instruct", "deepseek-ai/DeepSeek-V3", "deepseek-ai/DeepSeek-R1", "Qwen/Qwen2.5-7B-Instruct"]
        case .hunyuan:
            return ["hunyuan-turbo", "hunyuan-standard", "hunyuan-pro"]
        case .custom:
            return []
        }
    }

    public var configurationTip: String {
        switch self {
        case .deepseek:
            return "deepseek-chat 响应快且支持标准工具调用；deepseek-reasoner 支持深度思考过程展示。"
        case .qwen:
            return "请填入阿里云百炼平台 API Key；兼容模式地址已自动配好。"
        case .doubao:
            return "火山引擎支持直接填写模型名，或填写你在控制台创建的推理接入点 ID（形如 ep-2026xxxx）。"
        case .zhipu:
            return "glm-4-flash 与 glm-z1-flash 为智谱官方免费额度模型，非常适合日常排程与读学校通知。"
        case .kimi:
            return "Kimi 长上下文能力强，非常适合一次性解析上万字的学校评优文件或超长 Excel 表格。"
        case .siliconflow:
            return "硅基流动聚合了通义、DeepSeek 等多款模型（含多款免费小模型），可点击“拉取模型列表”快速选择。"
        case .hunyuan:
            return "请使用腾讯云混元大模型 OpenAI 兼容接口密钥。"
        case .custom:
            return "支持任何兼容 /chat/completions 接口的国内平台或校园网自建 Ollama / vLLM 服务。"
        }
    }
}

// MARK: - 用户配置的模型实例
public struct LLMProviderConfig: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var vendor: DomesticVendorPreset
    public var baseURL: String
    public var modelId: String
    public var temperature: Double
    public var customSystemPrompt: String

    public init(
        id: UUID = UUID(),
        name: String? = nil,
        vendor: DomesticVendorPreset = .deepseek,
        baseURL: String? = nil,
        modelId: String? = nil,
        temperature: Double = 0.3,
        customSystemPrompt: String = ""
    ) {
        self.id = id
        self.vendor = vendor
        self.name = name ?? vendor.displayName
        self.baseURL = baseURL ?? vendor.defaultBaseURL
        self.modelId = modelId ?? vendor.defaultModelId
        self.temperature = temperature
        self.customSystemPrompt = customSystemPrompt
    }
}

// MARK: - AI 提议的日程/待办/调课操作（渲染为气泡内确认卡片）
public enum ScheduleActionKind: String, Codable, CaseIterable, Sendable {
    case addEvent = "add_event"
    case updateEvent = "update_event"
    case deleteEvent = "delete_event"
    case addTodo = "add_todo"
    case completeTodo = "complete_todo"
    case deleteTodo = "delete_todo"
    case addExam = "add_exam"
    case courseOverride = "course_override"

    public var displayBadge: String {
        switch self {
        case .addEvent: return "新增日程"
        case .updateEvent: return "修改日程"
        case .deleteEvent: return "删除日程"
        case .addTodo: return "新增待办"
        case .completeTodo: return "完成待办"
        case .deleteTodo: return "删除待办"
        case .addExam: return "新增考试/倒数日"
        case .courseOverride: return "单次调课/停课"
        }
    }

    public var isDestructive: Bool {
        self == .deleteEvent || self == .deleteTodo
    }
}

public struct ScheduleActionProposal: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var kind: ScheduleActionKind
    public var title: String
    public var startDateISO: String?
    public var endDateISO: String?
    public var isAllDay: Bool?
    public var location: String?
    public var notes: String?
    public var priority: String?
    public var subSteps: [String]?
    public var courseName: String?
    public var targetId: String?
    /// 调课专用字段
    public var overrideWeek: Int?
    public var originalWeekday: Int?
    public var originalStartPeriod: Int?
    public var isCancelledCourse: Bool?
    public var newStartPeriod: Int?
    public var newEndPeriod: Int?
    /// UI 交互状态
    public var isSelected: Bool
    public var isApplied: Bool

    public init(
        id: UUID = UUID(),
        kind: ScheduleActionKind,
        title: String,
        startDateISO: String? = nil,
        endDateISO: String? = nil,
        isAllDay: Bool? = nil,
        location: String? = nil,
        notes: String? = nil,
        priority: String? = nil,
        subSteps: [String]? = nil,
        courseName: String? = nil,
        targetId: String? = nil,
        overrideWeek: Int? = nil,
        originalWeekday: Int? = nil,
        originalStartPeriod: Int? = nil,
        isCancelledCourse: Bool? = nil,
        newStartPeriod: Int? = nil,
        newEndPeriod: Int? = nil,
        isSelected: Bool = true,
        isApplied: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.startDateISO = startDateISO
        self.endDateISO = endDateISO
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.priority = priority
        self.subSteps = subSteps
        self.courseName = courseName
        self.targetId = targetId
        self.overrideWeek = overrideWeek
        self.originalWeekday = originalWeekday
        self.originalStartPeriod = originalStartPeriod
        self.isCancelledCourse = isCancelledCourse
        self.newStartPeriod = newStartPeriod
        self.newEndPeriod = newEndPeriod
        self.isSelected = isSelected
        self.isApplied = isApplied
    }
}

// MARK: - “一键读懂垃圾话通知”结构化白话报告
public struct NoticeDecodeReport: Codable, Equatable, Sendable {
    public var noticeTitle: String
    public var relevanceLevel: String // "高度相关" | "需核对条件" | "与你无关"
    public var relevanceExplanation: String
    public var plainSummary: [String]
    public var requiredMaterials: [String]
    public var pitfallsAndTips: [String]

    public init(
        noticeTitle: String,
        relevanceLevel: String,
        relevanceExplanation: String,
        plainSummary: [String],
        requiredMaterials: [String] = [],
        pitfallsAndTips: [String] = []
    ) {
        self.noticeTitle = noticeTitle
        self.relevanceLevel = relevanceLevel
        self.relevanceExplanation = relevanceExplanation
        self.plainSummary = plainSummary
        self.requiredMaterials = requiredMaterials
        self.pitfallsAndTips = pitfallsAndTips
    }
}

// MARK: - 聊天会话与消息 SwiftData 模型
public enum ChatRole: String, Codable, Sendable {
    case system = "system"
    case user = "user"
    case assistant = "assistant"
}

@Model
public final class ChatSession {
    public var id: UUID = UUID()
    public var title: String = "新对话"
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    public var isNoticeSession: Bool = false

    @Relationship(deleteRule: .cascade, inverse: \ChatMessage.session)
    public var messages: [ChatMessage] = []

    public init(
        id: UUID = UUID(),
        title: String = "新对话",
        isNoticeSession: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.isNoticeSession = isNoticeSession
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }
}

@Model
public final class ChatMessage {
    public var id: UUID = UUID()
    public var roleRaw: String = ChatRole.user.rawValue
    public var content: String = ""
    public var reasoningContent: String = ""
    public var attachmentName: String?
    public var proposalsJSON: String = "[]"
    public var noticeReportJSON: String?
    public var createdAt: Date = Date()

    public var session: ChatSession?

    public init(
        id: UUID = UUID(),
        role: ChatRole,
        content: String,
        reasoningContent: String = "",
        attachmentName: String? = nil,
        proposals: [ScheduleActionProposal] = [],
        noticeReport: NoticeDecodeReport? = nil,
        createdAt: Date = Date(),
        session: ChatSession? = nil
    ) {
        self.id = id
        self.roleRaw = role.rawValue
        self.content = content
        self.reasoningContent = reasoningContent
        self.attachmentName = attachmentName
        self.proposalsJSON = Self.encodeProposals(proposals)
        self.noticeReportJSON = Self.encodeReport(noticeReport)
        self.createdAt = createdAt
        self.session = session
    }

    public var role: ChatRole {
        get { ChatRole(rawValue: roleRaw) ?? .user }
        set { roleRaw = newValue.rawValue }
    }

    public var proposals: [ScheduleActionProposal] {
        get {
            guard let data = proposalsJSON.data(using: .utf8),
                  let arr = try? JSONDecoder().decode([ScheduleActionProposal].self, from: data) else {
                return []
            }
            return arr
        }
        set {
            proposalsJSON = Self.encodeProposals(newValue)
        }
    }

    public var noticeReport: NoticeDecodeReport? {
        get {
            guard let json = noticeReportJSON,
                  let data = json.data(using: .utf8) else {
                return nil
            }
            return try? JSONDecoder().decode(NoticeDecodeReport.self, from: data)
        }
        set {
            noticeReportJSON = Self.encodeReport(newValue)
        }
    }

    private static func encodeProposals(_ items: [ScheduleActionProposal]) -> String {
        guard let data = try? JSONEncoder().encode(items),
              let str = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return str
    }

    private static func encodeReport(_ report: NoticeDecodeReport?) -> String? {
        guard let report,
              let data = try? JSONEncoder().encode(report),
              let str = String(data: data, encoding: .utf8) else {
            return nil
        }
        return str
    }
}
