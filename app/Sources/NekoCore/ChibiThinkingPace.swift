import CoreGraphics
import Foundation

/// 动画版 AI 思考中（thinking）的侧身低头慢踱状态机（需角色具备 think/ 侧身低头序列帧）：
/// 连续思考满 10 秒且单调时钟冷却满 35 秒（跨工具调用持久生效）后：
/// 侧身低头慢踱 2~3 个整半步（pace00..19）→ 折返点切 side 双脚踩平静思 1.1s → front 转身 0.16s → 锁步走回起点归位 → front 回正 0.16s → 进入 35s 冷却。
public struct ChibiThinkingPace: Sendable {
    public enum Phase: Sendable, Equatable {
        case waiting
        case pacingOut
        case midPonder
        case turningMid
        case pacingBack
        case turningEnd
        case pondering
    }

    public struct StepResult: Sendable, Equatable {
        public var originX: CGFloat
        /// 思考侧身序列帧名（pace00..19 / side / front）；nil 表示非活跃（外层播 thinking.mov）
        public var frameName: String?
        public var isMoving: Bool
        public var facingLeft: Bool
        public var isFinished: Bool
    }

    /// 连续思考多久后允许起身踱步（秒）
    public static let triggerDelay: TimeInterval = 10.0
    /// 任意两次思考踱步之间的最小安静冷却时长（秒，单调时钟单轨计时，跨工具切换持久生效）
    public static let cooldownDuration: TimeInterval = 35.0
    /// 启动探测/策略拒绝时的默认轻退避时长（秒，防止窄屏或状态冲突触发 4Hz 忙等）
    public static let retryBackoffDuration: TimeInterval = 5.0
    /// 折返点切 side.webp 双脚踩平低头静思时长（秒）
    public static let midPonderDuration: TimeInterval = 1.1
    /// 折返与收尾转身切 front.webp 过渡时长（秒）
    public static let turnDuration: TimeInterval = 0.16
    /// 单轮踱步硬超时兜底（秒）
    public static let maxActiveDuration: TimeInterval = 7.5

    // 侧身低头慢踱锁步参数（与 bake_side_motion.py 的 SCALE=0.535, THINK_HALF=10, THINK_REACH=36 严格同源）
    static let paceFrames = 20
    static let paceStepFrames: CGFloat = 10
    static let paceStride: CGFloat = 3.852
    static let paceRate: CGFloat = 0.62

    public private(set) var phase: Phase = .waiting
    public private(set) var facingLeft = false
    /// 单调时钟冷却截止点（nil 表示尚未进入冷却或已被显式清零）
    public private(set) var cooldownUntil: TimeInterval?

    private var thinkingElapsed: TimeInterval = 0
    private var activeElapsed: TimeInterval = 0
    private var phaseClock: TimeInterval = 0
    private var gait: CGFloat = 0
    private var startOriginX: CGFloat = 0
    private var outTargetOriginX: CGFloat = 0
    private var preferLeftNext: Bool = true

    /// 是否正处于侧身低头踱步/停思/转身活跃序列中（需 30fps 与 think/ 帧缓存）
    public var isActive: Bool {
        switch phase {
        case .pacingOut, .midPonder, .turningMid, .pacingBack, .turningEnd:
            return true
        case .waiting, .pondering:
            return false
        }
    }

    public init() {}

    /// 退出思考态或中途被打断时复位阶段：仅在已进入活跃踱步（isActive）被打断时记入 35s 冷却，
    /// 非思考态高频调用绝不误刷也不清空已有冷却。
    public mutating func reset(now: TimeInterval) {
        if isActive {
            let nextUntil = now + Self.cooldownDuration
            cooldownUntil = max(cooldownUntil ?? -.infinity, nextUntil)
        }
        phase = .waiting
        thinkingElapsed = 0
        activeElapsed = 0
        phaseClock = 0
        gait = 0
        facingLeft = false
    }

    /// 仅在切角色、切模式或窗口挂起恢复时显式清空持久冷却
    public mutating func clearCooldown() {
        cooldownUntil = nil
    }

    /// 启动探测（窄屏/策略拒绝）或后台解码失败时施加退避冷却（单调时钟域），杜绝 4Hz 重复探测或解码风暴
    public mutating func deferRetry(now: TimeInterval, duration: TimeInterval = ChibiThinkingPace.retryBackoffDuration) {
        let nextUntil = now + max(0.5, duration)
        cooldownUntil = max(cooldownUntil ?? -.infinity, nextUntil)
    }

    /// 推进等待与冷却计时（低频 0.25s 友好）；返回 true 表示已满足启动条件，外层可预解码 think/ 帧并调用 begin(...)
    @discardableResult
    public mutating func tickWaiting(now: TimeInterval, dt rawDt: TimeInterval) -> Bool {
        guard !isActive else { return false }
        let clockDt = max(0.001, min(0.50, rawDt))
        let cooledDown = cooldownUntil.map { now >= $0 } ?? true
        switch phase {
        case .waiting:
            thinkingElapsed += clockDt
            return thinkingElapsed >= Self.triggerDelay && cooledDown
        case .pondering:
            return cooledDown
        default:
            return false
        }
    }

    /// 探测空间并启动一轮侧身低头慢踱（去程 2~3 个整半步 → side 静思 → front 转身 → 锁步归位）；空间不足返回 false
    @discardableResult
    public mutating func begin(
        origin: CGPoint,
        size: CGSize,
        bounds: CGRect,
        petScale: Double
    ) -> Bool {
        let minOriginX = bounds.minX
        let maxOriginX = max(minOriginX, bounds.maxX - size.width)
        let clampedX = max(minOriginX, min(maxOriginX, origin.x))
        let scale = min(size.width * 0.9 / 540, size.height * 0.9 / 620)
        let oneHalfStepDist = Self.paceStepFrames * Self.paceStride * scale
        let minDist = oneHalfStepDist * 2.0
        let preferredDist = oneHalfStepDist * 3.0

        let leftRoom = max(0, clampedX - minOriginX)
        let rightRoom = max(0, maxOriginX - clampedX)
        let goLeft: Bool
        let availRoom: CGFloat
        if leftRoom >= minDist && rightRoom >= minDist {
            goLeft = preferLeftNext
            availRoom = goLeft ? leftRoom : rightRoom
        } else if leftRoom >= minDist {
            goLeft = true
            availRoom = leftRoom
        } else if rightRoom >= minDist {
            goLeft = false
            availRoom = rightRoom
        } else {
            return false
        }

        let steps = (availRoom >= preferredDist) ? 3.0 : 2.0
        let travel = min(availRoom, oneHalfStepDist * CGFloat(steps))
        guard travel >= minDist * 0.9 else { return false }

        startOriginX = clampedX
        facingLeft = goLeft
        outTargetOriginX = max(minOriginX, min(maxOriginX, clampedX + (goLeft ? -travel : travel)))
        preferLeftNext = !goLeft
        activeElapsed = 0
        phaseClock = 0
        gait = 0
        phase = .pacingOut
        _ = petScale
        return true
    }

    /// 推进一帧活跃侧身低头慢踱（30fps）；走完归位或超时后自动进入 35s 冷却并返回 isFinished=true
    public mutating func step(
        currentOriginX: CGFloat,
        size: CGSize,
        bounds: CGRect,
        petScale: Double,
        now: TimeInterval,
        dt rawDt: TimeInterval
    ) -> StepResult {
        let minOriginX = bounds.minX
        let maxOriginX = max(minOriginX, bounds.maxX - size.width)
        let originX = max(minOriginX, min(maxOriginX, currentOriginX))

        guard isActive else {
            return finishedResult(originX: originX)
        }

        let dt = CGFloat(max(0.001, min(0.08, rawDt)))
        activeElapsed += TimeInterval(dt)
        phaseClock += TimeInterval(dt)
        let scale = min(size.width * 0.9 / 540, size.height * 0.9 / 620)
        _ = petScale

        if activeElapsed >= Self.maxActiveDuration && phase != .turningEnd {
            phase = .turningEnd
            phaseClock = 0
        }

        switch phase {
        case .pacingOut:
            let forward: CGFloat = facingLeft ? -1 : 1
            let prevGait = gait
            let frameStep = Self.paceRate * dt * 30
            let moveDist = frameStep * Self.paceStride * scale
            let remaining = (outTargetOriginX - originX) * forward
            let nextGait = prevGait + frameStep
            let crossedHalf = floor(nextGait / Self.paceStepFrames) > floor(prevGait / Self.paceStepFrames)
            let nearTarget = remaining <= Self.paceStepFrames * Self.paceStride * scale * 0.45

            let unclampedX = originX + forward * min(max(0, remaining), moveDist)
            let nextX = max(minOriginX, min(maxOriginX, unclampedX))
            let hitEdge = (nextX == minOriginX && facingLeft) || (nextX == maxOriginX && !facingLeft)

            if hitEdge || (nearTarget && crossedHalf && nextGait >= Self.paceStepFrames) || remaining <= 1.2 {
                gait = 0
                phase = .midPonder
                phaseClock = 0
                return StepResult(originX: nextX, frameName: "side", isMoving: true, facingLeft: facingLeft, isFinished: false)
            }
            gait = nextGait
            let idx = Int(gait) % Self.paceFrames
            return StepResult(
                originX: nextX,
                frameName: String(format: "pace%02d", idx),
                isMoving: true,
                facingLeft: facingLeft,
                isFinished: false
            )

        case .midPonder:
            if phaseClock >= Self.midPonderDuration {
                phase = .turningMid
                phaseClock = 0
                return StepResult(originX: originX, frameName: "front", isMoving: true, facingLeft: false, isFinished: false)
            }
            return StepResult(originX: originX, frameName: "side", isMoving: true, facingLeft: facingLeft, isFinished: false)

        case .turningMid:
            if phaseClock >= Self.turnDuration {
                facingLeft.toggle()
                gait = 0
                phase = .pacingBack
                phaseClock = 0
            }
            return StepResult(originX: originX, frameName: "front", isMoving: true, facingLeft: false, isFinished: false)

        case .pacingBack:
            let forward: CGFloat = facingLeft ? -1 : 1
            let prevGait = gait
            let frameStep = Self.paceRate * dt * 30
            let moveDist = frameStep * Self.paceStride * scale
            let targetX = max(minOriginX, min(maxOriginX, startOriginX))
            let remaining = (targetX - originX) * forward
            let nextGait = prevGait + frameStep
            let crossedHalf = floor(nextGait / Self.paceStepFrames) > floor(prevGait / Self.paceStepFrames)
            let nearTarget = remaining <= Self.paceStepFrames * Self.paceStride * scale * 0.45

            let unclampedX = originX + forward * min(max(0, remaining), moveDist)
            let nextX = max(minOriginX, min(maxOriginX, unclampedX))
            let hitEdge = (nextX == minOriginX && facingLeft) || (nextX == maxOriginX && !facingLeft)

            if hitEdge || (nearTarget && crossedHalf && nextGait >= Self.paceStepFrames) || remaining <= 1.2 {
                // 贴近起点时精确收步归位，避免多轮微弱漂移
                let settledX = abs(nextX - targetX) <= 12.0 ? targetX : nextX
                gait = 0
                phase = .turningEnd
                phaseClock = 0
                return StepResult(originX: settledX, frameName: "front", isMoving: true, facingLeft: false, isFinished: false)
            }
            gait = nextGait
            let idx = Int(gait) % Self.paceFrames
            return StepResult(
                originX: nextX,
                frameName: String(format: "pace%02d", idx),
                isMoving: true,
                facingLeft: facingLeft,
                isFinished: false
            )

        case .turningEnd:
            if phaseClock >= Self.turnDuration {
                phase = .pondering
                phaseClock = 0
                activeElapsed = 0
                gait = 0
                facingLeft = false
                cooldownUntil = now + Self.cooldownDuration
                return finishedResult(originX: originX)
            }
            return StepResult(originX: originX, frameName: "front", isMoving: true, facingLeft: false, isFinished: false)

        case .waiting, .pondering:
            return finishedResult(originX: originX)
        }
    }

    private func finishedResult(originX: CGFloat) -> StepResult {
        StepResult(
            originX: originX,
            frameName: nil,
            isMoving: false,
            facingLeft: false,
            isFinished: true
        )
    }
}
