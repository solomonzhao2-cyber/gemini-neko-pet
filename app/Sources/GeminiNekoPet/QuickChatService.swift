import Foundation
import NekoCore

/// 流式轻聊实时进度快照（经 50ms 节流批刷回调给 UI）
struct QuickChatStreamProgress: Sendable, Equatable {
    let content: String
    let isThinkingReasoning: Bool
}

/// 按需快捷轻聊网络与流式错误
enum QuickChatError: Error, LocalizedError, Equatable {
    case invalidEndpoint(String)
    case httpStatus(Int, String)
    case emptyReply
    case reasoningLengthExhausted
    case serverError(String)
    case invalidResponse
    case timeout(TimeInterval)
    case cancelled
    case transport(URLError.Code?, String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let url):
            return "接口地址无效：\(url)"
        case .httpStatus(let code, let detail):
            let clean = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? "服务返回 HTTP \(code)" : "服务返回 HTTP \(code)：\(clean)"
        case .emptyReply:
            return "模型未返回有效文本内容，请检查模型名或稍后重试"
        case .reasoningLengthExhausted:
            return "推理模型思考过程达到服务端上限，未输出最终正文，请重试或换非思考模型"
        case .serverError(let msg):
            return "服务端报错：\(msg)"
        case .invalidResponse:
            return "服务返回了无法解析的响应格式"
        case .timeout(let seconds):
            return "等待模型响应超时（\(Int(seconds)) 秒），请检查接口连通性或重试"
        case .cancelled:
            return "已停止本次生成"
        case .transport(_, let msg):
            return "网络请求失败：\(msg)"
        }
    }

    /// 给用户看的版本：说清哪里不对、下一步做什么
    static func friendlyMessage(for error: Error, baseURL: String, model: String) -> String {
        switch error as? QuickChatError {
        case .httpStatus(let status, let detail):
            return QuickChatFailureAdvice.http(status: status, detail: detail, baseURL: baseURL, model: model)
        case .transport(let code, let detail):
            return QuickChatFailureAdvice.network(code: code, detail: detail, baseURL: baseURL)
        default:
            return error.localizedDescription
        }
    }
}

/// 按需快捷轻聊客户端（默认零后台网络活动，仅用户主动点发送时调用一次 Ollama / OpenAI 兼容接口）
/// 支持 SSE 流式（`URLSession.shared.bytes(for:)`）、50ms 批刷、总超时与 `Task.cancel()` 中断，
/// 且严禁附带 `max_tokens` 以兼容推理模型 `reasoning_content` 与 `finish_reason == "length"`。
enum QuickChatService {
    /// 流式批刷最小间隔（50ms），避免逐 token 触发高频 SwiftUI 重绘
    static let flushInterval: Duration = .milliseconds(50)
    /// 单次流式生成总超时（秒）；推理模型首字较慢，默认给足 60s 同时支持手动停止
    static let defaultTotalTimeoutSeconds: TimeInterval = 60.0
    /// 非流式 JSON 兜底体最大读取字节（2MB）
    private static let maxNonStreamingBytes: Int = 2 * 1024 * 1024
    /// 错误响应体截取上限（字节）
    private static let maxErrorSnippetBytes: Int = 512

    static func streamSend(
        messages: [QuickChatWireMessage],
        baseURL: String,
        model: String,
        apiKey: String,
        totalTimeoutSeconds: TimeInterval = defaultTotalTimeoutSeconds,
        session: URLSession = .shared,
        onProgress: @escaping @Sendable (QuickChatStreamProgress) async -> Void
    ) async throws -> QuickChatFinalReply {
        guard let url = QuickChatEndpointPolicy.resolveChatCompletionsURL(baseURL: baseURL) else {
            throw QuickChatError.invalidEndpoint(baseURL)
        }

        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        var request = URLRequest(url: url, timeoutInterval: max(15.0, totalTimeoutSeconds))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream, application/json", forHTTPHeaderField: "Accept")

        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        let payload = QuickChatRequestPayload(
            model: trimmedModel,
            messages: messages,
            temperature: QuickChatProvider.temperature(baseURL: baseURL),
            stream: true
        )
        request.httpBody = try JSONEncoder().encode(payload)

        let finalRequest = request
        let timeoutSec = max(1.0, totalTimeoutSeconds)
        do {
            return try await withThrowingTaskGroup(of: QuickChatFinalReply?.self) { group in
                group.addTask {
                    try await performStreamingRequest(
                        request: finalRequest,
                        session: session,
                        onProgress: onProgress
                    )
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(timeoutSec))
                    throw QuickChatError.timeout(timeoutSec)
                }

                defer { group.cancelAll() }
                while let result = try await group.next() {
                    if let reply = result {
                        return reply
                    }
                }
                throw QuickChatError.emptyReply
            }
        } catch let error as QuickChatError {
            throw error
        } catch is CancellationError {
            throw QuickChatError.cancelled
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw QuickChatError.cancelled
        } catch let urlError as URLError where urlError.code == .timedOut {
            throw QuickChatError.timeout(timeoutSec)
        } catch {
            if Task.isCancelled {
                throw QuickChatError.cancelled
            }
            throw QuickChatError.transport((error as? URLError)?.code, error.localizedDescription)
        }
    }

    /// 打开聊天窗时看看还差哪一步；只会问本机的模型软件，绝不为此联网
    static func checkSetup(baseURL: String, model: String, apiKey: String) async -> QuickChatSetupIssue? {
        if let issue = QuickChatSetupIssue.offlineCheck(baseURL: baseURL, apiKey: apiKey) { return issue }
        guard QuickChatEndpointPolicy.isLoopbackEndpoint(baseURL: baseURL),
              let chatURL = QuickChatEndpointPolicy.resolveChatCompletionsURL(baseURL: baseURL) else { return nil }
        let listURL = chatURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("models")
        do {
            let (data, _) = try await URLSession.shared.data(for: URLRequest(url: listURL, timeoutInterval: 3))
            return QuickChatSetupIssue.localCheck(modelListJSON: data, model: model)
        } catch let error as URLError where error.code == .cannotConnectToHost {
            return .localNotRunning
        } catch {
            // 只是慢或响应古怪时不拦人，真有问题发送时会报
            return nil
        }
    }

    private static func performStreamingRequest(
        request: URLRequest,
        session: URLSession,
        onProgress: @escaping @Sendable (QuickChatStreamProgress) async -> Void
    ) async throws -> QuickChatFinalReply {
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch is CancellationError {
            throw QuickChatError.cancelled
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw QuickChatError.cancelled
        } catch let urlError as URLError where urlError.code == .timedOut {
            throw QuickChatError.timeout(request.timeoutInterval)
        } catch {
            throw QuickChatError.transport((error as? URLError)?.code, error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw QuickChatError.invalidResponse
        }

        if !(200...299).contains(http.statusCode) {
            var errorData = Data()
            errorData.reserveCapacity(maxErrorSnippetBytes)
            do {
                for try await byte in bytes {
                    errorData.append(byte)
                    if errorData.count >= maxErrorSnippetBytes {
                        break
                    }
                }
            } catch {
                // 读取错误体失败时保留已读前缀即可
            }
            let snippet = String(data: errorData, encoding: .utf8) ?? ""
            throw QuickChatError.httpStatus(http.statusCode, snippet)
        }

        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if contentType.contains("application/json") && !contentType.contains("event-stream") {
            var body = Data()
            for try await byte in bytes {
                try Task.checkCancellation()
                body.append(byte)
                if body.count >= maxNonStreamingBytes {
                    break
                }
            }
            let reply = try mapParseResult(QuickChatSSEParser.parseNonStreamingResponse(body))
            await onProgress(QuickChatStreamProgress(content: reply.content, isThinkingReasoning: false))
            return reply
        }

        var accumulator = QuickChatStreamAccumulator()
        let clock = ContinuousClock()
        var lastFlushAt = clock.now - flushInterval
        var hasDirtyUpdate = false
        var lastFlushedThinking = false
        var sawFirstContent = false

        for try await rawLine in bytes.lines {
            try Task.checkCancellation()
            guard let event = QuickChatSSEParser.parseLine(rawLine) else { continue }
            accumulator.consume(event)

            if case .done = event {
                break
            }
            if case .serverError = event {
                break
            }

            let isThinkingNow = accumulator.isWaitingForAnswerAfterReasoning
            let hasContentNow = !accumulator.content.isEmpty
            let crossedFirstContent = hasContentNow && !sawFirstContent
            let thinkingToggled = isThinkingNow != lastFlushedThinking

            let now = clock.now
            if crossedFirstContent || thinkingToggled || (now - lastFlushAt >= flushInterval) {
                sawFirstContent = sawFirstContent || hasContentNow
                lastFlushedThinking = isThinkingNow
                lastFlushAt = now
                hasDirtyUpdate = false
                await onProgress(QuickChatStreamProgress(
                    content: accumulator.content,
                    isThinkingReasoning: isThinkingNow
                ))
            } else {
                hasDirtyUpdate = true
            }
        }

        try Task.checkCancellation()
        if hasDirtyUpdate && !accumulator.content.isEmpty {
            await onProgress(QuickChatStreamProgress(
                content: accumulator.content,
                isThinkingReasoning: false
            ))
        }

        return try mapParseResult(accumulator.finalize())
    }

    private static func mapParseResult(_ result: Result<QuickChatFinalReply, QuickChatParseFailure>) throws -> QuickChatFinalReply {
        switch result {
        case .success(let reply):
            return reply
        case .failure(let failure):
            switch failure {
            case .emptyReply:
                throw QuickChatError.emptyReply
            case .reasoningLengthExhausted:
                throw QuickChatError.reasoningLengthExhausted
            case .serverError(let msg):
                throw QuickChatError.serverError(msg)
            case .invalidJSON:
                throw QuickChatError.invalidResponse
            }
        }
    }
}
