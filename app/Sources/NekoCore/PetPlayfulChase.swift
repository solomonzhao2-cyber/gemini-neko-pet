import CoreGraphics
import Foundation

/// 羽毛逗猫棒：手柄跟着鼠标但有最高速度，羽毛挂在绳子上慢半拍地摆
public struct FeatherToy: Sendable, Equatable {
    public static let stringLength: CGFloat = 62
    public static let maxHandSpeed: CGFloat = 1300
    static let gravity: CGFloat = 1500

    public private(set) var hand: CGPoint
    /// 绳子末端，羽毛从这里往下垂
    public private(set) var tip: CGPoint
    private var velocity: CGVector = .zero

    public init(at mouse: CGPoint) {
        hand = mouse
        tip = CGPoint(x: mouse.x, y: mouse.y - Self.stringLength)
    }

    /// 羽毛中间的位置，追和抓都认这一点
    public var target: CGPoint {
        CGPoint(x: tip.x + (tip.x - hand.x) * 0.4, y: tip.y + (tip.y - hand.y) * 0.4)
    }

    /// 绳子偏离竖直方向的角度（弧度，羽毛甩向右为正）
    public var swing: CGFloat { atan2(tip.x - hand.x, max(0.001, hand.y - tip.y)) }

    /// 换算到画布坐标
    public func offsetBy(dx: CGFloat, dy: CGFloat) -> FeatherToy {
        var copy = self
        copy.hand = CGPoint(x: hand.x + dx, y: hand.y + dy)
        copy.tip = CGPoint(x: tip.x + dx, y: tip.y + dy)
        return copy
    }

    /// 被指尖点了一下，荡开
    public mutating func push(_ impulse: CGVector) {
        velocity.dx += impulse.dx
        velocity.dy += impulse.dy
    }

    public mutating func step(mouse: CGPoint, dt: TimeInterval) {
        let dt = CGFloat(max(0.001, min(0.08, dt)))
        let dx = mouse.x - hand.x, dy = mouse.y - hand.y
        let distance = hypot(dx, dy)
        let k = distance > 0 ? min(1, Self.maxHandSpeed * dt / distance) : 0
        let from = hand
        let subSteps = 4
        let h = dt / CGFloat(subSteps)
        for i in 1...subSteps {
            let u = k * CGFloat(i) / CGFloat(subSteps)
            hand = CGPoint(x: from.x + dx * u, y: from.y + dy * u)
            velocity.dy -= Self.gravity * h
            let damping = pow(CGFloat(0.12), h)
            velocity.dx *= damping
            velocity.dy *= damping
            let old = tip
            var next = CGPoint(x: tip.x + velocity.dx * h, y: tip.y + velocity.dy * h)
            let ex = next.x - hand.x, ey = next.y - hand.y
            let length = max(0.001, hypot(ex, ey))
            if length > Self.stringLength {
                next = CGPoint(x: hand.x + ex / length * Self.stringLength, y: hand.y + ey / length * Self.stringLength)
            }
            velocity = CGVector(dx: (next.x - old.x) / h, dy: (next.y - old.y) / h)
            tip = next
        }
    }
}

/// 有专门画过全套动作的角色怎么追玩具；每人性格不同，各走各的状态机
public protocol ToyChase: Sendable {
    var facingLeft: Bool { get }
    /// 离地多高（点）
    var lift: CGFloat { get }
    /// 正在半空，来了提醒也要先落完
    var isAirborne: Bool { get }
    /// 羽毛已经在她手里，外面那根要藏起来
    var isHolding: Bool { get }
    /// 现在该显示哪张图（不含扩展名）
    var frameName: String { get }
    /// 竖着压扁（<1）或拉长（>1）
    var stretch: CGFloat { get }
    /// 身体前倾（度，朝前为正）
    var lean: Double { get }
    /// 这一帧碰到羽毛的力道，没碰就是 nil
    var featherPush: CGVector? { get }
    mutating func rest()
    mutating func step(ground: CGPoint, toy: CGPoint, size: CGSize, bounds: CGRect, scale: CGFloat, canJump: Bool, dt: TimeInterval) -> CGPoint
}

extension ToyChase {
    public var isAirborne: Bool { lift > 1 }
}

extension PersonaVoice {
    /// 专用追玩具状态机；暂无追玩具序列图的角色返回 nil，统一退回 `ChibiHopChase`
    public func makeToyChase() -> (any ToyChase)? {
        switch self {
        case .neko: return PetPlayfulChase()
        case .lady: return PetStrollChase()
        case .dragon: return PetGlideChase()
        case .whale: return nil
        }
    }
}

/// Gemini 怎么追玩具：看 → 双手小跳去接 → 准备 → 跑 → 刹车转身 → 跳起接住 → 举起来。
/// 只在地面上追，不会跟着鼠标飞；素材在 `neko_v2/<角色>/chase/`。
public struct PetPlayfulChase: ToyChase {
    public enum Phase: Sendable, Equatable {
        case dropping, watching, ready, running, braking, turning, jumping, landing, caught
    }

    /// 玩具离多远才起身去追（桌宠宽度的倍数）
    static let startDistance: CGFloat = 0.80
    /// 跑到多近就起跳
    static let jumpDistance: CGFloat = 0.62
    static let readyTime: CGFloat = 0.42
    static let crouchTime: CGFloat = 0.12
    static let airTime: CGFloat = 0.50
    static let landTime: CGFloat = 0.18
    static let brakeTime: CGFloat = 0.24
    static let turnTime: CGFloat = 0.16
    /// 落地抱稳、抬手、举起来，一共多久
    static let holdTime: CGFloat = 0.65
    static let raiseTime: CGFloat = 0.13
    static let caughtTime: CGFloat = 3.0
    static let hopInterval: CGFloat = 1.5
    static let maxVainHops = 3
    /// 刚转过身，至少看这么久才肯为了近处的玩具再转
    static let turnCooldown: CGFloat = 0.7
    /// 素材像素：每帧步幅、空中手的位置（相对脚底中心）
    static let stride: CGFloat = 40.7
    static let paw = CGPoint(x: 178, y: 369)
    static let catchRadius: CGFloat = 92

    public private(set) var phase: Phase = .watching
    public private(set) var facingLeft = false
    /// 离地多高（点）
    public private(set) var lift: CGFloat = 0
    private var clock: CGFloat = 0
    private var gait: CGFloat = 0
    private var coast: CGFloat = 0
    private var fallSpeed: CGFloat = 0
    private var jumpLift: CGFloat = 0
    private var jumpSpeed: CGFloat = 0
    private var vainHops = 0
    private var hopTarget: CGPoint = .zero
    private var jumpIsHigh = false
    /// 接住那一下还在空中，先落完再抱
    private var grabbedInAir = false
    private var watchClock: CGFloat = 0
    private var sinceTurn: CGFloat = 1

    public init() {}

    private var forward: CGFloat { facingLeft ? -1 : 1 }

    /// 羽毛已经在她手里，外面那根要藏起来
    public var isHolding: Bool { phase == .caught }

    /// 现在该显示哪张图（不含扩展名）
    public var frameName: String {
        switch phase {
        case .dropping: return "fall"
        case .watching: return watchClock.truncatingRemainder(dividingBy: 3.4) > 3.28 ? "stand_blink" : "stand"
        case .ready: return clock < 0.10 ? "half" : "ready"
        case .running: return String(format: "run%02d", Int(gait) % 20)
        case .braking: return "brake"
        case .turning: return clock < Self.turnTime * 0.75 ? "front" : "ready"
        case .jumping:
            guard clock >= Self.crouchTime else { return "half" }
            let k = (clock - Self.crouchTime) / Self.airTime
            return k < 0.16 ? "up" : k < 0.68 ? (jumpIsHigh ? "leap_high" : "leap") : "fall"
        case .landing: return clock < Self.landTime * 0.8 ? "half" : "stand"
        case .caught:
            if grabbedInAir { return "grab" }
            if clock < 0.12 { return "land" }
            if clock < Self.holdTime { return "hold" }
            if clock < Self.holdTime + Self.raiseTime { return "raise" }
            return (1.75..<1.87).contains(clock) ? "proud_blink" : "proud"
        }
    }

    public var featherPush: CGVector? { nil }

    /// 竖着压扁（<1）或拉长（>1）
    public var stretch: CGFloat {
        func bump(_ t: CGFloat, _ c: CGFloat, _ w: CGFloat) -> CGFloat { exp(-((t - c) / w) * ((t - c) / w)) }
        switch phase {
        case .watching: return 1 + 0.008 * sin(watchClock * 3.2)
        case .ready: return 1 - 0.04 * min(1, clock / Self.readyTime)
        case .braking: return 1 - 0.04 * bump(clock, 0.08, 0.06)
        case .jumping:
            if clock < Self.crouchTime { return 1 - 0.055 * sin(.pi / 2 * clock / Self.crouchTime) }
            return 1 + 0.04 * bump((clock - Self.crouchTime) / Self.airTime, 0.1, 0.15)
        case .landing: return 1 - 0.065 * bump(clock, 0.06, 0.055)
        case .caught where !grabbedInAir: return 1 - 0.08 * exp(-clock * 8) * cos(clock * 15)
        default: return 1
        }
    }

    /// 身体前倾（度，朝前为正）
    public var lean: Double {
        switch phase {
        case .ready: return Double(2 * min(1, clock / 0.25))
        case .running: return Double(1 + 4 * min(1, clock / 0.2))
        case .braking: return Double(-5 * (1 - min(1, clock / Self.brakeTime)))
        case .jumping where clock >= Self.crouchTime && jumpSpeed != 0:
            return Double(-3 + 7 * (clock - Self.crouchTime) / Self.airTime)
        default: return 0
        }
    }

    /// 抱着毛线球玩去了：没做完的跑和刹车作废，回来从站着看开始
    public mutating func rest() {
        lift = 0
        enter(.watching)
    }

    private mutating func enter(_ next: Phase) {
        phase = next
        clock = 0
        if next == .watching { watchClock = 0 }
    }

    /// - Parameters:
    ///   - ground: 桌宠窗口左下角（不含跳起来的高度）
    ///   - toy: 玩具中心（屏幕坐标）
    ///   - scale: 素材 1 像素等于屏幕几个点
    ///   - canJump: 毛线球在地上，跑过去就行，不用跳
    /// - Returns: 新的窗口左下角（不含跳起来的高度）
    public mutating func step(ground: CGPoint, toy: CGPoint, size: CGSize, bounds: CGRect, scale: CGFloat, canJump: Bool, dt: TimeInterval) -> CGPoint {
        let dt = CGFloat(max(0.001, min(0.08, dt)))
        let floor = bounds.minY
        let minX = bounds.minX
        let maxX = max(minX, bounds.maxX - size.width)
        var origin = ground
        clock += dt
        watchClock += dt
        sinceTurn += dt

        // 不管原来在桌面哪儿，先落到地上再玩
        if phase != .dropping, origin.y > floor + 2, lift == 0 { enter(.dropping); fallSpeed = 0 }
        if phase == .dropping {
            fallSpeed += 2600 * dt
            origin.y = max(floor, origin.y - fallSpeed * dt)
            if origin.y <= floor { enter(.landing) }
            return origin
        }
        origin.y = floor

        let dx = toy.x - (origin.x + size.width / 2)
        let gap = abs(dx)
        let ahead = dx * forward
        let near = canJump ? size.width * Self.jumpDistance : 34
        let start = canJump ? size.width * Self.startDistance : 52
        let pawHeight = Self.paw.y * scale
        let maxLift = size.height * 0.42
        let isReachable = canJump && toy.y - floor <= pawHeight + maxLift + Self.catchRadius * scale * 0.6

        switch phase {
        case .dropping: break
        case .watching:
            if gap > start {
                if ahead < 0 { enter(.turning) } else if clock > 0.12 { enter(.ready) }
            } else if ahead < -size.width * 0.12 {
                if sinceTurn > Self.turnCooldown { enter(.turning) }
            } else if canJump {
                if hypot(toy.x - hopTarget.x, toy.y - hopTarget.y) > 90 { vainHops = 0 }
                if clock > (isReachable ? 0.55 : Self.hopInterval), vainHops < Self.maxVainHops {
                    beginJump(toy: toy, dx: dx, floor: floor, pawHeight: pawHeight, maxLift: maxLift, scale: scale)
                }
            }
        case .ready:
            if clock >= Self.readyTime { enter(gap > start * 0.8 ? .running : .watching) }
        case .running:
            let frames = dt * 30
            let rate = 0.52 + 0.28 * min(1, clock / 0.35)
            gait = (gait + rate * frames).truncatingRemainder(dividingBy: 20)
            let speed = Self.stride * scale * rate * 30
            origin.x += forward * speed * dt
            coast = speed
            let isAtWall = (origin.x <= minX && facingLeft) || (origin.x >= maxX && !facingLeft)
            if ahead < -size.width * 0.15 || isAtWall {
                enter(.braking)
            } else if ahead < near {
                if canJump, isReachable {
                    beginJump(toy: toy, dx: dx, floor: floor, pawHeight: pawHeight, maxLift: maxLift, scale: scale)
                } else {
                    enter(.braking)
                }
            }
        case .braking:
            coast *= pow(CGFloat(0.0005), dt)
            origin.x += forward * (canJump ? coast * 0.5 : 0) * dt
            if clock >= Self.brakeTime { enter(ahead < 0 ? .turning : .watching) }
        case .turning:
            // 先转到正面，再翻到另一边
            if clock - dt < Self.turnTime * 0.375, clock >= Self.turnTime * 0.375 { facingLeft = dx < 0; sinceTurn = 0 }
            if clock >= Self.turnTime { enter(gap > start ? .ready : .watching) }
        case .jumping:
            let k = (clock - Self.crouchTime) / Self.airTime
            guard k >= 0 else { break }
            lift = max(0, jumpLift * 4 * k * (1 - k))
            origin.x += forward * jumpSpeed * dt
            let hand = CGPoint(x: origin.x + size.width / 2 + forward * Self.paw.x * scale, y: floor + lift + pawHeight)
            // 手在身前，羽毛在头顶到手之间都算够得着
            let ahead = (toy.x - origin.x - size.width / 2) * forward
            let reach = Self.paw.x * scale
            let missX = ahead - min(reach, max(reach * 0.35, ahead))
            if canJump, k > 0.28, k < 0.85, hypot(missX, hand.y - toy.y) < Self.catchRadius * scale {
                enter(.caught)
                grabbedInAir = true
                fallSpeed = 0
                vainHops = 0
            } else if k >= 1 {
                lift = 0
                vainHops += 1
                enter(.landing)
            }
        case .landing:
            if clock >= Self.landTime { enter(.watching) }
        case .caught:
            if grabbedInAir {
                fallSpeed += 1900 * dt
                lift = max(0, lift - fallSpeed * dt)
                if lift == 0 { grabbedInAir = false; clock = 0 }
            } else if clock >= Self.caughtTime {
                enter(.watching)
            }
        }
        origin.x = min(maxX, max(minX, origin.x))
        return origin
    }

    private mutating func beginJump(toy: CGPoint, dx: CGFloat, floor: CGFloat, pawHeight: CGFloat, maxLift: CGFloat, scale: CGFloat) {
        hopTarget = toy
        let wanted = toy.y - floor - pawHeight
        jumpLift = min(maxLift, max(26 * scale * 2, wanted))
        jumpIsHigh = vainHops % 2 == 1
        // 跳到最高点时手正好到羽毛那儿；够不着的就原地跳
        let reach = dx * forward - Self.paw.x * scale
        jumpSpeed = max(-40, min(420, reach / (Self.airTime * 0.5)))
        if wanted > maxLift + Self.catchRadius * scale * 0.6 { jumpSpeed = 0 }
        enter(.jumping)
    }
}
