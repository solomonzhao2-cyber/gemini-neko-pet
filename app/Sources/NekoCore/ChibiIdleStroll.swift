import CoreGraphics
import Foundation

/// 动画版空闲小范围自主散步的纯数值状态机（零 AppKit 依赖，窗口仅水平移动 x，不改窗口 y）。
/// 设计目标：每次散步稳稳持续约 3.5~5.5 秒，四角色全部使用专属侧身序列帧自然迈步/轻跑/滑翔。
public struct ChibiIdleStroll: Sendable {
    public enum Phase: Sendable, Equatable {
        case idle
        case lifting
        case moving
        /// Gemini 两段轻快散步之间的短暂原地停顿张望
        case midPause
        case landing
        case turning
    }

    public struct StepResult: Sendable, Equatable {
        public var originX: CGFloat
        public var frameName: String?
        public var facingLeft: Bool
        public var offsetY: CGFloat
        public var scaleX: CGFloat
        public var scaleY: CGFloat
        public var rotationDeg: Double
        public var isFinished: Bool
    }

    /// 围绕用户放置锚点的最大活动半径（pt）
    public static let homeRadius: CGFloat = 240
    /// 允许启动散步的最小活动区间宽度（pt）
    public static let minZoneWidth: CGFloat = 90
    /// 单次散步目标距离范围（pt）
    public static let minStepDistance: CGFloat = 75
    public static let preferredMinDistance: CGFloat = 180
    public static let preferredMaxDistance: CGFloat = 240
    /// 单次散步硬超时兜底（秒），留足 3.5~5.5 秒慢逛余量
    public static let maxDuration: TimeInterval = 7.5

    // 四角色步态参数（按帧率倍率锁步或悠闲步速，确保单次散步 3.5~5.5 秒自然可见）
    static let geminiFrames = 20
    static let geminiStride: CGFloat = 40.7
    static let geminiRate: CGFloat = 0.36
    static let geminiPauseDuration: CGFloat = 0.70

    static let claudeFrames = 26
    static let claudeStepFrames: CGFloat = 13
    static let claudeStride: CGFloat = 5.64
    static let claudeRate: CGFloat = 0.78

    static let gptFrames = 20
    static let gptFlapRate: CGFloat = 0.62
    static let gptCruisePixelSpeed: CGFloat = 155
    static let gptLiftDuration: CGFloat = 0.24
    static let gptLandDuration: CGFloat = 0.24

    static let turnDuration: CGFloat = 0.16

    // 大肥鱼 26 帧侧身锁步散步（与 workshop/modelD/q2d/bake_side_motion.py 的 SCALE=0.535, WALK_HALF=13, REACH=54 严格锁步零打滑）
    static let whaleFrames = 26
    static let whaleStepFrames: CGFloat = 13
    static let whaleStride: CGFloat = 4.4446
    static let whaleRate: CGFloat = 0.85

    public private(set) var phase: Phase = .idle
    public private(set) var persona: PersonaVoice = .neko
    public private(set) var facingLeft = false
    /// 用户摆放的窗口中心横坐标，防止长期散步越走越偏
    public private(set) var homeMidX: CGFloat?
    public private(set) var targetOriginX: CGFloat = 0

    private var elapsed: TimeInterval = 0
    private var phaseClock: CGFloat = 0
    private var gait: CGFloat = 0
    private var speed: CGFloat = 0
    private var startOriginX: CGFloat = 0
    private var remainingLegs: Int = 1

    public var isActive: Bool { phase != .idle }

    public init() {}

    public mutating func updateHome(midX: CGFloat) {
        homeMidX = midX
    }

    public mutating func clearHome() {
        homeMidX = nil
    }

    /// 立即中断散步并复位状态（保留 homeMidX）
    public mutating func cancel() {
        phase = .idle
        elapsed = 0
        phaseClock = 0
        gait = 0
        speed = 0
        remainingLegs = 1
    }

    /// 按缩放倍率限幅窗口内离地高度，保证 petScale = 0.70...1.35 全档顶部零裁剪
    public static func maxLift(for petScale: Double) -> CGFloat {
        min(10, 8 * CGFloat(max(0.5, petScale)))
    }

    /// 尝试启动一次小范围水平散步；若活动空间不足则返回 false
    @discardableResult
    public mutating func begin(
        persona: PersonaVoice,
        origin: CGPoint,
        size: CGSize,
        bounds: CGRect,
        petScale: Double,
        directionRoll: Double = .random(in: 0..<1),
        distanceRoll: Double = .random(in: 0..<1)
    ) -> Bool {
        let minOriginX = bounds.minX
        let maxOriginX = max(minOriginX, bounds.maxX - size.width)
        let halfW = size.width / 2
        let minMidX = minOriginX + halfW
        let maxMidX = maxOriginX + halfW

        let clampedCurrentX = max(minOriginX, min(maxOriginX, origin.x))
        let currentMidX = clampedCurrentX + halfW
        let anchorMidX: CGFloat
        if let existing = homeMidX {
            anchorMidX = max(minMidX, min(maxMidX, existing))
        } else {
            anchorMidX = currentMidX
        }
        homeMidX = anchorMidX

        let zoneMin = max(minMidX, anchorMidX - Self.homeRadius)
        let zoneMax = min(maxMidX, anchorMidX + Self.homeRadius)
        guard zoneMax - zoneMin >= Self.minZoneWidth else {
            cancel()
            return false
        }

        let leftRoom = max(0, currentMidX - zoneMin)
        let rightRoom = max(0, zoneMax - currentMidX)
        let chosenDir: CGFloat
        let availRoom: CGFloat

        if leftRoom >= Self.minStepDistance && rightRoom >= Self.minStepDistance {
            let offsetFromHome = currentMidX - anchorMidX
            let goLeft: Bool
            if offsetFromHome > 80 {
                goLeft = directionRoll < 0.75
            } else if offsetFromHome < -80 {
                goLeft = directionRoll >= 0.75
            } else {
                goLeft = directionRoll < 0.5
            }
            chosenDir = goLeft ? -1 : 1
            availRoom = goLeft ? leftRoom : rightRoom
        } else if leftRoom >= Self.minStepDistance {
            chosenDir = -1
            availRoom = leftRoom
        } else if rightRoom >= Self.minStepDistance {
            chosenDir = 1
            availRoom = rightRoom
        } else {
            cancel()
            return false
        }

        let desiredDist = Self.preferredMinDistance + (Self.preferredMaxDistance - Self.preferredMinDistance) * CGFloat(max(0, min(1, distanceRoll)))
        let stepDist = min(availRoom, max(Self.minStepDistance, desiredDist))
        let nextTargetX = max(minOriginX, min(maxOriginX, clampedCurrentX + chosenDir * stepDist))
        guard abs(nextTargetX - clampedCurrentX) >= Self.minStepDistance else {
            cancel()
            return false
        }

        self.persona = persona
        self.facingLeft = chosenDir < 0
        self.startOriginX = clampedCurrentX
        self.targetOriginX = nextTargetX
        self.elapsed = 0
        self.phaseClock = 0
        self.gait = 0
        self.speed = 0
        // Gemini 步幅大跑得轻快，用 2 段往返 + 中间短暂张望让整体逛街稳稳达到 3.5 秒以上
        self.remainingLegs = (persona == .neko) ? 2 : 1
        self.phase = (persona == .dragon) ? .lifting : .moving
        _ = petScale
        return true
    }

    public mutating func step(
        currentOriginX: CGFloat,
        size: CGSize,
        bounds: CGRect,
        petScale: Double,
        dt rawDt: TimeInterval
    ) -> StepResult {
        guard phase != .idle else {
            return finishedResult(originX: currentOriginX)
        }

        let dt = CGFloat(max(0.001, min(0.08, rawDt)))
        elapsed += TimeInterval(dt)
        phaseClock += dt

        let minOriginX = bounds.minX
        let maxOriginX = max(minOriginX, bounds.maxX - size.width)
        let originX = max(minOriginX, min(maxOriginX, currentOriginX))
        let scale = min(size.width * 0.9 / 540, size.height * 0.9 / 620)
        let maxLift = Self.maxLift(for: petScale)
        let forward: CGFloat = facingLeft ? -1 : 1

        if elapsed >= Self.maxDuration && phase != .landing && phase != .turning {
            if persona == .dragon {
                enter(.landing)
            } else {
                enter(.turning)
            }
        }

        switch phase {
        case .idle:
            return finishedResult(originX: originX)

        case .lifting:
            let p = min(1, phaseClock / Self.gptLiftDuration)
            let lift = maxLift * 0.5 * p
            if phaseClock >= Self.gptLiftDuration {
                enter(.moving)
            }
            return StepResult(
                originX: originX,
                frameName: "open",
                facingLeft: facingLeft,
                offsetY: -lift,
                scaleX: 1,
                scaleY: 1,
                rotationDeg: 0,
                isFinished: false
            )

        case .midPause:
            // Gemini 两段逛街之间的短暂张望，随后折返
            if phaseClock >= Self.geminiPauseDuration {
                facingLeft.toggle()
                let returnX = startOriginX
                startOriginX = originX
                targetOriginX = max(minOriginX, min(maxOriginX, returnX))
                remainingLegs = max(1, remainingLegs - 1)
                enter(.moving)
            }
            return turningResult(originX: originX)

        case .moving:
            switch persona {
            case .neko:
                let frameStep = Self.geminiRate * dt * 30
                let moveDist = frameStep * Self.geminiStride * scale
                let remaining = (targetOriginX - originX) * forward
                if remaining <= moveDist {
                    let nextX = max(minOriginX, min(maxOriginX, targetOriginX))
                    if remainingLegs > 1 && elapsed < Self.maxDuration - 1.5 {
                        enter(.midPause)
                    } else {
                        enter(.turning)
                    }
                    return turningResult(originX: nextX)
                }
                gait += frameStep
                let nextX = max(minOriginX, min(maxOriginX, originX + forward * moveDist))
                let hitEdge = (nextX == minOriginX && facingLeft) || (nextX == maxOriginX && !facingLeft)
                if hitEdge {
                    if remainingLegs > 1 && elapsed < Self.maxDuration - 1.5 {
                        enter(.midPause)
                    } else {
                        enter(.turning)
                    }
                    return turningResult(originX: nextX)
                }
                let idx = Int(gait) % Self.geminiFrames
                return StepResult(
                    originX: nextX,
                    frameName: String(format: "run%02d", idx),
                    facingLeft: facingLeft,
                    offsetY: 0,
                    scaleX: 1,
                    scaleY: 1,
                    rotationDeg: facingLeft ? -2.5 : 2.5,
                    isFinished: false
                )

            case .lady:
                let prevGait = gait
                let frameStep = Self.claudeRate * dt * 30
                let moveDist = frameStep * Self.claudeStride * scale
                let remaining = (targetOriginX - originX) * forward
                let nextGait = prevGait + frameStep
                let crossedHalfCycle = floor(nextGait / Self.claudeStepFrames) > floor(prevGait / Self.claudeStepFrames)
                let nearTarget = remaining <= Self.claudeStepFrames * Self.claudeStride * scale * 0.65

                let unclampedX = originX + forward * min(max(0, remaining), moveDist)
                let nextX = max(minOriginX, min(maxOriginX, unclampedX))
                let hitEdge = (nextX == minOriginX && facingLeft) || (nextX == maxOriginX && !facingLeft)

                if hitEdge || (nearTarget && crossedHalfCycle && nextGait >= Self.claudeStepFrames) || remaining <= 1.5 {
                    gait = max(Self.claudeStepFrames, floor(nextGait / Self.claudeStepFrames) * Self.claudeStepFrames)
                    enter(.turning)
                    return turningResult(originX: nextX)
                }
                gait = nextGait
                let idx = Int(gait) % Self.claudeFrames
                return StepResult(
                    originX: nextX,
                    frameName: String(format: "walk%02d", idx),
                    facingLeft: facingLeft,
                    offsetY: 0,
                    scaleX: 1,
                    scaleY: 1,
                    rotationDeg: 0,
                    isFinished: false
                )

            case .dragon:
                gait += Self.gptFlapRate * dt * 30
                let remaining = (targetOriginX - originX) * forward
                let topSpeed = Self.gptCruisePixelSpeed * scale
                let brakeZone = max(36, size.width * 0.28)
                let desiredSpeed = remaining < brakeZone ? topSpeed * max(0.32, remaining / brakeZone) : topSpeed
                let accel = topSpeed * 4.0 * dt
                if speed < desiredSpeed {
                    speed = min(desiredSpeed, speed + accel)
                } else {
                    speed = max(desiredSpeed, speed - accel)
                }
                let moveDist = speed * dt
                let nextX = max(minOriginX, min(maxOriginX, originX + forward * min(max(0, remaining), moveDist)))
                let hitEdge = (nextX == minOriginX && facingLeft) || (nextX == maxOriginX && !facingLeft)
                if remaining <= max(2.0, moveDist) || hitEdge {
                    enter(.landing)
                    return StepResult(
                        originX: nextX,
                        frameName: "open",
                        facingLeft: facingLeft,
                        offsetY: -maxLift * 0.5,
                        scaleX: 1,
                        scaleY: 1,
                        rotationDeg: 0,
                        isFinished: false
                    )
                }
                let liftRatio = 0.5 + 0.5 * min(1, phaseClock / 0.24)
                let tiltRatio = min(1, speed / max(1, topSpeed))
                let idx = Int(gait) % Self.gptFrames
                return StepResult(
                    originX: nextX,
                    frameName: String(format: "glide%02d", idx),
                    facingLeft: facingLeft,
                    offsetY: -maxLift * liftRatio,
                    scaleX: 1,
                    scaleY: 1,
                    rotationDeg: Double((facingLeft ? -2.8 : 2.8) * tiltRatio),
                    isFinished: false
                )

            case .whale:
                let prevGait = gait
                let frameStep = Self.whaleRate * dt * 30
                let moveDist = frameStep * Self.whaleStride * scale
                let remaining = (targetOriginX - originX) * forward
                let nextGait = prevGait + frameStep
                let crossedHalfCycle = floor(nextGait / Self.whaleStepFrames) > floor(prevGait / Self.whaleStepFrames)
                let nearTarget = remaining <= Self.whaleStepFrames * Self.whaleStride * scale * 0.65

                let unclampedX = originX + forward * min(max(0, remaining), moveDist)
                let nextX = max(minOriginX, min(maxOriginX, unclampedX))
                let hitEdge = (nextX == minOriginX && facingLeft) || (nextX == maxOriginX && !facingLeft)

                if hitEdge || (nearTarget && crossedHalfCycle && nextGait >= Self.whaleStepFrames) || remaining <= 1.5 {
                    gait = max(Self.whaleStepFrames, floor(nextGait / Self.whaleStepFrames) * Self.whaleStepFrames)
                    enter(.turning)
                    return turningResult(originX: nextX)
                }
                gait = nextGait
                let idx = Int(gait) % Self.whaleFrames
                return StepResult(
                    originX: nextX,
                    frameName: String(format: "walk%02d", idx),
                    facingLeft: facingLeft,
                    offsetY: 0,
                    scaleX: 1,
                    scaleY: 1,
                    rotationDeg: 0,
                    isFinished: false
                )
            }

        case .landing:
            let p = min(1, phaseClock / Self.gptLandDuration)
            let lift = maxLift * 0.5 * (1 - p)
            if phaseClock >= Self.gptLandDuration {
                enter(.turning)
                return turningResult(originX: originX)
            }
            return StepResult(
                originX: originX,
                frameName: "open",
                facingLeft: facingLeft,
                offsetY: -lift,
                scaleX: 1,
                scaleY: 1,
                rotationDeg: 0,
                isFinished: false
            )

        case .turning:
            if phaseClock >= Self.turnDuration {
                cancel()
                return finishedResult(originX: originX)
            }
            return turningResult(originX: originX)
        }
    }

    private mutating func enter(_ next: Phase) {
        phase = next
        phaseClock = 0
    }

    private func turningResult(originX: CGFloat) -> StepResult {
        StepResult(
            originX: originX,
            frameName: "front",
            facingLeft: false,
            offsetY: 0,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            isFinished: false
        )
    }

    private func finishedResult(originX: CGFloat) -> StepResult {
        StepResult(
            originX: originX,
            frameName: nil,
            facingLeft: false,
            offsetY: 0,
            scaleX: 1,
            scaleY: 1,
            rotationDeg: 0,
            isFinished: true
        )
    }
}
