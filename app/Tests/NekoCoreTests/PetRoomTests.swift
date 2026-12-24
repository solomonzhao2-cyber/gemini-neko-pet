import Foundation
import Testing
@testable import NekoCore

@Suite("P6 治愈小房间导演、状态回落 CAS、工作心跳超时与双模式配置测试")
struct PetRoomTests {
    @Test("PetStateStore celebrating 10s / apologizing 25s 回落 .idle 且保留未读，新回合仍自动回收且不误删未读会话")
    func moodDecayPreservesUnreadAndCleansOnNextInvocation() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: t0)

        // 1) 完成任务 -> celebrating + unread=1
        _ = store.handle(PetEvent(kind: .preInvocation, conversationId: "c1", timestamp: t0), now: t0)
        _ = store.handle(PetEvent(kind: .stop, conversationId: "c1", status: "ok", timestamp: t0.addingTimeInterval(5)), now: t0.addingTimeInterval(5))
        #expect(store.snapshot(now: t0.addingTimeInterval(6)).mood == .celebrating)
        #expect(store.snapshot(now: t0.addingTimeInterval(6)).unreadCount == 1)

        // 2) 满 10s 后 mood 回落 .idle，但 unreadCount 必须保留
        let decayed = store.evaluateMoodDecay(now: t0.addingTimeInterval(15.5))
        #expect(decayed != nil)
        #expect(decayed?.mood == .idle)
        #expect(decayed?.unreadCount == 1)

        // 3) 超过 sessionStaleSeconds 后仍带有未读的会话不可被静默删除
        let farFuture = t0.addingTimeInterval(store.config.sessionStaleSeconds + 120)
        _ = store.handle(PetEvent(kind: .preInvocation, conversationId: "c2", timestamp: farFuture), now: farFuture)
        #expect(store.sessionState(for: "c1")?.unreadAlerts == 1)

        // 4) 原会话 c1 开启新回合 PreInvocation 时，即使已回落 .idle 仍自动回收旧未读
        let nextTurn = farFuture.addingTimeInterval(1)
        let eff = store.handle(PetEvent(kind: .preInvocation, conversationId: "c1", timestamp: nextTurn), now: nextTurn)
        #expect(store.sessionState(for: "c1")?.unreadAlerts == 0)
        #expect(eff.snapshot.unreadCount == 0)
    }

    @Test("长任务完成气泡留到点掉并写明时长；工具静默超过 110s 不丢计时；被中断后的新回合重新计时")
    func longTaskAlertStaysAndKeepsDuration() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
        func send(_ store: PetStateStore, _ kind: PetEventKind, _ s: TimeInterval, idle: Bool? = nil) -> EventEffect {
            store.handle(PetEvent(kind: kind, conversationId: "c", fullyIdle: idle, timestamp: at(s)), now: at(s))
        }

        // 单个工具静默 5 分钟：情绪会回落，但计时接着走
        let slow = PetStateStore(config: .default, now: t0)
        _ = send(slow, .preInvocation, 0)
        _ = send(slow, .preToolUse, 5)
        #expect(slow.evaluateMoodDecay(now: at(200))?.mood == .idle)
        _ = send(slow, .postToolUse, 305)
        let done = send(slow, .stop, 310).snapshot.bubble
        #expect(done?.body.contains("5 分钟") == true)
        #expect(slow.expireBubbleIfNeeded(now: at(900)).bubble != nil)
        #expect(slow.acknowledgeAlerts(now: at(901)).unreadCount == 0)

        // 等后台子任务期间回落，被唤醒后仍算同一轮
        let background = PetStateStore(config: .default, now: t0)
        _ = send(background, .preInvocation, 0)
        _ = send(background, .stop, 10, idle: false)
        _ = background.evaluateMoodDecay(now: at(200))
        _ = send(background, .preInvocation, 600)
        #expect(send(background, .stop, 605).snapshot.bubble?.body.contains("10 分钟") == true)

        // 上一轮被中断（没有 Stop），隔很久开新回合：按短任务处理，10 秒收起
        let aborted = PetStateStore(config: .default, now: t0)
        _ = send(aborted, .preInvocation, 0)
        _ = aborted.evaluateMoodDecay(now: at(200))
        _ = send(aborted, .preInvocation, 600)
        #expect(send(aborted, .stop, 605).snapshot.bubble?.body.contains("分钟") == false)
        #expect(aborted.expireBubbleIfNeeded(now: at(620)).bubble == nil)
    }

    @Test("PetStateStore 活跃工作态超过 110s 心跳超时自动降为 .idle 防永久罚坐")
    func activeWorkHeartbeatTimeoutPreventsPermanentLock() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: t0)

        _ = store.handle(PetEvent(kind: .preToolUse, conversationId: "c-hang", toolName: "bash", toolCallId: "t1", timestamp: t0), now: t0)
        #expect(store.snapshot(now: t0.addingTimeInterval(10)).mood == .coding)

        // 90s 内保持 coding
        #expect(store.evaluateMoodDecay(now: t0.addingTimeInterval(90)) == nil)
        #expect(store.snapshot(now: t0.addingTimeInterval(90)).mood == .coding)

        // 超过 110s 无新事件 -> 自动回落 .idle 并清理挂起工具
        let recovered = store.evaluateMoodDecay(now: t0.addingTimeInterval(115))
        #expect(recovered?.mood == .idle)
        #expect(store.sessionState(for: "c-hang")?.hasPendingTools == false)
    }

    @Test("PetRoomDirector 工作迟滞防抖、任务时长分级庆祝、自主生活节奏与幂等快照")
    func roomDirectorWorkHysteresisGradedCelebrationAndAutonomy() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var director = PetRoomDirector(weather: .auto, cameraPreset: .smartFollow, lampOn: true, now: t0)
        let initialSeq = director.seq

        // 1) AI 进入编码工作态 -> 立刻赴主播机位书桌
        let movedToDesk = director.syncWorkSignal(isActivelyWorking: true, workMood: .coding, isPomodoroFocusing: false, now: t0.addingTimeInterval(1))
        #expect(movedToDesk == true)
        #expect(director.currentAnchor == .desk)
        #expect(director.currentActivity == .deskCoding)
        #expect(director.seq > initialSeq)

        // 2) 短暂离开工作态（1.0s < 2.5s 迟滞窗口）绝不抖动离座
        _ = director.syncWorkSignal(isActivelyWorking: false, workMood: .idle, isPomodoroFocusing: false, now: t0.addingTimeInterval(2.0))
        _ = director.step(dt: 1.0, autonomyEnabled: true, now: t0.addingTimeInterval(3.0), randomRoll: 0.2)
        #expect(director.currentAnchor == .desk)
        #expect(director.currentActivity == .deskCoding)

        // 3) 短任务（15s < 60s）庆祝 -> 原位微笑点头，不跑到镜头前刷存在感
        _ = director.triggerCelebration(taskDurationSeconds: 15.0, now: t0.addingTimeInterval(4.0))
        let shortSnap = director.currentSnapshot(now: t0.addingTimeInterval(4.0))
        #expect(shortSnap.activity == .celebrating)
        #expect(shortSnap.celebrateInPlace == true)
        #expect(shortSnap.anchor == .desk)

        // 4) 长任务（90s >= 60s）庆祝 -> 起身赴地毯欢呼
        _ = director.triggerCelebration(taskDurationSeconds: 90.0, now: t0.addingTimeInterval(10.0))
        let longSnap = director.currentSnapshot(now: t0.addingTimeInterval(10.0))
        #expect(longSnap.activity == .celebrating)
        #expect(longSnap.celebrateInPlace == false)
        #expect(longSnap.anchor == .rug)
        #expect(longSnap.sitExitDurationSec >= 0.45)
        #expect(longSnap.sitEnterDurationSec == 0.0)
        #expect(longSnap.walkDurationSec > longSnap.sitExitDurationSec + 1.0)

        // 5) 庆祝到期后进入自主生活循环：沙发坐 -> 沙发打盹 -> 轻触惊醒
        _ = director.commandSitSofa(now: t0.addingTimeInterval(20.0))
        #expect(director.currentActivity == .sofaSit)
        var napped = false
        for i in 1...30 {
            if director.step(dt: 1.0, autonomyEnabled: true, now: t0.addingTimeInterval(20.0 + Double(i)), randomRoll: 0.10) {
                if director.currentActivity == .sofaNap {
                    napped = true
                    break
                }
            }
        }
        #expect(napped == true)
        #expect(director.wakeFromNapIfNeeded(now: t0.addingTimeInterval(60.0)) == true)
        #expect(director.currentActivity == .sofaSit)

        // 6) 家具互动与幂等 JSON 序列化
        #expect(director.toggleLamp() == true)
        #expect(director.lampOn == false)
        let json = director.currentSnapshot(now: t0.addingTimeInterval(61.0)).toBridgeJSONString()
        #expect(json.contains("\"lampOn\":false"))
    }

    @Test("AppConfig 新增大房间字段对历史 JSON 无损向后兼容")
    func appConfigBackwardCompatibleWithRoomFields() throws {
        let oldJSON = """
        {
          "configVersion": 2,
          "growthXP": 555,
          "renderMode": "vrm"
        }
        """
        let decoded = try JSONDecoder().decode(AppConfig.self, from: Data(oldJSON.utf8))
        #expect(decoded.growthXP == 555)
        #expect(decoded.displayMode == .cozyRoom)
        #expect(decoded.roomWeatherMode == .auto)
        #expect(decoded.roomCameraPreset == .smartFollow)
        #expect(decoded.roomLampOn == true)
        #expect(decoded.roomWindowSizePreset == .standard)
        #expect(decoded.roomReadingDodgeEnabled == false)
    }

    @Test("RoomPanelInteractionEvaluator 统一裁决阅读避让、滞回、Option 破穿与用户透明度保真")
    func roomPanelInteractionEvaluatorHandlesDodgeHysteresisAndOpacity() {
        let baseOpacity = 0.72
        // 1) 开启阅读避让且鼠标进入 -> 立即淡出至 0.14 并鼠标穿透，隐藏 HUD
        let entered = RoomPanelInteractionEvaluator.evaluate(RoomPanelInteractionInput(
            interactionLocked: false,
            readingDodgeEnabled: true,
            optionKeyHeld: false,
            isDraggingOrOrbiting: false,
            isMouseButtonDown: false,
            isMouseInsidePanel: true,
            isCurrentlyDodging: false,
            mouseOutsideElapsedSec: 0,
            baseOpacity: baseOpacity
        ))
        #expect(entered.isDodging == true)
        #expect(entered.ignoresMouseEvents == true)
        #expect(entered.showHud == false)
        #expect(abs(entered.targetAlpha - 0.14) < 0.001)

        // 2) 鼠标刚移出 0.10s（< 0.18s 滞回） -> 保持避让防边缘闪烁
        let hysteresis = RoomPanelInteractionEvaluator.evaluate(RoomPanelInteractionInput(
            interactionLocked: false,
            readingDodgeEnabled: true,
            optionKeyHeld: false,
            isDraggingOrOrbiting: false,
            isMouseButtonDown: false,
            isMouseInsidePanel: false,
            isCurrentlyDodging: true,
            mouseOutsideElapsedSec: 0.10,
            baseOpacity: baseOpacity
        ))
        #expect(hysteresis.isDodging == true)
        #expect(abs(hysteresis.targetAlpha - 0.14) < 0.001)

        // 3) 离开超过 0.18s -> 恢复用户配置的 0.72 透明度（绝不硬写 1.0）
        let restored = RoomPanelInteractionEvaluator.evaluate(RoomPanelInteractionInput(
            interactionLocked: false,
            readingDodgeEnabled: true,
            optionKeyHeld: false,
            isDraggingOrOrbiting: false,
            isMouseButtonDown: false,
            isMouseInsidePanel: false,
            isCurrentlyDodging: true,
            mouseOutsideElapsedSec: 0.25,
            baseOpacity: baseOpacity
        ))
        #expect(restored.isDodging == false)
        #expect(abs(restored.targetAlpha - baseOpacity) < 0.001)

        // 避让开着时移到窗口底边工具条 -> 工具条出现且能点，否则没法关掉避让；指针不在窗内时不生效
        func strip(inside: Bool) -> RoomPanelInteractionOutput {
            RoomPanelInteractionEvaluator.evaluate(RoomPanelInteractionInput(
                interactionLocked: false,
                readingDodgeEnabled: true,
                optionKeyHeld: false,
                isDraggingOrOrbiting: false,
                isMouseButtonDown: false,
                isMouseInsidePanel: inside,
                isMouseInHudStrip: true,
                isCurrentlyDodging: true,
                mouseOutsideElapsedSec: inside ? 0 : 0.25,
                baseOpacity: baseOpacity
            ))
        }
        #expect(strip(inside: true).showHud == true)
        #expect(strip(inside: true).ignoresMouseEvents == false)
        #expect(abs(strip(inside: true).targetAlpha - baseOpacity) < 0.001)
        #expect(strip(inside: false).showHud == false)
        #expect(strip(inside: false).ignoresMouseEvents == true)

        // 锁定（含同时开避让）：底边工具条始终能点，松开鼠标不会消失；其余位置照旧穿透，按下时也不闪出工具条
        func locked(dodge: Bool, strip: Bool, pressed: Bool) -> RoomPanelInteractionOutput {
            RoomPanelInteractionEvaluator.evaluate(RoomPanelInteractionInput(
                interactionLocked: true,
                readingDodgeEnabled: dodge,
                optionKeyHeld: false,
                isDraggingOrOrbiting: false,
                isMouseButtonDown: pressed,
                isMouseInsidePanel: true,
                isMouseInHudStrip: strip,
                isCurrentlyDodging: false,
                mouseOutsideElapsedSec: 0,
                baseOpacity: baseOpacity
            ))
        }
        for dodge in [false, true] {
            for pressed in [false, true] {
                #expect(locked(dodge: dodge, strip: true, pressed: pressed).showHud == true)
                #expect(locked(dodge: dodge, strip: true, pressed: pressed).ignoresMouseEvents == false)
                #expect(locked(dodge: dodge, strip: false, pressed: pressed).showHud == false)
            }
            #expect(locked(dodge: dodge, strip: false, pressed: false).ignoresMouseEvents == true)
        }

        // 4) 按住 Option 破穿 -> 恢复交互与 HUD；按下鼠标键即使松开 Option 仍锁会话不断拖
        let optionBreak = RoomPanelInteractionEvaluator.evaluate(RoomPanelInteractionInput(
            interactionLocked: false,
            readingDodgeEnabled: true,
            optionKeyHeld: true,
            isDraggingOrOrbiting: false,
            isMouseButtonDown: false,
            isMouseInsidePanel: true,
            isCurrentlyDodging: true,
            mouseOutsideElapsedSec: 0,
            baseOpacity: baseOpacity
        ))
        #expect(optionBreak.ignoresMouseEvents == false)
        #expect(optionBreak.showHud == true)
        #expect(abs(optionBreak.targetAlpha - baseOpacity) < 0.001)

        let heldMouseAfterReleaseOption = RoomPanelInteractionEvaluator.evaluate(RoomPanelInteractionInput(
            interactionLocked: false,
            readingDodgeEnabled: true,
            optionKeyHeld: false,
            isDraggingOrOrbiting: false,
            isMouseButtonDown: true,
            isMouseInsidePanel: true,
            isCurrentlyDodging: false,
            mouseOutsideElapsedSec: 0,
            baseOpacity: baseOpacity
        ))
        #expect(heldMouseAfterReleaseOption.ignoresMouseEvents == false)
        #expect(heldMouseAfterReleaseOption.isDodging == false)
    }

    @Test("RoomOuterEdgeHelper 仅识别外侧屏边，双屏内侧拼接边绝不误触发贴边收纳")
    func outerEdgeHelperPreventsMultiMonitorInnerEdgeFalseDock() {
        let leftScreen = ScreenRect2D(minX: 0, minY: 0, width: 1440, height: 900)
        let rightScreen = ScreenRect2D(minX: 1440, minY: 0, width: 1920, height: 1080)
        let screens = [leftScreen, rightScreen]

        // 推向双屏拼接内边（leftScreen 右边）-> 绝不收纳
        let pushedInner = ScreenRect2D(minX: 1100, minY: 100, width: 400, height: 250)
        #expect(RoomOuterEdgeHelper.detectOuterDockSide(
            windowFrame: pushedInner,
            currentScreenFrame: leftScreen,
            allScreenFrames: screens
        ) == nil)

        // 推向最左侧外边 >= 28pt -> 识别 .left
        let pushedOuterLeft = ScreenRect2D(minX: -36, minY: 100, width: 400, height: 250)
        #expect(RoomOuterEdgeHelper.detectOuterDockSide(
            windowFrame: pushedOuterLeft,
            currentScreenFrame: leftScreen,
            allScreenFrames: screens
        ) == .left)

        // 一键收纳在 leftScreen 上优先选无相邻屏的 .left
        let middleOfLeft = ScreenRect2D(minX: 900, minY: 100, width: 400, height: 250)
        #expect(RoomOuterEdgeHelper.preferredOuterSide(
            windowFrame: middleOfLeft,
            currentScreenFrame: leftScreen,
            allScreenFrames: screens
        ) == .left)
    }

    @Test("卧室新用户直接能进、客厅↔卧室切换及未解锁回退保护")
    func testBedroomUnlockAndSceneSwitching() throws {
        // 1. 测试版不设门槛：好感度为 0 的新用户也能进；门槛判断本身仍有效
        #expect(PetRoomDirector.isBedroomUnlocked(intimacy: 0) == true)
        #expect(PetRoomDirector.isBedroomUnlocked(intimacy: PetRoomDirector.bedroomUnlockIntimacy - 1) == false)

        // 2. 未解锁初始化或强切卧室均安全拦截并保持客厅
        var director = PetRoomDirector(roomScene: .bedroom, bedroomUnlocked: false)
        #expect(director.roomScene == .livingRoom)
        #expect(director.bedroomUnlocked == false)
        #expect(director.setRoomScene(.bedroom) == false)
        #expect(director.roomScene == .livingRoom)

        // 3. 解锁后允许切入卧室，瞬切至床边舒适位且递增 seq
        let seqBeforeUnlock = director.seq
        #expect(director.setBedroomUnlocked(true) == true)
        #expect(director.seq == seqBeforeUnlock + 1)
        #expect(director.setRoomScene(.bedroom) == true)
        let bedSnap = director.currentSnapshot()
        #expect(bedSnap.roomScene == .bedroom)
        #expect(bedSnap.bedroomUnlocked == true)
        #expect(bedSnap.anchor == .sofa)
        #expect(bedSnap.walkDurationSec == 0.0)

        // 4. 切回客厅正常；若解锁状态被回收，自动回退客厅
        #expect(director.setRoomScene(.livingRoom) == true)
        #expect(director.roomScene == .livingRoom)
        #expect(director.setRoomScene(.bedroom) == true)
        #expect(director.setBedroomUnlocked(false) == true)
        #expect(director.roomScene == .livingRoom)

        // 5. 旧版 AppConfig JSON 缺 roomScene 字段无损兼容默认客厅
        let legacyJSON = Data(#"{"configVersion":2,"displayMode":"cozy_room"}"#.utf8)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: legacyJSON)
        #expect(decoded.roomScene == .livingRoom)
    }

    @Test("卧室躺床睡觉持续足够久，且叫醒后的限时演出预留起床换衣时间")
    func testBedSleepDurationAndWakeReserve() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        func napSeconds(_ scene: RoomSceneKind) -> Int {
            var d = PetRoomDirector(roomScene: scene, bedroomUnlocked: true, now: t0)
            _ = d.commandNapSofa(now: t0)
            for i in 1...300 {
                _ = d.step(dt: 1.0, autonomyEnabled: true, now: t0.addingTimeInterval(Double(i)), randomRoll: 0.10)
                if d.currentActivity != .sofaNap { return i }
            }
            return 301
        }
        #expect(abs(Double(napSeconds(.bedroom)) - PetRoomDirector.bedSleepHoldSeconds) <= 2)
        #expect(napSeconds(.livingRoom) <= 30)

        // 从床上叫去伸懒腰：比醒着时多留一段起床换衣时间
        func stretchSeconds(napping: Bool) -> Double {
            var d = PetRoomDirector(roomScene: .bedroom, bedroomUnlocked: true, now: t0)
            _ = napping ? d.commandNapSofa(now: t0) : d.commandSitSofa(now: t0)
            _ = d.commandStretch(now: t0)
            for i in 1...400 {
                let t = Double(i) * 0.1
                _ = d.step(dt: 0.1, autonomyEnabled: false, now: t0.addingTimeInterval(t), randomRoll: 0.10)
                if d.currentActivity != .rugStretch { return t }
            }
            return .infinity
        }
        let awake = stretchSeconds(napping: false)
        let asleep = stretchSeconds(napping: true)
        #expect(awake.isFinite && asleep.isFinite)
        #expect(abs(asleep - awake - PetRoomDirector.bedWakeSeconds) < 0.25)

        // 睡着时被点醒：立即回到坐姿意图，由前端接着演起床
        var poked = PetRoomDirector(roomScene: .bedroom, bedroomUnlocked: true, now: t0)
        _ = poked.commandNapSofa(now: t0)
        #expect(poked.wakeFromNapIfNeeded(now: t0.addingTimeInterval(5)) == true)
        #expect(poked.currentActivity == .sofaSit)
    }

    @Test("P8.2 卧室专属自主日程、梳妆镜门禁与床边分时段问候")
    func testBedroomScheduleMirrorAndGreetings() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        // 1. 客厅态拒绝 commandBedroomMirror，且自主日程不会切入 bedroomMirror
        var living = PetRoomDirector(roomScene: .livingRoom, bedroomUnlocked: true, now: t0)
        #expect(living.commandBedroomMirror(now: t0) == false)
        for i in 1...3 {
            _ = living.step(dt: 5.0, autonomyEnabled: true, now: t0.addingTimeInterval(Double(i) * 5.0), randomRoll: 0.60)
        }
        #expect(living.currentActivity != .bedroomMirror)

        // 2. 卧室态支持 commandBedroomMirror 且自主日程会在 0.44~0.78 区间切入 bedroomMirror
        var bedroom = PetRoomDirector(roomScene: .bedroom, bedroomUnlocked: true, now: t0)
        for i in 1...3 {
            _ = bedroom.step(dt: 5.0, autonomyEnabled: true, now: t0.addingTimeInterval(Double(i) * 5.0), randomRoll: 0.60)
        }
        #expect(bedroom.currentActivity == .bedroomMirror)
        #expect(bedroom.currentAnchor == .desk)
        #expect(bedroom.commandBedroomMirror(now: t0.addingTimeInterval(21)) == true)

        // 3. 分时段床边问候覆盖早/午/晚三档
        #expect(PetRoomDirector.bedtimeGreeting(forHour: 8).title.contains("早安"))
        #expect(PetRoomDirector.bedtimeGreeting(forHour: 14).title.contains("午后"))
        #expect(PetRoomDirector.bedtimeGreeting(forHour: 23).title.contains("晚安"))
    }

    @Test("AI 干活时让她去坐沙发：状态再刷新也不会瞬移回书桌；下一轮活才走过去")
    func userPlacementSurvivesWorkRefresh() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
        var d = PetRoomDirector(now: t0)
        func work(_ on: Bool, _ mood: PetMood, _ s: TimeInterval) -> Bool {
            d.syncWorkSignal(isActivelyWorking: on, workMood: mood, isPomodoroFocusing: false, now: at(s))
        }
        #expect(work(true, .coding, 0))
        _ = d.commandSitSofa(now: at(10))
        // 点她、换思考 / 敲代码都会触发刷新
        #expect(!work(true, .coding, 11))
        #expect(!work(true, .thinking, 12))
        #expect(d.currentAnchor == .sofa && d.currentActivity == .sofaSit)
        // 伸完懒腰也不被拉回去
        _ = d.commandStretch(now: at(20))
        _ = d.step(dt: 1, autonomyEnabled: false, now: at(40))
        #expect(d.currentAnchor == .rug)
        // 这轮结束后再来活：走过去，不是瞬移
        _ = work(false, .idle, 50)
        _ = work(false, .idle, 53)
        #expect(work(true, .coding, 60))
        #expect(d.currentAnchor == .desk && d.walkDurationSec > 0.5)
        // 换房间后人在沙发，被叫去干活同样是走过去
        _ = d.setBedroomUnlocked(true, now: at(70))
        _ = d.setRoomScene(.bedroom, now: at(70))
        #expect(work(true, .coding, 71))
        #expect(d.currentAnchor == .desk && d.walkDurationSec > 0.5)
    }
}
