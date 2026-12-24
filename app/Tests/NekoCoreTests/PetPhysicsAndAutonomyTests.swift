import CoreGraphics
import Foundation
import Testing
@testable import NekoCore

@Suite("切片 2 物理拖拽抛掷、跳上窗沿与轻量自主生活节奏测试")
struct PetPhysicsAndAutonomyTests {
    @Test("PetDragVelocityTracker 估算抛掷速度、过滤低速轻放并严格受 throwMaxSpeed 限幅")
    func dragVelocityTrackerEstimatesClampsAndFiltersDeadzone() {
        var tracker = PetDragVelocityTracker()

        // 1) 快速向右上方甩出 -> 限幅在 900 pt/s 以内
        _ = tracker.record(point: CGPoint(x: 100, y: 100), at: 1.00)
        _ = tracker.record(point: CGPoint(x: 200, y: 180), at: 1.03)
        let tilt = tracker.record(point: CGPoint(x: 340, y: 260), at: 1.06)
        #expect(tilt < 0) // 向右甩时脚朝左滞后摆动

        let vel = tracker.releaseVelocity(at: 1.07, maxSpeed: 900.0)
        let speed = hypot(vel.dx, vel.dy)
        #expect(speed <= 900.5)
        #expect(speed >= 890.0)
        #expect(vel.dx > 0 && vel.dy > 0)

        // 2) 缓慢轻放 (< 45 pt/s) -> 归零不误甩飞
        tracker.reset()
        _ = tracker.record(point: CGPoint(x: 100, y: 100), at: 2.00)
        _ = tracker.record(point: CGPoint(x: 102, y: 101), at: 2.08)
        let slowVel = tracker.releaseVelocity(at: 2.09, maxSpeed: 900.0)
        #expect(slowVel == .zero)

        // 3) 停顿超过 0.12s 后松手 -> 归零
        tracker.reset()
        _ = tracker.record(point: CGPoint(x: 100, y: 100), at: 3.00)
        _ = tracker.record(point: CGPoint(x: 260, y: 100), at: 3.04)
        let pausedVel = tracker.releaseVelocity(at: 3.30, maxSpeed: 900.0)
        #expect(pausedVel == .zero)
    }

    @Test("PetThrowPhysics 单向窗口平台判定：上升穿越不误吸，下落穿越精准坐到窗口顶边，无窗则平稳落地")
    func throwPhysicsLandsOnWindowOnlyWhenDescending() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let winFrame = CGRect(x: 400, y: 120, width: 520, height: 340) // maxY = 460
        let platform = PetWindowPlatform(windowNumber: 77, ownerName: "IDE", nsFrame: winFrame, sitOriginY: 446)

        // 1) 上升穿过窗沿时不误吸
        let risingPet = CGRect(x: 560, y: 440, width: 180, height: 220)
        let risingOut = PetThrowPhysics.step(
            petFrame: risingPet,
            velocity: CGVector(dx: 40, dy: 420),
            visibleFrame: visible,
            edgeMargin: 24,
            platforms: [platform],
            gravity: 1650,
            dt: 1.0 / 30.0
        )
        if case .airborne = risingOut {
            // 符合预期：上升期间继续在空中
        } else {
            Issue.record("上升穿越窗口顶边不应提前触发坐窗吸附，实际: \(risingOut)")
        }

        // 2) 下落穿过窗沿时精准接住落座
        let fallingPet = CGRect(x: 560, y: 454, width: 180, height: 220)
        let landOut = PetThrowPhysics.step(
            petFrame: fallingPet,
            velocity: CGVector(dx: 30, dy: -360),
            visibleFrame: visible,
            edgeMargin: 24,
            platforms: [platform],
            gravity: 1650,
            dt: 1.0 / 30.0
        )
        switch landOut {
        case .landedOnWindow(let hit, let origin, _):
            #expect(hit.windowNumber == 77)
            #expect(abs(origin.y - 446) < 0.1)
        default:
            Issue.record("下落穿越窗口顶边应精准落座，实际: \(landOut)")
        }

        // 3) 窗口水平范围外下落 -> 最终安全落在 floorY
        var pet = CGRect(x: 100, y: 260, width: 180, height: 220)
        var vel = CGVector(dx: -240, dy: 0)
        var landedFloor = false
        for _ in 0..<60 {
            let out = PetThrowPhysics.step(
                petFrame: pet,
                velocity: vel,
                visibleFrame: visible,
                edgeMargin: 24,
                platforms: [platform],
                gravity: 1650,
                dt: 1.0 / 30.0
            )
            switch out {
            case .airborne(let o, let v):
                pet.origin = o
                vel = v
            case .landedOnFloor(let o, _):
                pet.origin = o
                landedFloor = true
            case .landedOnWindow:
                Issue.record("窗口外不应命中窗沿")
            }
            if landedFloor { break }
        }
        #expect(landedFloor == true)
        #expect(abs(pet.minY - 24.0) < 0.1)
    }

    @Test("WindowJumpPlan 规划从起跳点划出自然抛物线并精准落到目标窗口顶边")
    func windowJumpPlanProducesCleanArcOntoTargetWindow() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let winFrame = CGRect(x: 420, y: 120, width: 520, height: 340) // maxY = 460
        let platform = PetWindowPlatform(windowNumber: 88, ownerName: "Xcode", nsFrame: winFrame, sitOriginY: 446)
        let startPet = CGRect(x: 1100, y: 24, width: 180, height: 220)

        let plan = WindowJumpPlan.make(petFrame: startPet, platform: platform, visibleFrame: visible, edgeMargin: 24)
        let launch = plan.computeLaunchVelocity(
            from: CGPoint(x: plan.takeoffOriginX, y: 24),
            petHeight: startPet.height,
            visibleFrame: visible,
            edgeMargin: 24,
            gravity: 1650
        )
        #expect(launch.dy > 0)

        var pet = CGRect(x: plan.takeoffOriginX, y: 24, width: startPet.width, height: startPet.height)
        var vel = launch
        var reachedWindow = false
        for _ in 0..<90 {
            let out = PetThrowPhysics.step(
                petFrame: pet,
                velocity: vel,
                visibleFrame: visible,
                edgeMargin: 24,
                platforms: [platform],
                preferredWindowNumber: platform.windowNumber,
                gravity: 1650,
                dt: 1.0 / 30.0
            )
            switch out {
            case .airborne(let o, let v):
                pet.origin = o
                vel = v
            case .landedOnWindow(let hit, _, _):
                #expect(hit.windowNumber == 88)
                reachedWindow = true
            case .landedOnFloor:
                break
            }
            if reachedWindow { break }
        }
        #expect(reachedWindow == true)

        // 高窗/最大化窗口（sitOriginY = 760）经 PetLocomotionMachine.requestJumpWithVelocity 同样可一次跃上不截断
        let tallWin = CGRect(x: 200, y: 80, width: 1000, height: 694) // maxY = 774
        let tallPlatform = PetWindowPlatform(windowNumber: 89, ownerName: "Browser", nsFrame: tallWin, sitOriginY: 760)
        let tallPlan = WindowJumpPlan.make(petFrame: startPet, platform: tallPlatform, visibleFrame: visible, edgeMargin: 24)
        let tallLaunch = tallPlan.computeLaunchVelocity(
            from: CGPoint(x: tallPlan.takeoffOriginX, y: 24),
            petHeight: startPet.height,
            visibleFrame: visible,
            edgeMargin: 24,
            gravity: 1650
        )
        var fsm = PetLocomotionMachine(feel: .default)
        #expect(fsm.requestJumpWithVelocity(tallLaunch, maxRiseHeight: visible.height) == true)
        for _ in 0..<6 {
            let out = fsm.step(dt: 0.04, isGrounded: true)
            if out.didLaunchJump { break }
        }
        #expect(fsm.state == .jumpAscend)
        #expect(abs(fsm.velocity.dy - tallLaunch.dy) < 1.0)
        fsm.syncAirborneVelocity(CGVector(dx: 0, dy: -50))
        #expect(fsm.state == .jumpFall)
    }

    @Test("PetAutonomyDirector 在 AI 工作态强制礼让，空闲时正常触发漫步、上窗与下窗节奏")
    func autonomyDirectorYieldsToWorkMoodAndSchedulesIdleLife() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let pet = CGRect(x: 1100, y: 24, width: 180, height: 220)
        let platform = PetWindowPlatform(
            windowNumber: 99,
            ownerName: "Antigravity",
            nsFrame: CGRect(x: 320, y: 120, width: 640, height: 420),
            sitOriginY: 526
        )

        func makeCtx(mood: PetMood = .idle, sitting: Bool = false, unread: Bool = false) -> PetAutonomyContext {
            PetAutonomyContext(
                mood: mood,
                activity: sitting ? .sitting : .none,
                hasUnreadAlert: unread,
                hasActiveBubble: false,
                isDragging: false,
                isAirborne: false,
                isToyActive: false,
                isSleepy: false,
                isSittingOnWindow: sitting,
                wanderEnabled: true,
                windowSittingEnabled: true,
                feel: .default,
                petFrame: pet,
                visibleFrame: visible,
                edgeMargin: 24,
                availableWindows: [platform]
            )
        }

        var director = PetAutonomyDirector(initialDelay: 1.0)

        // 1) AI 思考/写代码/庆祝/报错或有未读提醒 -> 100% 礼让工作态
        for workMood in [PetMood.thinking, .coding, .celebrating, .apologizing] {
            let d = director.step(dt: 1.0, context: makeCtx(mood: workMood), randomRoll: 0.5)
            #expect(d == .yieldToWork)
        }
        #expect(director.step(dt: 1.0, context: makeCtx(unread: true), randomRoll: 0.5) == .yieldToWork)

        // 2) 空闲到期 -> 分别命中散步与跳上窗沿
        director.resetCooldown(seconds: 1.0)
        let strollDecision = director.step(dt: 1.0, context: makeCtx(), randomRoll: 0.50, secondaryRoll: 0.35)
        if case .stroll(let targetX) = strollDecision {
            #expect(targetX >= 24 && targetX <= visible.maxX - pet.width - 24)
        } else {
            Issue.record("预期触发漫步，实际: \(strollDecision)")
        }

        director.resetCooldown(seconds: 1.0)
        let sitDecision = director.step(dt: 1.0, context: makeCtx(), randomRoll: 0.90, secondaryRoll: 0.5)
        if case .sitOnWindow(let chosen) = sitDecision {
            #expect(chosen.windowNumber == 99)
        } else {
            Issue.record("预期触发自主上窗，实际: \(sitDecision)")
        }

        // 3) 坐窗满 32s 后可自主跳下换姿势
        for _ in 0..<35 {
            _ = director.step(dt: 1.0, context: makeCtx(sitting: true), randomRoll: 0.95)
        }
        director.resetCooldown(seconds: 1.0)
        let hopDown = director.step(dt: 1.0, context: makeCtx(sitting: true), randomRoll: 0.20)
        #expect(hopDown == .hopDownFromWindow)
    }

    @Test("P5 关闭满屏散步时依然保持原地「伸懒腰 ↔ 口袋沙发坐下 ↔ 打盹 ↔ 起身」活人感循环")
    func autonomyDirectorKeepsStationaryPetAliveWithStretchAndPocketSofa() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let pet = CGRect(x: 1100, y: 24, width: 180, height: 220)

        func makeStationaryCtx(loco: PetLocomotionState = .idle, pocketFurniture: Bool = true) -> PetAutonomyContext {
            PetAutonomyContext(
                mood: .idle,
                activity: .none,
                hasUnreadAlert: false,
                hasActiveBubble: false,
                isDragging: false,
                isAirborne: false,
                isToyActive: false,
                isSleepy: false,
                isSittingOnWindow: false,
                locomotionState: loco,
                wanderEnabled: false,
                windowSittingEnabled: false,
                feel: PetLocomotionFeelConfig(pocketFurnitureEnabled: pocketFurniture),
                petFrame: pet,
                visibleFrame: visible,
                edgeMargin: 24,
                availableWindows: []
            )
        }

        var director = PetAutonomyDirector(initialDelay: 1.0)
        // 1) 关闭散步时，地面可自主伸懒腰与弹出小沙发坐下
        let stretchDecision = director.step(dt: 1.0, context: makeStationaryCtx(), randomRoll: 0.30)
        #expect(stretchDecision == .stretch)

        director.resetCooldown(seconds: 1.0)
        let sofaDecision = director.step(dt: 1.0, context: makeStationaryCtx(), randomRoll: 0.70)
        #expect(sofaDecision == .loungeOnSofa)

        // 2) 坐沙发满 16s 后可自然转为沙发打盹
        for _ in 0..<18 {
            _ = director.step(dt: 1.0, context: makeStationaryCtx(loco: .loungeSit), randomRoll: 0.95)
        }
        director.resetCooldown(seconds: 1.0)
        let napDecision = director.step(dt: 1.0, context: makeStationaryCtx(loco: .loungeSit), randomRoll: 0.25)
        #expect(napDecision == .napOnSofa)

        // 3) 沙发打盹满 18s 后自主睡醒起身收沙发
        for _ in 0..<20 {
            _ = director.step(dt: 1.0, context: makeStationaryCtx(loco: .loungeNap), randomRoll: 0.95)
        }
        director.resetCooldown(seconds: 1.0)
        let standUp = director.step(dt: 1.0, context: makeStationaryCtx(loco: .loungeNap), randomRoll: 0.30)
        #expect(standUp == .standUpFromSofa)

        // 4) 关闭口袋家具开关时若正在沙发上，立即决定起身收起
        director.resetCooldown(seconds: 1.0)
        let forceStand = director.step(dt: 1.0, context: makeStationaryCtx(loco: .loungeSit, pocketFurniture: false), randomRoll: 0.99)
        #expect(forceStand == .standUpFromSofa)
    }

    @Test("窗口顶边 Z 序遮挡裁剪：被前方大窗完全盖住的后方窗口绝不可坐，部分遮挡时仅落座在露出的可见段")
    func windowTopEdgeVisibilityExcludesOccludedRearWindows() {
        let rearWindow = CGRect(x: 200, y: 120, width: 600, height: 420) // maxY = 540
        let frontFullIDE = CGRect(x: 0, y: 0, width: 1440, height: 875) // 盖住 rearWindow 顶边

        // 1) 完全被前方贴顶大窗遮挡 → 不可坐
        let blockedSpan = WindowTopEdgeVisibility.bestVisibleSpan(
            of: rearWindow,
            occludedBy: [frontFullIDE],
            minWidth: 80
        )
        #expect(blockedSpan == nil)
        #expect(WindowTopEdgeVisibility.isTopEdgePointVisible(x: 500, windowFrame: rearWindow, occludedBy: [frontFullIDE]) == false)

        // 2) 前方窗口仅盖住后方窗口左半边（x: 100...520）→ 仅保留右半边可见区间（520...800）
        let frontLeftWindow = CGRect(x: 100, y: 200, width: 420, height: 500)
        let visibleSpan = WindowTopEdgeVisibility.bestVisibleSpan(
            of: rearWindow,
            occludedBy: [frontLeftWindow],
            minWidth: 80
        )
        #expect(visibleSpan != nil)
        if let span = visibleSpan {
            #expect(abs(span.lowerBound - 520) < 0.5)
            #expect(abs(span.upperBound - 800) < 0.5)
            let platform = PetWindowPlatform(
                windowNumber: 101,
                ownerName: "Finder",
                nsFrame: rearWindow,
                sitOriginY: 524,
                visibleMinX: span.lowerBound,
                visibleMaxX: span.upperBound
            )
            let sitX = platform.clampedSitOriginX(nearMidX: 300, petWidth: 140)
            #expect(sitX >= 520)
            #expect(sitX + 140 <= 800)
        }

        // 3) 前方窗口在后方窗口顶边下方（maxY = 480 < 540 - 14）→ 不遮挡顶边，整条顶边可见
        let lowerFront = CGRect(x: 150, y: 80, width: 700, height: 400)
        let fullSpan = WindowTopEdgeVisibility.bestVisibleSpan(
            of: rearWindow,
            occludedBy: [lowerFront],
            minWidth: 80
        )
        #expect(fullSpan == 200...800)
    }

    @Test("贴顶最大化窗口跳窗回归：sitOriginY 在菜单栏下方 4pt 处，不得被 edgeMargin=24 的天花板挡死摔回地面")
    func jumpOntoTopAlignedMaximizedWindowLandsCleanly() {
        let visible = CGRect(x: 0, y: 72, width: 1470, height: 851) // maxY = 923
        let petSize = CGSize(width: 180, height: 250)
        let maximizedWin = CGRect(x: 0, y: 72, width: 1470, height: 851)
        let sitY = ScreenCoordinateConverter.sittingOriginY(
            for: maximizedWin,
            petHeight: petSize.height,
            visibleFrame: visible,
            sitEmbedOffset: 88
        ) // 923 - 250 - 4 = 669
        let platform = PetWindowPlatform(
            windowNumber: 206248,
            ownerName: "Antigravity",
            nsFrame: maximizedWin,
            sitOriginY: sitY
        )

        var petFrame = CGRect(x: 640, y: 96, width: petSize.width, height: petSize.height)
        let plan = WindowJumpPlan.make(petFrame: petFrame, platform: platform, visibleFrame: visible, edgeMargin: 24)
        var velocity = plan.computeLaunchVelocity(
            from: petFrame.origin,
            petHeight: petFrame.height,
            visibleFrame: visible,
            edgeMargin: 24,
            gravity: 1650
        )

        var landedOnTarget = false
        for _ in 0..<120 {
            let outcome = PetThrowPhysics.step(
                petFrame: petFrame,
                velocity: velocity,
                visibleFrame: visible,
                edgeMargin: 24,
                platforms: [platform],
                preferredWindowNumber: platform.windowNumber,
                gravity: 1650,
                dt: 1.0 / 30.0
            )
            switch outcome {
            case .airborne(let origin, let nextVel):
                petFrame.origin = origin
                velocity = nextVel
            case .landedOnWindow(let hit, _, _):
                landedOnTarget = (hit.windowNumber == platform.windowNumber)
                break
            case .landedOnFloor:
                break
            }
            if landedOnTarget { break }
        }
        #expect(landedOnTarget == true)
    }

    @Test("exitSittingImmediately 强制退出 sitEnter/sitIdle 回 idle，解除空中坐具被动收起后的状态锁")
    func exitSittingImmediatelyUnlocksLocomotion() {
        var machine = PetLocomotionMachine()
        machine.beginSitTransition()
        #expect(machine.state == .sitEnter)
        #expect(machine.state.allowsGroundMoveOverride == false)
        #expect(machine.exitSittingImmediately() == true)
        #expect(machine.state == .idle)
        #expect(machine.state.allowsGroundMoveOverride == true)
        #expect(machine.exitSittingImmediately() == false)
    }
}
