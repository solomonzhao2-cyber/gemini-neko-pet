import CoreGraphics
import Foundation

/// GPT 怎么追玩具：展翅离地一点点 → 贴着地面滑过去 → 收翅落地 → 摊开双手等羽毛落进掌心 → 捧着浅笑。
/// 不扑不抢，够不着就站着看；素材在 `neko_v2/gpt/chase/`。
public struct PetGlideChase: ToyChase {
    public enum Phase: Sendable, Equatable {
        case dropping, watching, lifting, gliding, turning, landing, receiving, settling, caught
    }

    /// 翅膀扇一圈多少帧
    static let flapFrames: CGFloat = 20
    /// 素材像素：离地高度、掌心上方羽毛的位置（相对脚底中心）、够得着的范围
    static let hover: CGFloat = 26
    static let palm = CGPoint(x: 75, y: 268)
    static let reachRadius: CGFloat = 120
    /// 素材像素每秒
    static let topSpeed: CGFloat = 1050
    static let liftTime: CGFloat = 0.22
    static let turnTime: CGFloat = 0.40
    static let landTime: CGFloat = 0.24
    static let receiveTime: CGFloat = 0.55
    static let settleTime: CGFloat = 0.40
    static let caughtTime: CGFloat = 3.2
    static let restTime: CGFloat = 1.2
    static let turnCooldown: CGFloat = 0.8

    public private(set) var phase: Phase = .watching
    public private(set) var facingLeft = false
    public private(set) var lift: CGFloat = 0
    private var clock: CGFloat = 0
    private var watchClock: CGFloat = 0
    private var flap: CGFloat = 0
    private var speed: CGFloat = 0
    private var fallSpeed: CGFloat = 0
    private var sinceTurn: CGFloat = 1
    private var rested: CGFloat = 0.8

    public init() {}

    private var forward: CGFloat { facingLeft ? -1 : 1 }

    public var isHolding: Bool { phase == .settling || phase == .caught }
    /// 只离地一点点，来提醒时可以原地停住，不用先落完
    public var isAirborne: Bool { false }
    public var featherPush: CGVector? { nil }

    public var frameName: String {
        switch phase {
        case .dropping, .lifting, .landing: return "open"
        case .watching: return watchClock.truncatingRemainder(dividingBy: 4.2) > 4.05 ? "side_blink" : "side"
        case .gliding: return String(format: "glide%02d", Int(flap) % Int(Self.flapFrames))
        case .turning: return "front"
        case .receiving: return "reach"
        case .settling: return "settle\(min(3, Int(clock / Self.settleTime * 4)))"
        case .caught: return (1.2..<1.35).contains(clock) ? "hold_blink" : "hold"
        }
    }

    public var stretch: CGFloat {
        switch phase {
        case .watching, .receiving, .caught: return 1 + 0.006 * sin(watchClock * 2.1)
        default: return 1
        }
    }

    public var lean: Double { phase == .gliding ? Double(min(1, abs(speed) / Self.topSpeed) * 4) : 0 }

    public mutating func rest() {
        lift = 0
        speed = 0
        enter(.watching)
    }

    private mutating func enter(_ next: Phase) {
        phase = next
        clock = 0
        if next == .watching { watchClock = 0; lift = 0; speed = 0 }
    }

    /// 参数含义同 `PetPlayfulChase.step`；`canJump` 为假表示毛线球在地上，滑到跟前就停
    public mutating func step(ground: CGPoint, toy: CGPoint, size: CGSize, bounds: CGRect, scale: CGFloat, canJump: Bool, dt: TimeInterval) -> CGPoint {
        let dt = CGFloat(max(0.001, min(0.08, dt)))
        let floor = bounds.minY
        let minX = bounds.minX
        let maxX = max(minX, bounds.maxX - size.width)
        var origin = ground
        clock += dt
        watchClock += dt
        sinceTurn += dt
        rested += dt

        // 不管原来在桌面哪儿，先张着翅膀飘到地上再玩
        if phase != .dropping, origin.y > floor + 2 { lift = 0; enter(.dropping); fallSpeed = 0 }
        if phase == .dropping {
            fallSpeed = min(460, fallSpeed + 1100 * dt)
            origin.y = max(floor, origin.y - fallSpeed * dt)
            if origin.y <= floor { enter(.watching) }
            return origin
        }
        origin.y = floor

        let dx = toy.x - (origin.x + size.width / 2)
        let ahead = dx * forward
        let reach = canJump ? Self.palm.x * scale : 0
        let remaining = ahead - reach
        let room = facingLeft ? origin.x - minX : maxX - origin.x
        let isBehind = ahead < -size.width * 0.12
        let miss = hypot(ahead - min(reach * 1.4, max(reach * 0.3, ahead)), toy.y - floor - Self.palm.y * scale)
        let canReach = canJump && ahead > 0 && miss < Self.reachRadius * scale
        let height = Self.hover * scale

        switch phase {
        case .dropping: break
        case .watching:
            if clock > 0.3 {
                if canReach, rested > Self.restTime {
                    enter(.receiving)
                } else if isBehind ? sinceTurn > Self.turnCooldown : (remaining > size.width * 0.22 && room > 6) {
                    enter(.lifting)
                }
            }
        case .lifting:
            lift = height * 0.5 * min(1, clock / Self.liftTime)
            if clock >= Self.liftTime { flap = 0; enter(isBehind ? .turning : .gliding) }
        case .gliding:
            flap = (flap + dt * 30).truncatingRemainder(dividingBy: Self.flapFrames)
            lift += (height - lift) * min(1, dt * 5)
            // 越近越慢，起步也慢慢来
            let wanted = min(Self.topSpeed, max(90, remaining / scale * 2.4))
            speed += (wanted - speed) * min(1, dt * 4.5)
            if isBehind {
                enter(.turning)
            } else if remaining <= 5 || room <= 1 {
                enter(.landing)
            } else {
                origin.x += forward * min(remaining, speed * scale * dt)
            }
        case .turning:
            // 悬在空中转到正面，再翻到另一边；没滑完的余速慢慢收掉
            lift += (height - lift) * min(1, dt * 5)
            if clock - dt < Self.turnTime * 0.5 {
                speed *= pow(CGFloat(0.002), dt)
                origin.x += forward * speed * scale * dt
                if clock >= Self.turnTime * 0.5 { facingLeft = dx < 0; sinceTurn = 0; speed = 0 }
            }
            if clock >= Self.turnTime { flap = 0; enter(remaining > 5 ? .gliding : .landing) }
        case .landing:
            lift = max(0, lift - height * dt / Self.landTime)
            if clock >= Self.landTime, lift <= 0 { enter(.watching) }
        case .receiving:
            if clock >= Self.receiveTime {
                enter(canJump && ahead > 0 && miss < Self.reachRadius * scale * 1.4 ? .settling : .watching)
            }
        case .settling:
            if clock >= Self.settleTime { enter(.caught) }
        case .caught:
            if clock >= Self.caughtTime { rested = 0; enter(.watching) }
        }
        origin.x = min(maxX, max(minX, origin.x))
        return origin
    }
}
