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

        // 1) 模拟切片 3 老版仅含 soundMode 的 config.json，验证向后兼容解码不崩且补默认值
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let cfgURL = tmpDir.appendingPathComponent("config.json")
        let flagURL = tmpDir.appendingPathComponent("persona_enabled")
        try Data(#"{"soundMode":"important_only"}"#.utf8).write(to: cfgURL)

        let cfgStore = AppConfigStore(fileURL: cfgURL, personaFlagURL: flagURL)
        var loaded = cfgStore.load()
        #expect(loaded.soundMode == .importantOnly)
        #expect(loaded.voiceEnabled == false) // 用户嫌合成语音难听，默认改为关闭
        #expect(loaded.wanderEnabled == true)
        #expect(loaded.personaInjectionEnabled == false)

        // 2) 开启人设开关并保存，验证 persona_enabled 同步写入 "1"
        loaded.personaInjectionEnabled = true
        cfgStore.save(loaded)
        #expect(try String(contentsOf: flagURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "1")

        // 3) 久坐提醒计时器验证（设为 120s：119s 不触发，120s 触发一次且重置计时，121s 不重复触发）
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        loaded.sedentaryReminderEnabled = true
        loaded.sedentaryReminderIntervalSeconds = 120
        let stateStore = PetStateStore(config: loaded, now: t0)

        #expect(stateStore.evaluateSedentaryReminder(now: t0.addingTimeInterval(119)) == nil)
        let alert = stateStore.evaluateSedentaryReminder(now: t0.addingTimeInterval(120))
        #expect(alert != nil)
        #expect(alert?.voicePhraseKey == .sedentary)
        #expect(alert?.bubble?.title == "久坐提醒 ☕")
        #expect(alert?.snapshot.unreadCount == 1)
        #expect(stateStore.evaluateSedentaryReminder(now: t0.addingTimeInterval(121)) == nil)
    }

    @Test("Live2D 模型目录扫描、Core 运行时校验与多部位点戳反应")
    func live2DCatalogAndMultiRegionPoke() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-l2d-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let catalog = Live2DModelCatalog(rootURL: tmpDir)
        catalog.ensureDirectoriesExist()

        let c4Dir = catalog.modelsDirectoryURL.appendingPathComponent("mao_pro", isDirectory: true)
        let c2Dir = catalog.modelsDirectoryURL.appendingPathComponent("tororo", isDirectory: true)
        try FileManager.default.createDirectory(at: c4Dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: c2Dir, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: c4Dir.appendingPathComponent("mao_pro.model3.json"))
        try Data("{}".utf8).write(to: c2Dir.appendingPathComponent("tororo.model.json"))

        let models = catalog.scanModels()
        #expect(models.count == 2)
        #expect(models.first(where: { $0.displayName == "mao_pro" })?.cubismVersion == .cubism4)
        #expect(models.first(where: { $0.displayName == "tororo" })?.cubismVersion == .cubism2)

        // 无 Core 时不可运行，返回 nil 触发静态立绘自动回退
        #expect(catalog.resolveActiveModel(preferredRelativePath: nil) == nil)

        // 仅放 Cubism4 Core 后可解析到 mao_pro
        try Data("// core".utf8).write(to: catalog.runtimeDirectoryURL.appendingPathComponent("live2dcubismcore.min.js"))
        let resolved = catalog.resolveActiveModel(preferredRelativePath: nil)
        #expect(resolved?.relativePath == "mao_pro/mao_pro.model3.json")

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

    @Test("三阶成长进化（Q 版→元气→星辰）、陪伴成长巡检与手动形态锁定")
    func threeStageGrowthEvolutionAndManualSelection() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var cfg = AppConfig.default
        cfg.maidenGrowthXPThreshold = 50
        cfg.matureGrowthXPThreshold = 100
        cfg.xpPerTaskCompletion = 30
        cfg.xpPerHeadpat = 10
        cfg.xpPerCompanionTick = 20
        cfg.companionTickSeconds = 60
        cfg.headpatCooldownSeconds = 0.2

        let store = PetStateStore(config: cfg, now: t0)
        #expect(store.snapshot(now: t0).growth.effectiveStage == .kitten)
        #expect(store.snapshot(now: t0).growth.xp == 0)

        // 1) 完成一次任务 (+30 XP)：仍为 Q 版
        let s1 = store.handle(PetEvent(kind: .stop, conversationId: "g-1", status: "ok", fullyIdle: true, timestamp: t0.addingTimeInterval(1)))
        #expect(s1.updatedGrowthXP == 30)
        #expect(s1.evolvedToStage == nil)
        #expect(s1.snapshot.growth.effectiveStage == .kitten)

        // 2) 报错任务绝不给成长经验；挂起 Stop(fullyIdle: false) 也不给经验
        let bg = store.handle(PetEvent(kind: .stop, conversationId: "g-2", status: "ok", fullyIdle: false, timestamp: t0.addingTimeInterval(2)))
        #expect(bg.updatedGrowthXP == nil)
        let err = store.handle(PetEvent(kind: .stop, conversationId: "g-3", status: "error", fullyIdle: true, timestamp: t0.addingTimeInterval(3)))
        #expect(err.updatedGrowthXP == nil)

        // 3) 摸头两次 (+20 XP -> 总 50 XP)：自动进化为 Lv.2 少女
        let p1 = store.handleHeadpat(now: t0.addingTimeInterval(4))
        #expect(p1.updatedGrowthXP == 40)
        #expect(p1.evolvedToStage == nil)
        let p2 = store.handleHeadpat(now: t0.addingTimeInterval(5))
        #expect(p2.updatedGrowthXP == 50)
        #expect(p2.evolvedToStage == .maiden)
        #expect(p2.snapshot.growth.effectiveStage == .maiden)
        #expect(p2.bubble?.title == PetGrowthStage.maiden.evolutionBubbleTitle)

        // 4) 陪伴计时满 3 个周期 (+60 XP -> 总 110 XP)：自动进化为 Lv.3 星辰完全体
        let comp = store.evaluateCompanionGrowth(now: t0.addingTimeInterval(180))
        #expect(comp?.updatedGrowthXP == 110)
        #expect(comp?.evolvedToStage == .mature)
        #expect(comp?.snapshot.growth.effectiveStage == .mature)
        #expect(comp?.snapshot.growth.nextStageXP == nil)

        // 5) 手动锁定回 Q 版形态，但不丢失累计成长值
        cfg.growthXP = 110
        cfg.growthSelection = .kitten
        store.updateConfig(cfg)
        let snapManual = store.snapshot(now: t0.addingTimeInterval(185))
        #expect(snapManual.growth.xp == 110)
        #expect(snapManual.growth.naturalStage == .mature)
        #expect(snapManual.growth.effectiveStage == .kitten)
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
        cfg.vrmChibiHeadScaleEnabled = true
        cfgStore.save(cfg)

        let loaded = cfgStore.load()
        #expect(loaded.renderMode == .vrm)
        #expect(loaded.selectedVRMModel == "neko/maiden.vrm")
        #expect(loaded.vrmChibiHeadScaleEnabled == true)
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

        // 4) 老存档缺配饰字段，星尘币和亲密度不丢；买过的配饰记录也原样留着
        let care = try JSONDecoder().decode(CareState.self, from: Data(#"{"stardustCoins":42,"intimacy":88}"#.utf8))
        #expect(care.stardustCoins == 42 && care.intimacy == 88 && care.unlockedAccessories.isEmpty)
        let bought = try JSONDecoder().decode(CareState.self, from: Data(#"{"unlockedAccessories":["mini_crown"]}"#.utf8))
        #expect(bought.unlockedAccessories == ["mini_crown"])

        // 5) 历史配置文件中的废弃 renderMode "evolution" 应无损迁移为 .sprite
        let legacyJSON = Data(#"{"renderMode":"evolution"}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(AppConfig.self, from: legacyJSON)
        #expect(decodedLegacy.renderMode == .sprite)
    }

    @Test("配置未知枚举值逐字段容错不清空 growthXP，且支持 VRMQualityMode 持久化")
    func configUnknownEnumFallbackPreservesGrowthXP() throws {
        let futureJSON = Data(#"""
        {
          "growthXP": 4505,
          "renderMode": "future_mode_v9",
          "soundMode": "future_sound_v9",
          "growthSelection": "future_stage_v9",
          "vrmQualityMode": "future_ultra_v9"
        }
        """#.utf8)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: futureJSON)
        #expect(decoded.growthXP == 4505)
        #expect(decoded.renderMode == AppConfig.default.renderMode)
        #expect(decoded.soundMode == AppConfig.default.soundMode)
        #expect(decoded.growthSelection == AppConfig.default.growthSelection)
        #expect(decoded.vrmQualityMode == .balanced)

        let ecoJSON = Data(#"{"growthXP": 120, "vrmQualityMode": "eco"}"#.utf8)
        let decodedEco = try JSONDecoder().decode(AppConfig.self, from: ecoJSON)
        #expect(decodedEco.growthXP == 120)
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
          "growthXP": 88,
          "bossKeyEnabled": true,
          "bossKeyShortcut": { "keyCode": 4, "carbonModifiers": 0 }
        }
        """#.utf8)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: badShortcutJSON)
        #expect(decoded.growthXP == 88)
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

        // 4) AppConfig 解码超界缩放/透明度自动夹紧且保留 growthXP
        let badJSON = Data(#"""
        {
          "growthXP": 199,
          "petScale": 9.9,
          "petOpacity": -0.5,
          "interactionLocked": true
        }
        """#.utf8)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: badJSON)
        #expect(decoded.growthXP == 199)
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
        #expect(subStop.updatedGrowthXP == nil)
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
          "approvalReminderEnabled": true,
          "fastToolApprovalTimeoutSeconds": 15,
          "slowToolApprovalTimeoutSeconds": 60,
          "slowToolNameKeywords": ["run_command", "bash", "browser"]
        }
        """#.utf8)
        let migratedDefault = try JSONDecoder().decode(AppConfig.self, from: legacyDefaultJSON)
        #expect(migratedDefault.configVersion == AppConfig.currentConfigVersion)
        #expect(migratedDefault.growthXP == 4695)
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
            #expect(eff.updatedCareState == nil)
            #expect(eff.updatedGrowthXP == nil)
            #expect(eff.bubble?.isAlert != true)
            #expect(store.sessionState(for: "preview") == nil)

            let snap = eff.snapshot
            #expect(snap.care.stardustCoins == baseline.care.stardustCoins)
            #expect(snap.care.intimacy == baseline.care.intimacy)
            #expect(snap.care.totalTasksRewarded == baseline.care.totalTasksRewarded)
            #expect(snap.growth.xp == baseline.growth.xp)
            #expect(snap.unreadCount == baseline.unreadCount)
            #expect(snap.unreadAgents == baseline.unreadAgents)
            #expect(snap.unreadAlertIDs == baseline.unreadAlertIDs)
            #expect(snap.recentAlerts == baseline.recentAlerts)
            #expect(snap.conversations == baseline.conversations)

            if kind == .waiting {
                #expect(snap.mood == .thinking)
                #expect(snap.previewNeedsYou == true)
                #expect(eff.soundCue == .attention)
                let frame = liteDirector.step(
                    LiteInputs(snapshot: snap, isDragged: false, isHeadpatted: false),
                    now: TimeInterval(idx + 1)
                )
                #expect(frame.pose == .waiting)
            } else {
                #expect(snap.previewNeedsYou == false)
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

        // 试播久坐提醒未重置真实 45 分钟计时器：第 45 分钟仍准时触发真实久坐提醒
        let sedentaryDue = store.evaluateSedentaryReminder(now: t0.addingTimeInterval(45 * 60 + 1))
        #expect(sedentaryDue != nil)
        #expect(sedentaryDue?.snapshot.unreadCount == 2)
    }
}
