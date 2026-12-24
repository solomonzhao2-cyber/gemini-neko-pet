import CoreGraphics
import Foundation

/// 逗猫棒地面猫式潜行扑击单步指令（彻底杜绝高悬目标诱发原地垂直火箭起飞）
public enum PetLaserPlayAction: Sendable, Equatable {
    /// 地面向目标移动（区分慢步/小跑/伏低潜行）
    case moveGround(gait: PetGroundGait, targetOriginX: CGFloat, facingLeft: Bool, actualSpeed: Double)
    /// 原地伏低蓄力紧盯高悬目标（猫系潜行态）
    case crouchStalk(facingLeft: Bool)
    /// 目标降入合理扑击高度内，请求带前摇的斜向前扑
    case requestPounce(horizontalDelta: CGFloat, desiredRise: CGFloat)
    /// 目标已贴身且位于低处，原地待命
    case holdIdle(facingLeft: Bool)
}

/// 逗猫棒猫式潜行扑击纯逻辑决策器
public enum PetLaserPlayEngine {
    public static let catchPointHeightRatio: CGFloat = 0.42
    public static let pounceMinHeightDelta: CGFloat = 44.0
    public static let pounceMaxHorizontalReach: CGFloat = 210.0

    public static func evaluate(
        petFrame: CGRect,
        target: CGPoint,
        visibleFrame: CGRect,
        edgeMargin: CGFloat,
        feel: PetLocomotionFeelConfig,
        pounceCooldownRemaining: TimeInterval,
        dt: TimeInterval
    ) -> PetLaserPlayAction {
        let clampedDt = CGFloat(max(0.001, min(0.08, dt)))
        let minX = visibleFrame.minX + edgeMargin
        let maxX = max(minX, visibleFrame.maxX - petFrame.width - edgeMargin)

        let dx = target.x - petFrame.midX
        let catchY = petFrame.minY + petFrame.height * catchPointHeightRatio
        let dy = target.y - catchY
        let absDx = abs(dx)
        let facingLeft = dx < 0
        let maxPounceRise = CGFloat(feel.maxPounceHeight)

        // 1. 仅当目标处于合理扑击高度区间（44pt...maxPounceHeight）且水平进入斜扑距离、冷却就绪时，申请带前摇前扑
        if pounceCooldownRemaining <= 0.0,
           dy > pounceMinHeightDelta,
           dy <= maxPounceRise,
           absDx >= 14.0,
           absDx <= pounceMaxHorizontalReach {
            return .requestPounce(horizontalDelta: dx * 0.88, desiredRise: dy + 18.0)
        }

        // 2. 目标高悬超出合理扑击高度：绝不起跳！地面潜行跟进并在下方伏低紧盯
        if dy > maxPounceRise {
            if absDx > 24.0 {
                let dir: CGFloat = dx >= 0 ? 1.0 : -1.0
                let gait: PetGroundGait = absDx > 160.0 ? .walk : .crouchWalk
                let speed = CGFloat(gait == .walk ? feel.walkSpeed : feel.crouchWalkSpeed)
                let stepX = dir * min(absDx - 16.0, speed * clampedDt)
                let nextX = max(minX, min(maxX, petFrame.minX + stepX))
                let actualSpeed = Double(abs(nextX - petFrame.minX) / max(0.001, clampedDt))
                return .moveGround(gait: gait, targetOriginX: nextX, facingLeft: facingLeft, actualSpeed: actualSpeed)
            }
            return .crouchStalk(facingLeft: facingLeft)
        }

        // 3. 目标处于中低高度：远距离小跑、近距离轻步逼近；若高度略高但在冷却中则伏低蓄力等待下一扑
        if absDx > 20.0 {
            let dir: CGFloat = dx >= 0 ? 1.0 : -1.0
            let useJog = absDx > 105.0
            let gait: PetGroundGait = useJog ? .jog : .walk
            let speed = CGFloat(useJog ? feel.jogSpeed : feel.walkSpeed)
            let stepX = dir * min(absDx - 12.0, speed * clampedDt)
            let nextX = max(minX, min(maxX, petFrame.minX + stepX))
            let actualSpeed = Double(abs(nextX - petFrame.minX) / max(0.001, clampedDt))
            return .moveGround(gait: gait, targetOriginX: nextX, facingLeft: facingLeft, actualSpeed: actualSpeed)
        }

        if dy > pounceMinHeightDelta {
            return .crouchStalk(facingLeft: facingLeft)
        }
        return .holdIdle(facingLeft: facingLeft)
    }
}

/// 真实物理毛线球状态（守恒滚动阻尼、可鼠标拖拽甩出、支持猫娘伸爪拍飞）
public struct YarnBallState: Sendable, Equatable {
    public var position: CGPoint
    public var velocity: CGVector
    public var rotationRad: CGFloat
    public var isGrabbedByUser: Bool
    public var swatCooldownRemaining: TimeInterval

    public init(
        position: CGPoint,
        velocity: CGVector = .zero,
        rotationRad: CGFloat = 0.0,
        isGrabbedByUser: Bool = false,
        swatCooldownRemaining: TimeInterval = 0.0
    ) {
        self.position = position
        self.velocity = velocity
        self.rotationRad = rotationRad
        self.isGrabbedByUser = isGrabbedByUser
        self.swatCooldownRemaining = swatCooldownRemaining
    }

    /// 球体是否已几乎完全滚停在地面上
    public var isSettled: Bool {
        !isGrabbedByUser && abs(velocity.dx) < 0.01 && abs(velocity.dy) < 0.01
    }
}

/// 真实物理毛线球模拟器（纯函数，无低速随机抽风加速）
public enum YarnBallPhysics {
    public static let radius: CGFloat = 18.0
    public static let gravity: CGFloat = 1280.0
    public static let wallRestitution: CGFloat = 0.78
    public static let floorRestitution: CGFloat = 0.64
    public static let ceilingRestitution: CGFloat = 0.65
    public static let rollingFrictionPer30Hz: CGFloat = 0.955
    public static let airDragPer30Hz: CGFloat = 0.994
    public static let stopSpeedThreshold: CGFloat = 6.5
    public static let swatCooldownSeconds: TimeInterval = 1.35

    /// 推进单帧真实物理（重力、墙地回弹、滚动摩擦直至完全静止）
    public static func step(
        state: YarnBallState,
        visibleFrame: CGRect,
        floorOffset: CGFloat = 24.0,
        dt: TimeInterval
    ) -> YarnBallState {
        var next = state
        let clampedDt = CGFloat(max(0.001, min(0.08, dt)))
        next.swatCooldownRemaining = max(0.0, next.swatCooldownRemaining - Double(clampedDt))

        let floorY = visibleFrame.minY + floorOffset + radius
        let minX = visibleFrame.minX + 16.0 + radius
        let maxX = max(minX, visibleFrame.maxX - 16.0 - radius)
        let maxY = max(floorY, visibleFrame.maxY - 16.0 - radius)

        if next.isGrabbedByUser {
            next.position.x = max(minX, min(maxX, next.position.x))
            next.position.y = max(floorY, min(maxY, next.position.y))
            return next
        }

        let onFloorBefore = next.position.y <= floorY + 0.5 && abs(next.velocity.dy) < 0.5
        if !onFloorBefore {
            next.velocity.dy -= gravity * clampedDt
            next.velocity.dx *= pow(airDragPer30Hz, clampedDt * 30.0)
        }

        next.position.x += next.velocity.dx * clampedDt
        next.position.y += next.velocity.dy * clampedDt
        next.rotationRad -= (next.velocity.dx * clampedDt) / max(1.0, radius)

        if next.position.x <= minX {
            next.position.x = minX
            next.velocity.dx = abs(next.velocity.dx) * wallRestitution
        } else if next.position.x >= maxX {
            next.position.x = maxX
            next.velocity.dx = -abs(next.velocity.dx) * wallRestitution
        }

        if next.position.y >= maxY {
            next.position.y = maxY
            next.velocity.dy = -abs(next.velocity.dy) * ceilingRestitution
        }

        if next.position.y <= floorY {
            next.position.y = floorY
            if abs(next.velocity.dy) > 75.0 {
                next.velocity.dy = abs(next.velocity.dy) * floorRestitution
            } else {
                next.velocity.dy = 0.0
            }
            // 真实滚动摩擦衰减直至完全停稳，绝不做违背物理的随机抽风加速
            next.velocity.dx *= pow(rollingFrictionPer30Hz, clampedDt * 30.0)
            if abs(next.velocity.dx) < stopSpeedThreshold {
                next.velocity.dx = 0.0
            }
        }

        return next
    }

    /// 猫娘跑近球旁停步伸爪拍飞毛线球（带冷却防鬼畜连拍）
    public static func applyPawSwat(
        state: YarnBallState,
        petCenterX: CGFloat,
        visibleFrame: CGRect,
        randomFactor: Double = 0.5
    ) -> (state: YarnBallState, didSwat: Bool, facingLeft: Bool) {
        let facingLeft = state.position.x < petCenterX
        guard !state.isGrabbedByUser, state.swatCooldownRemaining <= 0.0 else {
            return (state, false, facingLeft)
        }
        var next = state
        // 默认顺着球所在一侧向外拍飞；若已紧贴屏幕边缘则向屏幕内侧拍回
        var dir: CGFloat = (state.position.x >= petCenterX) ? 1.0 : -1.0
        if state.position.x < visibleFrame.minX + 120.0 {
            dir = 1.0
        } else if state.position.x > visibleFrame.maxX - 120.0 {
            dir = -1.0
        }
        let rf = CGFloat(max(0.0, min(1.0, randomFactor)))
        next.velocity.dx = dir * (250.0 + rf * 150.0)
        next.velocity.dy = 310.0 + rf * 140.0
        next.swatCooldownRemaining = swatCooldownSeconds
        return (next, true, dir < 0)
    }
}
