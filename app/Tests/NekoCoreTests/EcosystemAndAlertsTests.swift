import Foundation
import Testing
@testable import NekoCore

@Suite("批次 3.2：20 条提醒历史、精确 IDE 标识与 Claude Code 协议测试")
struct EcosystemAndAlertsTests {

    @Test("PetStateStore 维护 20 条关键提醒环形缓存，过滤非提醒噪声并支持回看与清空")
    func recentAlertsRingBufferAndRecall() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: base)

        // 普通思考气泡与摸头不应写入提醒历史
        store.handle(PetEvent(
            kind: .preInvocation,
            conversationId: "c-noise",
            message: "思考中噪声",
            project: "proj-a",
            timestamp: base
        ), now: base)
        _ = store.handleHeadpat(now: base.addingTimeInterval(2))
        #expect(store.snapshot(now: base.addingTimeInterval(3)).recentAlerts.isEmpty)

        // 连续写入 25 条 Stop 关键提醒，应按最新在前严格保留最近 20 条（第 6～25 条）
        for i in 1...25 {
            let t = base.addingTimeInterval(TimeInterval(10 + i))
            store.handle(PetEvent(
                kind: .stop,
                conversationId: "c-\(i)",
                status: "ok",
                message: "完成任务 #\(i)",
                project: "repo-\(i)",
                sourceApp: "com.google.antigravity",
                timestamp: t
            ), now: t)
        }

        let snap = store.snapshot(now: base.addingTimeInterval(40))
        #expect(snap.recentAlerts.count == PetStateStore.maxAlertHistoryCount)
        #expect(snap.recentAlerts.first?.body.contains("完成任务 #25") == true)
        #expect(snap.recentAlerts.first?.project == "repo-25")
        #expect(snap.recentAlerts.first?.sourceApp == "com.google.antigravity")
        #expect(snap.recentAlerts.last?.body.contains("完成任务 #6") == true)

        // 回看旧条目：重显气泡但不额外累加未读计数
        let unreadBefore = snap.unreadCount
        let targetItem = snap.recentAlerts[5]
        let (recalled, recallSnap) = store.recallAlert(id: targetItem.id, now: base.addingTimeInterval(45))
        #expect(recalled?.id == targetItem.id)
        #expect(recallSnap.bubble?.body == targetItem.body)
        #expect(recallSnap.bubble?.sourceApp == targetItem.sourceApp)
        #expect(recallSnap.bubble?.conversationId == "c-20")
        #expect(recallSnap.unreadCount == unreadBefore)

        // 久坐提醒作为轻提示：只播声弹临时气泡后自动消散，不占未读角标也不顶替关键提醒历史
        let sedentary = store.triggerSedentaryReminderNow(now: base.addingTimeInterval(50))
        #expect(sedentary.soundCue == .attention)
        #expect(sedentary.voicePhraseKey == .sedentary)
        #expect(sedentary.bubble?.isAlert == false)
        let afterSedentary = store.snapshot(now: base.addingTimeInterval(51))
        #expect(afterSedentary.unreadCount == unreadBefore)
        #expect(afterSedentary.recentAlerts.count == 20)
        #expect(afterSedentary.recentAlerts.first?.body.contains("完成任务 #25") == true)

        // 清空提醒历史
        let cleared = store.clearAlertHistory(now: base.addingTimeInterval(52))
        #expect(cleared.recentAlerts.isEmpty)
    }

    @Test("Codex 直达链接：只认 Codex 且编号必须是 UUID")
    func codexConversationLink() {
        let id = "0199a213-81c0-7800-8aa1-bbab2a035a53"
        #expect(AgentKind.codex.conversationURL(id: id)?.absoluteString == "codex://threads/\(id)")
        #expect(AgentKind.codex.conversationURL(id: "new?prompt=x") == nil)
        #expect(AgentKind.claudeCode.conversationURL(id: id) == nil)
        #expect(AgentKind.antigravity.conversationURL(id: id) == nil)
    }

    @Test("IDEFocusIdentifierResolver 优先精确 Bundle ID 与白名单别名，绝不模糊匹配")
    func exactBundleIDResolverRejectsFuzzyMatches() {
        // 精确 __CFBundleIdentifier 直通
        #expect(IDEFocusIdentifierResolver.resolveBundleIdentifier(for: "com.google.antigravity") == "com.google.antigravity")
        #expect(IDEFocusIdentifierResolver.resolveBundleIdentifier(for: "com.microsoft.VSCode") == "com.microsoft.VSCode")
        #expect(IDEFocusIdentifierResolver.resolveBundleIdentifier(for: "com.anthropic.claudefordesktop") == "com.anthropic.claudefordesktop")
        #expect(IDEFocusIdentifierResolver.resolveBundleIdentifier(for: "com.todesktop.230313mzl4w4u92") == "com.todesktop.230313mzl4w4u92")

        // 受控白名单别名映射
        #expect(IDEFocusIdentifierResolver.resolveBundleIdentifier(for: "antigravity") == "com.google.antigravity")
        #expect(IDEFocusIdentifierResolver.resolveBundleIdentifier(for: "vscode") == "com.microsoft.VSCode")
        #expect(IDEFocusIdentifierResolver.resolveBundleIdentifier(for: "iTerm.app") == "com.googlecode.iterm2")
        #expect(IDEFocusIdentifierResolver.resolveBundleIdentifier(for: "Apple_Terminal") == "com.apple.Terminal")
        #expect(IDEFocusIdentifierResolver.resolveBundleIdentifier(for: "claude") == "com.anthropic.claudefordesktop")

        // 短词或未知应用名一律返回 nil，避免模糊子串误切窗口
        #expect(IDEFocusIdentifierResolver.resolveBundleIdentifier(for: "code") == nil)
        #expect(IDEFocusIdentifierResolver.resolveBundleIdentifier(for: "term") == nil)
        #expect(IDEFocusIdentifierResolver.resolveBundleIdentifier(for: "Unknown IDE") == nil)
        #expect(IDEFocusIdentifierResolver.resolveBundleIdentifier(for: "   ") == nil)

        // 友好展示名翻译
        #expect(IDEFocusIdentifierResolver.friendlyDisplayName(for: "com.google.antigravity") == "Antigravity")
        #expect(IDEFocusIdentifierResolver.friendlyDisplayName(for: "com.todesktop.230313mzl4w4u92") == "Cursor")
        #expect(IDEFocusIdentifierResolver.friendlyDisplayName(for: "com.anthropic.claudefordesktop") == "Claude")
    }

    @Test("Claude Code 字段完整兼容：UserPromptSubmit / PostToolUseFailure / SubagentStop / tool_use_id")
    func claudeCodeHookEventsAndStateMachine() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: t0)

        // 1) UserPromptSubmit -> .preInvocation（提取 session_id 与 cwd 项目名）
        let promptPayload = Data(#"""
        {"hook_event_name":"UserPromptSubmit","session_id":"cc-1","cwd":"/Users/dev/my-claude-app","prompt":"修一个 bug"}
        """#.utf8)
        let ev1 = try PetEvent.decode(from: promptPayload, sourceApp: "com.googlecode.iterm2", receivedAt: t0)
        #expect(ev1.kind == .preInvocation)
        #expect(ev1.conversationId == "cc-1")
        #expect(ev1.project == "my-claude-app")
        #expect(ev1.sourceApp == "com.googlecode.iterm2")
        store.handle(ev1, now: t0)
        #expect(store.snapshot(now: t0).mood == .thinking)

        // 2) PreToolUse (tool_use_id) -> 挂起审批追踪
        let preToolPayload = Data(#"""
        {"hook_event_name":"PreToolUse","session_id":"cc-1","tool_name":"Bash","tool_use_id":"toolu_01ABC"}
        """#.utf8)
        let ev2 = try PetEvent.decode(from: preToolPayload, receivedAt: t0.addingTimeInterval(1))
        #expect(ev2.kind == .preToolUse)
        #expect(ev2.toolName == "Bash")
        #expect(ev2.toolCallId == "toolu_01ABC")
        store.handle(ev2, now: t0.addingTimeInterval(1))
        #expect(store.sessionState(for: "cc-1")?.pendingTools["toolu_01ABC"] != nil)

        // 3) PostToolUseFailure (同一 tool_use_id) -> 精确解除挂起工具，绝不误报或加未读
        let failPayload = Data(#"""
        {"hook_event_name":"PostToolUseFailure","session_id":"cc-1","tool_name":"Bash","tool_use_id":"toolu_01ABC","error":"command exited with 1"}
        """#.utf8)
        let ev3 = try PetEvent.decode(from: failPayload, receivedAt: t0.addingTimeInterval(2))
        #expect(ev3.kind == .postToolUse)
        #expect(ev3.toolCallId == "toolu_01ABC")
        #expect(ev3.status == "error")
        let eff3 = store.handle(ev3, now: t0.addingTimeInterval(2))
        #expect(store.sessionState(for: "cc-1")?.pendingTools.isEmpty == true)
        #expect(eff3.soundCue == nil)
        #expect(eff3.bubble == nil)
        #expect(eff3.snapshot.unreadCount == 0)
        #expect(eff3.snapshot.recentAlerts.isEmpty)

        // 4) SubagentStop -> .stop 且默认 fullyIdle == false，静默保持干活态不提前庆祝
        let subStopPayload = Data(#"""
        {"hook_event_name":"SubagentStop","session_id":"cc-1","agent_id":"sub-7"}
        """#.utf8)
        let ev4 = try PetEvent.decode(from: subStopPayload, receivedAt: t0.addingTimeInterval(3))
        #expect(ev4.kind == .stop)
        #expect(ev4.fullyIdle == false)
        let eff4 = store.handle(ev4, now: t0.addingTimeInterval(3))
        #expect(eff4.snapshot.mood == .coding)
        #expect(eff4.soundCue == nil)
        #expect(eff4.bubble == nil)
        #expect(eff4.snapshot.unreadCount == 0)

        // 5) Notification(permission_prompt) -> 中文权限确认提醒并写入历史
        let notifPayload = Data(#"""
        {"hook_event_name":"Notification","session_id":"cc-1","notification_type":"permission_prompt"}
        """#.utf8)
        let ev5 = try PetEvent.decode(from: notifPayload, receivedAt: t0.addingTimeInterval(4))
        #expect(ev5.kind == .notification)
        #expect(ev5.message?.contains("权限确认") == true)
        let eff5 = store.handle(ev5, now: t0.addingTimeInterval(4))
        #expect(eff5.snapshot.recentAlerts.count == 1)
        #expect(eff5.snapshot.recentAlerts.first?.project == "my-claude-app")

        // 6) 最终 Stop -> 触发完成提醒并记录到最近提醒
        let stopPayload = Data(#"""
        {"hook_event_name":"Stop","session_id":"cc-1","stop_hook_active":false}
        """#.utf8)
        let ev6 = try PetEvent.decode(from: stopPayload, receivedAt: t0.addingTimeInterval(5))
        #expect(ev6.kind == .stop)
        #expect(ev6.fullyIdle == nil)
        let eff6 = store.handle(ev6, now: t0.addingTimeInterval(5))
        #expect(eff6.snapshot.mood == .celebrating)
        #expect(eff6.soundCue == .completion)
        #expect(eff6.snapshot.recentAlerts.count == 2)
    }

    @Test("提醒按 AI 工具区分：看载荷不看启动程序，角标记录两家未读，回看时名字不丢")
    func alertsAreTaggedByAgent() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: t0)
        func send(_ json: String, _ offset: TimeInterval, sourceApp: String? = nil) throws -> EventEffect {
            let at = t0.addingTimeInterval(offset)
            return store.handle(try PetEvent.decode(from: Data(json.utf8), sourceApp: sourceApp, receivedAt: at), now: at)
        }

        // 在 Antigravity 内置终端里跑的 Claude Code，仍要认成 Claude Code
        let claude = try send(#"{"hook_event_name":"Stop","session_id":"cc","transcript_path":"/Users/dev/.claude/projects/a/1.jsonl","background_tasks":[]}"#, 0, sourceApp: "com.google.antigravity")
        #expect(claude.bubble?.agent == .claudeCode)
        #expect(claude.bubble?.title == "完成了")
        #expect(claude.snapshot.unreadAgents == [.claudeCode])

        let agy = try send(#"{"hookEventName":"Stop","conversationId":"agy","terminationReason":"NO_TOOL_CALL","fullyIdle":true}"#, 1)
        #expect(agy.bubble?.agent == .antigravity)
        #expect(agy.snapshot.unreadAgents == [.claudeCode, .antigravity])
        let oldest = try #require(agy.snapshot.recentAlerts.last)
        #expect(store.recallAlert(id: oldest.id, now: t0.addingTimeInterval(2)).snapshot.bubble?.agent == .claudeCode)

        // 手动调试载荷与 Gemini CLI 认不出，沿用原来的样子
        let manual = try send(#"{"event":"stop","conversationId":"dbg"}"#, 3)
        #expect(manual.bubble?.agent == nil)
        #expect(manual.bubble?.title == "任务完成")
        #expect(try PetEvent.decode(from: Data(#"{"hook_event_name":"Stop","session_id":"g","transcript_path":"/Users/dev/.gemini/tmp/x.json"}"#.utf8)).agent == nil)
    }

    @Test("国产几家：按会话记录位置或独有字段认来源，通知里叫对名字，标识能切回软件", arguments: [
        (#""transcript_path":"/Users/dev/.workbuddy/projects/a/1.jsonl""#, "com.example.x", AgentKind.workBuddy),
        (#""prompt":"hi""#, "com.workbuddy.workbuddy", .workBuddy),
        (#""transcript_path":"/Users/dev/.codebuddy/projects/a/1.jsonl""#, "com.tencent.codebuddycn", .codeBuddy),
        (#""transcript_path":"/Users/dev/.qoder/projects/a/transcript/1.jsonl""#, "com.qoder.app", .qoder),
        (#""transcript_path":"/Users/dev/.qoder-cn/projects/a/1.jsonl""#, "com.qodercn.app", .qoder),
        (#""workspace_roots":["/x/shop"]"#, "cn.trae.app", .trae),
        // 在这些软件的终端里跑 Claude Code，仍是 Claude Code
        (#""transcript_path":"/Users/dev/.claude/projects/a/1.jsonl""#, "com.workbuddy.workbuddy", .claudeCode)
    ])
    func domesticAgents(field: String, sourceApp: String, expected: AgentKind) throws {
        func decode(_ event: String, _ extra: String = "") throws -> PetEvent {
            let json = #"{"session_id":"s","cwd":"/x/shop","hook_event_name":""# + event + "\"," + field + extra + "}"
            return try PetEvent.decode(from: Data(json.utf8), sourceApp: sourceApp)
        }
        #expect(try decode("Stop").agent == expected)
        let asking = try decode("Notification", #","notification_type":"permission_prompt","message":"needs permission""#)
        #expect(asking.message?.hasPrefix(expected.displayName) == true)
        #expect(IDEFocusIdentifierResolver.resolveBundleIdentifier(for: sourceApp) == sourceApp)
    }

    @Test("WorkBuddy 与 Trae：命令跑多久都不猜成等审批；明说了才提醒")
    func domesticApprovalsAreNotGuessed() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        for field in [#""transcript_path":"/Users/dev/.workbuddy/projects/a/1.jsonl""#, #""workspace_roots":["/x/shop"]"#] {
            let store = PetStateStore(config: .default, now: t0)
            func send(_ event: String, _ s: TimeInterval, _ call: String) throws {
                let at = t0.addingTimeInterval(s)
                let json = #"{"session_id":"s","tool_name":"Bash","hook_event_name":""# + event + "\"," + field + call + "}"
                _ = store.handle(try PetEvent.decode(from: Data(json.utf8), receivedAt: at), now: at)
            }
            try send("PreToolUse", 0, #","tool_use_id":"c1""#)
            #expect(store.evaluatePendingApprovals(now: t0.addingTimeInterval(300)) == nil)
            try send("PreToolUse", 301, #","tool_use_id":"c2""#)
            #expect(store.sessionState(for: "s")?.pendingTools.count == 1)
            try send("PermissionRequest", 302, "")
            #expect(store.evaluatePendingApprovals(now: t0.addingTimeInterval(320)) != nil)
        }
    }

    @Test("Claude Code 停下但子智能体仍在跑不算完成；接口报错要提醒；续跑后再停不重复计未读")
    func claudeStopVariants() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: t0)
        func send(_ json: String, _ offset: TimeInterval) throws -> EventEffect {
            let at = t0.addingTimeInterval(offset)
            return store.handle(try PetEvent.decode(from: Data(json.utf8), receivedAt: at), now: at)
        }
        let waiting = try send(#"{"hook_event_name":"Stop","session_id":"cc","background_tasks":[{"id":"1","type":"subagent","status":"running"}]}"#, 0)
        #expect(waiting.bubble == nil)
        #expect(waiting.snapshot.unreadCount == 0)

        _ = try send(#"{"hook_event_name":"Stop","session_id":"cc","stop_hook_active":false,"background_tasks":[]}"#, 1)
        let again = try send(#"{"hook_event_name":"Stop","session_id":"cc","stop_hook_active":true,"background_tasks":[]}"#, 20)
        #expect(again.bubble?.title == "完成了")
        #expect(again.snapshot.unreadCount == 1)

        let failed = try send(#"{"hook_event_name":"StopFailure","session_id":"cc2","error":"rate_limit"}"#, 30)
        #expect(failed.bubble?.title == "出错了")
        #expect(failed.bubble?.body.contains("rate_limit") == true)
        #expect(failed.soundCue == .apology)
    }

    @Test("Codex：认得出来源；审批请求等一会儿没动静才提醒；命令失败不误报；打断不算完成")
    func codexHookEvents() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: t0)
        func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
        func send(_ event: String, _ s: TimeInterval, _ extra: String = "") throws -> EventEffect {
            let json = #"{"session_id":"cx","turn_id":"t1","model":"gpt","cwd":"/x/shop","transcript_path":null,"hook_event_name":""# + event + "\"" + extra + "}"
            return store.handle(try PetEvent.decode(from: Data(json.utf8), receivedAt: at(s)), now: at(s))
        }
        let bash1 = #","tool_name":"Bash","tool_use_id":"c1""#
        let bash2 = #","tool_name":"Bash","tool_use_id":"c2""#

        // 失败的命令没有「工具结束」：再久也不能当成在等审批
        _ = try send("UserPromptSubmit", 0)
        _ = try send("PreToolUse", 1, bash1)
        #expect(store.evaluatePendingApprovals(now: at(300)) == nil)

        // 明确请求审批：先等等，没动静才提醒；命令跑完自动撤回
        _ = try send("PreToolUse", 301, bash2)
        #expect(store.sessionState(for: "cx")?.pendingTools.count == 1)
        #expect(try send("PermissionRequest", 302, #","tool_name":"Bash""#).bubble == nil)
        #expect(store.evaluatePendingApprovals(now: at(305)) == nil)
        let asking = try #require(store.evaluatePendingApprovals(now: at(320)))
        #expect(asking.bubble?.conversationId != nil)
        #expect(asking.bubble?.agent == .codex)
        #expect(asking.snapshot.conversations.first?.phase == .needsYou)
        #expect(try send("PostToolUse", 330, bash2).snapshot.unreadCount == 0)

        let done = try send("Stop", 340, #","stop_hook_active":false,"last_assistant_message":"好了""#)
        #expect(done.bubble?.title == "完成了")
        #expect(done.bubble?.project == "shop")
        #expect(done.soundCue == .completion)

        // 自动审批很快通过：不提醒
        _ = try send("UserPromptSubmit", 400)
        _ = try send("PreToolUse", 401, bash1)
        _ = try send("PermissionRequest", 402, #","tool_name":"Bash""#)
        _ = try send("PostToolUse", 406, bash1)
        #expect(store.evaluatePendingApprovals(now: at(500)) == nil)

        // 用户按了打断：安静收工
        let stopped = try send("Interrupt", 510)
        #expect(stopped.bubble == nil && stopped.soundCue == nil)
        #expect(stopped.snapshot.unreadCount == 0)
        #expect(store.sessionState(for: "cx")?.mood == .idle)
    }

    @Test("看过即消：回到来源软件并动过键鼠才消，只消那一家；人不在时不误消")
    func seenAlertsClearPerSourceApp() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: t0)
        func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
        func send(_ json: String, _ s: TimeInterval, _ app: String) throws {
            store.handle(try PetEvent.decode(from: Data(json.utf8), sourceApp: app, receivedAt: at(s)), now: at(s))
        }
        try send(#"{"hookEventName":"Stop","conversationId":"agy","fullyIdle":true}"#, 0, "app.agy")
        try send(#"{"hook_event_name":"Stop","session_id":"cc"}"#, 1, "app.claude")
        let inClaude: (String) -> Bool = { $0 == "app.claude" }

        // 软件一直在前台但提醒后没人动过键鼠：人可能走开了，要留着
        #expect(store.acknowledgeSeenAlerts(lastInputAt: at(0.5), now: at(60), isFrontmost: inClaude) == nil)
        // 刚弹出来还没看清，也不消
        #expect(store.acknowledgeSeenAlerts(lastInputAt: at(2), now: at(3), isFrontmost: inClaude) == nil)
        let seen = try #require(store.acknowledgeSeenAlerts(lastInputAt: at(61), now: at(62), isFrontmost: inClaude))
        #expect(seen.unreadAgents == [.antigravity])
        #expect(seen.bubble == nil)
        #expect(seen.recentAlerts.count == 2)
    }

    @Test("对话列表：每个对话一行；同时完成时只消看过的那个，点一条也只消那一条")
    func conversationsAreListedAndClearedOneByOne() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: t0)
        func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
        func send(_ json: String, _ s: TimeInterval) throws {
            store.handle(try PetEvent.decode(from: Data(json.utf8), sourceApp: "app.claude", receivedAt: at(s)), now: at(s))
        }
        try send(#"{"hook_event_name":"UserPromptSubmit","session_id":"a","cwd":"/x/shop","session_title":"修登录页"}"#, 0)
        try send(#"{"hook_event_name":"UserPromptSubmit","session_id":"b","cwd":"/x/shop"}"#, 1)
        try send(#"{"hook_event_name":"UserPromptSubmit","session_id":"c","cwd":"/x/blog"}"#, 2)
        #expect(store.snapshot(now: at(3)).conversations.map(\.name) == ["blog", "shop", "修登录页"])

        try send(#"{"hook_event_name":"Stop","session_id":"a"}"#, 10)
        #expect(store.snapshot(now: at(10)).bubble?.project == "修登录页")
        try send(#"{"hook_event_name":"StopFailure","session_id":"b","error":"rate_limit"}"#, 11)
        #expect(store.updateConversationTitles(["b": "改首页", "没见过的": "忽略"], now: at(11)) != nil)
        #expect(store.updateConversationTitles(["b": "改首页"], now: at(11)) == nil)
        // 情绪回落后仍记得是出错还是完成
        _ = store.evaluateMoodDecay(now: at(60))
        let both = store.snapshot(now: at(60)).conversations
        #expect(both.map(\.phase) == [.failed, .done, .working])
        #expect(both.map(\.name) == ["改首页", "修登录页", "blog"])

        // 人在 Claude 里、正停在 b：只消 b；a 是提醒之前看的，不算
        let views = ["a": ConversationView(viewedAt: at(5), isCurrent: false), "b": ConversationView(viewedAt: at(6), isCurrent: true)]
        #expect(store.acknowledgeSeenAlerts(lastInputAt: at(8), now: at(61), views: views) { _ in true } == nil)
        let seenB = try #require(store.acknowledgeSeenAlerts(lastInputAt: at(61), now: at(62), views: views) { _ in true })
        #expect(seenB.conversations.map(\.id) == ["a", "c"])
        #expect(seenB.unreadCount == 1)
        // 点开过 a 之后，即使人已经离开那个软件也算看过
        let viewedA = ["a": ConversationView(viewedAt: at(70), isCurrent: true)]
        #expect(store.acknowledgeSeenAlerts(lastInputAt: at(70), now: at(71), views: viewedA) { _ in false }?.unreadCount == 0)

        // 点气泡只消它自己那个对话
        try send(#"{"hook_event_name":"Stop","session_id":"a"}"#, 80)
        try send(#"{"hook_event_name":"Notification","session_id":"c","notification_type":"permission_prompt"}"#, 81)
        #expect(store.snapshot(now: at(81)).conversations.first?.phase == .needsYou)
        #expect(store.snapshot(now: at(81)).bubble?.conversationId == "c")
        #expect(store.acknowledgeCurrentBubble(now: at(82)) == "c")
        #expect(store.snapshot(now: at(82)).conversations.filter(\.phase.isAlert).map(\.id) == ["a"])
        #expect(store.acknowledgeConversation("a", now: at(83)).unreadCount == 0)
        #expect(store.acknowledgeCurrentBubble(now: at(84)) == nil)
    }

    @Test("误报收敛：续跑自动撤回，内部子智能体不撤；挂着后台命令先等，有动静作废，满时限才提醒")
    func falseAlertsAreWithdrawnOrDeferred() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: t0)
        func send(_ json: String, _ s: TimeInterval) throws -> EventEffect {
            let at = t0.addingTimeInterval(s)
            return store.handle(try PetEvent.decode(from: Data(json.utf8), receivedAt: at), now: at)
        }
        let ask = #"{"hook_event_name":"Notification","session_id":"cc","notification_type":"permission_prompt"}"#
        let waiting = #"{"hook_event_name":"Stop","session_id":"cc","background_tasks":[{"id":"1","type":"shell","status":"running"}]}"#

        #expect(try send(#"{"hook_event_name":"Stop","session_id":"cc"}"#, 0).snapshot.unreadCount == 1)
        #expect(try send(#"{"hook_event_name":"PreToolUse","session_id":"cc","agent_id":"a","tool_name":"Read","tool_use_id":"x"}"#, 1).snapshot.unreadCount == 1)
        _ = try send(#"{"hook_event_name":"PostToolUse","session_id":"cc","agent_id":"a","tool_name":"Read","tool_use_id":"x"}"#, 2)
        let resumed = try send(#"{"hook_event_name":"PreToolUse","session_id":"cc","tool_name":"Bash","tool_use_id":"t1"}"#, 3)
        #expect(resumed.snapshot.unreadCount == 0)
        #expect(resumed.snapshot.bubble == nil)

        // 等你点允许：并行的另一个工具先结束不撤，真正放行后才撤
        _ = try send(#"{"hook_event_name":"PreToolUse","session_id":"cc","tool_name":"Read","tool_use_id":"t2"}"#, 4)
        _ = try send(ask, 5)
        #expect(try send(#"{"hook_event_name":"PostToolUse","session_id":"cc","tool_name":"Read","tool_use_id":"t2"}"#, 6).snapshot.unreadCount == 1)
        #expect(try send(#"{"hook_event_name":"PostToolUse","session_id":"cc","tool_name":"Bash","tool_use_id":"t1"}"#, 7).snapshot.unreadCount == 0)

        #expect(try send(waiting, 10).bubble == nil)
        #expect(try send(#"{"hook_event_name":"PreToolUse","session_id":"cc","tool_name":"Bash","tool_use_id":"t3"}"#, 60).snapshot.unreadCount == 0)
        #expect(store.takeDueDeferredStops(now: t0.addingTimeInterval(500)).isEmpty)

        #expect(try send(waiting, 600).bubble == nil)
        #expect(store.takeDueDeferredStops(now: t0.addingTimeInterval(2300)).isEmpty)
        let due = store.takeDueDeferredStops(now: t0.addingTimeInterval(2401))
        #expect(due.count == 1)
        let alert = store.handle(try #require(due.first))
        #expect(alert.bubble?.title == "后台还在跑")
        #expect(alert.snapshot.unreadCount == 1)
        #expect(store.takeDueDeferredStops(now: t0.addingTimeInterval(4000)).isEmpty)
    }

    @Test("Trae 项目名提取：从 workspace_roots 取首项非空路径，全空时回退 cwd")
    func traeWorkspaceRootsProjectExtraction() throws {
        let traePayload = Data(#"""
        {"hook_event_name":"Stop","session_id":"trae-1","workspace_roots":["","   ","/Users/dev/trae-demo","/Users/dev/other"]}
        """#.utf8)
        let ev1 = try PetEvent.decode(from: traePayload)
        #expect(ev1.agent == .trae)
        #expect(ev1.project == "trae-demo")

        let fallbackPayload = Data(#"""
        {"hook_event_name":"Stop","session_id":"trae-2","workspace_roots":[""," / "],"cwd":"/Users/dev/fallback-repo"}
        """#.utf8)
        let ev2 = try PetEvent.decode(from: fallbackPayload)
        #expect(ev2.agent == .trae)
        #expect(ev2.project == "fallback-repo")
    }

    @Test("单次静默调用（silenceReason）不写永久子智能体黑名单、不干扰同 conversationId 交互会话，且审计 gate 完整通过脱敏白名单")
    func singleInvocationSilenceDoesNotPoisonConversationOrDiagnostics() {
        let base = Date(timeIntervalSince1970: 1_700_005_000)
        let store = PetStateStore(config: .default, now: base)

        // 1) 桌面端先正常交互进入工作态
        let active = store.handle(PetEvent(
            kind: .preInvocation,
            conversationId: "conv-shared",
            project: "demo",
            agent: .antigravity,
            timestamp: base
        ), now: base)
        #expect(active.snapshot.mood == .thinking)
        #expect(store.sessionState(for: "conv-shared") != nil)

        // 2) 中途被脚本以 --conversation conv-shared -p 续跑并静默 Stop：绝不能删除既有交互 session，也不加未读/不发声
        let silenced = store.handle(PetEvent(
            kind: .stop,
            conversationId: "conv-shared",
            status: "ok",
            fullyIdle: true,
            silenceReason: .procHeadless,
            agent: .antigravity,
            timestamp: base.addingTimeInterval(5)
        ), now: base.addingTimeInterval(5))
        #expect(silenced.soundCue == nil)
        #expect(silenced.bubble == nil)
        #expect(silenced.snapshot.unreadCount == 0)
        #expect(store.sessionState(for: "conv-shared")?.mood == .thinking)

        // 3) 用户切回桌面端（或带 NEKO_SILENT=0）正常结束 conv-shared：必须照常响铃与弹气泡
        let realDone = store.handle(PetEvent(
            kind: .stop,
            conversationId: "conv-shared",
            status: "ok",
            fullyIdle: true,
            agent: .antigravity,
            timestamp: base.addingTimeInterval(15)
        ), now: base.addingTimeInterval(15))
        #expect(realDone.soundCue == .completion)
        #expect(realDone.snapshot.unreadCount == 1)
        #expect(realDone.bubble?.isAlert == true)

        // 4) 三种静默 gate 标签全部严格兼容 DiagnosticsReport 白名单（不被截断也不被脱敏成 <redacted>）
        for reason in [PetSilenceReason.envNested, .procHeadless, .procNested] {
            let line = "2026-12-31T03:00:00Z kind=stop agent=antigravity type=- bg=false conv=conv-sha subagent=false fullyIdle=true reason=NO_TOOL_CALL tool=- debounced=false cue=none gate=\(reason.auditGateLabel) unread=0"
            let sanitized = DiagnosticsReportBuilder.sanitizeAuditLines(from: Data(line.utf8)).first
            #expect(sanitized?.contains("gate=\(reason.auditGateLabel)") == true)
            #expect(sanitized?.contains("<redacted>") == false)
        }
    }
}
