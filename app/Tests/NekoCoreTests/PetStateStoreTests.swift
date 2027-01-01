import Foundation
import Testing
@testable import NekoCore

@Suite("NekoCore 状态机、分级卡审批与协议解析测试")
struct PetStateStoreTests {

    @Test("按 conversationId 隔离并按优先级聚合 apologizing > celebrating > coding > thinking > idle")
    func multiConversationPriorityAggregation() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: t0)

        #expect(store.snapshot(now: t0).mood == .idle)

        let e1 = store.handle(PetEvent(kind: .preInvocation, conversationId: "conv-a", timestamp: t0))
        #expect(e1.snapshot.mood == .thinking)
        #expect(e1.snapshot.activeSessionCount == 1)

        let e2 = store.handle(PetEvent(kind: .preToolUse, conversationId: "conv-b", toolName: "bash", timestamp: t0.addingTimeInterval(1)))
        #expect(e2.snapshot.mood == .coding)
        #expect(e2.snapshot.activeSessionCount == 2)

        let e3 = store.handle(PetEvent(kind: .stop, conversationId: "conv-a", status: "ok", timestamp: t0.addingTimeInterval(2)))
        #expect(e3.snapshot.mood == .celebrating)
        #expect(e3.soundCue == .completion)
        #expect(e3.snapshot.unreadCount == 1)

        let e4 = store.handle(PetEvent(kind: .stop, conversationId: "conv-c", status: "error", message: "编译失败", timestamp: t0.addingTimeInterval(3)))
        #expect(e4.snapshot.mood == .apologizing)
        #expect(e4.soundCue == .apology)
        #expect(e4.snapshot.unreadCount == 2)

        // 点击已读只清除已完成/报错会话，不打断仍在干活的 conv-b
        let afterAck = store.acknowledgeAlerts(now: t0.addingTimeInterval(4))
        #expect(afterAck.unreadCount == 0)
        #expect(afterAck.hasUnreadAlert == false)
        #expect(afterAck.mood == .coding)
        #expect(store.sessionState(for: "conv-b")?.mood == .coding)
        #expect(store.sessionState(for: "conv-a")?.mood == .idle)
        #expect(store.sessionState(for: "conv-c")?.mood == .idle)
    }

    @Test("防抖仅作用于 PreInvocation/PreToolUse，Stop 永不去重、永不节流")
    func debounceAndStopNeverThrottled() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var config = AppConfig.default
        config.debounceIntervalSeconds = 0.5
        let store = PetStateStore(config: config, now: t0)

        let firstTool = store.handle(PetEvent(kind: .preToolUse, conversationId: "conv-1", toolName: "read_file", toolCallId: "t1", timestamp: t0))
        #expect(firstTool.debounced == false)

        // 0.1s 内同一 toolCallId 重复 PreToolUse 被防抖丢弃
        let rapidTool = store.handle(PetEvent(kind: .preToolUse, conversationId: "conv-1", toolName: "read_file", toolCallId: "t1", timestamp: t0.addingTimeInterval(0.1)))
        #expect(rapidTool.debounced == true)

        // 0.01s 内连续两次 Stop 必须全部生效、全部响铃、全部计入未读
        let stop1 = store.handle(PetEvent(kind: .stop, conversationId: "conv-1", message: "完成1", timestamp: t0.addingTimeInterval(0.11)))
        let stop2 = store.handle(PetEvent(kind: .stop, conversationId: "conv-1", message: "完成2", timestamp: t0.addingTimeInterval(0.12)))
        #expect(stop1.debounced == false)
        #expect(stop2.debounced == false)
        #expect(stop1.soundCue == .completion)
        #expect(stop2.soundCue == .completion)
        #expect(stop2.snapshot.unreadCount == 2)
        #expect(stop2.bubble?.body == "完成2")
    }

    @Test("外部扁平 JSON 与 Antigravity 原生 Hook JSON 兼容解析及异常输入校验")
    func eventDecodingValidation() throws {
        // 1) 手动调试扁平格式
        let flatJSON = """
        {"event":"Stop","conversation_id":"c-42","project":"gemini-neko-pet","message":"切片 1 测通啦"}
        """
        let flatEvent = try PetEvent.decode(from: Data(flatJSON.utf8))
        #expect(flatEvent.kind == .stop)
        #expect(flatEvent.conversationId == "c-42")
        #expect(flatEvent.project == "gemini-neko-pet")
        #expect(flatEvent.message == "切片 1 测通啦")

        // 2) Antigravity 原生 PreToolUse 载荷
        let preToolJSON = """
        {
          "hookEventName": "PreToolUse",
          "conversationId": "agy-conv-99",
          "workspacePaths": ["/Users/me/Projects/gemini-neko-pet"],
          "cwd": "/Users/me/Projects/gemini-neko-pet",
          "toolCall": { "id": "toolu_01", "name": "run_command", "args": { "CommandLine": "swift test" } },
          "stepIdx": 7
        }
        """
        let preTool = try PetEvent.decode(from: Data(preToolJSON.utf8))
        #expect(preTool.kind == .preToolUse)
        #expect(preTool.conversationId == "agy-conv-99")
        #expect(preTool.toolName == "run_command")
        #expect(preTool.toolCallId == "toolu_01")
        #expect(preTool.project == "gemini-neko-pet")

        // 3) Antigravity 原生 PostToolUse 带 error
        let postErrJSON = """
        {
          "hookEventName": "PostToolUse",
          "conversationId": "agy-conv-99",
          "toolCall": { "id": "toolu_01", "name": "run_command" },
          "error": "exit status 1"
        }
        """
        let postErr = try PetEvent.decode(from: Data(postErrJSON.utf8))
        #expect(postErr.kind == .postToolUse)
        #expect(postErr.status == "error")
        #expect(postErr.message == "exit status 1")

        // 4) Antigravity 原生 Stop（USER_CANCELED / NO_TOOL_CALL / ERROR）
        let canceledJSON = """
        {"hookEventName":"Stop","conversationId":"agy-conv-99","terminationReason":"USER_CANCELED","fullyIdle":true}
        """
        let canceled = try PetEvent.decode(from: Data(canceledJSON.utf8))
        #expect(canceled.kind == .stop)
        #expect(canceled.status == "cancelled")
        #expect(canceled.terminationReason == "USER_CANCELED")

        let normalStopJSON = """
        {"hookEventName":"Stop","conversationId":"agy-conv-99","terminationReason":"NO_TOOL_CALL","fullyIdle":true}
        """
        let normalStop = try PetEvent.decode(from: Data(normalStopJSON.utf8))
        #expect(normalStop.kind == .stop)
        #expect(normalStop.status == "ok")

        // 5) 非法载荷拦截
        #expect(throws: PetEventParseError.emptyPayload) {
            _ = try PetEvent.decode(from: Data())
        }
        #expect(throws: PetEventParseError.missingEventKind) {
            _ = try PetEvent.decode(from: Data("{\"message\":\"no event\"}".utf8))
        }
        #expect(throws: PetEventParseError.unknownEventKind("totally_unknown")) {
            _ = try PetEvent.decode(from: Data("{\"event\":\"totally_unknown\"}".utf8))
        }
    }

    @Test("分级卡审批启发式：快速工具 15s、慢速工具 60s，提前结束不误报且同次仅提醒一次")
    func tieredApprovalTimeoutHeuristic() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var cfg = AppConfig.default
        cfg.approvalReminderEnabled = true
        let store = PetStateStore(config: cfg, now: t0)

        // 快速工具 edit_file：14s 不触发，15s 触发一次，16s 不重复骚扰
        store.handle(PetEvent(kind: .preToolUse, conversationId: "fast-conv", project: "neko", toolName: "edit_file", toolCallId: "t-fast", timestamp: t0))
        #expect(store.evaluatePendingApprovals(now: t0.addingTimeInterval(14.9)) == nil)

        let fastAlert = store.evaluatePendingApprovals(now: t0.addingTimeInterval(15.0))
        #expect(fastAlert != nil)
        #expect(fastAlert?.soundCue == .attention)
        #expect(fastAlert?.snapshot.mood == .apologizing)
        #expect(fastAlert?.snapshot.unreadCount == 1)
        #expect(fastAlert?.bubble?.title == "可能在等审批")

        // 已提醒过的同一次调用不再重复刷屏
        #expect(store.evaluatePendingApprovals(now: t0.addingTimeInterval(16.0)) == nil)

        // 用户点击已读后，若工具仍挂起则回到 coding 状态
        let acked = store.acknowledgeAlerts(now: t0.addingTimeInterval(17.0))
        #expect(acked.unreadCount == 0)
        #expect(acked.mood == .coding)

        // PostToolUse 到达后清理挂起工具
        store.handle(PetEvent(kind: .postToolUse, conversationId: "fast-conv", toolName: "edit_file", toolCallId: "t-fast", timestamp: t0.addingTimeInterval(18.0)))
        #expect(store.sessionState(for: "fast-conv")?.hasPendingTools == false)

        // 慢速工具 run_command：15s 和 59s 都不触发，60s 触发
        let t1 = t0.addingTimeInterval(100)
        store.handle(PetEvent(kind: .preToolUse, conversationId: "slow-conv", project: "neko", toolName: "run_command", toolCallId: "t-slow", timestamp: t1))
        #expect(store.evaluatePendingApprovals(now: t1.addingTimeInterval(15.0)) == nil)
        #expect(store.evaluatePendingApprovals(now: t1.addingTimeInterval(59.9)) == nil)
        let slowAlert = store.evaluatePendingApprovals(now: t1.addingTimeInterval(60.0))
        #expect(slowAlert != nil)
        #expect(slowAlert?.soundCue == .attention)
        #expect(slowAlert?.snapshot.mood == .apologizing)

        // 若工具在 15s 前收到 Stop（如用户取消），静默归位且绝不误报卡审批或报错
        let t2 = t0.addingTimeInterval(300)
        store.handle(PetEvent(kind: .preToolUse, conversationId: "cancel-conv", toolName: "write_file", toolCallId: "t-cancel", timestamp: t2))
        let stopEffect = store.handle(PetEvent(kind: .stop, conversationId: "cancel-conv", status: "cancelled", terminationReason: "USER_CANCELED", timestamp: t2.addingTimeInterval(5.0)))
        #expect(stopEffect.soundCue == nil)
        #expect(stopEffect.bubble == nil)
        #expect(store.sessionState(for: "cancel-conv")?.mood == .idle)
        #expect(store.evaluatePendingApprovals(now: t2.addingTimeInterval(25.0)) == nil)
    }

    @Test("防误报回归：Stop(fullyIdle:false)、PostToolUse 中间报错、并发多工具与非审批工具绝不误报")
    func antiFalsePositiveRegressionSuite() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: t0)

        // 1) Stop(fullyIdle: false) 说明仍有后台任务等待唤醒，绝不弹完成气泡/不加未读/不发声
        let bgStopJSON = """
        {"hookEventName":"Stop","conversationId":"bg-1","terminationReason":"NO_TOOL_CALL","fullyIdle":false}
        """
        let bgStopEvent = try PetEvent.decode(from: Data(bgStopJSON.utf8), receivedAt: t0)
        #expect(bgStopEvent.fullyIdle == false)
        let bgEffect = store.handle(bgStopEvent, now: t0)
        #expect(bgEffect.soundCue == nil)
        #expect(bgEffect.bubble == nil)
        #expect(bgEffect.snapshot.unreadCount == 0)
        #expect(bgEffect.snapshot.mood == .coding)

        // 2) PostToolUse 带 error 属于 Agent 中间试错，绝不报警/不加未读/不弹红气泡
        let postErr = store.handle(
            PetEvent(kind: .postToolUse, conversationId: "bg-1", status: "error", message: "exit status 1", toolName: "run_command", toolCallId: "cmd-1", timestamp: t0.addingTimeInterval(1))
        )
        #expect(postErr.soundCue == nil)
        #expect(postErr.bubble == nil)
        #expect(postErr.snapshot.unreadCount == 0)
        #expect(postErr.snapshot.mood == .thinking)

        // 3) 非审批长耗时工具（invoke_subagent / read_file）在开启卡审批提醒下超过 120s 也不应误报卡审批
        var approvalOnCfg = AppConfig.default
        approvalOnCfg.approvalReminderEnabled = true
        let approvalOnStore = PetStateStore(config: approvalOnCfg, now: t0)
        approvalOnStore.handle(PetEvent(kind: .preToolUse, conversationId: "sub-1", toolName: "invoke_subagent", toolCallId: "s-1", timestamp: t0))
        approvalOnStore.handle(PetEvent(kind: .preToolUse, conversationId: "sub-1", toolName: "read_file", toolCallId: "s-2", timestamp: t0.addingTimeInterval(1)))
        #expect(approvalOnStore.evaluatePendingApprovals(now: t0.addingTimeInterval(120)) == nil)

        // 4) 默认配置（卡审批关闭）下同一回合并行两个工具，先结束一个不清空另一个且仍保持 .coding
        store.handle(PetEvent(kind: .preToolUse, conversationId: "par-1", toolName: "edit_file", toolCallId: "p-1", timestamp: t0))
        store.handle(PetEvent(kind: .preToolUse, conversationId: "par-1", toolName: "write_file", toolCallId: "p-2", timestamp: t0))
        store.handle(PetEvent(kind: .postToolUse, conversationId: "par-1", toolName: "edit_file", toolCallId: "p-1", timestamp: t0.addingTimeInterval(2)))
        #expect(store.sessionState(for: "par-1")?.pendingTools.keys.contains("p-2") == true)
        #expect(store.sessionState(for: "par-1")?.mood == .coding)
        store.handle(PetEvent(kind: .postToolUse, conversationId: "par-1", toolName: "write_file", toolCallId: "p-2", timestamp: t0.addingTimeInterval(3)))
        #expect(store.sessionState(for: "par-1")?.hasPendingTools == false)

        // 5) 真实 Stop(fullyIdle: true) 触发 1 条未读与庆祝气泡；同会话开启新一轮 PreInvocation 自动回收旧未读并清除残留告警气泡
        let done = store.handle(PetEvent(kind: .stop, conversationId: "bg-1", status: "ok", terminationReason: "NO_TOOL_CALL", fullyIdle: true, timestamp: t0.addingTimeInterval(10)))
        #expect(done.soundCue == .completion)
        #expect(done.snapshot.unreadCount == 1)
        #expect(done.snapshot.bubble?.isAlert == true)

        let nextTurn = store.handle(PetEvent(kind: .preInvocation, conversationId: "bg-1", timestamp: t0.addingTimeInterval(15)))
        #expect(nextTurn.snapshot.unreadCount == 0)
        #expect(nextTurn.snapshot.bubble == nil)
        #expect(store.sessionState(for: "bg-1")?.mood == .thinking)
        // par-1 已结束工具调用，bg-1 在思考中，全局聚合为 thinking
        #expect(nextTurn.snapshot.mood == .thinking)
    }

    @Test("12 路多会话并发交替压测：零串台、Stop 零漏报、优先级聚合精确")
    func multiSessionConcurrencyStressMatrix() {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: base)
        var stopCount = 0

        for i in 0..<12 {
            let conv = "conv-\(i)"
            let offset = Double(i) * 0.05
            store.handle(PetEvent(kind: .preInvocation, conversationId: conv, project: "proj-\(i)", timestamp: base.addingTimeInterval(offset)))
            store.handle(PetEvent(kind: .preToolUse, conversationId: conv, toolName: i % 2 == 0 ? "edit_file" : "run_command", toolCallId: "call-\(i)", timestamp: base.addingTimeInterval(offset + 0.02)))

            if i % 3 == 0 {
                // 连续两次 Stop 必须全部计入，永不节流
                let s1 = store.handle(PetEvent(kind: .stop, conversationId: conv, status: "ok", timestamp: base.addingTimeInterval(offset + 0.03)))
                let s2 = store.handle(PetEvent(kind: .stop, conversationId: conv, status: "ok", timestamp: base.addingTimeInterval(offset + 0.035)))
                #expect(s1.debounced == false && s2.debounced == false)
                stopCount += 2
            } else if i % 3 == 1 {
                let err = store.handle(PetEvent(kind: .stop, conversationId: conv, status: "error", terminationReason: "ERROR", timestamp: base.addingTimeInterval(offset + 0.04)))
                #expect(err.snapshot.mood == .apologizing)
                stopCount += 1
            }
        }

        let snap = store.snapshot(now: base.addingTimeInterval(2.0))
        #expect(snap.unreadCount == stopCount)
        #expect(snap.mood == .apologizing)
        // 未结束的 4 路会话（i = 2, 5, 8, 11）仍保持 coding
        for activeIdx in [2, 5, 8, 11] {
            #expect(store.sessionState(for: "conv-\(activeIdx)")?.mood == .coding)
        }
    }

    @Test("三档声音控制、配置持久化与摸头互动冷却")
    func soundModeConfigAndHeadpatCooldown() throws {
        // 1) 三档声音规则验证
        #expect(SoundMode.all.allows(cue: .completion) == true)
        #expect(SoundMode.all.allows(cue: .headpat) == true)
        #expect(SoundMode.importantOnly.allows(cue: .completion) == true)
        #expect(SoundMode.importantOnly.allows(cue: .apology) == true)
        #expect(SoundMode.importantOnly.allows(cue: .attention) == true)
        #expect(SoundMode.importantOnly.allows(cue: .headpat) == false)
        #expect(SoundMode.muted.allows(cue: .completion) == false)
        #expect(SoundMode.muted.allows(cue: .headpat) == false)

        // 2) 配置读写持久化
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-cfg-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let storeFile = AppConfigStore(fileURL: tmpDir.appendingPathComponent("config.json"))
        var cfg = AppConfig.default
        cfg.soundMode = .importantOnly
        storeFile.save(cfg)
        let loaded = storeFile.load()
        #expect(loaded.soundMode == .importantOnly)

        // 3) 摸头互动不破坏进行中任务，且冷却期内防刷屏
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let stateStore = PetStateStore(config: cfg, now: t0)
        stateStore.handle(PetEvent(kind: .preToolUse, conversationId: "work-1", toolName: "edit_file", timestamp: t0))

        let pat1 = stateStore.handleHeadpat(now: t0.addingTimeInterval(0.5))
        #expect(pat1.debounced == false)
        #expect(pat1.soundCue == .headpat)
        #expect(pat1.snapshot.headpatCount == 1)
        #expect(pat1.snapshot.mood == .coding)
        #expect(pat1.bubble?.title == "摸头互动 ♥")

        // 0.3s 后再次摸头在冷却期内被防抖
        let pat2 = stateStore.handleHeadpat(now: t0.addingTimeInterval(0.8))
        #expect(pat2.debounced == true)
        #expect(pat2.snapshot.headpatCount == 1)

        // 冷却过后可再次触发
        let pat3 = stateStore.handleHeadpat(now: t0.addingTimeInterval(2.0))
        #expect(pat3.debounced == false)
        #expect(pat3.snapshot.headpatCount == 2)
        #expect(pat3.voicePhraseKey == .headpat2)
    }

    @Test("久坐提醒周期、配置向后兼容解码与 SessionStart 人设开关标记同步")
    func sedentaryReminderLegacyConfigAndPersonaFlag() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-s4-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // 1) 模拟切片 3 老版仅含 soundMode 的 config.json + 历史残留 persona_enabled，验证向后兼容解码不崩且主动清理旧开关
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let cfgURL = tmpDir.appendingPathComponent("config.json")
        let legacyPersonaFlagURL = tmpDir.appendingPathComponent("persona_enabled")
        try Data("1\n".utf8).write(to: legacyPersonaFlagURL)
        try Data(#"{"soundMode":"important_only","personaInjectionEnabled":true}"#.utf8).write(to: cfgURL)

        let cfgStore = AppConfigStore(fileURL: cfgURL)
        var loaded = cfgStore.load()
        #expect(loaded.soundMode == .importantOnly)
        #expect(loaded.voiceEnabled == false) // 用户嫌合成语音难听，默认改为关闭
        #expect(loaded.wanderEnabled == true)
        #expect(!FileManager.default.fileExists(atPath: legacyPersonaFlagURL.path))

        // 2) 保存配置后不会再写回 persona_enabled
        cfgStore.save(loaded)
        #expect(!FileManager.default.fileExists(atPath: legacyPersonaFlagURL.path))

        // 3) 久坐提醒计时器验证（设为 120s：119s 不触发，120s 触发一次且重置计时，121s 不重复触发）
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        loaded.sedentaryReminderEnabled = true
        loaded.sedentaryReminderIntervalSeconds = 120
        let stateStore = PetStateStore(config: loaded, now: t0)

        #expect(stateStore.evaluateSedentaryReminder(now: t0.addingTimeInterval(119)) == nil)
        let alert = stateStore.evaluateSedentaryReminder(now: t0.addingTimeInterval(120))
        #expect(alert != nil)
        #expect(alert?.soundCue == .attention)
        #expect(alert?.voicePhraseKey == .sedentary)
        #expect(alert?.bubble?.title == "久坐提醒 ☕")
        #expect(alert?.bubble?.isAlert == false)
        // 久坐为轻提示：不加未读红点/右上角角标、不进历史，气泡到期后自动消散
        #expect(alert?.snapshot.unreadCount == 0)
        #expect(alert?.snapshot.recentAlerts.isEmpty == true)
        #expect(stateStore.evaluateSedentaryReminder(now: t0.addingTimeInterval(121)) == nil)
        let afterExpire = stateStore.expireBubbleIfNeeded(now: t0.addingTimeInterval(120 + loaded.bubbleDisplaySeconds + 1))
        #expect(afterExpire.bubble == nil)
        #expect(afterExpire.unreadCount == 0)
    }

    @Test("多部位点戳反应与旧版 Live2D 配置兼容解码")
    func multiRegionPokeAndLegacyConfigMigration() throws {
        // 旧版含 renderMode="auto" 与 selectedLive2DModel 的 config.json 须无损解码并自动迁至 .vrm
        let legacyJSON = #"{"renderMode":"auto","selectedLive2DModel":"mao_pro/mao_pro.model3.json"}"#
        let decoded = try JSONDecoder().decode(AppConfig.self, from: Data(legacyJSON.utf8))
        #expect(decoded.renderMode == .vrm)

        // 多部位点戳差异化回复验证
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var cfg = AppConfig.default
        cfg.headpatCooldownSeconds = 0.5
        let store = PetStateStore(config: cfg, now: t0)
        let facePoke = store.handlePoke(region: "face", now: t0)
        #expect(facePoke.bubble?.title == "捏捏脸蛋 ♥")
        let tailPoke = store.handlePoke(region: "tail", now: t0.addingTimeInterval(1.0))
        #expect(tailPoke.bubble?.title == "尾巴警告 ✦")
    }

    @Test("3D VRM 目录扫描、偏好解析与配置持久化")
    func vrmCatalogAndConfigPersistence() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-vrm-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let catalog = VRMModelCatalog(rootURL: tmpDir)
        catalog.ensureDirectoriesExist()
        #expect(catalog.scanModels().isEmpty)
        #expect(catalog.resolveActiveModel(preferredRelativePath: nil) == nil)

        try Data("vrm-a".utf8).write(to: catalog.modelsDirectoryURL.appendingPathComponent("alpha.vrm"))
        let subDir = catalog.modelsDirectoryURL.appendingPathComponent("neko", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try Data("vrm-b".utf8).write(to: subDir.appendingPathComponent("maiden.vrm"))
        try Data("ignore".utf8).write(to: subDir.appendingPathComponent("readme.txt"))

        let models = catalog.scanModels()
        #expect(models.count == 2)
        #expect(catalog.resolveActiveModel(preferredRelativePath: "neko/maiden.vrm")?.displayName == "maiden")
        #expect(catalog.resolveActiveModel(preferredRelativePath: "missing.vrm")?.relativePath == "alpha.vrm")

        let cfgStore = AppConfigStore(fileURL: tmpDir.appendingPathComponent("config.json"))
        var cfg = AppConfig.default
        cfg.renderMode = .vrm
        cfg.selectedVRMModel = "neko/maiden.vrm"
        cfg.vrmQualityMode = .high
        cfgStore.save(cfg)

        let loaded = cfgStore.load()
        #expect(loaded.renderMode == .vrm)
        #expect(loaded.selectedVRMModel == "neko/maiden.vrm")
        #expect(loaded.vrmQualityMode == .high)

        // 老版本 config.json 含已移除的 vrmChibiHeadScaleEnabled / pomodoro / bongoCat / persona / edgeTTSTimeoutSeconds 字段仍无损解码
        let legacyJSON = """
        {
          "renderMode": "vrm",
          "selectedVRMModel": "neko/maiden.vrm",
          "vrmChibiHeadScaleEnabled": true,
          "bongoCatTypingEnabled": true,
          "personaInjectionEnabled": true,
          "pomodoroFocusMinutes": 30,
          "edgeTTSTimeoutSeconds": 3,
          "growthXP": 888,
          "petScale": 1.15
        }
        """
        let legacyDecoded = try JSONDecoder().decode(AppConfig.self, from: Data(legacyJSON.utf8))
        #expect(legacyDecoded.renderMode == .vrm)
        #expect(legacyDecoded.selectedVRMModel == "neko/maiden.vrm")
        #expect(abs(legacyDecoded.petScale - 1.15) < 0.001)
        let reencoded = try String(decoding: JSONEncoder().encode(legacyDecoded), as: UTF8.self)
        #expect(!reencoded.contains("edgeTTSTimeoutSeconds"))
    }

    @Test("没选模型时用 Gemini 娘，停用的旧猫娘不再出现")
    func vrmDefaultsToGeminiAndSkipsRetired() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-vrm-stage-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let catalog = VRMModelCatalog(rootURL: tmpDir)
        catalog.ensureDirectoriesExist()

        // 1) 空目录安全返回 nil
        #expect(catalog.resolveActiveModel(preferredRelativePath: nil) == nil)

        // 2) 停用的旧猫娘还在目录里，也不列出、不自动挑、指名也不用
        for name in ["VRM1_Sample.vrm", "gemini_loli.vrm", "gemini_maiden.vrm", "gemini_mature.vrm", "GeminiNeko.vrm"] {
            try Data("old".utf8).write(to: catalog.modelsDirectoryURL.appendingPathComponent(name))
        }
        #expect(catalog.scanModels().isEmpty)
        #expect(catalog.resolveActiveModel(preferredRelativePath: "gemini_maiden.vrm") == nil)

        // 3) 没选、选了停用的、选的文件没了，都是 Gemini 娘；自己放的模型照用
        for name in ["alpha.vrm", "gemini_tripo.vrm"] {
            try Data("new".utf8).write(to: catalog.modelsDirectoryURL.appendingPathComponent(name))
        }
        for preferred in [nil, "gemini_loli.vrm", "deleted.vrm"] {
            #expect(catalog.resolveActiveModel(preferredRelativePath: preferred)?.relativePath == "gemini_tripo.vrm")
        }
        #expect(catalog.resolveActiveModel(preferredRelativePath: "alpha.vrm")?.relativePath == "alpha.vrm")

        // 4) 历史配置文件中的废弃 renderMode "evolution" 应无损迁移为 .sprite
        let legacyJSON = Data(#"{"renderMode":"evolution"}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(AppConfig.self, from: legacyJSON)
        #expect(decodedLegacy.renderMode == .sprite)
    }

    @Test("配置未知枚举值逐字段容错不清空持久化数据，且支持 VRMQualityMode 持久化")
    func configUnknownEnumFallbackPreservesData() throws {
        let futureJSON = Data(#"""
        {
          "growthXP": 4505,
          "petScale": 1.24,
          "renderMode": "future_mode_v9",
          "soundMode": "future_sound_v9",
          "growthSelection": "future_stage_v9",
          "vrmQualityMode": "future_ultra_v9"
        }
        """#.utf8)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: futureJSON)
        #expect(abs(decoded.petScale - 1.24) < 0.001)
        #expect(decoded.renderMode == AppConfig.default.renderMode)
        #expect(decoded.soundMode == AppConfig.default.soundMode)
        #expect(decoded.vrmQualityMode == .balanced)

        let ecoJSON = Data(#"{"petScale": 0.92, "vrmQualityMode": "eco"}"#.utf8)
        let decodedEco = try JSONDecoder().decode(AppConfig.self, from: ecoJSON)
        #expect(abs(decodedEco.petScale - 0.92) < 0.001)
        #expect(decodedEco.vrmQualityMode == .eco)
    }

    @Test("双源显隐状态机正确叠加用户隐藏与全屏自动隐藏，且唤醒不破坏全屏勿扰")
    func dualSourceVisibilityStateMachine() {
        var state = PetVisibilityState()
        #expect(state.isEffectivelyHidden == false)

        // 用户手动隐藏 -> 实际隐藏变化
        #expect(state.toggleUserHidden() == true)
        #expect(state.isHiddenByUser == true)
        #expect(state.isEffectivelyHidden == true)

        // 已用户隐藏时叠加全屏隐藏 -> 实际状态仍为隐藏，不重复触发变更
        #expect(state.setFullscreenHidden(true) == false)
        #expect(state.isHiddenByFullscreen == true)
        #expect(state.isEffectivelyHidden == true)

        // 全屏退出时，由于用户仍处于手动隐藏，桌宠应继续保持隐藏
        #expect(state.setFullscreenHidden(false) == false)
        #expect(state.isHiddenByUser == true)
        #expect(state.isEffectivelyHidden == true)

        // 再次进入全屏后，二次启动 wakeFromUser 只清用户隐藏，仍尊重全屏自动隐藏
        #expect(state.setFullscreenHidden(true) == false)
        #expect(state.wakeFromUser() == false)
        #expect(state.isHiddenByUser == false)
        #expect(state.isHiddenByFullscreen == true)
        #expect(state.isEffectivelyHidden == true)

        // 退出全屏后立刻恢复可见
        #expect(state.setFullscreenHidden(false) == true)
        #expect(state.isEffectivelyHidden == false)
    }

    @Test("BossKeyShortcut 默认 ⌃⌥⌘H、支持无 ⌘ 组合、拦截非法裸键与 AppConfig 兼容解码")
    func bossKeyShortcutValidationAndPersistence() throws {
        let def = BossKeyShortcut.default
        #expect(def.displayString == "⌃⌥⌘H")
        #expect(def.menuKeyEquivalent == "h")
        #expect(def.isValid == true)
        #expect(def.isHighConflictCombo == false)

        // 支持无 ⌘ 组合（如 ⌃⌥H / ⌥⇧H）
        let noCmd = BossKeyShortcut(
            keyCode: BossKeyShortcut.keyCodeH,
            carbonModifiers: BossKeyShortcut.controlMask | BossKeyShortcut.optionMask
        )
        #expect(noCmd.displayString == "⌃⌥H")
        #expect(noCmd.isValid == true)
        #expect(noCmd.isHighConflictCombo == false)

        // 识别 IDE 高冲突键 ⌘⇧H 与 ⌘H
        let ideConflict = BossKeyShortcut(
            keyCode: BossKeyShortcut.keyCodeH,
            carbonModifiers: BossKeyShortcut.commandMask | BossKeyShortcut.shiftMask
        )
        #expect(ideConflict.isHighConflictCombo == true)

        // 裸键无修饰键判为非法，解码 config.json 时自动回退默认值
        let bareKey = BossKeyShortcut(keyCode: BossKeyShortcut.keyCodeH, carbonModifiers: 0)
        #expect(bareKey.isValid == false)

        let badShortcutJSON = Data(#"""
        {
          "petScale": 1.18,
          "bossKeyEnabled": true,
          "bossKeyShortcut": { "keyCode": 4, "carbonModifiers": 0 }
        }
        """#.utf8)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: badShortcutJSON)
        #expect(abs(decoded.petScale - 1.18) < 0.001)
        #expect(decoded.bossKeyEnabled == true)
        #expect(decoded.bossKeyShortcut == .default)

        // 合法无 ⌘ 组合往返编解码保持原值
        var customConfig = AppConfig.default
        customConfig.bossKeyEnabled = false
        customConfig.bossKeyShortcut = noCmd
        let encoded = try JSONEncoder().encode(customConfig)
        let roundTrip = try JSONDecoder().decode(AppConfig.self, from: encoded)
        #expect(roundTrip.bossKeyEnabled == false)
        #expect(roundTrip.bossKeyShortcut == noCmd)
    }

    @Test("Wake 事件解析兼容 wake/show/activate 且不污染会话情绪与未读数")
    func wakeEventParsingAndZeroSideEffect() throws {
        let wakeEvent = try PetEvent.decode(from: Data(#"{"event":"wake"}"#.utf8))
        let showEvent = try PetEvent.decode(from: Data(#"{"type":"show"}"#.utf8))
        let activateEvent = try PetEvent.decode(from: Data(#"{"event":"activate"}"#.utf8))
        #expect(wakeEvent.kind == .wake)
        #expect(showEvent.kind == .wake)
        #expect(activateEvent.kind == .wake)

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: t0)
        let effect = store.handle(wakeEvent, now: t0)
        #expect(effect.debounced == false)
        #expect(effect.soundCue == nil)
        #expect(effect.bubble == nil)
        #expect(effect.snapshot.mood == .idle)
        #expect(effect.snapshot.unreadCount == 0)
        #expect(effect.snapshot.activeSessionCount == 0)
    }

    @Test("全屏检测按 petFrame 匹配目标屏、校验菜单栏防误判最大化窗口，并执行 2 次连续命中防抖")
    func fullscreenDetectionAndDebounce() throws {
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let secondary = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let screens = [primary, secondary]

        // 1) 按 petFrame 匹配副屏（不依赖 panel.screen）
        let petOnSecondary = CGRect(x: 1600, y: 40, width: 260, height: 300)
        #expect(FullscreenDetectionLogic.resolveTargetScreenFrame(petFrame: petOnSecondary, screens: screens) == secondary)

        // 无交集（如外接屏拔出后残余坐标）时回退到中心点最近屏
        let petOffscreen = CGRect(x: -500, y: 100, width: 260, height: 300)
        #expect(FullscreenDetectionLogic.resolveTargetScreenFrame(petFrame: petOffscreen, screens: screens) == primary)

        // 2) 最大化 IDE 占满屏但顶部有可见菜单栏（layer 24） -> 绝不误判为全屏
        let menuBar = FullscreenWindowSample(
            layer: FullscreenDetectionLogic.mainMenuWindowLayer,
            ownerName: "Window Server",
            nsFrame: CGRect(x: 0, y: 868, width: 1440, height: 32)
        )
        let maximizedIDE = FullscreenWindowSample(
            layer: 0,
            ownerName: "Antigravity",
            nsFrame: primary
        )
        #expect(FullscreenDetectionLogic.isScreenCoveredByFullscreen(screenFrame: primary, windows: [menuBar, maximizedIDE]) == false)

        // 3) 同一铺满屏窗口在无菜单栏（原生全屏或伪全屏）时命中全屏
        #expect(FullscreenDetectionLogic.isScreenCoveredByFullscreen(screenFrame: primary, windows: [maximizedIDE]) == true)

        // 4) 高层级无边框覆盖全屏（layer > 0）即使菜单栏仍存在也命中全屏
        let borderlessGame = FullscreenWindowSample(
            layer: 25,
            ownerName: "GameApp",
            nsFrame: secondary
        )
        let secondaryMenuBar = FullscreenWindowSample(
            layer: FullscreenDetectionLogic.mainMenuWindowLayer,
            ownerName: "Window Server",
            nsFrame: CGRect(x: 1440, y: 1048, width: 1920, height: 32)
        )
        #expect(FullscreenDetectionLogic.isScreenCoveredByFullscreen(screenFrame: secondary, windows: [secondaryMenuBar, borderlessGame]) == true)

        // 4b) 共享桌面时盖在整屏上的透明边框不算全屏，桌宠要留在画面里
        for overlay in [
            FullscreenWindowSample(layer: 25, ownerName: "WhatsApp", bundleIdentifier: "net.whatsapp.WhatsApp", nsFrame: secondary),
            FullscreenWindowSample(layer: 3, ownerName: "zoom", bundleIdentifier: "us.zoom.CptHost", nsFrame: secondary),
            FullscreenWindowSample(layer: 25, ownerName: "Border", nsFrame: secondary, isCapturable: false),
            FullscreenWindowSample(layer: 25, ownerName: "Border", nsFrame: secondary, isFrontmostApp: false)
        ] {
            #expect(FullscreenDetectionLogic.isScreenCoveredByFullscreen(screenFrame: secondary, windows: [secondaryMenuBar, overlay]) == false)
        }

        // 5) 忽略系统壳全屏窗口（含非英文系统下 layer=20 的本地化 Dock，如中文 "程序坞" / 日文 "Dock"）
        let systemCover = FullscreenWindowSample(layer: 0, ownerName: "Dock", nsFrame: primary)
        #expect(FullscreenDetectionLogic.isScreenCoveredByFullscreen(screenFrame: primary, windows: [systemCover]) == false)

        let localizedDock = FullscreenWindowSample(
            layer: 20,
            ownerName: "程序坞",
            bundleIdentifier: "com.apple.dock",
            nsFrame: primary
        )
        let arbitraryLocaleDock = FullscreenWindowSample(
            layer: 20,
            ownerName: "LocalizedDockName",
            bundleIdentifier: "com.apple.dock",
            nsFrame: primary
        )
        #expect(FullscreenDetectionLogic.isScreenCoveredByFullscreen(screenFrame: primary, windows: [menuBar, localizedDock]) == false)
        #expect(FullscreenDetectionLogic.isScreenCoveredByFullscreen(screenFrame: primary, windows: [menuBar, arbitraryLocaleDock]) == false)

        // 6) 连续 2 次命中防抖：单次抖动不隐藏，连续 2 次才隐藏，未命中立刻恢复
        var debounce = FullscreenDebounceTracker(requiredConsecutiveHits: 2)
        #expect(debounce.ingest(detectedFullscreen: true) == false)
        #expect(debounce.ingest(detectedFullscreen: false) == false)
        #expect(debounce.ingest(detectedFullscreen: true) == false)
        #expect(debounce.ingest(detectedFullscreen: true) == true)
        #expect(debounce.ingest(detectedFullscreen: false) == false)

        // 7) AppConfig.autoHideInFullscreen 默认 true 且支持向后兼容持久化
        #expect(AppConfig.default.autoHideInFullscreen == true)
        let decodedLegacy = try JSONDecoder().decode(AppConfig.self, from: Data(#"{"growthXP": 42}"#.utf8))
        #expect(decodedLegacy.autoHideInFullscreen == true)
        let decodedOff = try JSONDecoder().decode(AppConfig.self, from: Data(#"{"autoHideInFullscreen": false}"#.utf8))
        #expect(decodedOff.autoHideInFullscreen == false)
    }

    @Test("自由缩放/透明度边界夹紧、坐姿与气泡偏移联动及多屏归一化位置记忆")
    func scaleOpacityAndPositionGeometry() throws {
        // 1) 边界 clamp 与 NaN 容错
        #expect(PetPositionGeometry.clampScale(0.2) == 0.70)
        #expect(PetPositionGeometry.clampScale(2.5) == 1.35)
        #expect(PetPositionGeometry.clampScale(.nan) == 1.0)
        #expect(PetPositionGeometry.clampOpacity(0.1) == 0.35)
        #expect(PetPositionGeometry.clampOpacity(1.8) == 1.0)

        // 2) 坐姿嵌入偏移与气泡贴合偏移随缩放等比联动
        #expect(abs(PetPositionGeometry.sitEmbedOffset(forScale: 0.75) - 12.0) < 0.01)
        #expect(abs(PetPositionGeometry.sitEmbedOffset(forScale: 1.25) - 20.0) < 0.01)
        #expect(abs(PetPositionGeometry.bubbleVerticalOverlap(forScale: 1.25, invertedBelow: false) - 15.0) < 0.01)
        #expect(abs(PetPositionGeometry.bubbleVerticalOverlap(forScale: 0.75, invertedBelow: true) - 12.0) < 0.01)

        // 3) 跨分辨率归一化位置编码与还原，绝不越出可见区
        let screen4K = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let petFrame = CGRect(x: 900, y: 240, width: 260, height: 300)
        let saved = PetPositionGeometry.encodePosition(
            petFrame: petFrame,
            visibleFrame: screen4K,
            displayUUID: "UUID-EXTERNAL-4K",
            edgeMargin: 24
        )
        #expect(saved.displayUUID == "UUID-EXTERNAL-4K")
        #expect(saved.normalizedX > 0.45 && saved.normalizedX < 0.60)
        #expect(saved.normalizedY > 0.20 && saved.normalizedY < 0.35)

        // 拔掉外接屏切到小屏 + 桌宠放大到 1.35x 后还原，仍严丝合缝夹在安全区内
        let laptopVisible = CGRect(x: 0, y: 40, width: 1280, height: 740)
        let scaledSize = CGSize(width: 351, height: 405)
        let restored = PetPositionGeometry.resolveOrigin(
            saved: saved,
            visibleFrame: laptopVisible,
            petSize: scaledSize,
            edgeMargin: 24
        )
        #expect(restored.x >= laptopVisible.minX + 24)
        #expect(restored.x + scaledSize.width <= laptopVisible.maxX - 24)
        #expect(restored.y >= laptopVisible.minY + 24)
        #expect(restored.y + scaledSize.height <= laptopVisible.maxY - 24)

        // 4) AppConfig 解码超界缩放/透明度自动夹紧且保留其他有效配置
        let badJSON = Data(#"""
        {
          "roomScene": "bedroom",
          "petScale": 9.9,
          "petOpacity": -0.5,
          "interactionLocked": true
        }
        """#.utf8)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: badJSON)
        #expect(decoded.roomScene == .bedroom)
        #expect(decoded.petScale == 1.35)
        #expect(decoded.petOpacity == 0.35)
        #expect(decoded.interactionLocked == true)
    }

    @Test("精准降噪：子智能体全生命周期静默防僵尸、TERMINAL_CUSTOM_HOOK 不误报、v1→v2 配置迁移与离线标志同步")
    func noiseReductionSubagentMigrationAndOfflineFlag() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // 1) Antigravity 子智能体：即便前期未识别已写入 sessions，一旦识别或 Stop 必须清理会话、零声音/零未读/零 XP/零卡审批
        var cfg = AppConfig.default
        cfg.approvalReminderEnabled = true
        let store = PetStateStore(config: cfg, now: t0)

        // 先模拟主会话干活
        store.handle(PetEvent(kind: .preInvocation, conversationId: "main-1", timestamp: t0))
        // 模拟子智能体首条事件尚未读到首行（isSubagent=false）挂了工具，第二条 Stop 识别为子智能体
        store.handle(PetEvent(kind: .preToolUse, conversationId: "sub-late", toolName: "edit_file", toolCallId: "st-1", isSubagent: false, timestamp: t0.addingTimeInterval(1)))
        #expect(store.sessionState(for: "sub-late") != nil)

        let subStop = store.handle(PetEvent(kind: .stop, conversationId: "sub-late", status: "ok", terminationReason: "NO_TOOL_CALL", fullyIdle: true, isSubagent: true, timestamp: t0.addingTimeInterval(2)))
        #expect(subStop.soundCue == nil)
        #expect(subStop.bubble == nil)
        #expect(subStop.snapshot.unreadCount == 0)
        #expect(store.sessionState(for: "sub-late") == nil)
        // 绝不能因残留 pendingTools 在 20s 后触发卡审批误报
        #expect(store.evaluatePendingApprovals(now: t0.addingTimeInterval(20)) == nil)

        // 已标记为子智能体的会话，后续直接忽略全生命周期
        let subPre = store.handle(PetEvent(kind: .preToolUse, conversationId: "sub-known", toolName: "edit_file", toolCallId: "st-2", isSubagent: true, timestamp: t0.addingTimeInterval(3)))
        #expect(subPre.soundCue == nil)
        #expect(store.sessionState(for: "sub-known") == nil)
        #expect(subPre.snapshot.activeSessionCount == 1) // 仅剩 main-1

        // 缺省哨兵 ID "default" 标记一次子智能体绝不能污染后续无 ID 正常/调试事件
        let defaultSub = store.handle(PetEvent(kind: .stop, conversationId: "default", status: "ok", isSubagent: true, timestamp: t0.addingTimeInterval(3.5)))
        #expect(defaultSub.soundCue == nil)
        let defaultNormal = store.handle(PetEvent(kind: .stop, conversationId: "default", status: "ok", isSubagent: false, timestamp: t0.addingTimeInterval(4.0)))
        #expect(defaultNormal.soundCue == .completion)
        _ = store.acknowledgeAlerts(now: t0.addingTimeInterval(4.2))

        // stopSoundDebounceSeconds 传入 NaN 时安全回退默认值 1.2s
        let nanConfig = AppConfig(stopSoundDebounceSeconds: .nan)
        #expect(abs(nanConfig.stopSoundDebounceSeconds - 1.2) < 0.001)

        // 2) TERMINAL_CUSTOM_HOOK（如 /compact）：无 error 时静默归位不播道歉音；有 error 时仍按报错提醒
        let compactJSON = Data(#"{"hookEventName":"Stop","conversationId":"main-1","terminationReason":"TERMINAL_CUSTOM_HOOK","fullyIdle":true}"#.utf8)
        let compactEvent = try PetEvent.decode(from: compactJSON, receivedAt: t0.addingTimeInterval(5))
        #expect(compactEvent.status == "cancelled")
        let compactEffect = store.handle(compactEvent, now: t0.addingTimeInterval(5))
        #expect(compactEffect.soundCue == nil)
        #expect(compactEffect.bubble == nil)
        #expect(compactEffect.snapshot.unreadCount == 0)
        #expect(store.sessionState(for: "main-1")?.mood == .idle)

        let hookErrJSON = Data(#"{"hookEventName":"Stop","conversationId":"main-2","terminationReason":"TERMINAL_CUSTOM_HOOK","error":"policy blocked","fullyIdle":true}"#.utf8)
        let hookErrEvent = try PetEvent.decode(from: hookErrJSON, receivedAt: t0.addingTimeInterval(6))
        #expect(hookErrEvent.status == "error")
        let hookErrEffect = store.handle(hookErrEvent, now: t0.addingTimeInterval(6))
        #expect(hookErrEffect.soundCue == .apology)
        #expect(hookErrEffect.snapshot.unreadCount == 1)

        // 3) 配置 v1 -> v2 无损迁移：老默认 (true, 15, 60) 自动迁为 false 且补齐 "mcp"；老自定义阈值保留 true
        let legacyDefaultJSON = Data(#"""
        {
          "growthXP": 4695,
          "petScale": 1.15,
          "approvalReminderEnabled": true,
          "fastToolApprovalTimeoutSeconds": 15,
          "slowToolApprovalTimeoutSeconds": 60,
          "slowToolNameKeywords": ["run_command", "bash", "browser"]
        }
        """#.utf8)
        let migratedDefault = try JSONDecoder().decode(AppConfig.self, from: legacyDefaultJSON)
        #expect(migratedDefault.configVersion == AppConfig.currentConfigVersion)
        #expect(abs(migratedDefault.petScale - 1.15) < 0.001)
        #expect(migratedDefault.approvalReminderEnabled == false)
        #expect(migratedDefault.slowToolNameKeywords.contains("mcp"))
        #expect(migratedDefault.offlineFallbackSoundEnabled == false)
        #expect(migratedDefault.muteWhenSourceAppActive == false)

        let legacyCustomJSON = Data(#"""
        {
          "approvalReminderEnabled": true,
          "fastToolApprovalTimeoutSeconds": 25,
          "slowToolApprovalTimeoutSeconds": 90
        }
        """#.utf8)
        let migratedCustom = try JSONDecoder().decode(AppConfig.self, from: legacyCustomJSON)
        #expect(migratedCustom.approvalReminderEnabled == true)
        #expect(migratedCustom.configVersion == AppConfig.currentConfigVersion)

        // v2 用户主动重开 approvalReminderEnabled=true 后再次加载绝不被回滚
        var v2Reenabled = migratedDefault
        v2Reenabled.approvalReminderEnabled = true
        let v2Encoded = try JSONEncoder().encode(v2Reenabled)
        let v2Decoded = try JSONDecoder().decode(AppConfig.self, from: v2Encoded)
        #expect(v2Decoded.approvalReminderEnabled == true)

        // 4) offline_fallback_enabled 极简开关文件同步：仅在开启兜底且非静音时写 "1"
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-offline-flag-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let offlineFlagURL = tmpDir.appendingPathComponent("offline_fallback_enabled")
        let cfgStore = AppConfigStore(
            fileURL: tmpDir.appendingPathComponent("config.json"),
            offlineFallbackFlagURL: offlineFlagURL
        )

        var flagCfg = AppConfig.default
        cfgStore.save(flagCfg)
        #expect(try String(contentsOf: offlineFlagURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "0")

        flagCfg.offlineFallbackSoundEnabled = true
        flagCfg.soundMode = .muted
        cfgStore.save(flagCfg)
        #expect(try String(contentsOf: offlineFlagURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "0")

        flagCfg.soundMode = .importantOnly
        cfgStore.save(flagCfg)
        #expect(try String(contentsOf: offlineFlagURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "1")
    }

    @Test("设置页全状态试播零副作用：不动币/亲密度/经验/未读/久坐计时/提醒历史，且简洁模式正确出 waiting")
    func previewIsHarmlessAndDrivesLiteWaiting() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var cfg = AppConfig.default
        cfg.approvalReminderEnabled = true
        cfg.sedentaryReminderEnabled = true
        cfg.sedentaryReminderIntervalSeconds = 45 * 60
        let store = PetStateStore(config: cfg, now: t0)

        // 先建立一条真实未读提醒（含真实奖励与历史）
        let realStop = store.handle(PetEvent(
            kind: .stop,
            conversationId: "real-conv",
            status: "ok",
            message: "真实任务完成",
            project: "real-proj",
            sourceApp: "com.google.antigravity",
            agent: .antigravity,
            timestamp: t0.addingTimeInterval(60)
        ), now: t0.addingTimeInterval(60))
        let baseline = realStop.snapshot
        #expect(baseline.unreadCount == 1)
        #expect(baseline.recentAlerts.count == 1)

        // 接近 45 分钟久坐提醒门槛前（第 44 分钟）把所有试播按钮点一遍
        let previewStart = t0.addingTimeInterval(44 * 60)
        let allKinds: [PetStateStore.PreviewKind] = [
            .mood(.idle),
            .mood(.thinking),
            .mood(.coding),
            .mood(.celebrating),
            .mood(.apologizing),
            .waiting,
            .sleepy,
            .sedentary
        ]
        var liteDirector = LitePetDirector(now: 0)
        for (idx, kind) in allKinds.enumerated() {
            let now = previewStart.addingTimeInterval(TimeInterval(idx))
            let eff = store.preview(kind, now: now)
            #expect(eff.bubble?.isAlert != true)
            #expect(store.sessionState(for: "preview") == nil)

            let snap = eff.snapshot
            #expect(snap.unreadCount == baseline.unreadCount)
            #expect(snap.unreadAgents == baseline.unreadAgents)
            #expect(snap.unreadAlertIDs == baseline.unreadAlertIDs)
            #expect(snap.recentAlerts == baseline.recentAlerts)
            #expect(snap.conversations == baseline.conversations)

            if kind == .waiting {
                #expect(snap.mood == .thinking)
                #expect(snap.previewNeedsYou == true)
                #expect(snap.previewSleepy == false)
                #expect(eff.soundCue == .attention)
                let frame = liteDirector.step(
                    LiteInputs(snapshot: snap, isDragged: false, isHeadpatted: false),
                    now: TimeInterval(idx + 1)
                )
                #expect(frame.pose == .waiting)
            } else if kind == .sleepy {
                #expect(snap.previewNeedsYou == false)
                #expect(snap.previewSleepy == true)
            } else {
                #expect(snap.previewNeedsYou == false)
                #expect(snap.previewSleepy == false)
            }
        }

        // 试播 coding 不会挂真 edit_file，15 秒后不会触发假卡审批
        _ = store.preview(.mood(.coding), now: previewStart.addingTimeInterval(10))
        #expect(store.evaluatePendingApprovals(now: previewStart.addingTimeInterval(30)) == nil)

        // 点试播气泡只收试播，不误消真实未读
        _ = store.preview(.waiting, now: previewStart.addingTimeInterval(31))
        #expect(store.acknowledgeCurrentBubble(now: previewStart.addingTimeInterval(32)) == nil)
        let afterDismiss = store.snapshot(now: previewStart.addingTimeInterval(32))
        #expect(afterDismiss.previewNeedsYou == false)
        #expect(afterDismiss.unreadCount == 1)

        // 试播久坐提醒未重置真实 45 分钟计时器：第 45 分钟仍准时触发真实久坐提醒，且作为轻提示不额外增加未读角标
        let sedentaryDue = store.evaluateSedentaryReminder(now: t0.addingTimeInterval(45 * 60 + 1))
        #expect(sedentaryDue != nil)
        #expect(sedentaryDue?.voicePhraseKey == .sedentary)
        #expect(sedentaryDue?.bubble?.title == "久坐提醒 ☕")
        #expect(sedentaryDue?.bubble?.isAlert == false)
        #expect(sedentaryDue?.snapshot.unreadCount == 1)
    }

    @Test("预录角色语音轮播、旧系统音迁移与等你确认语音键")
    func preRecordedVoiceRotationAndLegacySoundMigration() throws {
        // 1) 每角色 5 种场合按 3/2/2/2/1 轮着说，且角色之间游标独立
        var rotator = VoiceClipRotator()
        #expect(rotator.nextRelativePath(for: .neko, phraseKey: .stopOk) == "gemini/done_1.mp3")
        #expect(rotator.nextRelativePath(for: .neko, phraseKey: .stopOk) == "gemini/done_2.mp3")
        #expect(rotator.nextRelativePath(for: .neko, phraseKey: .stopOk) == "gemini/done_3.mp3")
        #expect(rotator.nextRelativePath(for: .neko, phraseKey: .stopOk) == "gemini/done_1.mp3")

        #expect(rotator.nextRelativePath(for: .lady, phraseKey: .stopOk) == "claude/done_1.mp3")
        #expect(rotator.nextRelativePath(for: .dragon, phraseKey: .approvalWait) == "gpt/ask_1.mp3")
        #expect(rotator.nextRelativePath(for: .dragon, phraseKey: .approvalWait) == "gpt/ask_2.mp3")
        #expect(rotator.nextRelativePath(for: .dragon, phraseKey: .approvalWait) == "gpt/ask_1.mp3")

        // headpat1 / headpat2 统一归到 pat 场合顺序轮播
        #expect(rotator.nextRelativePath(for: .lady, phraseKey: .headpat1) == "claude/pat_1.mp3")
        #expect(rotator.nextRelativePath(for: .lady, phraseKey: .headpat2) == "claude/pat_2.mp3")
        #expect(rotator.nextRelativePath(for: .lady, phraseKey: .headpat1) == "claude/pat_1.mp3")

        #expect(rotator.nextRelativePath(for: .neko, phraseKey: .sedentary) == "gemini/sedentary_1.mp3")
        #expect(rotator.nextRelativePath(for: .neko, phraseKey: .sedentary) == "gemini/sedentary_1.mp3")

        // 大肥鱼（.whale）语音接口独立轮播路径（deepseek/）
        #expect(rotator.nextRelativePath(for: .whale, phraseKey: .stopOk) == "deepseek/done_1.mp3")
        #expect(rotator.nextRelativePath(for: .whale, phraseKey: .stopOk) == "deepseek/done_2.mp3")
        #expect(rotator.nextRelativePath(for: .whale, phraseKey: .approvalWait) == "deepseek/ask_1.mp3")
        #expect(rotator.nextRelativePath(for: .whale, phraseKey: .headpat1) == "deepseek/pat_1.mp3")
        #expect(rotator.nextRelativePath(for: .whale, phraseKey: .sedentary) == "deepseek/sedentary_1.mp3")

        // 招牌动作语音路径映射（仅 special/special2/special3 有值，其余返回 nil）
        #expect(VoiceClipRotator.signatureRelativePath(for: .whale, pose: .special) == "deepseek/special.mp3")
        #expect(VoiceClipRotator.signatureRelativePath(for: .whale, pose: .special2) == "deepseek/special2.mp3")
        #expect(VoiceClipRotator.signatureRelativePath(for: .whale, pose: .special3) == "deepseek/special3.mp3")
        #expect(VoiceClipRotator.signatureRelativePath(for: .neko, pose: .special) == "gemini/special.mp3")
        #expect(VoiceClipRotator.signatureRelativePath(for: .lady, pose: .special2) == "claude/special2.mp3")
        #expect(VoiceClipRotator.signatureRelativePath(for: .dragon, pose: .special3) == "gpt/special3.mp3")
        #expect(VoiceClipRotator.signatureRelativePath(for: .whale, pose: .idle) == nil)
        #expect(VoiceClipRotator.signatureRelativePath(for: .whale, pose: .celebrating) == nil)

        // 报信/摸头语音 -> 画面动作与气泡互动按钮精准联动映射
        #expect(VoiceClipRotator.matchedPose(forVoiceRelativePath: "deepseek/done_1.mp3") == .special)
        #expect(VoiceClipRotator.matchedPose(forVoiceRelativePath: "deepseek/done_2.mp3") == .special3)
        #expect(VoiceClipRotator.matchedPose(forVoiceRelativePath: "deepseek/done_3.mp3") == .special)
        #expect(VoiceClipRotator.matchedPose(forVoiceRelativePath: "deepseek/ask_2.mp3") == .special2)
        #expect(VoiceClipRotator.matchedPose(forVoiceRelativePath: "deepseek/pat_2.mp3") == .special)
        #expect(VoiceClipRotator.matchedPose(forVoiceRelativePath: "claude/pat_2.mp3") == .special3)
        #expect(VoiceClipRotator.matchedPose(forVoiceRelativePath: "deepseek/error_1.mp3") == nil)
        #expect(VoiceClipRotator.matchedPose(forVoiceRelativePath: "gemini/done_1.mp3") == nil)
        #expect(VoiceClipRotator.matchedBubbleAction(forVoiceRelativePath: "deepseek/done_1.mp3") == .feedRice)
        #expect(VoiceClipRotator.matchedBubbleAction(forVoiceRelativePath: "deepseek/done_3.mp3") == .feedRice)
        #expect(VoiceClipRotator.matchedBubbleAction(forVoiceRelativePath: "deepseek/pat_2.mp3") == .feedRice)
        #expect(VoiceClipRotator.matchedBubbleAction(forVoiceRelativePath: "deepseek/done_2.mp3") == nil)
        #expect(VoiceClipRotator.matchedBubbleAction(forVoiceRelativePath: "deepseek/error_1.mp3") == nil)

        // 2) 旧存档里的系统默认音路径当作没改过（nil），用户自定义路径原样保留
        let legacyCfg = AppConfig(
            completionSoundPath: AppConfig.legacyDefaultCompletionSoundPath,
            alertSoundPath: AppConfig.legacyDefaultAlertSoundPath,
            headpatSoundPath: AppConfig.legacyDefaultHeadpatSoundPath
        )
        #expect(legacyCfg.customSoundPath(for: .completion) == nil)
        #expect(legacyCfg.customSoundPath(for: .attention) == nil)
        #expect(legacyCfg.customSoundPath(for: .apology) == nil)
        #expect(legacyCfg.customSoundPath(for: .headpat) == nil)

        let customCfg = AppConfig(
            completionSoundPath: "/Users/demo/my_done.wav",
            alertSoundPath: "/System/Library/Sounds/Submarine.aiff",
            headpatSoundPath: "/Users/demo/my_pat.wav"
        )
        #expect(customCfg.customSoundPath(for: .completion) == "/Users/demo/my_done.wav")
        #expect(customCfg.customSoundPath(for: .attention) == "/System/Library/Sounds/Submarine.aiff")
        #expect(customCfg.customSoundPath(for: .apology) == "/System/Library/Sounds/Submarine.aiff")
        #expect(customCfg.customSoundPath(for: .headpat) == "/Users/demo/my_pat.wav")

        // 3) 等你拿主意（Stop asksUser）和普通 Notification 都映射到 .approvalWait
        let store = PetStateStore(config: .default)
        let t0 = Date(timeIntervalSince1970: 50_000)
        _ = store.handle(PetEvent(kind: .preInvocation, conversationId: "ask-c"), now: t0)
        var askEvent = PetEvent(kind: .stop, conversationId: "ask-c", status: "COMPLETED")
        askEvent.reply = "方案准备好了，要不要现在继续？"
        let askStop = store.handle(askEvent, now: t0.addingTimeInterval(20))
        #expect(askStop.soundCue == .attention)
        #expect(askStop.voicePhraseKey == .approvalWait)

        let notif = store.handle(
            PetEvent(kind: .notification, conversationId: "ask-n", message: "等待你确认权限"),
            now: t0.addingTimeInterval(25)
        )
        #expect(notif.soundCue == .attention)
        #expect(notif.voicePhraseKey == .approvalWait)
    }

    @Test("打盹试播 12 秒自动过期，点戳（含冷却期内）与拖拽/追玩具均立即唤醒且不吞气泡")
    func previewSleepyExpiresAndWakesImmediatelyOnInteraction() {
        let store = PetStateStore(config: .default)
        let t0 = Date(timeIntervalSince1970: 60_000)

        // 1) 12 秒自动到期清零 previewSleepy
        let sleepy = store.preview(.sleepy, now: t0)
        #expect(sleepy.snapshot.previewSleepy == true)
        #expect(store.expirePreviewIfNeeded(now: t0.addingTimeInterval(11.0)) == nil)
        let expired = store.expirePreviewIfNeeded(now: t0.addingTimeInterval(12.1))
        #expect(expired != nil)
        #expect(expired?.previewSleepy == false)

        // 2) 非冷却点戳立即清掉 previewSleepy 且正常冒出点戳气泡（绝不被 previewOverride 吞掉）
        _ = store.preview(.sleepy, now: t0.addingTimeInterval(20))
        let poke1 = store.handlePoke(region: "head", now: t0.addingTimeInterval(21))
        #expect(poke1.debounced == false)
        #expect(poke1.snapshot.previewSleepy == false)
        #expect(poke1.snapshot.bubble != nil)

        // 3) 冷却期内再次点戳：虽然 debounced == true，但 previewSleepy 仍立即清零防 3D 永久睡死
        _ = store.preview(.sleepy, now: t0.addingTimeInterval(21.2))
        #expect(store.snapshot(now: t0.addingTimeInterval(21.3)).previewSleepy == true)
        let poke2 = store.handlePoke(region: "head", now: t0.addingTimeInterval(21.4))
        #expect(poke2.debounced == true)
        #expect(poke2.snapshot.previewSleepy == false)

        // 4) 拖拽与追玩具也立即唤醒
        _ = store.preview(.sleepy, now: t0.addingTimeInterval(30))
        #expect(store.setDragged(true, now: t0.addingTimeInterval(30.5)).previewSleepy == false)
        _ = store.preview(.sleepy, now: t0.addingTimeInterval(35))
        #expect(store.setChasingToy(true, now: t0.addingTimeInterval(35.5)).previewSleepy == false)
    }

    @Test("VRMModelCatalog 自动刷新旧版内置 README.txt，但不覆盖用户自写说明")
    func vrmCatalogRefreshesLegacyReadmeOnly() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("neko-readme-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)

        let readmeURL = tmp.appendingPathComponent("README.txt")
        let legacy = "双子猫娘 - 本地 3D VRM 模型与动作目录说明\n旧版：在菜单栏一键试播"
        try Data(legacy.utf8).write(to: readmeURL)

        let catalog = VRMModelCatalog(rootURL: tmp)
        catalog.ensureDirectoriesExist()
        let refreshed = try String(contentsOf: readmeURL, encoding: .utf8)
        #expect(!refreshed.contains("一键试播"))
        #expect(refreshed.contains("外观与模型"))

        let custom = "用户自己写的备忘录"
        try Data(custom.utf8).write(to: readmeURL)
        catalog.ensureDirectoriesExist()
        #expect(try String(contentsOf: readmeURL, encoding: .utf8) == custom)
    }

    @Test("角色专属投喂：大肥鱼续碗升级顶锅干饭、按角色隔离计数、跨自然日归零且清除试播不污染未读")
    func characterTreatUpgradesOnFollowUpAndIsolatesByPersonaAndDay() {
        var cfg = AppConfig.default
        cfg.selectedVRMModel = PersonaVoice.whaleModelFilename
        let store = PetStateStore(config: cfg)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let day1 = Date(timeIntervalSince1970: 1_700_000_000)

        // 存在设置页试播时主动投喂，必须清除 previewOverride 让干饭气泡可见
        _ = store.preview(.sleepy, now: day1)
        let first = store.triggerCharacterTreat(now: day1.addingTimeInterval(1), calendar: cal)
        #expect(!first.debounced)
        #expect(first.pose == .special)
        #expect(first.voiceRelativePath == "deepseek/special.mp3")
        #expect(first.dailyCount == 1)
        #expect(!first.isUpgraded)
        #expect(first.snapshot.previewSleepy == false)
        #expect(first.snapshot.bubble?.action == .feedRice)
        #expect(first.snapshot.bubble?.isFollowUpAction == true)
        #expect(first.snapshot.unreadCount == 0)
        #expect(first.snapshot.recentAlerts.isEmpty)

        // 1.2s 内连点防抖不涨碗数
        let tooFast = store.triggerCharacterTreat(now: day1.addingTimeInterval(1.6), calendar: cal)
        #expect(tooFast.debounced)
        #expect(store.dailyTreatCount(for: .whale, now: day1.addingTimeInterval(2), calendar: cal) == 1)

        // 120s 内再加一碗直接升级顶锅干饭
        let second = store.triggerCharacterTreat(now: day1.addingTimeInterval(10), calendar: cal)
        #expect(!second.debounced)
        #expect(second.pose == .special2)
        #expect(second.voiceRelativePath == "deepseek/special2.mp3")
        #expect(second.dailyCount == 2)
        #expect(second.isUpgraded)
        #expect(second.snapshot.bubble?.title.contains("顶锅") == true)

        // 超过 120s 后重新开吃回落端碗吃，但当日累计碗数继续累加
        let third = store.triggerCharacterTreat(now: day1.addingTimeInterval(160), calendar: cal)
        #expect(!third.debounced)
        #expect(third.pose == .special)
        #expect(!third.isUpgraded)
        #expect(third.dailyCount == 3)

        // 切到 Claude 娘计数完全隔离，不带走大肥鱼碗数
        cfg.selectedVRMModel = PersonaVoice.ladyModelFilename
        store.updateConfig(cfg)
        #expect(store.dailyTreatCount(for: .lady, now: day1.addingTimeInterval(170), calendar: cal) == 0)
        let tea = store.triggerCharacterTreat(now: day1.addingTimeInterval(170), calendar: cal)
        #expect(tea.pose == .special2)
        #expect(tea.voiceRelativePath == "claude/special2.mp3")
        #expect(tea.snapshot.bubble?.action == nil)
        #expect(store.dailyTreatCount(for: .whale, now: day1.addingTimeInterval(170), calendar: cal) == 3)

        // 跨自然日自动归零
        let nextDay = day1.addingTimeInterval(86_400 + 3_600)
        #expect(store.dailyTreatCount(for: .whale, now: nextDay, calendar: cal) == 0)
    }

    @Test("attachBubbleAction 严格按 UUID 匹配、同步延长气泡停留，绝不张冠李戴或挂到报错气泡")
    func attachBubbleActionMatchesUUIDStrictlyAndExtendsExpiry() {
        var cfg = AppConfig.default
        cfg.selectedVRMModel = PersonaVoice.whaleModelFilename
        let store = PetStateStore(config: cfg)
        let t0 = Date(timeIntervalSince1970: 80_000)

        // 1) 摸头短气泡（仅 3.8s）命中 UUID 后挂载 .feedRice 并延长至少 7.5s
        let poke = store.handlePoke(region: "head", now: t0)
        guard let pokeBubble = poke.bubble else {
            Issue.record("摸头应产生气泡")
            return
        }
        let attached = store.attachBubbleAction(
            .feedRice,
            toBubbleID: pokeBubble.id,
            minRemainingDuration: 7.5,
            now: t0.addingTimeInterval(0.5)
        )
        #expect(attached?.bubble?.id == pokeBubble.id)
        #expect(attached?.bubble?.action == .feedRice)
        #expect((attached?.bubble?.expiresAt.timeIntervalSince(t0.addingTimeInterval(0.5)) ?? 0) >= 7.4)

        // 2) 若气泡已被新气泡顶掉，旧 UUID 绝不能张冠李戴挂到新气泡上
        let newSnap = store.showCustomBubble(title: "别的消息", body: "无关内容", mood: .idle, duration: 8, now: t0.addingTimeInterval(1))
        #expect(newSnap.bubble?.action == nil)
        let mismatch = store.attachBubbleAction(.feedRice, toBubbleID: pokeBubble.id, now: t0.addingTimeInterval(1.5))
        #expect(mismatch == nil)
        #expect(store.snapshot(now: t0.addingTimeInterval(1.5)).bubble?.action == nil)

        // 3) 报错气泡（.apologizing）绝不允许挂载大米饭按钮
        let errEffect = store.handle(
            PetEvent(kind: .stop, conversationId: "err-c", status: "ERROR", message: "编译失败"),
            now: t0.addingTimeInterval(3)
        )
        guard let errBubbleID = errEffect.bubble?.id else {
            Issue.record("报错应产生气泡")
            return
        }
        #expect(store.attachBubbleAction(.feedRice, toBubbleID: errBubbleID, now: t0.addingTimeInterval(3.5)) == nil)

        // 4) 真实报错尚未衰减时，连设置页试播庆祝气泡也不允许挂出点不动的 .feedRice 死按钮
        let previewWhileErr = store.preview(.mood(.celebrating), now: t0.addingTimeInterval(10))
        guard let previewWhileErrID = previewWhileErr.bubble?.id else {
            Issue.record("试播应产生气泡")
            return
        }
        #expect(previewWhileErr.snapshot.hasActiveSessionError)
        #expect(previewWhileErr.snapshot.hasUrgentInterruption)
        #expect(store.attachBubbleAction(.feedRice, toBubbleID: previewWhileErrID, now: t0.addingTimeInterval(10.5)) == nil)

        // 5) 报错确认结案后，设置页试播气泡命中 UUID 时正常挂载且同步延保
        _ = store.acknowledgeAlerts(now: t0.addingTimeInterval(11))
        let preview = store.preview(.mood(.celebrating), now: t0.addingTimeInterval(12))
        guard let previewID = preview.bubble?.id else {
            Issue.record("试播应产生气泡")
            return
        }
        let attachedPreview = store.attachBubbleAction(
            .feedRice,
            toBubbleID: previewID,
            minRemainingDuration: 8.0,
            now: t0.addingTimeInterval(13)
        )
        #expect(attachedPreview?.bubble?.action == .feedRice)
        #expect((attachedPreview?.bubble?.expiresAt.timeIntervalSince(t0.addingTimeInterval(13)) ?? 0) >= 7.9)
    }

    @Test("切角色时清理大肥鱼干饭气泡与试播、剥离告警气泡 .feedRice 按钮并按需恢复挂起告警")
    func personaSwitchCleansFeedRiceAndRestoresHeldAlert() {
        var whaleCfg = AppConfig.default
        whaleCfg.selectedVRMModel = PersonaVoice.whaleModelFilename
        var ladyCfg = whaleCfg
        ladyCfg.selectedVRMModel = PersonaVoice.ladyModelFilename

        let store = PetStateStore(config: whaleCfg)
        let t0 = Date(timeIntervalSince1970: 90_000)

        // 1) 非告警「干饭时间」气泡在切去 Claude 后立即清空，不残留「🍚 再加一碗」
        let treat = store.triggerCharacterTreat(now: t0)
        #expect(treat.bubble?.action == .feedRice)
        store.updateConfig(ladyCfg, now: t0.addingTimeInterval(1))
        #expect(store.snapshot(now: t0.addingTimeInterval(1)).bubble == nil)

        // 2) 告警完成气泡已挂 .feedRice 时，切角色保留告警正文但剥离 .feedRice 按钮
        store.updateConfig(whaleCfg, now: t0.addingTimeInterval(2))
        let done = store.handle(
            PetEvent(kind: .stop, conversationId: "c-done", status: "OK", message: "构建完成"),
            now: t0.addingTimeInterval(3)
        )
        let doneID = done.bubble!.id
        let withBtn = store.attachBubbleAction(.feedRice, toBubbleID: doneID, now: t0.addingTimeInterval(3.5))
        #expect(withBtn?.bubble?.action == .feedRice)
        store.updateConfig(ladyCfg, now: t0.addingTimeInterval(4))
        let afterSwitch = store.snapshot(now: t0.addingTimeInterval(4))
        #expect(afterSwitch.bubble?.id == doneID)
        #expect(afterSwitch.bubble?.action == nil)
        #expect(afterSwitch.bubble?.isFollowUpAction == false)

        // 3) 存在挂起 .needsYou 且表面被非告警试播/自定义气泡盖住时，切角色清掉试播并恢复待办告警
        _ = store.handle(
            PetEvent(kind: .notification, conversationId: "c-wait", message: "请确认权限"),
            now: t0.addingTimeInterval(5)
        )
        _ = store.showCustomBubble(title: "临时气泡", body: "干饭", mood: .idle, duration: 10, action: .feedRice, now: t0.addingTimeInterval(6))
        _ = store.preview(.sleepy, now: t0.addingTimeInterval(6.5))
        store.updateConfig(whaleCfg, now: t0.addingTimeInterval(7))
        let restored = store.snapshot(now: t0.addingTimeInterval(7))
        #expect(!restored.previewSleepy)
        #expect(restored.bubble?.conversationId == "c-wait")
        #expect(restored.bubble?.action == nil)
    }

    @Test("审批等待与未衰减新报错（含试播遮蔽）统一拦截投喂与多会话 .feedRice；报错衰减后恢复投喂")
    func urgentInterruptionBlocksTreatAndFeedRiceConsistently() {
        var cfg = AppConfig.default
        cfg.selectedVRMModel = PersonaVoice.whaleModelFilename
        let store = PetStateStore(config: cfg)
        let t0 = Date(timeIntervalSince1970: 100_000)

        // 1) 会话 B 正在等你审批，会话 A 刚完成：attachBubbleAction 与 triggerCharacterTreat 全部拦截
        _ = store.handle(
            PetEvent(kind: .notification, conversationId: "conv-wait", message: "是否执行删除？"),
            now: t0
        )
        let doneA = store.handle(
            PetEvent(kind: .stop, conversationId: "conv-done", status: "OK", message: "编译完成"),
            now: t0.addingTimeInterval(1)
        )
        #expect(store.snapshot(now: t0.addingTimeInterval(1)).hasUrgentInterruption)
        #expect(store.attachBubbleAction(.feedRice, toBubbleID: doneA.bubble!.id, now: t0.addingTimeInterval(1.5)) == nil)

        let blockedWait = store.triggerCharacterTreat(now: t0.addingTimeInterval(2))
        #expect(blockedWait.blockedByUrgentAlert)
        #expect(!blockedWait.debounced)
        #expect(blockedWait.voiceRelativePath == nil)
        #expect(blockedWait.bubble == nil)
        #expect(store.dailyTreatCount(for: .whale, now: t0.addingTimeInterval(2)) == 0)

        // 确认审批后恢复正常投喂
        _ = store.acknowledgeAlerts(now: t0.addingTimeInterval(3))
        let okTreat = store.triggerCharacterTreat(now: t0.addingTimeInterval(4))
        #expect(!okTreat.blockedByUrgentAlert)
        #expect(!okTreat.debounced)
        #expect(okTreat.dailyCount == 1)

        // 2) 投喂后仅过 0.4s（1.2s 防抖窗内）突然新报错：优先返回 blockedByUrgentAlert 而非 debounced，且不盖掉报错气泡
        let errEffect = store.handle(
            PetEvent(kind: .stop, conversationId: "conv-err", status: "ERROR", message: "测试失败"),
            now: t0.addingTimeInterval(4.3)
        )
        let blockedErr = store.triggerCharacterTreat(now: t0.addingTimeInterval(4.4))
        #expect(blockedErr.blockedByUrgentAlert)
        #expect(!blockedErr.debounced)
        #expect(store.dailyTreatCount(for: .whale, now: t0.addingTimeInterval(4.4)) == 1)
        #expect(store.snapshot(now: t0.addingTimeInterval(4.4)).bubble?.id == errEffect.bubble?.id)

        // 3) 即使设置页点试播遮住表面 mood，底层仍有未衰减报错，snapshot 与 store 保持严格 1:1 等价拦截
        let masked = store.preview(.sleepy, now: t0.addingTimeInterval(5))
        #expect(masked.snapshot.hasActiveSessionError)
        #expect(masked.snapshot.hasUrgentInterruption)
        let blockedMasked = store.triggerCharacterTreat(now: t0.addingTimeInterval(5.5))
        #expect(blockedMasked.blockedByUrgentAlert)
        #expect(store.snapshot(now: t0.addingTimeInterval(5.5)).previewSleepy)

        // 4) 报错超过 25s 衰减为 .idle（仅剩陈年未读报错红点）后，允许用户继续投喂大米饭
        _ = store.expirePreviewIfNeeded(now: t0.addingTimeInterval(35))
        _ = store.evaluateMoodDecay(now: t0.addingTimeInterval(35))
        let decayedSnap = store.snapshot(now: t0.addingTimeInterval(35))
        #expect(!decayedSnap.hasUrgentInterruption)
        #expect(decayedSnap.hasBlockingErrorOrWaitingForAutonomy)
        let afterDecay = store.triggerCharacterTreat(now: t0.addingTimeInterval(36))
        #expect(!afterDecay.blockedByUrgentAlert)
        #expect(afterDecay.dailyCount == 2)
        #expect(afterDecay.pose == .special2)
    }

    @Test("大肥鱼单顿连吃 3 碗上限进入吃撑拒绝，求饶轮换不增碗数、不拖延 15 分钟消化恢复")
    func whaleEnforcesMealBowlLimitAndRecoversAfterDigestion() {
        var cfg = AppConfig.default
        cfg.selectedVRMModel = PersonaVoice.whaleModelFilename
        let store = PetStateStore(config: cfg)
        let t0 = Date(timeIntervalSince1970: 200_000)

        // 连吃 3 碗：第 1 碗普通、第 2/3 碗顶锅均成功
        let b1 = store.triggerCharacterTreat(now: t0)
        #expect(!b1.isTooFull && b1.dailyCount == 1 && b1.pose == .special)
        let b2 = store.triggerCharacterTreat(now: t0.addingTimeInterval(5))
        #expect(!b2.isTooFull && b2.dailyCount == 2 && b2.pose == .special2)
        let b3 = store.triggerCharacterTreat(now: t0.addingTimeInterval(10))
        #expect(!b3.isTooFull && b3.dailyCount == 3 && b3.pose == .special2)

        // 第 4 次起吃撑拒绝：不增碗数、无加饭按钮、不放干饭语音，连续硬喂轮换求饶台词
        let full1 = store.triggerCharacterTreat(now: t0.addingTimeInterval(15))
        #expect(full1.isTooFull)
        #expect(!full1.debounced && !full1.blockedByUrgentAlert)
        #expect(full1.dailyCount == 3)
        #expect(full1.voiceRelativePath == nil)
        #expect(full1.bubble?.action == nil)
        #expect(full1.bubble?.title.contains("吃撑") == true)

        // 在第 10 分钟戳一次拒绝，绝不能把 15 分钟消化倒计时重新推迟
        let full2 = store.triggerCharacterTreat(now: t0.addingTimeInterval(600))
        #expect(full2.isTooFull && full2.dailyCount == 3)
        #expect(full2.bubble?.title != full1.bubble?.title)

        // 距离第 3 碗（t0 + 10）满 15 分钟（t0 + 10 + 900 = t0 + 910）后消化完毕，可重开新的一顿
        let recovered = store.triggerCharacterTreat(now: t0.addingTimeInterval(915))
        #expect(!recovered.isTooFull)
        #expect(recovered.dailyCount == 4)
        #expect(recovered.pose == .special)
        #expect(recovered.bubble?.action == .feedRice)
    }

    @Test("双子猫娘小鱼干投喂：120s 连喂升级抱大鱼干、单顿 3 根吃撑拒绝、15 分钟消化恢复、不误播玩尾巴语音且切角色剥离 .feedFish")
    func nekoFishTreatUpgradeFullLimitDigestionAndSwitchCleanup() {
        var cfg = AppConfig.default
        cfg.selectedVRMModel = nil // 默认双子猫娘（.neko）
        let store = PetStateStore(config: cfg)
        let t0 = Date(timeIntervalSince1970: 300_000)

        // 第 1 根：普通小鱼干，挂 .feedFish，不占用 .special 也不误播玩尾巴语音
        let f1 = store.triggerCharacterTreat(now: t0)
        #expect(!f1.debounced && !f1.blockedByUrgentAlert && !f1.isTooFull)
        #expect(f1.dailyCount == 1 && !f1.isUpgraded)
        #expect(f1.pose == .celebrating)
        #expect(f1.voiceRelativePath == nil)
        #expect(f1.bubble?.action == .feedFish)
        #expect(f1.bubble?.isFollowUpAction == true)
        #expect(PersonaVoice.neko.treatDescriptor.subtitle(is2D: true, dailyCount: 1, persona: .neko) == "今日已喂 1 根 · 再喂一根")

        // 第 2/3 根（120s 内）：连喂升级抱大鱼干彩蛋
        let f2 = store.triggerCharacterTreat(now: t0.addingTimeInterval(5))
        #expect(!f2.isTooFull && f2.dailyCount == 2 && f2.isUpgraded)
        #expect(f2.bubble?.title.contains("大鱼干") == true)
        #expect(f2.bubble?.action == .feedFish)

        let f3 = store.triggerCharacterTreat(now: t0.addingTimeInterval(10))
        #expect(!f3.isTooFull && f3.dailyCount == 3 && f3.isUpgraded)

        // 第 4 次起吃撑拒绝：不增根数、无续喂按钮、不刷新消化计时
        let full1 = store.triggerCharacterTreat(now: t0.addingTimeInterval(15))
        #expect(full1.isTooFull && full1.dailyCount == 3)
        #expect(full1.voiceRelativePath == nil)
        #expect(full1.bubble?.action == nil)
        #expect(full1.bubble?.title.contains("吃撑") == true)

        let full2 = store.triggerCharacterTreat(now: t0.addingTimeInterval(600))
        #expect(full2.isTooFull && full2.dailyCount == 3)
        #expect(full2.bubble?.title != full1.bubble?.title)

        // 满 15 分钟消化恢复（距离第 3 根 t0 + 10 满 900s）
        let recovered = store.triggerCharacterTreat(now: t0.addingTimeInterval(915))
        #expect(!recovered.isTooFull && recovered.dailyCount == 4 && !recovered.isUpgraded)
        #expect(recovered.bubble?.action == .feedFish)

        // 告警气泡上若附带 .feedFish，切到 Claude 娘必须剥离按钮且保留告警正文
        let done = store.handle(PetEvent(kind: .stop, conversationId: "neko-fish-c", status: "OK"), now: t0.addingTimeInterval(920))
        let doneID = done.bubble!.id
        let withFish = store.attachBubbleAction(.feedFish, toBubbleID: doneID, now: t0.addingTimeInterval(921))
        #expect(withFish?.bubble?.action == .feedFish)

        cfg.selectedVRMModel = PersonaVoice.ladyModelFilename
        store.updateConfig(cfg, now: t0.addingTimeInterval(922))
        let switched = store.snapshot(now: t0.addingTimeInterval(922))
        #expect(switched.bubble?.id == doneID)
        #expect(switched.bubble?.action == nil)
    }

    @Test("3D 与简洁模式投喂不穿帮：文案与语音贴合当前画面，仍保留计数、升级、3 份吃撑上限与按钮")
    func treatBubbleAndVoiceStayConsistentInVRMAndLiteModes() {
        let t0 = Date(timeIntervalSince1970: 400_000)

        // 1) 3D (.vrm) 大肥鱼：无碗锅道具，不含「木饭铲 / 顶锅 / 四口」，连喂语音统一走 special.mp3（不喊顶锅开饭）
        var whaleVrmCfg = AppConfig.default
        whaleVrmCfg.renderMode = .vrm
        whaleVrmCfg.selectedVRMModel = PersonaVoice.whaleModelFilename
        let whaleVrm = PetStateStore(config: whaleVrmCfg)

        let w1 = whaleVrm.triggerCharacterTreat(now: t0)
        #expect(!w1.isTooFull && w1.dailyCount == 1 && !w1.isUpgraded)
        #expect(w1.voiceRelativePath == "deepseek/special.mp3")
        #expect(w1.bubble?.action == .feedRice)
        for forbidden in ["木饭铲", "顶锅", "四口"] {
            #expect(w1.bubble?.title.contains(forbidden) == false)
            #expect(w1.bubble?.body.contains(forbidden) == false)
        }

        let w2 = whaleVrm.triggerCharacterTreat(now: t0.addingTimeInterval(5))
        #expect(!w2.isTooFull && w2.dailyCount == 2 && w2.isUpgraded)
        #expect(w2.voiceRelativePath == "deepseek/special.mp3")
        #expect(w2.bubble?.action == .feedRice)
        for forbidden in ["木饭铲", "顶锅", "四口"] {
            #expect(w2.bubble?.title.contains(forbidden) == false)
            #expect(w2.bubble?.body.contains(forbidden) == false)
        }

        let w3 = whaleVrm.triggerCharacterTreat(now: t0.addingTimeInterval(10))
        #expect(!w3.isTooFull && w3.dailyCount == 3 && w3.isUpgraded)
        #expect(w3.voiceRelativePath == "deepseek/special.mp3")
        for forbidden in ["木饭铲", "顶锅", "四口"] {
            #expect(w3.bubble?.title.contains(forbidden) == false)
            #expect(w3.bubble?.body.contains(forbidden) == false)
        }

        let wFull = whaleVrm.triggerCharacterTreat(now: t0.addingTimeInterval(15))
        #expect(wFull.isTooFull && wFull.dailyCount == 3 && wFull.bubble?.action == nil)

        // 2) 简洁模式 (.lite) 大肥鱼：静态图有碗和顶锅，保留顶锅但去掉「木饭铲 / 四口」
        var whaleLiteCfg = AppConfig.default
        whaleLiteCfg.renderMode = .lite
        whaleLiteCfg.selectedVRMModel = PersonaVoice.whaleModelFilename
        let whaleLite = PetStateStore(config: whaleLiteCfg)
        let wl1 = whaleLite.triggerCharacterTreat(now: t0)
        let wl2 = whaleLite.triggerCharacterTreat(now: t0.addingTimeInterval(5))
        #expect(wl2.isUpgraded && wl2.bubble?.title.contains("顶锅") == true)
        for b in [wl1.bubble, wl2.bubble] {
            #expect(b?.body.contains("木饭铲") == false)
            #expect(b?.body.contains("四口") == false)
        }

        // 3) 3D (.vrm) 与简洁模式 (.lite) 双子猫娘：无鱼干道具，不含「咔嚓四口 / 抱大鱼干 / 超大鱼干」
        for mode in [RenderMode.vrm, RenderMode.lite] {
            var nekoCfg = AppConfig.default
            nekoCfg.renderMode = mode
            nekoCfg.selectedVRMModel = nil
            let nekoStore = PetStateStore(config: nekoCfg)

            let n1 = nekoStore.triggerCharacterTreat(now: t0)
            let n2 = nekoStore.triggerCharacterTreat(now: t0.addingTimeInterval(5))
            let n3 = nekoStore.triggerCharacterTreat(now: t0.addingTimeInterval(10))
            let nFull = nekoStore.triggerCharacterTreat(now: t0.addingTimeInterval(15))
            #expect(n1.dailyCount == 1 && !n1.isUpgraded && n1.bubble?.action == .feedFish)
            #expect(n2.dailyCount == 2 && n2.isUpgraded && n2.bubble?.action == .feedFish)
            #expect(n3.dailyCount == 3 && n3.isUpgraded && n3.bubble?.action == .feedFish)
            #expect(nFull.isTooFull && nFull.dailyCount == 3 && nFull.bubble?.action == nil)
            for b in [n1.bubble, n2.bubble, n3.bubble] {
                #expect(b?.body.count ?? 0 <= 55)
                for forbidden in ["咔嚓四口", "抱大鱼干", "超大鱼干"] {
                    #expect(b?.title.contains(forbidden) == false)
                    #expect(b?.body.contains(forbidden) == false)
                }
            }
        }
    }

    @Test("VRMModelCatalog.shouldResetSelectedVRMModel 在非 3D 模式保留内置 4 角色、3D 模式与停用/已删模型安全回退")
    func vrmCatalogResetRulePreservesBuiltInCharactersOutsideVRMMode() {
        let onlyGemini = [VRMModelCatalog.defaultModelFilename]

        // 首次启动或 nil 始终重置
        #expect(VRMModelCatalog.shouldResetSelectedVRMModel(selected: PersonaVoice.whaleModelFilename, availableModels: onlyGemini, renderMode: .sprite, isFirstLaunch: true))
        #expect(VRMModelCatalog.shouldResetSelectedVRMModel(selected: nil, availableModels: onlyGemini, renderMode: .sprite, isFirstLaunch: false))

        // 3D 模式缺对应 .vrm 必须重置
        #expect(VRMModelCatalog.shouldResetSelectedVRMModel(selected: PersonaVoice.whaleModelFilename, availableModels: onlyGemini, renderMode: .vrm, isFirstLaunch: false))
        #expect(!VRMModelCatalog.shouldResetSelectedVRMModel(selected: VRMModelCatalog.defaultModelFilename, availableModels: onlyGemini, renderMode: .vrm, isFirstLaunch: false))

        // 2D 动画版 / 简洁模式：4 个内置标准角色模型即使本地缺 .vrm 也绝不误重置
        for mode in [RenderMode.sprite, RenderMode.lite] {
            for builtIn in VRMModelCatalog.builtInCharacterModelFilenames {
                #expect(!VRMModelCatalog.shouldResetSelectedVRMModel(selected: builtIn, availableModels: onlyGemini, renderMode: mode, isFirstLaunch: false))
            }
            // 停用老模型（claude_tripo.vrm）或已删除的自定义模型仍须安全重置
            #expect(VRMModelCatalog.shouldResetSelectedVRMModel(selected: PersonaVoice.oldLadyModelFilename, availableModels: onlyGemini, renderMode: mode, isFirstLaunch: false))
            #expect(VRMModelCatalog.shouldResetSelectedVRMModel(selected: "deleted_custom.vrm", availableModels: onlyGemini, renderMode: mode, isFirstLaunch: false))
            // 磁盘仍存在的自定义模型不重置
            #expect(!VRMModelCatalog.shouldResetSelectedVRMModel(selected: "custom_alive.vrm", availableModels: onlyGemini + ["custom_alive.vrm"], renderMode: mode, isFirstLaunch: false))
        }
    }
}
