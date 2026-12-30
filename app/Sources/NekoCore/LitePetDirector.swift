import Foundation

/// 简洁模式的姿势，rawValue 就是图片文件名
public enum LitePose: String, Sendable, Equatable, CaseIterable {
    case idle, blink, working, thinking, celebrating, apologizing, waiting, headpat, sleepy, dragged
    /// 各人的三个招牌动作，轮流放，只有动画版会放；说明见 PersonaVoice.signatureLines
    case special, special2, special3

    public static let signatures: [LitePose] = [.special, .special2, .special3]
}

/// 简洁模式做决定需要知道的全部外部状态
public struct LiteInputs: Sendable, Equatable {
    public var mood: PetMood
    /// 有 AI 停下来等用户确认
    public var needsYou: Bool
    /// 最新一条没看的提醒是好消息还是坏消息；没有未读时为 nil
    public var unreadMood: PetMood?
    public var unreadCount: Int
    public var isDragged: Bool
    public var isHeadpatted: Bool
    public var previewSleepy: Bool

    public init(
        mood: PetMood = .idle,
        needsYou: Bool = false,
        unreadMood: PetMood? = nil,
        unreadCount: Int = 0,
        isDragged: Bool = false,
        isHeadpatted: Bool = false,
        previewSleepy: Bool = false
    ) {
        self.mood = mood
        self.needsYou = needsYou
        self.unreadMood = unreadMood
        self.unreadCount = unreadCount
        self.isDragged = isDragged
        self.isHeadpatted = isHeadpatted
        self.previewSleepy = previewSleepy
    }
}

public extension LiteInputs {
    init(snapshot: PetSnapshot, isDragged: Bool, isHeadpatted: Bool) {
        self.init(
            mood: snapshot.mood,
            needsYou: snapshot.previewNeedsYou || snapshot.conversations.contains { $0.phase == .needsYou },
            unreadMood: snapshot.recentAlerts
                .filter { snapshot.unreadAlertIDs.contains($0.id) }
                .max { $0.createdAt < $1.createdAt }?.mood,
            unreadCount: snapshot.unreadCount,
            isDragged: isDragged,
            isHeadpatted: isHeadpatted,
            previewSleepy: snapshot.previewSleepy
        )
    }
}

/// 简洁模式的动作导演：平时是一张静止的图，来了新提醒才蹦几下。
/// 不自己计时，每次告诉外面「下次什么时候再来叫我」，没事时间隔就很长。
public struct LitePetDirector: Sendable {
    public struct Frame: Sendable, Equatable {
        public var pose: LitePose = .idle
        /// 向上为负，单位 pt
        public var offsetY: Double = 0
        public var scaleX: Double = 1
        public var scaleY: Double = 1
    }

    public static let animationInterval: TimeInterval = 1.0 / 30.0
    static let hopDuration: TimeInterval = 1.2
    static let hopHeight: Double = 16
    static let hopCount: Double = 3
    static let blinkDuration: TimeInterval = 0.14
    public static let blinkGap: ClosedRange<TimeInterval> = 5...10
    static let sleepAfter: TimeInterval = 180
    /// 站着没事满这么久，放一次招牌动作
    static let signatureWait: TimeInterval = 40
    /// 动画一轮 6 秒，放两轮
    static let signatureDuration: TimeInterval = 12

    /// 动画版才放招牌动作；简洁模式保持安静
    public var playsSignature = false
    private var idleSince: TimeInterval?
    /// 下一个放哪个；被打断也往后轮，免得老看见第一个
    private var signatureIndex = 0
    private var currentSignature: LitePose?
    private var inputs = LiteInputs()
    private var hopStartedAt: TimeInterval?
    /// nil 表示刚从别的姿势回来，重新计时，免得一站定就眨眼
    private var nextBlinkAt: TimeInterval?
    private var lastActiveAt: TimeInterval

    public init(now: TimeInterval, blinkGap: TimeInterval = 7) {
        self.nextBlinkAt = now + blinkGap
        self.lastActiveAt = now
    }

    /// - Parameter reduceMotion: 系统开了「减弱动态效果」时只换姿势不蹦
    public mutating func step(
        _ next: LiteInputs,
        now: TimeInterval,
        reduceMotion: Bool = false,
        blinkGap nextGap: TimeInterval = .random(in: blinkGap)
    ) -> Frame {
        if next != inputs {
            lastActiveAt = now
            if next.unreadCount > inputs.unreadCount, !reduceMotion { hopStartedAt = now }
            inputs = next
        }
        if inputs.isDragged { hopStartedAt = nil }
        if let start = hopStartedAt, now - start >= Self.hopDuration { hopStartedAt = nil }

        var frame = Frame(pose: restingPose(now: now))
        if frame.pose == .idle {
            let since = idleSince ?? now
            idleSince = since
            if playsSignature, !reduceMotion, Self.signaturePhase(now - since) >= Self.signatureWait {
                let pose = currentSignature ?? LitePose.signatures[signatureIndex]
                if currentSignature == nil { signatureIndex = (signatureIndex + 1) % LitePose.signatures.count }
                currentSignature = pose
                frame.pose = pose
            } else {
                currentSignature = nil
            }
        } else {
            idleSince = nil
            currentSignature = nil
        }
        if frame.pose == .idle {
            if let blinkAt = nextBlinkAt, now < blinkAt + Self.blinkDuration {
                if now >= blinkAt { frame.pose = .blink }
            } else {
                nextBlinkAt = now + nextGap
            }
        } else {
            nextBlinkAt = nil
        }
        if let start = hopStartedAt {
            let p = max(0, (now - start) / Self.hopDuration)
            let lift = abs(sin(p * .pi * Self.hopCount)) * (1 - p)
            frame.offsetY = -Self.hopHeight * lift
            frame.scaleY = 1 + 0.05 * (lift - 0.35 * (1 - p))
            frame.scaleX = 2 - frame.scaleY
        }
        return frame
    }

    /// 多久之后需要再调用一次 step
    public func delayUntilNextStep(now: TimeInterval) -> TimeInterval {
        if hopStartedAt != nil || inputs.isHeadpatted { return Self.animationInterval }
        guard restingPose(now: now) == .idle else { return .infinity }
        var edge = lastActiveAt + Self.sleepAfter
        if let nextBlinkAt { edge = min(edge, now < nextBlinkAt ? nextBlinkAt : nextBlinkAt + Self.blinkDuration) }
        if playsSignature, let idleSince {
            let phase = Self.signaturePhase(now - idleSince)
            let end = phase < Self.signatureWait ? Self.signatureWait : Self.signatureWait + Self.signatureDuration
            edge = min(edge, now + end - phase)
        }
        return max(Self.animationInterval, edge - now)
    }

    /// 等一阵、放一次，循环往复；返回这一轮走到第几秒
    private static func signaturePhase(_ elapsed: TimeInterval) -> TimeInterval {
        max(0, elapsed).truncatingRemainder(dividingBy: signatureWait + signatureDuration)
    }

    private func restingPose(now: TimeInterval) -> LitePose {
        if inputs.isDragged { return .dragged }
        if inputs.isHeadpatted { return .headpat }
        if inputs.needsYou { return .waiting }
        if inputs.previewSleepy { return .sleepy }
        if let pose = Self.pose(for: inputs.mood) { return pose }
        // 气泡收起后还没看，就一直摆着那个姿势，一眼能看出是好消息还是坏消息
        if let unread = inputs.unreadMood, let pose = Self.pose(for: unread) { return pose }
        return now - lastActiveAt >= Self.sleepAfter && inputs.unreadCount == 0 ? .sleepy : .idle
    }

    private static func pose(for mood: PetMood) -> LitePose? {
        switch mood {
        case .idle: return nil
        case .thinking: return .thinking
        case .coding: return .working
        case .celebrating: return .celebrating
        case .apologizing: return .apologizing
        }
    }
}
