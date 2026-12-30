import Foundation
import Testing
@testable import NekoCore

@Suite("AudioGatePolicy、坏配置容错与多会话审批超时回归")
struct AudioGatePolicyAndRobustnessTests {

    @Test("后台超时与反问提醒（.attention）绝不被 1.2s 延迟校验或前台静音吞音")
    func attentionAndApologyBypassCompletionDelayAndFrontmostMute() {
        var cfg = AppConfig.default
        cfg.soundMode = .all
        cfg.stopSoundDebounceSeconds = 1.2
        cfg.muteWhenSourceAppActive = true
        cfg.quickTaskSeconds = 10.0

        // 后台超时（.attention）与 AI 反问（.attention）：即便来源软件在前台、耗时短，也必须即时直出
        #expect(AudioGatePolicy.decideStopAudio(
            cue: .attention,
            bypassAudioGate: false,
            config: cfg,
            workDurationSeconds: 2.0,
            isSourceFrontmost: true
        ) == .playImmediate)

        // 报错（.apology）：即时直出
        #expect(AudioGatePolicy.decideStopAudio(
            cue: .apology,
            bypassAudioGate: false,
            config: cfg,
            workDurationSeconds: 2.0,
            isSourceFrontmost: true
        ) == .playImmediate)

        // 普通完成音（.completion）：受短活、前台静音与 1.2s 延迟防抖控制
        #expect(AudioGatePolicy.decideStopAudio(
            cue: .completion,
            bypassAudioGate: false,
            config: cfg,
            workDurationSeconds: 3.0,
            isSourceFrontmost: false
        ) == .quickMuted)

        #expect(AudioGatePolicy.decideStopAudio(
            cue: .completion,
            bypassAudioGate: false,
            config: cfg,
            workDurationSeconds: 30.0,
            isSourceFrontmost: true
        ) == .frontmostMuted)

        #expect(AudioGatePolicy.decideStopAudio(
            cue: .completion,
            bypassAudioGate: false,
            config: cfg,
            workDurationSeconds: 30.0,
            isSourceFrontmost: false
        ) == .deferred(1.2))

        // 静音档位统一拦截
        var muted = cfg
        muted.soundMode = .muted
        #expect(AudioGatePolicy.decideStopAudio(
            cue: .attention,
            bypassAudioGate: false,
            config: muted,
            workDurationSeconds: 30.0,
            isSourceFrontmost: false
        ) == .muted)
    }

    @Test("延迟完成音到期二次校验：仅 celebrating 且未静音未前台时播放")
    func deferredCompletionSecondaryEvaluation() {
        var cfg = AppConfig.default
        cfg.muteWhenSourceAppActive = true

        #expect(AudioGatePolicy.evaluateDeferredCompletion(
            sessionMood: .celebrating, cue: .completion, config: cfg, isSourceFrontmost: false
        ) == .play)
        #expect(AudioGatePolicy.evaluateDeferredCompletion(
            sessionMood: .thinking, cue: .completion, config: cfg, isSourceFrontmost: false
        ) == .staleSkipped)
        #expect(AudioGatePolicy.evaluateDeferredCompletion(
            sessionMood: .celebrating, cue: .completion, config: cfg, isSourceFrontmost: true
        ) == .frontmostMuted)
    }

    @Test("AppConfig 单字段类型损坏不重置其余有效配置，且极端数值被安全裁剪")
    func appConfigPerFieldFaultToleranceAndClamping() throws {
        let json = """
        {
          "configVersion": 2,
          "voiceEnabled": true,
          "selectedVRMModel": "claude_lady.vrm",
          "bluetoothLeadSilenceMs": 9999999,
          "soundVolume": 5.5,
          "debounceIntervalSeconds": "bad_string_type",
          "petWindowWidth": 99999,
          "wanderEnabled": "not_a_bool"
        }
        """
        let decoded = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
        #expect(decoded.voiceEnabled == true)
        #expect(decoded.selectedVRMModel == "claude_lady.vrm")
        #expect(decoded.bluetoothLeadSilenceMs == 2000)
        #expect(decoded.soundVolume == 1.0)
        #expect(decoded.debounceIntervalSeconds == AppConfig.default.debounceIntervalSeconds)
        #expect(decoded.petWindowWidth == 1200.0)
        #expect(decoded.wanderEnabled == AppConfig.default.wanderEnabled)
    }

    @Test("同秒多会话审批超时全部写入提醒历史，且无 ID 同名并行审批不碰撞、结案可干净撤回")
    func multiSessionApprovalTimeoutsAndSameNameFallbackResolution() throws {
        var cfg = AppConfig.default
        cfg.approvalPromptGraceSeconds = 1.5
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: cfg, now: t0)

        // 两个独立会话同时弹出权限窗
        let p1 = try PetEvent.decode(
            from: Data(#"{"hook_event_name":"PermissionRequest","session_id":"conv-a","tool_name":"Bash","cwd":"/tmp/proj-a"}"#.utf8),
            receivedAt: t0
        )
        let p2 = try PetEvent.decode(
            from: Data(#"{"hook_event_name":"PermissionRequest","session_id":"conv-b","tool_name":"Write","cwd":"/tmp/proj-b"}"#.utf8),
            receivedAt: t0
        )
        store.handle(p1, now: t0)
        store.handle(p2, now: t0)

        let effect = try #require(store.evaluatePendingApprovals(now: t0.addingTimeInterval(2.0)))
        // 两条审批都必须落进 recentAlerts 历史，不能互相覆盖丢掉前一个
        let histConvs = Set(effect.snapshot.recentAlerts.compactMap(\.conversationId))
        #expect(histConvs.contains("conv-a"))
        #expect(histConvs.contains("conv-b"))
        #expect(effect.snapshot.unreadCount == 2)

        // 同一会话内两个无 ID 同名审批（Bash）不碰撞覆盖，解决一个后另一个仍保留，全部解决后自动撤回未读
        let p1Second = try PetEvent.decode(
            from: Data(#"{"hook_event_name":"PermissionRequest","session_id":"conv-a","tool_name":"Bash","cwd":"/tmp/proj-a"}"#.utf8),
            receivedAt: t0.addingTimeInterval(2.1)
        )
        store.handle(p1Second, now: t0.addingTimeInterval(2.1))
        #expect(store.sessionState(for: "conv-a")?.pendingTools.count == 2)

        let post1 = try PetEvent.decode(
            from: Data(#"{"hook_event_name":"PostToolUse","session_id":"conv-a","tool_name":"Bash","tool_use_id":"u1"}"#.utf8),
            receivedAt: t0.addingTimeInterval(2.2)
        )
        store.handle(post1, now: t0.addingTimeInterval(2.2))
        // 还剩第二个 Bash 审批，未读不能提前撤回
        #expect(store.sessionState(for: "conv-a")?.pendingTools.count == 1)
        #expect(store.sessionState(for: "conv-a")?.unreadAlerts == 1)

        let post2 = try PetEvent.decode(
            from: Data(#"{"hook_event_name":"PostToolUse","session_id":"conv-a","tool_name":"Bash","tool_use_id":"u2"}"#.utf8),
            receivedAt: t0.addingTimeInterval(2.3)
        )
        store.handle(post2, now: t0.addingTimeInterval(2.3))
        // 两个都结案后，conv-a 未读自动撤回
        #expect(store.sessionState(for: "conv-a")?.pendingTools.isEmpty == true)
        #expect(store.sessionState(for: "conv-a")?.unreadAlerts == 0)
    }
}
