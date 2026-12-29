import Darwin
import Foundation

/// 轻聊消息角色
public enum QuickChatRole: String, Codable, Sendable, Equatable {
    case system
    case user
    case assistant
}

/// 轻聊单条展示消息（保存在内存会话历史中，最多保留 10 轮，可随时清空）
public struct QuickChatMessage: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let role: QuickChatRole
    public var content: String
    /// 本条回复的情绪（仅 assistant；模型未给标签时为 nil）
    public var emotion: QuickChatEmotion?
    public var isStreaming: Bool
    public var isThinkingReasoning: Bool
    public var isTruncated: Bool
    public var isStopped: Bool
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        role: QuickChatRole,
        content: String,
        emotion: QuickChatEmotion? = nil,
        isStreaming: Bool = false,
        isThinkingReasoning: Bool = false,
        isTruncated: Bool = false,
        isStopped: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.emotion = emotion
        self.isStreaming = isStreaming
        self.isThinkingReasoning = isThinkingReasoning
        self.isTruncated = isTruncated
        self.isStopped = isStopped
        self.createdAt = createdAt
    }
}

/// 发送给 OpenAI / Ollama 兼容 `/chat/completions` 接口的精简消息结构
public struct QuickChatWireMessage: Codable, Sendable, Equatable {
    public let role: String
    public let content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

/// `/chat/completions` 请求体
/// WHY-NOT: 严禁附带 `max_tokens`（旧版 180 或硬编码 1024），推理模型（DeepSeek-R1 / Qwen3 / QwQ 等）
/// 会把 `reasoning_content` 计入 `max_tokens` 预算，极易触发 `finish_reason == "length"` 导致正文空回。
public struct QuickChatRequestPayload: Encodable, Sendable, Equatable {
    public let model: String
    public let messages: [QuickChatWireMessage]
    /// nil 时请求体里不带这个字段
    public let temperature: Double?
    public let stream: Bool

    public init(
        model: String,
        messages: [QuickChatWireMessage],
        temperature: Double? = 0.75,
        stream: Bool = true
    ) {
        self.model = model
        self.messages = messages
        self.temperature = temperature
        self.stream = stream
    }
}

/// 轻聊多轮历史管理器（默认上限 10 轮 = 20 条 user/assistant，避免上下文无限膨胀）
public struct QuickChatHistory: Sendable, Equatable {
    public static let defaultMaxTurns: Int = 10

    public private(set) var messages: [QuickChatMessage] = []
    public let maxTurns: Int

    public init(maxTurns: Int = QuickChatHistory.defaultMaxTurns, messages: [QuickChatMessage] = []) {
        self.maxTurns = max(1, maxTurns)
        self.messages = messages
        trimToLimit()
    }

    /// 当前已记录的完整/进行中用户轮数
    public var turnCount: Int {
        messages.filter { $0.role == .user }.count
    }

    public var isEmpty: Bool {
        messages.isEmpty
    }

    @discardableResult
    public mutating func append(_ message: QuickChatMessage) -> QuickChatMessage {
        messages.append(message)
        trimToLimit()
        return message
    }

    public mutating func updateMessage(
        id: UUID,
        content: String? = nil,
        emotion: QuickChatEmotion? = nil,
        isStreaming: Bool? = nil,
        isThinkingReasoning: Bool? = nil,
        isTruncated: Bool? = nil,
        isStopped: Bool? = nil
    ) {
        guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
        if let content { messages[idx].content = content }
        if let emotion { messages[idx].emotion = emotion }
        if let isStreaming { messages[idx].isStreaming = isStreaming }
        if let isThinkingReasoning { messages[idx].isThinkingReasoning = isThinkingReasoning }
        if let isTruncated { messages[idx].isTruncated = isTruncated }
        if let isStopped { messages[idx].isStopped = isStopped }
    }

    public mutating func removeMessage(id: UUID) {
        messages.removeAll { $0.id == id }
        normalizeLeadingAssistant()
    }

    public mutating func clear() {
        messages.removeAll()
    }

    /// 组装待发送的 `[system, ...history]` 消息序列（自动跳过空内容或仍在流式占位的消息）
    public func buildWireMessages(systemPrompt: String, excludingIds: Set<UUID> = []) -> [QuickChatWireMessage] {
        var result: [QuickChatWireMessage] = [
            QuickChatWireMessage(role: QuickChatRole.system.rawValue, content: systemPrompt)
        ]
        for msg in messages where !excludingIds.contains(msg.id) {
            guard msg.role == .user || msg.role == .assistant else { continue }
            let trimmed = msg.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            // 把历史回复的情绪标签补回去，否则模型看到自己之前都没写标签，聊几轮就不再写了
            let tag = msg.role == .assistant ? (msg.emotion?.tag ?? "") : ""
            result.append(QuickChatWireMessage(role: msg.role.rawValue, content: tag + trimmed))
        }
        return result
    }

    private mutating func trimToLimit() {
        let maxMessages = maxTurns * 2
        if messages.count > maxMessages {
            messages.removeFirst(messages.count - maxMessages)
        }
        normalizeLeadingAssistant()
    }

    private mutating func normalizeLeadingAssistant() {
        while let first = messages.first, first.role == .assistant {
            messages.removeFirst()
        }
    }
}

/// 轻聊端点解析与本机回环隐私边界策略
public enum QuickChatEndpointPolicy {
    /// 标准化拼接 `/chat/completions` 接口 URL；仅放行 http / https 且含非空 host
    public static func resolveChatCompletionsURL(baseURL: String) -> URL? {
        let trimmedBase = baseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmedBase.isEmpty else { return nil }

        let endpointString = trimmedBase.hasSuffix("/chat/completions")
            ? trimmedBase
            : "\(trimmedBase)/chat/completions"

        guard let url = URL(string: endpointString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }

    /// 严格判断目标地址是否属于本机回环（localhost / *.localhost / IPv4 127/8 / IPv6 ::1 / ::ffff:127/8）
    /// WHY-NOT: 事件上下文仅允许注入本机回环推理端点，严禁向任何远程或局域网服务发送项目/工具/气泡摘要，防止隐私外泄。
    public static func isLoopbackEndpoint(baseURL: String) -> Bool {
        guard let url = resolveChatCompletionsURL(baseURL: baseURL),
              let rawHost = url.host else {
            return false
        }
        let host = rawHost
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .lowercased()
        guard !host.isEmpty else { return false }

        if host == "localhost" || host.hasSuffix(".localhost") {
            return true
        }

        var addr4 = in_addr()
        if inet_pton(AF_INET, host, &addr4) == 1 {
            let firstOctet = UInt32(bigEndian: addr4.s_addr) >> 24
            return firstOctet == 127
        }

        var addr6 = in6_addr()
        if inet_pton(AF_INET6, host, &addr6) == 1 {
            let bytes = withUnsafeBytes(of: &addr6) { Array($0) }
            guard bytes.count == 16 else { return false }
            let isV6Loopback = bytes[0..<15].allSatisfy { $0 == 0 } && bytes[15] == 1
            let isV4MappedLoopback = bytes[0..<10].allSatisfy { $0 == 0 }
                && bytes[10] == 0xFF
                && bytes[11] == 0xFF
                && bytes[12] == 127
            return isV6Loopback || isV4MappedLoopback
        }

        return false
    }

    /// 综合配置开关与端点白名单判断是否允许注入本机事件上下文
    public static func shouldInjectLocalContext(enabled: Bool, baseURL: String) -> Bool {
        enabled && isLoopbackEndpoint(baseURL: baseURL)
    }
}

/// 轻聊可选本机事件上下文只读摘要（由 PetStateStore 统一导出，不暴露敏感路径或源码）
public struct QuickChatContextSnapshot: Sendable, Equatable {
    public let mood: PetMood
    public let activity: PetActivity
    public let activeSessionCount: Int
    public let unreadCount: Int
    public let latestProject: String?
    public let latestToolName: String?
    public let latestStatusMessage: String?
    public let latestBubbleTitle: String?
    public let latestBubbleBody: String?
    public let focusTaskTitle: String?

    public init(
        mood: PetMood,
        activity: PetActivity,
        activeSessionCount: Int,
        unreadCount: Int,
        latestProject: String? = nil,
        latestToolName: String? = nil,
        latestStatusMessage: String? = nil,
        latestBubbleTitle: String? = nil,
        latestBubbleBody: String? = nil,
        focusTaskTitle: String? = nil
    ) {
        self.mood = mood
        self.activity = activity
        self.activeSessionCount = activeSessionCount
        self.unreadCount = unreadCount
        self.latestProject = latestProject
        self.latestToolName = latestToolName
        self.latestStatusMessage = latestStatusMessage
        self.latestBubbleTitle = latestBubbleTitle
        self.latestBubbleBody = latestBubbleBody
        self.focusTaskTitle = focusTaskTitle
    }

    /// 拼装简短的本机状态附注（控制字段长度，避免淹没对话）
    public func formattedContextNote() -> String? {
        var parts: [String] = []
        parts.append("桌宠状态：\(mood.displayName)")
        if activity != .none {
            parts.append("活动：\(activity.displayName)")
        }
        if activeSessionCount > 0 {
            parts.append("活跃会话：\(activeSessionCount)")
        }
        if unreadCount > 0 {
            parts.append("未读提醒：\(unreadCount)")
        }
        if let project = Self.clipped(latestProject, limit: 48) {
            parts.append("最近项目：\(project)")
        }
        if let tool = Self.clipped(latestToolName, limit: 40) {
            parts.append("最近工具：\(tool)")
        }
        if let status = Self.clipped(latestStatusMessage, limit: 80) {
            parts.append("进展：\(status)")
        }
        if let focusTask = Self.clipped(focusTaskTitle, limit: 48) {
            parts.append("当前专注待办：\(focusTask)")
        }
        if let title = Self.clipped(latestBubbleTitle, limit: 36) {
            if let body = Self.clipped(latestBubbleBody, limit: 100) {
                parts.append("最近提醒：[\(title)] \(body)")
            } else {
                parts.append("最近提醒：[\(title)]")
            }
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: "；")
    }

    private static func clipped(_ raw: String?, limit: Int) -> String? {
        guard let raw else { return nil }
        let compact = raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !compact.isEmpty else { return nil }
        if compact.count <= limit { return compact }
        return String(compact.prefix(limit)) + "…"
    }
}

/// 构建猫娘轻聊 System Prompt
public enum QuickChatPromptBuilder {
    public static func buildSystemPrompt(
        petTitle: String,
        persona: PersonaVoice = .neko,
        localContext: QuickChatContextSnapshot?,
        memory: QuickChatMemory? = nil,
        now: Date = Date()
    ) -> String {
        let safeTitle = petTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "星光小猫"
            : petTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let role: String
        switch persona {
        case .neko:
            role = "「双子猫娘」（当前称呼：\(safeTitle)），性格温柔灵动略带傲娇"
        case .lady:
            role = "「Claude 娘」，一位橘色长发的大小姐，沉稳温柔、略带矜持；你不是猫娘，不说「喵」，也没有猫耳和尾巴"
        case .dragon:
            role = "「GPT 娘」，一位银白长发、有龙角和龙尾的龙娘，安静温和、说话慢半拍、偶尔犯困；你不是猫娘，不说「喵」，也没有猫耳"
        }
        var prompt = "你是用户的桌面伴侣\(role)，请用简洁可爱的中文回应用户；日常闲聊控制在 1～4 句话内，如用户追问技术细节再清晰展开。"
        prompt += "\n" + QuickChatEmotion.promptInstruction
        if let memory {
            prompt += "\n" + memory.promptSection(now: now)
        }
        if let note = localContext?.formattedContextNote() {
            prompt += "\n[本机伴侣实时参考，仅在用户问起当前编码进展或提醒时自然提及，不要机械复述] \(note)"
        }
        return prompt
    }
}
