import Foundation

/// 单条解析后的 SSE 事件
public enum QuickChatSSEEvent: Sendable, Equatable {
    case delta(content: String?, reasoning: String?, finishReason: String?)
    case done
    case serverError(String)
}

/// 流式或非流式汇总结果
public struct QuickChatFinalReply: Sendable, Equatable {
    public let content: String
    public let finishReason: String?
    public let isTruncated: Bool
    public let usedReasoningFallback: Bool

    public init(
        content: String,
        finishReason: String?,
        isTruncated: Bool,
        usedReasoningFallback: Bool
    ) {
        self.content = content
        self.finishReason = finishReason
        self.isTruncated = isTruncated
        self.usedReasoningFallback = usedReasoningFallback
    }
}

/// 轻聊回复解析级错误
public enum QuickChatParseFailure: Error, Sendable, Equatable {
    case emptyReply
    case reasoningLengthExhausted
    case serverError(String)
    case invalidJSON
}

/// OpenAI / Ollama / 推理模型兼容 SSE 与非流式 JSON 解析器
public enum QuickChatSSEParser {
    private struct ChunkPayload: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                let content: String?
                let reasoning_content: String?
                let reasoning: String?
            }
            struct Message: Decodable {
                let content: String?
                let reasoning_content: String?
                let reasoning: String?
            }
            let delta: Delta?
            let message: Message?
            let finish_reason: String?
        }
        struct ErrorObject: Decodable {
            let message: String?
        }
        let choices: [Choice]?
        let error: ErrorObject?
    }

    /// 逐行解析 SSE 文本行（兼容 `\r\n`、`data:` 有/无空格、`[DONE]`、推理模型 `reasoning_content` 与 `finish_reason`）
    public static func parseLine(_ rawLine: String) -> QuickChatSSEEvent? {
        let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
        guard !line.isEmpty else { return nil }
        if line.hasPrefix(":") { return nil }

        guard line.hasPrefix("data:") else { return nil }
        var payload = String(line.dropFirst(5))
        if payload.hasPrefix(" ") {
            payload.removeFirst()
        }
        let trimmedPayload = payload.trimmingCharacters(in: .whitespaces)
        guard !trimmedPayload.isEmpty else { return nil }
        if trimmedPayload == "[DONE]" {
            return .done
        }

        guard let data = trimmedPayload.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ChunkPayload.self, from: data) else {
            return nil
        }

        if let errorMsg = decoded.error?.message?.trimmingCharacters(in: .whitespacesAndNewlines),
           !errorMsg.isEmpty {
            return .serverError(errorMsg)
        }

        guard let choice = decoded.choices?.first else { return nil }
        let content = choice.delta?.content ?? choice.message?.content
        let reasoning = choice.delta?.reasoning_content
            ?? choice.delta?.reasoning
            ?? choice.message?.reasoning_content
            ?? choice.message?.reasoning
        let finishReason = choice.finish_reason

        if content == nil && reasoning == nil && finishReason == nil {
            return nil
        }
        return .delta(content: content, reasoning: reasoning, finishReason: finishReason)
    }

    /// 兼容未开启流式或强制返回 `application/json` 的服务端响应
    public static func parseNonStreamingResponse(_ data: Data) -> Result<QuickChatFinalReply, QuickChatParseFailure> {
        guard let decoded = try? JSONDecoder().decode(ChunkPayload.self, from: data) else {
            return .failure(.invalidJSON)
        }
        if let err = decoded.error?.message?.trimmingCharacters(in: .whitespacesAndNewlines), !err.isEmpty {
            return .failure(.serverError(err))
        }
        var accumulator = QuickChatStreamAccumulator()
        if let choice = decoded.choices?.first {
            let content = choice.message?.content ?? choice.delta?.content
            let reasoning = choice.message?.reasoning_content
                ?? choice.message?.reasoning
                ?? choice.delta?.reasoning_content
                ?? choice.delta?.reasoning
            accumulator.consume(.delta(content: content, reasoning: reasoning, finishReason: choice.finish_reason))
        }
        return accumulator.finalize()
    }
}

/// 流式事件累加器（分离正文与推理链，精确处理 `finish_reason == "length"`）
public struct QuickChatStreamAccumulator: Sendable, Equatable {
    public private(set) var content: String = ""
    public private(set) var reasoning: String = ""
    public private(set) var finishReason: String?
    public private(set) var sawDone: Bool = false
    public private(set) var serverError: String?

    public init() {}

    /// 正在接收思考链且尚未产出正文字符
    public var isWaitingForAnswerAfterReasoning: Bool {
        content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public mutating func consume(_ event: QuickChatSSEEvent) {
        switch event {
        case .done:
            sawDone = true
        case .serverError(let msg):
            serverError = msg
        case .delta(let deltaContent, let deltaReasoning, let reason):
            if let deltaContent, !deltaContent.isEmpty {
                content.append(deltaContent)
            }
            if let deltaReasoning, !deltaReasoning.isEmpty {
                reasoning.append(deltaReasoning)
            }
            if let reason, !reason.isEmpty {
                finishReason = reason
            }
        }
    }

    public func finalize() -> Result<QuickChatFinalReply, QuickChatParseFailure> {
        if let err = serverError {
            return .failure(.serverError(err))
        }
        let trimmedContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let isLength = finishReason?.lowercased() == "length"
        if !trimmedContent.isEmpty {
            return .success(QuickChatFinalReply(
                content: trimmedContent,
                finishReason: finishReason,
                isTruncated: isLength,
                usedReasoningFallback: false
            ))
        }

        let trimmedReasoning = reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedReasoning.isEmpty {
            if isLength {
                return .failure(.reasoningLengthExhausted)
            }
            return .success(QuickChatFinalReply(
                content: trimmedReasoning,
                finishReason: finishReason,
                isTruncated: false,
                usedReasoningFallback: true
            ))
        }

        return .failure(.emptyReply)
    }
}
