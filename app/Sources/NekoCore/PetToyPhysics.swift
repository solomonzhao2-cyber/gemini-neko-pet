import CoreGraphics
import Foundation

/// 逗猫棒判定用的常量
public enum PetLaserPlayEngine {
    /// 鼠标对准她身上这个高度算扑中
    public static let catchPointHeightRatio: CGFloat = 0.42
}

/// 2D 模式追玩具：蹲下蓄力 → 跃出去 → 落地缓一下，再来一次。只算数，不碰窗口
public struct ChibiHopChase: Sendable {
    public enum Pose: Sendable, Equatable {
        /// 蹲着盯住玩具
        case ready
        /// 在空中
        case leap
    }

    /// 超过这个距离才动身，走到更近的距离才停，免得来回抖
    public static let startDistance: CGFloat = 60
    public static let stopDistance: CGFloat = 28
    static let crouchTime: CGFloat = 0.20
    static let airTime: CGFloat = 0.42
    static let landTime: CGFloat = 0.12
    static let maxLeap: CGFloat = 170

    public private(set) var isMoving = false
    public private(set) var facingLeft = false
    private var clock: CGFloat = 0
    /// 这一跳从哪儿到哪儿；nil 表示还没起跳
    private var leapFrom: CGPoint?
    private var leapTo: CGPoint = .zero
    private var idleClock: CGFloat = 0

    public init() {}

    private var air: CGFloat? {
        guard leapFrom != nil, clock >= Self.crouchTime, clock < Self.crouchTime + Self.airTime else { return nil }
        return (clock - Self.crouchTime) / Self.airTime
    }

    public var pose: Pose { air == nil ? .ready : .leap }

    /// 这一刻离地多高，跳得越远越高
    public var lift: CGFloat {
        guard let air, let from = leapFrom else { return 0 }
        let reach = min(1, hypot(leapTo.x - from.x, leapTo.y - from.y) / Self.maxLeap)
        return sin(air * .pi) * (14 + 26 * reach)
    }

    /// 蓄力和落地时压扁，起跳时拉长；x、y 反着变，看着体积不变
    public var stretch: CGFloat {
        if let air { return 1 + 0.07 * cos(air * .pi / 2) }
        guard isMoving else { return 1 + 0.010 * sin(idleClock * 4) }
        if leapFrom != nil, clock >= Self.crouchTime + Self.airTime {
            let k = (clock - Self.crouchTime - Self.airTime) / Self.landTime
            return 1 - 0.10 * sin(min(1, k) * .pi)
        }
        return 1 - 0.08 * sin(min(1, clock / Self.crouchTime) * .pi * 0.75)
    }

    /// 顺着弧线抬头、低头（度，朝前为正）；停着时偶尔扭两下
    public var tilt: Double {
        if let air { return Double(-9 + 17 * air) }
        guard !isMoving else { return 0 }
        return idleClock.truncatingRemainder(dividingBy: 2.4) < 0.6 ? 1.6 * sin(Double(idleClock) * 26) : 0
    }

    /// - Returns: 桌宠脚下的新位置（不含跳起来的高度）
    public mutating func step(origin: CGPoint, desired: CGPoint, size: CGSize, bounds: CGRect, dt: TimeInterval) -> CGPoint {
        let dt = CGFloat(max(0.001, min(0.08, dt)))
        let goal = CGPoint(
            x: max(bounds.minX, min(max(bounds.minX, bounds.maxX - size.width), desired.x)),
            y: max(bounds.minY, min(max(bounds.minY, bounds.maxY - size.height), desired.y))
        )
        let dx = goal.x - origin.x
        let dy = goal.y - origin.y
        let distance = hypot(dx, dy)
        idleClock += dt

        if leapFrom == nil {
            isMoving = distance > (isMoving ? Self.stopDistance : Self.startDistance)
            if abs(desired.x - origin.x) > 10 { facingLeft = desired.x < origin.x }
            guard isMoving else { clock = 0; return origin }
        }
        clock += dt
        guard clock >= Self.crouchTime else { return origin }
        if leapFrom == nil {
            let reach = min(distance, Self.maxLeap)
            leapFrom = origin
            leapTo = distance > 0 ? CGPoint(x: origin.x + dx / distance * reach, y: origin.y + dy / distance * reach) : origin
        }
        guard let from = leapFrom else { return origin }
        let k = min(1, (clock - Self.crouchTime) / Self.airTime)
        if clock >= Self.crouchTime + Self.airTime + Self.landTime {
            clock = 0
            leapFrom = nil
        }
        return CGPoint(x: from.x + (leapTo.x - from.x) * k, y: from.y + (leapTo.y - from.y) * k)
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
    /// 你刚拿起球时先让一让，不然她身边的球永远拿不走
    public static let pickUpGraceSeconds: TimeInterval = 0.6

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

    /// 她现在能不能抱到球；球捏在你手里也算，举在她身前（脚到头顶）就能抢走
    public static func canCatch(state: YarnBallState, petFrame: CGRect) -> Bool {
        guard state.swatCooldownRemaining <= 0 else { return false }
        let dx = abs(state.position.x - petFrame.midX)
        if state.isGrabbedByUser {
            return dx < max(60, petFrame.width * 0.5)
                && state.position.y > petFrame.minY - radius && state.position.y < petFrame.maxY
        }
        return dx < 60 && abs(state.position.y - (petFrame.minY + 46)) < 88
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
