import CoreGraphics
import Foundation
import NekoCore

/// 单次瞬时精灵渲染输出（纯数值，供 SwiftUI 视图零逻辑直出）
struct SpriteRenderState: Sendable, Equatable {
    var pose: PetSpritePose = .idle
    var offsetX: CGFloat = 0
    var offsetY: CGFloat = 0
    var scaleX: CGFloat = 1.0
    var scaleY: CGFloat = 1.0
    var rotationDeg: Double = 0.0
    /// 水平朝向弹性因子（+1.0 朝右，-1.0 朝左，转身期间平滑过渡而非瞬闪）
    var facingScaleX: CGFloat = 1.0
    /// 锚点模式：普通站立/跳跃以脚底为中心，被拎起悬空时切到头顶后领自然下垂摆动
    var anchorAtTop: Bool = false
    /// 当前是否正在打盹（控制 Zzz 粒子）
    var isSleepy: Bool = false
    /// 敲键盘节奏节拍计数（递增触发微星芒粒子）
    var codingBeatCount: Int = 0
}

extension SpriteRenderState {
    init(lite frame: LitePetDirector.Frame) {
        self.init()
        switch frame.pose {
        case .idle: pose = .idle
        case .blink: pose = .blink
        case .working: pose = .coding1
        case .thinking: pose = .thinking
        case .celebrating: pose = .celebrating
        case .apologizing: pose = .apologizing
        case .waiting: pose = .waiting
        case .headpat: pose = .headpat
        case .sleepy: pose = .sleepy
        case .dragged: pose = .dragged
        case .special: pose = .special
        case .special2: pose = .special2
        case .special3: pose = .special3
        }
        offsetY = CGFloat(frame.offsetY)
        scaleX = CGFloat(frame.scaleX)
        scaleY = CGFloat(frame.scaleY)
        anchorAtTop = frame.pose == .dragged
        isSleepy = frame.pose == .sleepy
    }
}

/// 一阶/二阶阻尼弹簧单元（用于 Squash & Stretch、拎起摆锤与转身弹性）
private struct SpringValue {
    var value: Double
    var velocity: Double = 0.0
    var target: Double

    mutating func step(dt: Double, stiffness: Double, damping: Double) {
        let clampedDt = min(max(dt, 0.001), 0.05)
        let force = (target - value) * stiffness
        let accel = force - velocity * damping
        velocity += accel * clampedDt
        value += velocity * clampedDt
    }

    var isSettled: Bool {
        abs(target - value) < 0.0018 && abs(velocity) < 0.006
    }
}

/// 原生 2D 精灵动画与弹簧物理状态机
/// 职责：三帧自然眨眼、音频电平三档口型、双帧敲代码/迈步循环、分部位点戳弹跳、拎起摆锤与着陆压扁回弹、久置打盹彩蛋与节能帧率决策
@MainActor
final class SpriteAnimator {
    // 业务调优参数（集中于顶部，禁止散落魔数）
    private static let blinkHalfDuration: TimeInterval = 0.042
    private static let blinkClosedDuration: TimeInterval = 0.078
    private static let codingFrameInterval: TimeInterval = 0.19
    private static let walkFrameInterval: TimeInterval = 0.21
    private static let headpatExpressionDuration: TimeInterval = 1.35
    private static let idleToSleepySeconds: TimeInterval = 75.0
    private static let mouthSmallThreshold: Double = 0.12
    private static let mouthOpenThreshold: Double = 0.44
    private static let mouthHoldSeconds: TimeInterval = 0.055

    // 弹簧通道
    private var scaleXSpring = SpringValue(value: 1.0, target: 1.0)
    private var scaleYSpring = SpringValue(value: 1.0, target: 1.0)
    private var rotSpring = SpringValue(value: 0.0, target: 0.0)
    private var offsetYSpring = SpringValue(value: 0.0, target: 0.0)
    private var facingSpring = SpringValue(value: 1.0, target: 1.0)

    // 眨眼状态机
    private var nextBlinkAt: TimeInterval = 2.8
    private var blinkStartedAt: TimeInterval?
    private var queuedDoubleBlink = false

    // 语音口型滞回防抖
    private var activeMouthLevel: Int = 0 // 0=闭 1=微张 2=张大
    private var lastMouthSwitchAt: TimeInterval = 0

    // 动作节奏与互动记忆
    private var simTime: TimeInterval = 0
    private var lastStepTimestamp: TimeInterval?
    private var lastActivityAt: TimeInterval = 0
    private var headpatUntil: TimeInterval = 0
    private var manualSleepy = false
    private var lastCodingBeatIndex: Int = -1
    private var codingBeatCount: Int = 0

    // 外部注入的当前输入状态
    private var currentMood: PetMood = .idle
    private var currentActivity: PetActivity = .none
    private var typingUntil: TimeInterval = 0
    private var typingFrameToggle = false
    private var specialAction: IntimacySpecialAction?
    private var specialActionStartAt: TimeInterval = 0
    private var specialActionUntil: TimeInterval = 0
    private var isWalking = false
    private var isDragged = false
    private var isFalling = false
    private var dragTiltDeg: Double = 0.0
    private var mouthAmplitude: Double = 0.0
    private var facingLeft = false
    private var hasUnreadOrBubble = false

    private(set) var state = SpriteRenderState()

    /// 告知动画器是否需要高频帧率（用于三档节能，避免静态待机空转 CPU）
    var prefersHighFrameRate: Bool {
        if isDragged || isFalling || isWalking { return true }
        if currentMood == .coding || currentMood == .celebrating || currentMood == .apologizing { return true }
        if currentActivity == .eating || simTime < typingUntil { return true }
        if specialAction != nil && simTime < specialActionUntil { return true }
        if mouthAmplitude > 0.05 || activeMouthLevel > 0 { return true }
        if blinkStartedAt != nil { return true }
        if simTime < headpatUntil { return true }
        if !scaleXSpring.isSettled || !scaleYSpring.isSettled || !rotSpring.isSettled || !offsetYSpring.isSettled || !facingSpring.isSettled {
            return true
        }
        return false
    }

    func updateInputs(
        mood: PetMood,
        activity: PetActivity = .none,
        isWalking: Bool,
        facingLeft: Bool,
        hasUnreadOrBubble: Bool
    ) {
        if mood != currentMood {
            let oldMood = currentMood
            currentMood = mood
            manualSleepy = false
            markActive()
            triggerMoodTransitionImpulse(from: oldMood, to: mood)
        }
        if activity != currentActivity {
            let oldActivity = currentActivity
            currentActivity = activity
            if activity != .none {
                manualSleepy = false
                markActive()
            }
            if activity == .eating && oldActivity != .eating {
                scaleYSpring.velocity = 1.6
                offsetYSpring.velocity = -65.0
            } else if activity == .sitting && oldActivity != .sitting {
                scaleYSpring.value = 0.94
                scaleXSpring.value = 1.05
            }
        }
        if isWalking != self.isWalking {
            self.isWalking = isWalking
            if isWalking {
                manualSleepy = false
                markActive()
            }
        }
        if facingLeft != self.facingLeft {
            self.facingLeft = facingLeft
            facingSpring.target = facingLeft ? -1.0 : 1.0
        }
        if hasUnreadOrBubble && !self.hasUnreadOrBubble {
            manualSleepy = false
            markActive()
        }
        self.hasUnreadOrBubble = hasUnreadOrBubble
    }

    /// 2D 精灵模式下承接 BongoCat 匿名敲键脉冲（420ms 自动衰减，不常驻满帧）
    func triggerTypingPulse() {
        manualSleepy = false
        markActive()
        typingUntil = simTime + 0.42
        typingFrameToggle.toggle()
        scaleYSpring.value = 0.975
        scaleXSpring.value = 1.025
        rotSpring.velocity += typingFrameToggle ? 18.0 : -18.0
    }

    /// 2D 精灵模式下演绎亲密解锁专属动作（到期自动清空，绝不常驻满帧）
    func triggerSpecialAction(_ action: IntimacySpecialAction) {
        manualSleepy = false
        markActive()
        specialAction = action
        specialActionStartAt = simTime
        specialActionUntil = simTime + action.durationSeconds
        switch action {
        case .spinCheer:
            offsetYSpring.velocity = -165.0
            scaleYSpring.velocity = 2.6
            scaleXSpring.velocity = -2.0
        case .starDance:
            offsetYSpring.velocity = -110.0
            rotSpring.velocity += 95.0
        case .auroraHalo:
            offsetYSpring.velocity = -90.0
            scaleYSpring.velocity = 1.4
        }
    }

    func setMouthAmplitude(_ amp: Double) {
        mouthAmplitude = max(0.0, min(1.0, amp))
        if mouthAmplitude > 0.05 {
            manualSleepy = false
            markActive()
        }
    }

    func setDragState(isDragged: Bool, tiltRad: Double) {
        let wasDragged = self.isDragged
        self.isDragged = isDragged
        self.dragTiltDeg = max(-24.0, min(24.0, tiltRad * (180.0 / .pi) * 1.45))
        if isDragged {
            manualSleepy = false
            markActive()
            if !wasDragged {
                // 拎起瞬间：轻微垂直拉长 + 轻微弹动
                scaleYSpring.velocity += 2.2
                scaleXSpring.velocity -= 1.6
            }
        }
    }

    func setFalling(_ falling: Bool) {
        if falling && !isFalling {
            // 下落拉伸感
            scaleYSpring.target = 1.06
            scaleXSpring.target = 0.94
        } else if !falling && isFalling {
            scaleYSpring.target = 1.0
            scaleXSpring.target = 1.0
        }
        isFalling = falling
    }

    /// 触地瞬间释放 Q 弹压扁回弹冲击（impactRatio: 0.2~1.0 表示跌落速度强度）
    func triggerLandingImpact(impactRatio: Double) {
        let power = max(0.25, min(1.0, impactRatio))
        scaleYSpring.value = 1.0 - 0.16 * power
        scaleXSpring.value = 1.0 + 0.17 * power
        scaleYSpring.velocity = -0.8 * power
        scaleXSpring.velocity = 0.8 * power
        offsetYSpring.value = 4.0 * power
        markActive()
    }

    /// 分部位互动专属弹簧与表情响应（head / face / body / tail）
    func triggerPoke(region: String) {
        let wasSleepy = state.isSleepy
        manualSleepy = false
        markActive()

        if wasSleepy {
            // 睡梦中被戳醒：可爱惊跳一下
            offsetYSpring.velocity = -140.0
            scaleYSpring.velocity = 2.6
            scaleXSpring.velocity = -2.0
        }

        switch region {
        case "head":
            headpatUntil = simTime + Self.headpatExpressionDuration
            scaleYSpring.value = 0.90
            scaleXSpring.value = 1.09
            offsetYSpring.value = 3.0
            rotSpring.velocity += Double.random(in: -45...45)
        case "face":
            headpatUntil = simTime + 1.10
            scaleYSpring.value = 0.95
            scaleXSpring.value = 1.05
            rotSpring.velocity += 135.0
        case "tail":
            offsetYSpring.velocity = -155.0
            scaleYSpring.velocity = 3.0
            scaleXSpring.velocity = -2.2
            rotSpring.velocity += -170.0
        default: // body
            offsetYSpring.velocity = -110.0
            scaleYSpring.value = 0.92
            scaleXSpring.value = 1.07
            rotSpring.velocity += 75.0
        }
    }

    /// 菜单预览：手动进入打盹彩蛋态
    func triggerManualSleepy() {
        manualSleepy = true
        state.isSleepy = true
        scaleYSpring.value = 0.93
        scaleXSpring.value = 1.06
    }

    func wakeUp() {
        if manualSleepy || state.isSleepy {
            manualSleepy = false
            markActive()
            offsetYSpring.velocity = -95.0
            scaleYSpring.velocity = 1.8
        }
    }

    /// 推进一帧动画与弹簧物理，返回最新的渲染变换与目标帧
    @discardableResult
    func step(now: TimeInterval) -> SpriteRenderState {
        let dt: TimeInterval
        if let last = lastStepTimestamp {
            dt = max(0.004, min(0.08, now - last))
        } else {
            dt = 1.0 / 30.0
            lastActivityAt = now
            nextBlinkAt = Double.random(in: 2.2...4.6)
        }
        lastStepTimestamp = now
        simTime += dt

        // 1. 更新打盹判定（仅 idle + 无未读/气泡 + 非拖拽/非散步 + 久置或手动触发）
        let canSleep = (currentMood == .idle) && !isWalking && !isDragged && !isFalling && !hasUnreadOrBubble && mouthAmplitude < 0.04 && (simTime >= headpatUntil)
        let sleepyNow = canSleep && (manualSleepy || (simTime - lastActivityAt >= Self.idleToSleepySeconds))

        // 2. 更新 4 步非对称眨眼机
        let blinkPhase = updateBlink(canBlink: !sleepyNow && !isDragged && currentMood != .apologizing && simTime >= headpatUntil)

        // 3. 更新三档语音口型（带滞回防抽搐）
        updateMouthLevel()

        // 4. 步进二阶弹簧物理
        if isDragged {
            rotSpring.target = dragTiltDeg
            scaleXSpring.target = 0.95
            scaleYSpring.target = 1.06
            offsetYSpring.target = 0.0
        } else if isFalling {
            rotSpring.target = 0.0
            scaleXSpring.target = 0.94
            scaleYSpring.target = 1.07
            offsetYSpring.target = 0.0
        } else {
            rotSpring.target = 0.0
            scaleXSpring.target = 1.0
            scaleYSpring.target = 1.0
            offsetYSpring.target = 0.0
        }

        scaleXSpring.step(dt: dt, stiffness: 210.0, damping: 16.0)
        scaleYSpring.step(dt: dt, stiffness: 210.0, damping: 16.0)
        rotSpring.step(dt: dt, stiffness: isDragged ? 120.0 : 190.0, damping: isDragged ? 10.5 : 15.0)
        offsetYSpring.step(dt: dt, stiffness: 220.0, damping: 17.0)
        facingSpring.step(dt: dt, stiffness: 320.0, damping: 24.0)

        // 防止水平缩放穿过 0 时彻底消失（极短 1 帧保留最小 0.08 宽度）
        let safeFacing: CGFloat
        if abs(facingSpring.value) < 0.08 {
            safeFacing = facingSpring.target >= 0 ? 0.08 : -0.08
        } else {
            safeFacing = CGFloat(facingSpring.value)
        }

        if specialAction != nil && simTime >= specialActionUntil {
            specialAction = nil
        }

        // 5. 选择目标姿势帧 + 叠加周期微动效（绝不做网格扭曲，仅做锚点驱动弹性微动）
        var pose: PetSpritePose = .idle
        var dx: CGFloat = 0
        var dy: CGFloat = CGFloat(offsetYSpring.value)
        var rot: Double = rotSpring.value
        var sx: CGFloat = CGFloat(scaleXSpring.value)
        var sy: CGFloat = CGFloat(scaleYSpring.value)
        var finalFacing: CGFloat = safeFacing

        if isDragged {
            pose = .dragged
            // 悬空时轻微呼吸摆动
            rot += sin(simTime * 5.2) * 2.2
        } else if isFalling {
            pose = .dragged
        } else if let activeSpecial = specialAction, simTime < specialActionUntil {
            let span = max(0.1, specialActionUntil - specialActionStartAt)
            let p = max(0.0, min(1.0, (simTime - specialActionStartAt) / span))
            let env = sin(p * .pi)
            switch activeSpecial {
            case .spinCheer:
                pose = .celebrating
                let spinCos = cos(p * .pi * 2.0)
                let clampedCos = abs(spinCos) < 0.14 ? (spinCos >= 0 ? 0.14 : -0.14) : spinCos
                finalFacing = safeFacing * CGFloat(clampedCos)
                let hop = abs(sin(p * .pi * 3.0))
                dy += CGFloat(-hop * 14.0 * env)
                sy *= CGFloat(1.0 + hop * 0.045 * env)
                sx *= CGFloat(1.0 - hop * 0.030 * env)
                rot += sin(p * .pi * 4.0) * 5.5 * env
            case .starDance:
                let beat = Int(p * 8.0) % 2
                pose = (beat == 0) ? .celebrating : .headpat
                let sway = sin(p * .pi * 6.0)
                rot += sway * 8.5 * env
                dx += CGFloat(sway * 5.5 * env)
                dy += CGFloat(-abs(sin(p * .pi * 6.0)) * 8.0 * env)
                sy *= CGFloat(1.0 + abs(sway) * 0.032 * env)
            case .auroraHalo:
                pose = .celebrating
                dy += CGFloat(-10.0 * env + sin(p * .pi * 4.0) * 2.5 * env)
                rot += sin(p * .pi * 2.0) * 3.5 * env
                sy *= CGFloat(1.0 + 0.025 * env)
            }
        } else if sleepyNow {
            pose = .sleepy
            let breath = sin(simTime * 1.45)
            sy *= CGFloat(1.0 + breath * 0.018)
            sx *= CGFloat(1.0 - breath * 0.012)
            dy += CGFloat(breath * 1.0)
            rot += sin(simTime * 0.85) * 1.6
        } else if simTime < headpatUntil && currentMood == .idle {
            pose = .headpat
            let sway = sin(simTime * 6.5)
            rot += sway * 2.4
            sy *= CGFloat(1.0 + sin(simTime * 4.0) * 0.012)
        } else {
            switch currentMood {
            case .idle:
                if currentActivity == .eating {
                    pose = .celebrating
                    let chew = sin(simTime * 8.2)
                    rot += sin(simTime * 3.2) * 3.0
                    sy *= CGFloat(1.0 + chew * 0.022)
                    sx *= CGFloat(1.0 - chew * 0.015)
                    dy += CGFloat(-abs(chew) * 1.8)
                } else if simTime < typingUntil {
                    pose = typingFrameToggle ? .coding1 : .coding2
                    let tap = sin(simTime * 14.0)
                    sy *= CGFloat(1.0 + tap * 0.014)
                    dy += CGFloat(-abs(tap) * 1.4)
                } else if isWalking {
                    let walkStep = Int(simTime / Self.walkFrameInterval) % 2
                    pose = (walkStep == 0) ? .walk1 : .walk2
                    let bounce = abs(sin(simTime * (.pi / Self.walkFrameInterval)))
                    dy += CGFloat(-bounce * 5.2)
                    rot += sin(simTime * (.pi / Self.walkFrameInterval)) * 2.8
                    sy *= CGFloat(1.0 + bounce * 0.024)
                    sx *= CGFloat(1.0 - bounce * 0.016)
                } else if currentActivity == .sitting {
                    pose = resolveIdleFacialPose(blinkPhase: blinkPhase)
                    let sway = sin(simTime * 2.2)
                    rot += sway * 2.6
                    sy *= CGFloat(0.965 + sin(simTime * 2.1) * 0.012)
                    sx *= CGFloat(1.03 - sin(simTime * 2.1) * 0.008)
                    dy += CGFloat(4.0 - abs(sway) * 1.0)
                } else {
                    pose = resolveIdleFacialPose(blinkPhase: blinkPhase)
                    // 温柔自然呼吸感（幅度克制，绝不晃眼）
                    let breath = sin(simTime * 2.1)
                    sy *= CGFloat(1.0 + breath * 0.013)
                    sx *= CGFloat(1.0 - breath * 0.008)
                    dy += CGFloat(-breath * 1.2)
                }

            case .thinking:
                pose = .thinking
                let sway = sin(simTime * 1.75)
                rot += sway * 2.8
                dy += CGFloat(sin(simTime * 2.4) * 1.8)
                sy *= CGFloat(1.0 + sin(simTime * 2.4) * 0.010)

            case .coding:
                let beatIdx = Int(simTime / Self.codingFrameInterval)
                if beatIdx != lastCodingBeatIndex {
                    lastCodingBeatIndex = beatIdx
                    codingBeatCount += 1
                }
                pose = (beatIdx % 2 == 0) ? .coding1 : .coding2
                let tap = abs(sin(simTime * (.pi / Self.codingFrameInterval)))
                dy += CGFloat(-tap * 2.2)
                rot += sin(simTime * (.pi / Self.codingFrameInterval)) * 1.1
                sy *= CGFloat(1.0 + tap * 0.014)

            case .celebrating:
                pose = .celebrating
                let hop = abs(sin(simTime * 5.2))
                dy += CGFloat(-hop * 7.5)
                rot += sin(simTime * 5.2) * 3.6
                sy *= CGFloat(1.0 + hop * 0.032)
                sx *= CGFloat(1.0 - hop * 0.022)

            case .apologizing:
                pose = .apologizing
                dx += CGFloat(sin(simTime * 15.0) * 1.4)
                dy += CGFloat(sin(simTime * 3.8) * 1.2)
                rot += sin(simTime * 7.2) * 1.5
            }
        }

        state = SpriteRenderState(
            pose: pose,
            offsetX: dx,
            offsetY: dy,
            scaleX: sx,
            scaleY: sy,
            rotationDeg: rot,
            facingScaleX: finalFacing,
            anchorAtTop: isDragged,
            isSleepy: sleepyNow,
            codingBeatCount: codingBeatCount
        )
        return state
    }

    private func resolveIdleFacialPose(blinkPhase: Int) -> PetSpritePose {
        // 语音播放中优先响应真实口型，其次响应自然眨眼
        if activeMouthLevel == 2 { return .talkOpen }
        if activeMouthLevel == 1 { return .talkSmall }
        if blinkPhase == 2 { return .blink }
        if blinkPhase == 1 { return .blinkHalf }
        return .idle
    }

    /// 返回眨眼阶段：0=睁眼，1=半闭，2=全闭
    private func updateBlink(canBlink: Bool) -> Int {
        guard canBlink else {
            blinkStartedAt = nil
            return 0
        }
        if let start = blinkStartedAt {
            let elapsed = simTime - start
            let t1 = Self.blinkHalfDuration
            let t2 = t1 + Self.blinkClosedDuration
            let t3 = t2 + Self.blinkHalfDuration
            if elapsed < t1 { return 1 }
            if elapsed < t2 { return 2 }
            if elapsed < t3 { return 1 }

            blinkStartedAt = nil
            if queuedDoubleBlink {
                queuedDoubleBlink = false
                nextBlinkAt = simTime + 0.14
            } else {
                nextBlinkAt = simTime + Double.random(in: 2.5...5.4)
                queuedDoubleBlink = Double.random(in: 0...1) < 0.24
            }
            return 0
        }

        if simTime >= nextBlinkAt {
            blinkStartedAt = simTime
            return 1
        }
        return 0
    }

    private func updateMouthLevel() {
        let desired: Int
        if mouthAmplitude >= Self.mouthOpenThreshold {
            desired = 2
        } else if mouthAmplitude >= Self.mouthSmallThreshold {
            desired = 1
        } else {
            desired = 0
        }

        if desired != activeMouthLevel {
            if desired > activeMouthLevel || (simTime - lastMouthSwitchAt >= Self.mouthHoldSeconds) {
                activeMouthLevel = desired
                lastMouthSwitchAt = simTime
            }
        }
    }

    private func triggerMoodTransitionImpulse(from oldMood: PetMood, to newMood: PetMood) {
        switch newMood {
        case .celebrating:
            offsetYSpring.velocity = -150.0
            scaleYSpring.velocity = 2.8
            scaleXSpring.velocity = -2.2
        case .coding:
            scaleYSpring.value = 0.94
            scaleXSpring.value = 1.05
        case .apologizing:
            scaleYSpring.value = 0.93
            rotSpring.velocity += -70.0
        case .thinking:
            rotSpring.velocity += 55.0
        case .idle:
            if oldMood != .idle {
                scaleYSpring.value = 0.96
                scaleXSpring.value = 1.04
            }
        }
    }

    private func markActive() {
        lastActivityAt = simTime
    }
}
