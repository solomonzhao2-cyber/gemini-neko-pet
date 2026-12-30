import CoreGraphics
import Foundation

/// Claude 怎么追玩具：抱着书小步走过去 → 从容转身 → 指尖轻点一下 → 等它荡回来拈住 → 夹进书里当书签。
/// 不跑不跳，够不着就站着看；素材在 `neko_v2/claude/chase/`。
public struct PetStrollChase: ToyChase {
    public enum Phase: Sendable, Equatable {
        case dropping, watching, walking, turning, tapping, waiting, taking, caught
    }

    /// 走路素材一圈多少帧（左右各一步），每一步结束时两脚分开踩实，只在这时候停
    static let walkFrames = 26
    static let stepFrames: CGFloat = 13
    /// 素材像素：每帧步幅、指尖的位置（相对脚底中心）
    static let stride: CGFloat = 5.64
    static let finger = CGPoint(x: 160, y: 329)
    static let reachRadius: CGFloat = 120
    /// 步频：近处慢慢走，离得远走快一点
    static let slowRate: CGFloat = 1.0
    static let fastRate: CGFloat = 1.9
    static let turnTime: CGFloat = 0.36
    static let tapTime: CGFloat = 0.44
    /// 抬手到指尖碰到羽毛
    static let raiseTime: CGFloat = 0.14
    /// 点完等羽毛荡回来，等太久就算了
    static let waitTime: ClosedRange<CGFloat> = 0.18...2.0
    static let takeTime: CGFloat = 0.12
    /// 拈着看 → 收手 → 低头夹进书里 → 抱着书
    static let holdTime: CGFloat = 0.60
    static let bringTime: CGFloat = 0.20
    static let tuckTime: CGFloat = 1.10
    static let caughtTime: CGFloat = 4.3
    /// 刚收好一根，歇一会儿再理下一根
    static let restTime: CGFloat = 1.2
    static let turnCooldown: CGFloat = 0.8

    public private(set) var phase: Phase = .watching
    public private(set) var facingLeft = false
    public private(set) var featherPush: CGVector?
    private var clock: CGFloat = 0
    private var watchClock: CGFloat = 0
    private var gait: CGFloat = 0
    private var fallSpeed: CGFloat = 0
    private var sinceTurn: CGFloat = 1
    private var rested: CGFloat = 0.8

    public init() {}

    private var forward: CGFloat { facingLeft ? -1 : 1 }

    /// 她从不离地
    public var lift: CGFloat { 0 }
    public var isHolding: Bool { phase == .caught }

    public var frameName: String {
        switch phase {
        case .dropping: return "side"
        case .watching: return watchClock.truncatingRemainder(dividingBy: 3.8) > 3.67 ? "side_blink" : "side"
        case .walking: return String(format: "walk%02d", Int(gait) % Self.walkFrames)
        case .turning: return clock < Self.turnTime * 0.8 ? "front" : "side"
        case .tapping: return clock < Self.raiseTime ? "half" : "touch"
        case .waiting: return "half"
        case .taking: return "touch"
        case .caught:
            var t = clock
            if t < Self.holdTime { return "take" }
            t -= Self.holdTime
            if t < Self.bringTime { return "bring" }
            t -= Self.bringTime
            if t < Self.tuckTime { return "tuck" }
            t -= Self.tuckTime
            return (1.0..<1.13).contains(t) ? "bookmark_blink" : "bookmark"
        }
    }

    public var stretch: CGFloat {
        switch phase {
        case .watching, .waiting, .caught: return 1 + 0.006 * sin(watchClock * 2.4)
        default: return 1
        }
    }

    public var lean: Double { 0 }

    public mutating func rest() { enter(.watching) }

    private mutating func enter(_ next: Phase) {
        phase = next
        clock = 0
        if next == .watching { watchClock = 0 }
        if next == .walking { gait = 0 }
    }

    /// 参数含义同 `PetPlayfulChase.step`；`canJump` 为假表示毛线球在地上，走到跟前就停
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
        featherPush = nil

        // 不管原来在桌面哪儿，先落到地上再玩
        if phase != .dropping, origin.y > floor + 2 { enter(.dropping); fallSpeed = 0 }
        if phase == .dropping {
            fallSpeed += 2600 * dt
            origin.y = max(floor, origin.y - fallSpeed * dt)
            if origin.y <= floor { enter(.watching) }
            return origin
        }
        origin.y = floor

        let dx = toy.x - (origin.x + size.width / 2)
        let ahead = dx * forward
        // 站在哪儿伸手正好：羽毛停在指尖前，毛线球走到身边
        let reach = canJump ? Self.finger.x * scale : 0
        let stepLength = Self.stride * scale * Self.stepFrames
        let room = facingLeft ? origin.x - minX : maxX - origin.x
        // 再走一步能更近才走，这样停下来时误差不超过半步
        let wantsStep = ahead - reach > stepLength / 2 && room >= stepLength
        let radius = Self.reachRadius * scale
        let missX = ahead - min(reach, max(reach * 0.3, ahead))
        let miss = hypot(missX, toy.y - floor - Self.finger.y * scale)
        let canReach = canJump && ahead > 0 && miss < radius

        switch phase {
        case .dropping: break
        case .watching:
            if ahead < -size.width * 0.12 {
                if sinceTurn > Self.turnCooldown { enter(.turning) }
            } else if clock > 0.25 {
                if canReach, rested > Self.restTime { enter(.tapping) } else if wantsStep, ahead - reach > stepLength { enter(.walking) }
            }
        case .walking:
            let far = min(1, max(0, (ahead - reach) / (size.width * 1.5)))
            let rate = (Self.slowRate + (Self.fastRate - Self.slowRate) * far) * min(1, 0.6 + clock * 1.6)
            let before = gait
            let nextContact = (floorDiv(before, Self.stepFrames) + 1) * Self.stepFrames
            var after = before + rate * dt * 30
            let isContact = after >= nextContact
            // 不想再走了就正好停在踩实的那一刻
            if isContact, !(wantsStepAfter(ahead: ahead, reach: reach, moved: (nextContact - before) * Self.stride * scale, stepLength: stepLength, room: room)) {
                after = nextContact
                enter(.watching)
            } else {
                gait = after.truncatingRemainder(dividingBy: CGFloat(Self.walkFrames))
            }
            origin.x += forward * (after - before) * Self.stride * scale
        case .turning:
            // 先转到正面，再翻到另一边
            if clock - dt < Self.turnTime * 0.4, clock >= Self.turnTime * 0.4 { facingLeft = dx < 0; sinceTurn = 0 }
            if clock >= Self.turnTime { enter(.watching) }
        case .tapping:
            if clock - dt < Self.raiseTime, clock >= Self.raiseTime {
                guard canReach else { enter(.watching); break }
                featherPush = CGVector(dx: forward * 340, dy: 60)
            }
            if clock >= Self.tapTime { enter(.waiting) }
        case .waiting:
            if canReach, clock >= Self.waitTime.lowerBound { enter(.taking) } else if clock > Self.waitTime.upperBound { enter(.watching) }
        case .taking:
            if clock >= Self.takeTime { enter(canJump && ahead > 0 && miss < radius * 1.6 ? .caught : .watching) }
        case .caught:
            if clock >= Self.caughtTime { rested = 0; enter(.watching) }
        }
        origin.x = min(maxX, max(minX, origin.x))
        return origin
    }

    private func floorDiv(_ a: CGFloat, _ b: CGFloat) -> CGFloat { (a / b).rounded(.down) }

    private func wantsStepAfter(ahead: CGFloat, reach: CGFloat, moved: CGFloat, stepLength: CGFloat, room: CGFloat) -> Bool {
        ahead - moved - reach > stepLength / 2 && room - moved >= stepLength
    }
}
