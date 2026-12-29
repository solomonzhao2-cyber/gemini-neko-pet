import Foundation
import Testing
@testable import NekoCore

@Suite("提醒内容与轻重")
struct ReplyDigestTests {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    @discardableResult
    private func send(_ store: PetStateStore, _ event: String, _ id: String, _ s: TimeInterval, _ extra: [String: Any] = [:]) throws -> EventEffect {
        var json: [String: Any] = ["hook_event_name": event, "session_id": id, "cwd": "/x/\(id)"]
        json.merge(extra) { $1 }
        let data = try JSONSerialization.data(withJSONObject: json)
        return store.handle(try PetEvent.decode(from: data, sourceApp: "app.claude", receivedAt: at(s)), now: at(s))
    }

    @Test("取一句话：结尾在问就取问题，否则取开头结论；记号、代码、表格都不要")
    func picksOneReadableLine() throws {
        let done = try #require(ReplyDigest(reply: "## 结果\n**改好了**，见 [a.swift](app/a.swift:3) 的 0.1.2 版。还有别的。\n```\n要删吗？\n```\n---"))
        #expect(done.line == "改好了，见 a.swift 的 0.1.2 版。")
        #expect(!done.asksUser)
        let ask = try #require(ReplyDigest(reply: "都改好了。\n\n| a | b |\n\n检查通过。要我现在提交吗？"))
        #expect(ask.line == "要我现在提交吗？")
        #expect(ask.asksUser)
        // 中间提过问题、结尾没问，不算在等你
        #expect(ReplyDigest(reply: "为什么会这样？因为缓存。\n已修好。")?.asksUser == false)
        #expect(ReplyDigest(reply: "Done. Should I push it?")?.line == "Should I push it?")
        #expect(ReplyDigest(reply: String(repeating: "长", count: 200))?.line.count == ReplyDigest.maxLineLength)
        #expect(ReplyDigest(reply: "```\ncode\n```\n---\n") == nil)
        #expect(ReplyDigest(reply: "") == nil)
    }

    @Test("停下时在问你：算在等你、不当成完成，回复不朗读；关掉开关就回到老样子")
    func questionCountsAsNeedsYou() throws {
        let store = PetStateStore(config: .default, now: t0)
        let ask = try send(store, "Stop", "a", 0, ["last_assistant_message": "改好了。\n要提交吗？"])
        #expect(ask.bubble?.title == "等你拿主意")
        #expect(ask.bubble?.body == "要提交吗？")
        #expect(ask.soundCue == .attention)
        #expect(ask.voiceText?.contains("提交") == false)
        #expect(ask.snapshot.conversations.first?.phase == .needsYou)

        let done = try send(store, "Stop", "b", 1, ["last_assistant_message": "尾巴改好了。"])
        #expect(done.bubble?.body.hasPrefix("尾巴改好了。") == true)
        #expect(done.voiceText?.contains("尾巴") == false)
        #expect(done.soundCue == .completion)

        var config = AppConfig.default
        config.replyDigestEnabled = false
        let off = try send(PetStateStore(config: config, now: t0), "Stop", "a", 0, ["last_assistant_message": "要提交吗？"])
        #expect(off.bubble?.title == "完成了")
        #expect(off.bubble?.body.contains("提交") == false)
    }

    @Test("在等你的一直举着：被普通完成盖住后会再举起来，你回了话就不再举")
    func heldBubbleComesBack() throws {
        let store = PetStateStore(config: .default, now: t0)
        try send(store, "Stop", "ask", 0, ["last_assistant_message": "要提交吗？"])
        try send(store, "UserPromptSubmit", "long", 1)
        // 跑很久的完成平时会一直留着，这时也要让位
        let done = try #require(try send(store, "Stop", "long", 200).bubble)
        #expect(done.expiresAt.timeIntervalSince(done.createdAt) == AppConfig.default.alertBubbleDisplaySeconds)
        #expect(store.expireBubbleIfNeeded(now: at(300)).bubble?.body == "要提交吗？")
        try send(store, "UserPromptSubmit", "ask", 301)
        #expect(store.expireBubbleIfNeeded(now: at(302)).bubble == nil)
    }

    @Test("回来汇总：两个以上才说，只算离开之后的，在等你的排最前")
    func welcomeBackSummary() throws {
        let store = PetStateStore(config: .default, now: t0)
        try send(store, "Stop", "old", 0)
        try send(store, "Stop", "a", 100)
        #expect(store.welcomeBack(awaySince: at(50), now: at(400)) == nil)
        try send(store, "Stop", "b", 110)
        try send(store, "Stop", "c", 120, ["last_assistant_message": "要提交吗？"])
        let bubble = try #require(store.welcomeBack(awaySince: at(50), now: at(400))?.bubble)
        #expect(bubble.body == "1 个在等你，2 个跑完了\n先看「c」：要提交吗？")
        #expect(bubble.conversationId == "c")
        #expect(store.snapshot(now: at(400)).unreadCount == 4)
    }

    @Test("几秒的小活不出声；不知道跑了多久的照常响")
    func quickTasksAreQuiet() {
        #expect(AppConfig.default.isQuickTask(seconds: 4))
        #expect(!AppConfig.default.isQuickTask(seconds: 0))
        #expect(!AppConfig.default.isQuickTask(seconds: 10))
    }
}
