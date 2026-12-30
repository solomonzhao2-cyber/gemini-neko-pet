import Foundation
import Testing
@testable import NekoCore

/// 载荷照 2026-12-30 从真实 Claude Code 2.1.332 录到的写
@Suite("提醒准不准：后台没跑完不喊，弹权限马上喊")
struct AlertAccuracyTests {
    private let t0 = Date(timeIntervalSince1970: 1_798_601_560)

    private func makeStore() -> PetStateStore {
        var config = AppConfig()
        // 用户实际就是关着的，不能靠它兜底
        config.approvalReminderEnabled = false
        return PetStateStore(config: config)
    }

    @discardableResult
    private func send(_ store: PetStateStore, _ name: String, _ seconds: Double, _ extra: String = "", id: String = "cc") throws -> EventEffect {
        let json = #"{"hook_event_name":"\#(name)","session_id":"\#(id)","transcript_path":"/Users/dev/.claude/projects/p/\#(id).jsonl"\#(extra)}"#
        return store.handle(try PetEvent.decode(from: Data(json.utf8), receivedAt: t0.addingTimeInterval(seconds)))
    }

    private func shell(_ command: String, id: String = "b1") -> String {
        #","background_tasks":[{"id":"\#(id)","type":"shell","status":"running","command":"\#(command)"}],"session_crons":[]"#
    }
    private let finished = #","background_tasks":[],"session_crons":[]"#
    private let bash = #","tool_name":"Bash""#

    @Test func 后台命令跑二十分钟也不喊跑完才喊一次() throws {
        let store = makeStore()
        try send(store, "UserPromptSubmit", 0)
        #expect(try send(store, "Stop", 5, shell("swift test")).bubble == nil)
        #expect(store.takeDueDeferredStops(now: t0.addingTimeInterval(1205)).isEmpty)
        try send(store, "UserPromptSubmit", 1206)
        let done = try send(store, "Stop", 1210, finished)
        #expect(done.soundCue == .completion)
        #expect(done.snapshot.unreadCount == 1)
    }

    @Test func 后台半小时没完就如实说还在跑而不是完成同一条不再等第二次() throws {
        let store = makeStore()
        try send(store, "UserPromptSubmit", 0)
        try send(store, "Stop", 5, shell("./odd-server"))
        let due = try #require(store.takeDueDeferredStops(now: t0.addingTimeInterval(1806)).first)
        let alert = store.handle(due)
        #expect(alert.bubble?.title == "后台还在跑")
        #expect(alert.soundCue == .attention)
        try send(store, "UserPromptSubmit", 1900)
        #expect(try send(store, "Stop", 1910, shell("./odd-server")).soundCue == .completion)
    }

    @Test func 开发服务器不会结束所以停下就算完成() throws {
        for command in ["npm run dev", "python3 -m http.server 8000", "tail -f app.log", "npx vite", "docker compose up"] {
            #expect(BackgroundWork.isLongLived(command: command), "\(command)")
            let store = makeStore()
            try send(store, "UserPromptSubmit", 0)
            #expect(try send(store, "Stop", 5, shell(command)).soundCue == .completion)
        }
        for command in ["npm run build", "vite build", "swift test", "./scripts/check.sh", "sleep 20", "docker compose build", "tar -xf a.tar"] {
            #expect(!BackgroundWork.isLongLived(command: command), "\(command)")
        }
    }

    @Test func 自己定了闹钟等醒来不算完成闹钟失灵才喊() throws {
        let store = makeStore()
        let parts = Calendar.current.dateComponents([.hour, .minute, .day, .month], from: t0.addingTimeInterval(1500))
        let cron = "\(parts.minute!) \(parts.hour!) \(parts.day!) \(parts.month!) *"
        func crons(_ schedule: String, _ recurring: Bool) -> String {
            #","background_tasks":[],"session_crons":[{"id":"c","schedule":"\#(schedule)","recurring":\#(recurring)}]"#
        }
        try send(store, "UserPromptSubmit", 0)
        #expect(try send(store, "Stop", 5, crons(cron, false)).bubble == nil)
        #expect(store.takeDueDeferredStops(now: t0.addingTimeInterval(1400)).isEmpty)
        #expect(store.takeDueDeferredStops(now: t0.addingTimeInterval(1700)).count == 1)
        // 每天固定跑的不影响这一轮算完成
        try send(store, "UserPromptSubmit", 1800)
        #expect(try send(store, "Stop", 1810, crons("0 9 * * 1-5", true)).soundCue == .completion)
    }

    @Test func 后台还在跑但在问你就马上喊() throws {
        let store = makeStore()
        for (index, type) in ["shell", "subagent"].enumerated() {
            let at = Double(index) * 100
            try send(store, "UserPromptSubmit", at)
            let asking = try send(store, "Stop", at + 5, #","background_tasks":[{"id":"x","type":"\#(type)","command":"swift test"}],"last_assistant_message":"测试在跑。\n要不要顺便推送？""#)
            #expect(asking.bubble?.title == "等你拿主意", "\(type)")
        }
    }

    @Test func 弹权限两秒内喊六秒后那条通知不重复点完就撤() throws {
        let store = makeStore()
        try send(store, "UserPromptSubmit", 0)
        try send(store, "PreToolUse", 1, bash + #","tool_use_id":"t1""#)
        try send(store, "PermissionRequest", 1, bash)
        #expect(store.evaluatePendingApprovals(now: t0.addingTimeInterval(2)) == nil)
        let alert = try #require(store.evaluatePendingApprovals(now: t0.addingTimeInterval(3)))
        #expect(alert.soundCue == .attention)
        #expect(alert.bubble?.title == "在等你")
        // 等你十几分钟，气泡也得还在
        #expect(try #require(alert.bubble).expiresAt >= t0.addingTimeInterval(1700))
        let repeated = try send(store, "Notification", 7, #","notification_type":"permission_prompt""#)
        #expect(repeated.soundCue == nil)
        #expect(repeated.snapshot.unreadCount == 1)
        let resolved = try send(store, "PostToolUse", 60, bash + #","tool_use_id":"t1""#)
        #expect(resolved.snapshot.unreadCount == 0)
        #expect(store.currentBubble == nil)
    }

    @Test func 自动放行的不打扰没弹权限的慢命令也不误报() throws {
        let store = makeStore()
        store.updateConfig(AppConfig(approvalReminderEnabled: true))
        try send(store, "PreToolUse", 0, bash + #","tool_use_id":"t1""#)
        try send(store, "PermissionRequest", 0, bash)
        try send(store, "PostToolUse", 1, bash + #","tool_use_id":"t1""#)
        #expect(store.evaluatePendingApprovals(now: t0.addingTimeInterval(5)) == nil)
        try send(store, "PreToolUse", 6, bash + #","tool_use_id":"t2""#)
        #expect(store.evaluatePendingApprovals(now: t0.addingTimeInterval(400)) == nil)
    }

    @Test func 旧版接入没有即时信号时六秒那条照样喊() throws {
        let store = makeStore()
        try send(store, "PreToolUse", 0, bash + #","tool_use_id":"t1""#)
        #expect(try send(store, "Notification", 6, #","notification_type":"permission_prompt""#).soundCue == .attention)
    }

    @Test func 拒绝之后没有工具结束信号它继续干活就撤() throws {
        let store = makeStore()
        try send(store, "PreToolUse", 0, bash + #","tool_use_id":"t1""#)
        try send(store, "PermissionRequest", 0, bash)
        #expect(store.evaluatePendingApprovals(now: t0.addingTimeInterval(2)) != nil)
        #expect(try send(store, "PreToolUse", 20, #","tool_name":"Read","tool_use_id":"t2""#).snapshot.unreadCount == 0)
    }

    @Test func 主对话停下后后台子智能体要权限也喊() throws {
        let store = makeStore()
        let inner = #","agent_id":"sub1""#
        try send(store, "UserPromptSubmit", 0)
        try send(store, "PreToolUse", 3, bash + inner + #","tool_use_id":"s1""#)
        try send(store, "PermissionRequest", 3, bash + inner)
        try send(store, "Stop", 3.5, #","background_tasks":[{"id":"a","type":"subagent"}]"#)
        #expect(store.evaluatePendingApprovals(now: t0.addingTimeInterval(5)) != nil)
        #expect(try send(store, "PostToolUse", 9, bash + inner + #","tool_use_id":"s1""#).snapshot.unreadCount == 0)
    }

    @Test func 向你提问和交计划也马上喊只喊一次() throws {
        for tool in ["AskUserQuestion", "ExitPlanMode"] {
            let store = makeStore()
            let name = #","tool_name":"\#(tool)""#
            try send(store, "PreToolUse", 0, name + #","tool_use_id":"q1""#)
            try send(store, "PermissionRequest", 0, name)
            #expect(store.evaluatePendingApprovals(now: t0.addingTimeInterval(2)) != nil, "\(tool)")
            #expect(store.evaluatePendingApprovals(now: t0.addingTimeInterval(9)) == nil, "\(tool)")
            #expect(try send(store, "PostToolUse", 60, name + #","tool_use_id":"q1""#).snapshot.unreadCount == 0)
        }
    }

    @Test func 完成之后才到的子智能体结束不会又变回干活中() throws {
        let store = makeStore()
        try send(store, "UserPromptSubmit", 0)
        try send(store, "Stop", 5, finished)
        try send(store, "SubagentStop", 7, #","agent_id":"sub9""#)
        #expect(store.sessionState(for: "cc")?.mood == .celebrating)
        #expect(store.snapshot(now: t0.addingTimeInterval(8)).unreadCount == 1)
    }

    @Test func Antigravity提问马上喊答完就撤普通命令不猜() throws {
        let store = makeStore()
        func antigravity(_ name: String, _ tool: String, _ id: String, _ seconds: Double) throws -> EventEffect {
            let json = #"{"hookEventName":"\#(name)","conversationId":"ag","toolCall":{"id":"\#(id)","name":"\#(tool)"}}"#
            return store.handle(try PetEvent.decode(from: Data(json.utf8), receivedAt: t0.addingTimeInterval(seconds)))
        }
        _ = try antigravity("PreToolUse", "run_command", "r1", 0)
        #expect(store.evaluatePendingApprovals(now: t0.addingTimeInterval(300)) == nil)
        _ = try antigravity("PostToolUse", "run_command", "r1", 301)
        _ = try antigravity("PreToolUse", "ask_question", "q1", 302)
        #expect(store.evaluatePendingApprovals(now: t0.addingTimeInterval(304))?.bubble?.title == "在等你")
        #expect(try antigravity("PostToolUse", "ask_question", "q1", 400).snapshot.unreadCount == 0)
    }
}
