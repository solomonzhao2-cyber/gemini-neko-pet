import Foundation
import Testing
@testable import NekoCore

@Suite("QuickChatCore 多轮流式与隐私边界测试")
struct QuickChatCoreTests {

    @Test("请求体不携带 max_tokens 且开启 stream，兼容推理模型")
    func requestPayloadOmitsMaxTokens() throws {
        let payload = QuickChatRequestPayload(
            model: "deepseek-r1:14b",
            messages: [
                QuickChatWireMessage(role: "system", content: "sys"),
                QuickChatWireMessage(role: "user", content: "你好")
            ]
        )
        let data = try JSONEncoder().encode(payload)
        let obj = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(obj["max_tokens"] == nil)
        #expect(obj["stream"] as? Bool == true)
        #expect(obj["model"] as? String == "deepseek-r1:14b")
    }

    @Test("SSE 流式解析支持推理模型 reasoning_content、正文与长度截断")
    func sseReasoningAndTruncationHandling() throws {
        var acc = QuickChatStreamAccumulator()
        let lines = [
            ": keep-alive",
            "",
            #"data: {"choices":[{"delta":{"reasoning_content":"先分析一下"}}]}"#,
            #"data: {"choices":[{"delta":{"reasoning_content":"再组织语言"}}]}"#,
            #"data: {"choices":[{"delta":{"content":"喵～"}}]}"#,
            #"data:{"choices":[{"delta":{"content":"已经帮你看好了！"},"finish_reason":"length"}]}"#,
            "data: [DONE]"
        ]

        // 前两段推理内容到达后处于等待正文状态
        for line in lines.prefix(4) {
            if let ev = QuickChatSSEParser.parseLine(line) {
                acc.consume(ev)
            }
        }
        #expect(acc.isWaitingForAnswerAfterReasoning == true)

        for line in lines.dropFirst(4) {
            if let ev = QuickChatSSEParser.parseLine(line) {
                acc.consume(ev)
            }
        }
        #expect(acc.isWaitingForAnswerAfterReasoning == false)
        #expect(acc.sawDone == true)

        let reply = try acc.finalize().get()
        #expect(reply.content == "喵～已经帮你看好了！")
        #expect(reply.isTruncated == true)
        #expect(reply.usedReasoningFallback == false)
    }

    @Test("推理模型因 length 耗尽未出正文时明确报错而非静默吞错")
    func reasoningLengthExhaustedReportsSpecificError() {
        var acc = QuickChatStreamAccumulator()
        let lines = [
            #"data: {"choices":[{"delta":{"reasoning_content":"一直在思考…"}}]}"#,
            #"data: {"choices":[{"delta":{},"finish_reason":"length"}]}"#,
            "data: [DONE]"
        ]
        for line in lines {
            if let ev = QuickChatSSEParser.parseLine(line) {
                acc.consume(ev)
            }
        }
        let result = acc.finalize()
        #expect(result == .failure(.reasoningLengthExhausted))
    }

    @Test("非标推理模型无正文但正常结束时可回退展示推理内容，服务端错误透传")
    func nonStreamingFallbackAndServerError() throws {
        let reasoningOnlyJSON = Data(#"{"choices":[{"message":{"content":"","reasoning_content":"直接思考结果"},"finish_reason":"stop"}]}"#.utf8)
        let fallbackReply = try QuickChatSSEParser.parseNonStreamingResponse(reasoningOnlyJSON).get()
        #expect(fallbackReply.content == "直接思考结果")
        #expect(fallbackReply.usedReasoningFallback == true)

        var errAcc = QuickChatStreamAccumulator()
        if let ev = QuickChatSSEParser.parseLine(#"data: {"error":{"message":"model not found"}}"#) {
            errAcc.consume(ev)
        }
        #expect(errAcc.finalize() == .failure(.serverError("model not found")))
    }

    @Test("多轮历史严格限制 10 轮且裁剪后不出现悬空 assistant")
    func historyTrimsToTenTurnsAndExcludesPlaceholders() {
        var history = QuickChatHistory()
        for i in 1...12 {
            history.append(QuickChatMessage(role: .user, content: "问题 \(i)"))
            history.append(QuickChatMessage(role: .assistant, content: "回答 \(i)"))
        }
        #expect(history.turnCount == 10)
        #expect(history.messages.count == 20)
        #expect(history.messages.first?.role == .user)
        #expect(history.messages.first?.content == "问题 3")
        #expect(history.messages.last?.content == "回答 12")

        // 追加流式占位后，buildWireMessages 应排除占位消息
        let placeholder = history.append(QuickChatMessage(role: .assistant, content: "", isStreaming: true))
        let wire = history.buildWireMessages(systemPrompt: "sys", excludingIds: [placeholder.id])
        #expect(wire.first?.role == "system")
        #expect(!wire.contains(where: { $0.content.isEmpty }))

        history.clear()
        #expect(history.isEmpty)
        #expect(history.turnCount == 0)
    }

    @Test("情绪标签解析：取出情绪、还原正文，流式半截标签不外露")
    func emotionTagParsing() {
        let p = QuickChatReplyParser.parse
        let done = p("[情绪:担心] 辛苦啦，先歇会儿喵", true)
        #expect(done.emotion == .worried)
        #expect(done.text == "辛苦啦，先歇会儿喵")
        #expect(p("【情绪：害羞】\n才、才没有", true).emotion == .shy)
        #expect(p("好耶！[情绪:开心]", true).text == "好耶！")

        // 流式过程逐字到达，任何时刻都不能露出标签碎片
        let full = "[情绪:开心]好耶！"
        for n in 1...full.count {
            let part = p(String(full.prefix(n)), false)
            #expect("好耶！".hasPrefix(part.text))
        }

        // 不认识的情绪去掉标签但不给情绪；普通方括号原样保留
        #expect(p("[情绪:暴走]喵", true).emotion == nil)
        #expect(p("[情绪:暴走]喵", true).text == "喵")
        #expect(p("看 arr[0] 和 [文档](url)", false).text == "看 arr[0] 和 [文档](url)")
        #expect(p("没写完的 [情", true).text == "没写完的 [情")
        #expect(p("没有标签喵", true).emotion == nil)
    }

    @Test("历史回复带回情绪标签，提示词列出全部情绪")
    func emotionTagInWireHistory() {
        var history = QuickChatHistory()
        history.append(QuickChatMessage(role: .user, content: "好累"))
        history.append(QuickChatMessage(role: .assistant, content: "抱抱", emotion: .worried))
        let wire = history.buildWireMessages(systemPrompt: "sys")
        #expect(wire.last?.content == "[情绪:担心]抱抱")
        let prompt = QuickChatPromptBuilder.buildSystemPrompt(petTitle: "", localContext: nil)
        for e in QuickChatEmotion.allCases { #expect(prompt.contains(e.label)) }
    }

    @Test("记忆标签解析：流式不外露，截断的标签丢弃")
    func memoryTagParsing() {
        let full = "[情绪:开心]好呀小明！[记住:用户叫小明][忘记:2、3]"
        let r = QuickChatReplyParser.parse(full, isFinal: true)
        #expect(r.text == "好呀小明！")
        #expect(r.remembers == ["用户叫小明"])
        #expect(r.forgets == [2, 3])
        for n in 1...full.count {
            #expect("好呀小明！".hasPrefix(QuickChatReplyParser.parse(String(full.prefix(n)), isFinal: false).text))
        }
        let cut = QuickChatReplyParser.parse("好呀[记住:用户叫小", isFinal: true)
        #expect(cut.text == "好呀")
        #expect(cut.remembers.isEmpty)
    }

    @Test("记忆去重、更新、上限与敏感内容拦截")
    func memoryRules() {
        var m = QuickChatMemory()
        let first = m.remember("用户养了一只猫")
        let repeated = m.remember("用户养了一只猫")
        let detailed = m.remember("用户养了一只猫叫团子")
        #expect(first && !repeated && detailed)
        #expect(m.items.map(\.text) == ["用户养了一只猫叫团子"])

        for bad in ["密码是 abc", "电话 138-0013-8000", "卡 6222 0212 3456", "sk-abcd", "  "] {
            let accepted = m.remember(bad)
            #expect(!accepted, "不该记住：\(bad)")
        }
        let year = m.remember("用户 2027 年要去日本")
        #expect(year)

        for i in 0..<60 { m.remember("事情\(i)号") }
        #expect(m.items.count == QuickChatMemory.maxItems)
        #expect(m.items.last?.text == "事情59号")

        m.edit(id: m.items[0].id, text: " ")
        #expect(m.items.count == QuickChatMemory.maxItems - 1)
        #expect(QuickChatMemory(items: []).remembering("a[忘记:1]\nb") == "a忘记:1 b")
    }

    @Test("记忆落盘往返、仅本人可读，关闭时提示词不含记忆")
    func memoryStoreAndPrompt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("neko-mem-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = QuickChatMemoryStore(fileURL: dir.appendingPathComponent("m.json"))
        #expect(store.load().items.isEmpty)
        var m = QuickChatMemory()
        m.remember("用户叫小明", now: Date(timeIntervalSince1970: 1_800_000_000))
        store.save(m)
        #expect(store.load() == m)
        let perm = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.posixPermissions] as? Int
        #expect(perm == 0o600)

        let on = QuickChatPromptBuilder.buildSystemPrompt(petTitle: "", localContext: nil, memory: m)
        #expect(on.contains("1. 用户叫小明"))
        let off = QuickChatPromptBuilder.buildSystemPrompt(petTitle: "", localContext: nil)
        #expect(!off.contains("记住"))
        #expect(!off.contains("小明"))
    }

    @Test("本机回环端点判定严格防隐私外泄")
    func loopbackEndpointPolicy() {
        #expect(QuickChatEndpointPolicy.isLoopbackEndpoint(baseURL: "http://localhost:11434/v1") == true)
        #expect(QuickChatEndpointPolicy.isLoopbackEndpoint(baseURL: "http://ollama.localhost:11434/v1") == true)
        #expect(QuickChatEndpointPolicy.isLoopbackEndpoint(baseURL: "http://127.0.0.1:11434/v1") == true)
        #expect(QuickChatEndpointPolicy.isLoopbackEndpoint(baseURL: "http://127.0.1.5:8080/v1") == true)
        #expect(QuickChatEndpointPolicy.isLoopbackEndpoint(baseURL: "http://[::1]:11434/v1") == true)

        #expect(QuickChatEndpointPolicy.isLoopbackEndpoint(baseURL: "https://api.openai.com/v1") == false)
        #expect(QuickChatEndpointPolicy.isLoopbackEndpoint(baseURL: "http://192.168.1.20:11434/v1") == false)
        #expect(QuickChatEndpointPolicy.isLoopbackEndpoint(baseURL: "http://localhost.evil.com/v1") == false)
        #expect(QuickChatEndpointPolicy.isLoopbackEndpoint(baseURL: "ftp://localhost:11434/v1") == false)

        // 默认开关关闭时即使是本机也不注入；开关开启时远程接口同样被拦截
        #expect(QuickChatEndpointPolicy.shouldInjectLocalContext(enabled: false, baseURL: "http://localhost:11434/v1") == false)
        #expect(QuickChatEndpointPolicy.shouldInjectLocalContext(enabled: true, baseURL: "https://api.openai.com/v1") == false)
        #expect(QuickChatEndpointPolicy.shouldInjectLocalContext(enabled: true, baseURL: "http://localhost:11434/v1") == true)
    }

    @Test("AppConfig 默认关闭本地上下文注入，PetStateStore 正常导出只读上下文摘要")
    func configDefaultAndStateStoreContextSnapshot() throws {
        let legacy = Data(#"{"quickChatBaseURL":"http://localhost:11434/v1"}"#.utf8)
        let cfg = try JSONDecoder().decode(AppConfig.self, from: legacy)
        #expect(cfg.quickChatInjectLocalContext == false)

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: now)
        store.handle(PetEvent(
            kind: .preToolUse,
            conversationId: "c-ctx",
            message: "正在运行单元测试",
            project: "gemini-neko-pet",
            toolName: "run_command",
            toolCallId: "t1",
            timestamp: now
        ), now: now)

        let ctx = store.quickChatContextSnapshot(now: now)
        #expect(ctx.mood == .coding)
        #expect(ctx.latestProject == "gemini-neko-pet")
        #expect(ctx.latestToolName == "run_command")

        let prompt = QuickChatPromptBuilder.buildSystemPrompt(petTitle: "星光小猫", localContext: ctx)
        #expect(prompt.contains("gemini-neko-pet"))
        #expect(prompt.contains("run_command"))
    }
}

private extension QuickChatMemory {
    func remembering(_ text: String) -> String? {
        var copy = self
        copy.remember(text)
        return copy.items.last?.text
    }
}
