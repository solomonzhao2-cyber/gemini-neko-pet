import CoreGraphics
import Foundation
import Testing
@testable import NekoCore

@Suite("阶段 3 核心玩法：正交 PetActivity、轻养成、番茄钟、坐标换算与来源应用透传")
struct Stage3GameplayTests {

    @Test("正交 PetActivity 合成矩阵：窗沿坐姿叠加 Hook 情绪不丢坐姿，dragged 压制全局")
    func orthogonalActivityMatrixAndSittingPersistence() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: t0)

        // 1) 坐到窗口顶边后，Hook 触发 celebrating 不打断坐姿下半身
        _ = store.setWindowSitting(true, now: t0)
        let stopEffect = store.handle(
            PetEvent(kind: .stop, conversationId: "s-1", status: "ok", sourceApp: "com.google.antigravity", timestamp: t0.addingTimeInterval(1))
        )
        #expect(stopEffect.snapshot.mood == .celebrating)
        #expect(stopEffect.snapshot.activity == .sitting)
        #expect(stopEffect.snapshot.effectivePose.visualActivity == .sitting)
        #expect(stopEffect.snapshot.effectivePose.preserveSittingLowerBody == true)
        #expect(stopEffect.snapshot.effectivePose.upperBodyMood == .celebrating)
        #expect(stopEffect.snapshot.effectivePose.allowWandering == false)
        #expect(stopEffect.bubble?.sourceApp == "com.google.antigravity")
        #expect(stopEffect.snapshot.lastSourceApp == "com.google.antigravity")

        // 2) 坐姿期间连续轻抚：短暂进入 petting（1.8s），到期后自动回落回 sitting
        _ = store.acknowledgeAlerts(now: t0.addingTimeInterval(2))
        let petEffect = store.triggerContinuousPetting(now: t0.addingTimeInterval(3))
        #expect(petEffect.debounced == false)
        #expect(petEffect.snapshot.activity == .petting)
        #expect(petEffect.snapshot.effectivePose.visualActivity == .petting)

        let afterExpire = store.expireTransientActivityIfNeeded(now: t0.addingTimeInterval(6))
        #expect(afterExpire.activity == .sitting)

        // 3) 若在 petting 期间突然来了报错告警（apologizing），视觉表情立即让位给报错提醒
        _ = store.triggerContinuousPetting(now: t0.addingTimeInterval(10))
        let errEffect = store.handle(
            PetEvent(kind: .stop, conversationId: "s-err", status: "error", timestamp: t0.addingTimeInterval(10.5))
        )
        #expect(errEffect.snapshot.mood == .apologizing)
        #expect(errEffect.snapshot.effectivePose.visualActivity == .none)
        #expect(errEffect.snapshot.effectivePose.upperBodyMood == .apologizing)

        // 4) 拖拽拎起全局压制并清除坐姿
        let draggedSnap = store.setDragged(true, now: t0.addingTimeInterval(11))
        #expect(draggedSnap.activity == .dragged)
        #expect(draggedSnap.effectivePose.visualActivity == .dragged)
        #expect(draggedSnap.effectivePose.preserveSittingLowerBody == false)
        let releaseSnap = store.setDragged(false, now: t0.addingTimeInterval(12))
        #expect(releaseSnap.activity == .none)
    }

    @Test("纯正向轻养成 CareStateStore 独立原子持久化、喂食余额校验与称呼解锁")
    func careStatePersistenceFeedingAndMilestoneUnlock() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-care-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let careURL = tmpDir.appendingPathComponent("care_state.json")
        let careStore = CareStateStore(fileURL: careURL)
        #expect(careStore.load().stardustCoins == 30)

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var initialCare = CareState.default
        initialCare.stardustCoins = 25
        initialCare.intimacy = 30
        let store = PetStateStore(config: .default, careState: initialCare, now: t0)

        // 1) 余额不足买 35 币蓝莓奶昔时温和拒绝且不扣币
        let (failRes, failEffect) = store.feedSnack(.berryShake, now: t0.addingTimeInterval(1))
        #expect(failRes == .insufficientCoins(required: 35, current: 25))
        #expect(failEffect.updatedCareState == nil)
        #expect(failEffect.snapshot.care.stardustCoins == 25)

        // 2) 买 20 币星尘布丁 (+32 亲密 -> 总 62 亲密 >= 50)：自动解锁「贴身小助手」并切入 eating
        let (okRes, okEffect) = store.feedSnack(.starPudding, now: t0.addingTimeInterval(2))
        if case let .fed(snack, unlocked, xpGain) = okRes {
            #expect(snack == .starPudding)
            #expect(unlocked.contains("贴身小助手"))
            #expect(xpGain == PetSnack.starPudding.growthXPGain)
        } else {
            Issue.record("预期投喂星尘布丁成功")
        }
        #expect(okEffect.snapshot.activity == .eating)
        #expect(okEffect.snapshot.care.stardustCoins == 5)
        #expect(okEffect.snapshot.care.intimacy == 62)
        #expect(okEffect.snapshot.care.selectedTitle == "贴身小助手")
        #expect(okEffect.snapshot.care.unlockedActions.contains("spin_cheer"))

        // 3) 独立原子写 care_state.json 读回完全一致且不碰 config.json
        if let updatedCare = okEffect.updatedCareState {
            careStore.save(updatedCare)
        }
        let reloaded = careStore.load()
        #expect(reloaded.stardustCoins == 5)
        #expect(reloaded.intimacy == 62)
        #expect(reloaded.selectedTitle == "贴身小助手")
        #expect(reloaded.totalSnacksFed == 1)

        // 4) 切换已解锁称呼
        let (titleSnap, titleCare) = store.selectCareTitle("星光小猫", now: t0.addingTimeInterval(3))
        #expect(titleSnap.care.selectedTitle == "星光小猫")
        #expect(titleCare?.selectedTitle == "星光小猫")
    }

    @Test("番茄钟专注陪跑全生命周期：专注->暂停->恢复->完成发奖->短休结束")
    func pomodoroLifecycleAndRewards() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: t0)

        // 开启 60s 专注 / 30s 短休
        let started = store.startPomodoroCustomSeconds(focusSeconds: 60, breakSeconds: 30, now: t0)
        #expect(started.pomodoro.phase == .focusing)
        #expect(started.activity == .focusing)
        #expect(started.pomodoro.remainingSeconds == 60)

        // 20s 后暂停（剩余 40s）
        let paused = store.pausePomodoro(now: t0.addingTimeInterval(20))
        #expect(paused.pomodoro.phase == .paused)
        #expect(paused.pomodoro.remainingSeconds == 40)
        #expect(store.evaluatePomodoroTick(now: t0.addingTimeInterval(100)) == nil)

        // 100s 时恢复，应在 140s 时完成专注并奖励 +25 星尘币 / +20 亲密 / +20 XP
        let resumed = store.resumePomodoro(now: t0.addingTimeInterval(100))
        #expect(resumed.pomodoro.phase == .focusing)
        #expect(store.evaluatePomodoroTick(now: t0.addingTimeInterval(139)) == nil)

        let focusDone = store.evaluatePomodoroTick(now: t0.addingTimeInterval(140))
        #expect(focusDone != nil)
        #expect(focusDone?.soundCue == .completion)
        #expect(focusDone?.snapshot.pomodoro.phase == .shortBreak)
        #expect(focusDone?.snapshot.pomodoro.completedCycles == 1)
        #expect(focusDone?.snapshot.care.stardustCoins == 55) // 初始 30 + 25
        #expect(focusDone?.snapshot.care.intimacy == 20)
        #expect(focusDone?.updatedGrowthXP == 20)

        // 30s 短休结束自动回到 idle
        let breakDone = store.evaluatePomodoroTick(now: t0.addingTimeInterval(170))
        #expect(breakDone != nil)
        #expect(breakDone?.snapshot.pomodoro.phase == .idle)
        #expect(breakDone?.snapshot.activity == PetActivity.none)
    }

    @Test("多屏 CG/NS 坐标换算精度与窗口顶边吸附边界判定")
    func multiScreenCoordinateConversionAndWindowSnap() {
        // 主屏高 1080，CG 下某窗口在 (200, 120, 800, 600) -> NS 下 origin.y = 1080 - 120 - 600 = 360，顶边 maxY = 960
        let nsRect = ScreenCoordinateConverter.cgRectToNSRect(
            CGRect(x: 200, y: 120, width: 800, height: 600),
            primaryScreenHeight: 1080
        )
        #expect(nsRect == CGRect(x: 200, y: 360, width: 800, height: 600))

        // 上方扩展副屏（CG 下 y 为负值 -700，高 500）-> NS 下 origin.y = 1080 - (-700) - 500 = 1280
        let upperDisplayRect = ScreenCoordinateConverter.cgRectToNSRect(
            CGRect(x: 100, y: -700, width: 600, height: 500),
            primaryScreenHeight: 1080
        )
        #expect(upperDisplayRect == CGRect(x: 100, y: 1280, width: 600, height: 500))

        // 桌宠松手在窗口顶边附近（minY = 950，与 960 - 14 = 946 差 4pt <= 32pt）应吸附到 946
        let nearPet = CGRect(x: 420, y: 950, width: 220, height: 260)
        let snappedY = ScreenCoordinateConverter.snapTopEdgeOriginY(
            petFrame: nearPet,
            windowNSFrame: nsRect,
            verticalTolerance: 32,
            sitEmbedOffset: 14
        )
        #expect(snappedY == 946)

        // 桌宠在窗口水平范围外不应吸附
        let farLeftPet = CGRect(x: -40, y: 946, width: 220, height: 260)
        #expect(ScreenCoordinateConverter.snapTopEdgeOriginY(petFrame: farLeftPet, windowNSFrame: nsRect) == nil)
    }

    @Test("PetEvent 来源应用 Header 透传与配置新增字段向后兼容")
    func sourceAppHeaderDecodingAndStage3ConfigCompatibility() throws {
        let raw = Data(#"{"hookEventName":"Stop","conversationId":"c-src","terminationReason":"NO_TOOL_CALL"}"#.utf8)
        let ev = try PetEvent.decode(from: raw, sourceApp: "com.microsoft.VSCode")
        #expect(ev.sourceApp == "com.microsoft.VSCode")

        // 老版本 config.json 缺少阶段 3 新增字段时自动回退合理默认值
        let legacy = Data(#"{"growthXP": 180}"#.utf8)
        let cfg = try JSONDecoder().decode(AppConfig.self, from: legacy)
        #expect(cfg.growthXP == 180)
        #expect(cfg.windowSittingEnabled == true)
        #expect(cfg.edgePeekingEnabled == true)
        #expect(cfg.bongoCatTypingEnabled == false)
        #expect(cfg.pomodoroFocusMinutes == 25)
        #expect(cfg.quickChatEnabled == false)
    }

    @Test("坏配置与坏养成文件解码失败时原子备份且最多保留 3 份")
    func corruptConfigAndCareStateBackupAndPrune() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-corrupt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("config.json")
        let configStore = AppConfigStore(fileURL: configURL)

        // 连续制造 5 次损坏 JSON，应安全回退默认且同目录最多保留 3 份 .corrupt 备份
        for i in 0..<5 {
            try Data("{bad json \(i)".utf8).write(to: configURL)
            let loaded = configStore.load()
            #expect(loaded == .default)
            #expect(!FileManager.default.fileExists(atPath: configURL.path))
        }
        let entries = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let configBackups = entries.filter { $0.hasPrefix("config.json.corrupt.") }
        #expect(configBackups.count == 3)

        // care_state.json 同样走原子重命名备份
        let careURL = dir.appendingPathComponent("care_state.json")
        let careStore = CareStateStore(fileURL: careURL)
        try Data("not-json".utf8).write(to: careURL)
        let careLoaded = careStore.load()
        #expect(careLoaded.stardustCoins == CareState.default.stardustCoins)
        let careEntries = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(careEntries.filter { $0.hasPrefix("care_state.json.corrupt.") }.count == 1)
    }

    @Test("番茄钟绝对时间 endDate 在暂停/恢复及长休眠超时后仍精准收敛")
    func pomodoroAbsoluteEndDateAcrossSleep() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, careState: .default, now: t0)

        let started = store.startPomodoroCustomSeconds(focusSeconds: 600, breakSeconds: 120, now: t0)
        #expect(started.pomodoro.phase == .focusing)
        #expect(started.pomodoro.endDate == t0.addingTimeInterval(600))

        // 暂停清掉 endDate，恢复后按剩余秒数重算新 endDate
        let paused = store.pausePomodoro(now: t0.addingTimeInterval(150))
        #expect(paused.pomodoro.phase == .paused)
        #expect(paused.pomodoro.endDate == nil)
        #expect(paused.pomodoro.remainingSeconds == 450)

        let resumed = store.resumePomodoro(now: t0.addingTimeInterval(300))
        #expect(resumed.pomodoro.phase == .focusing)
        #expect(resumed.pomodoro.endDate == t0.addingTimeInterval(750))

        // 模拟合盖休眠 1 小时，绝对时间远超专注 + 短休，补发一次专注奖励并直接优雅回到 idle
        let wakeAt = t0.addingTimeInterval(4000)
        let completed = store.evaluatePomodoroTick(now: wakeAt)
        #expect(completed != nil)
        #expect(completed?.soundCue == .completion)
        #expect(completed?.snapshot.pomodoro.phase == .idle)
        #expect(completed?.snapshot.pomodoro.endDate == nil)
        #expect(completed?.snapshot.pomodoro.completedCycles == 1)
    }

    @Test("亲密解锁动作 spin_cheer / star_dance / aurora_halo 解锁门禁与演出触发")
    func intimacySpecialActionGatingAndPerformance() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let lowCare = CareState(stardustCoins: 30, intimacy: 20, updatedAt: t0)
        let store = PetStateStore(config: .default, careState: lowCare, now: t0)

        // 未达 50 亲密度时拒绝演出并给出差额提示
        let blocked = store.performIntimacyAction(.spinCheer, now: t0)
        #expect(blocked.performed == false)
        #expect(blocked.effect.soundCue == nil)
        #expect(blocked.effect.bubble?.body.contains("还差 30 点") == true)

        // 达到 350 亲密度后三档动作全部自动解锁并可成功演绎
        let highCare = CareState(stardustCoins: 100, intimacy: 360, updatedAt: t0)
        let highStore = PetStateStore(config: .default, careState: highCare, now: t0)
        for action in IntimacySpecialAction.allCases {
            let res = highStore.performIntimacyAction(action, now: t0)
            #expect(res.performed == true)
            #expect(res.effect.soundCue == .headpat)
            #expect(res.effect.bubble?.title == action.bubbleTitle)
        }
    }

    @Test("贴顶最大化窗口放行坐姿并自动防裁头夹逼，真全屏窗口仍排除")
    func maximizedWindowSittingClampAndFullscreenExclusion() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // 菜单栏 30pt，Dock 50pt -> 可见区域 y=50...870
        let visible = CGRect(x: 0, y: 50, width: 1440, height: 820)

        // 1) 真全屏窗口覆盖整屏与菜单栏 -> 必须排除
        let fullscreenWin = CGRect(x: 0, y: 0, width: 1440, height: 900)
        #expect(ScreenCoordinateConverter.isFullscreenCoveringWindow(fullscreenWin, onScreenFrame: screen) == true)

        // 2) 贴顶最大化 IDE 窗口（顶边贴菜单栏下沿 y=870）-> 不应被误判为全屏
        let maximizedIDE = CGRect(x: 0, y: 50, width: 1440, height: 820)
        #expect(ScreenCoordinateConverter.isFullscreenCoveringWindow(maximizedIDE, onScreenFrame: screen) == false)

        // 3) 坐姿目标 Y 自动下压至 visibleFrame.maxY - petHeight - 4 = 870 - 260 - 4 = 606，确保头部绝不出屏
        let originY = ScreenCoordinateConverter.sittingOriginY(
            for: maximizedIDE,
            petHeight: 260,
            visibleFrame: visible,
            sitEmbedOffset: 16
        )
        #expect(originY == 606)
        #expect(originY + 260 <= visible.maxY)

        // 4) 拖到最大化窗口顶部安全区附近松手可正常吸附
        let nearTopPet = CGRect(x: 500, y: 595, width: 220, height: 260)
        let snapped = ScreenCoordinateConverter.snapTopEdgeOriginY(
            petFrame: nearTopPet,
            windowNSFrame: maximizedIDE,
            visibleFrame: visible,
            verticalTolerance: 34,
            sitEmbedOffset: 16
        )
        #expect(snapped == 606)

        // 5) 但窗口顶上没有净空：松手后不应坐住，而是掉回桌面；留出上半身高度才算能坐
        #expect(ScreenCoordinateConverter.hasSitHeadroom(above: maximizedIDE, petHeight: 260, visibleFrame: visible, sitEmbedOffset: 91) == false)
        let roomyWindow = CGRect(x: 100, y: 100, width: 900, height: 870 - 100 - 177)
        #expect(ScreenCoordinateConverter.hasSitHeadroom(above: roomyWindow, petHeight: 260, visibleFrame: visible, sitEmbedOffset: 91) == true)
        let tightWindow = roomyWindow.offsetBy(dx: 0, dy: 1)
        #expect(ScreenCoordinateConverter.hasSitHeadroom(above: tightWindow, petHeight: 260, visibleFrame: visible, sitEmbedOffset: 91) == false)
    }

    @Test("逗猫棒高处 2D 飞扑物理能命中高处鼠标、不越屏幕顶边并在目标归位后平稳落地")
    func chasePhysicsPouncesHighTargetsAndLandsSafely() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let margin: CGFloat = 24
        let petSize = CGSize(width: 260, height: 300)
        let floorY = visible.minY + margin
        let maxY = visible.maxY - petSize.height - margin

        // 鼠标举在猫娘右上方高处（x=760, y=580）
        let highTarget = CGPoint(x: 760, y: 580)
        var petFrame = CGRect(x: 500, y: floorY, width: petSize.width, height: petSize.height)
        var vy: CGFloat = 0
        var cooldown: TimeInterval = 0
        var minDist: CGFloat = .greatestFiniteMagnitude
        var maxObservedY: CGFloat = petFrame.minY
        var sawAirborne = false

        for _ in 0..<75 {
            let res = PetChasePhysics.step(
                petFrame: petFrame,
                target: highTarget,
                visibleFrame: visible,
                edgeMargin: margin,
                velocityY: vy,
                jumpCooldownRemaining: cooldown,
                dt: 1.0 / 30.0
            )
            petFrame.origin = res.origin
            vy = res.velocityY
            cooldown = res.jumpCooldownRemaining
            if res.isAirborne { sawAirborne = true }
            maxObservedY = max(maxObservedY, petFrame.minY)
            #expect(petFrame.minY >= floorY - 0.01)
            #expect(petFrame.minY <= maxY + 0.01)

            let catchPt = CGPoint(x: petFrame.midX, y: petFrame.minY + petFrame.height * PetChasePhysics.catchPointHeightRatio)
            let dist = hypot(highTarget.x - catchPt.x, highTarget.y - catchPt.y)
            minDist = min(minDist, dist)
        }

        #expect(sawAirborne == true)
        #expect(minDist < 52.0)

        // 将目标移回地板高度后，猫娘在后续帧应平稳落回 floorY
        let lowTarget = CGPoint(x: petFrame.midX, y: floorY + 60)
        for _ in 0..<60 {
            let res = PetChasePhysics.step(
                petFrame: petFrame,
                target: lowTarget,
                visibleFrame: visible,
                edgeMargin: margin,
                velocityY: vy,
                jumpCooldownRemaining: cooldown,
                dt: 1.0 / 30.0
            )
            petFrame.origin = res.origin
            vy = res.velocityY
            cooldown = res.jumpCooldownRemaining
        }
        #expect(abs(petFrame.minY - floorY) < 0.5)
        #expect(vy == 0)
    }
}
