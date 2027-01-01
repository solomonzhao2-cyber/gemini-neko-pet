import Foundation

/// 简洁模式的姿势，rawValue 就是图片/动画文件名
public enum LitePose: String, Sendable, Equatable, CaseIterable {
    case idle, blink, working, thinking, celebrating, apologizing, waiting, headpat, sleepy, dragged
    /// 各人的三个招牌动作，只有动画版会放；说明见 PersonaVoice.signatureLines
    case special, special2, special3
    /// 全角色通用的 3 个日常小动作（伸懒腰、捧脸好奇看你、哼小曲轻摇摆），只在动画版空闲随机播放
    case stretch = "common_stretch"
    case peek = "common_peek"
    case hum = "common_hum"

    public static let signatures: [LitePose] = [.special, .special2, .special3]
    public static let commonIdleActions: [LitePose] = [.stretch, .peek, .hum]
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
        // 按优先级聚合未读状态：只要仍有未读出错或失败会话，绝不被后来的完成通知覆盖
        let hasFailedConversation = snapshot.conversations.contains { $0.phase == .failed }
        let unreadAlerts = snapshot.recentAlerts.filter { snapshot.unreadAlertIDs.contains($0.id) }
        let resolvedUnreadMood: PetMood?
        if hasFailedConversation || unreadAlerts.contains(where: { $0.mood == .apologizing }) {
            resolvedUnreadMood = .apologizing
        } else {
            resolvedUnreadMood = unreadAlerts.max { $0.createdAt < $1.createdAt }?.mood
        }

        self.init(
            mood: snapshot.mood,
            needsYou: snapshot.previewNeedsYou || snapshot.conversations.contains { $0.phase == .needsYou },
            unreadMood: resolvedUnreadMood,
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
        /// 动画版轮到空闲散步时的单次触发脉冲
        public var wantsStroll: Bool = false
        /// 正在打盹时被通知/干活/摸头叫醒的单次惊醒小表情脉冲
        public var wantsWakeStartle: Bool = false

        public init(
            pose: LitePose = .idle,
            offsetY: Double = 0,
            scaleX: Double = 1,
            scaleY: Double = 1,
            wantsStroll: Bool = false,
            wantsWakeStartle: Bool = false
        ) {
            self.pose = pose
            self.offsetY = offsetY
            self.scaleX = scaleX
            self.scaleY = scaleY
            self.wantsStroll = wantsStroll
            self.wantsWakeStartle = wantsWakeStartle
        }
    }

    public static let animationInterval: TimeInterval = 1.0 / 30.0
    static let hopDuration: TimeInterval = 1.2
    static let hopHeight: Double = 16
    static let hopCount: Double = 3
    static let blinkDuration: TimeInterval = 0.14
    public static let blinkGap: ClosedRange<TimeInterval> = 5...10
    static let sleepAfter: TimeInterval = 180
    /// 站着没事满这么久，放一次日常/招牌动作或发起一次小范围散步（约每 80s 才散步一次，安静不烦人）
    public static let signatureWait: TimeInterval = 35
    /// 招牌动画默认单轮时长（6 秒）；通用日常动作 5 秒；大肥鱼 4 口吃光收碗 8.6 秒
    public static let signatureDuration: TimeInterval = 6
    public static let commonActionDuration: TimeInterval = 5
    public static let whaleEatActionDuration: TimeInterval = 8.6

    /// 动画版才放日常与招牌动作；简洁模式保持安静
    public var playsSignature = false
    /// 动画版空闲时允许与小动作交替发起小范围散步；简洁模式为 false
    public var allowsIdleStroll = false
    /// 方案 A：动画版在 10s 庆祝回落后不再因未读 .celebrating 永久锁死站姿（出错与等你确认仍锁住）
    public var releasesCelebratingUnread = false
    /// 绑定当前角色性格后启用：差异化打盹等待、小打盹权重、通用日常+稀有特色防连播加权随机；nil 保持经典确定性轮播
    public var persona: PersonaVoice?

    private var idleSince: TimeInterval?
    /// 经典无 persona 模式下按序轮播索引
    private var signatureIndex = 0
    private var currentSignature: LitePose?
    private var currentActionDuration: TimeInterval = LitePetDirector.signatureDuration
    private var signatureStartedAt: TimeInterval?
    private var lastPickedIdleAction: LitePose?
    private var nextIdleActionIsStroll = false
    private var wasStrolling = false
    private var wasSleeping = false
    private var isShortNapActive = false
    private var inputs = LiteInputs()
    private var hopStartedAt: TimeInterval?
    /// nil 表示刚从别的姿势回来，重新计时，免得一站定就眨眼
    private var nextBlinkAt: TimeInterval?
    private var lastActiveAt: TimeInterval

    public var effectiveSleepAfter: TimeInterval {
        persona?.idleRhythmProfile.sleepAfterSeconds ?? Self.sleepAfter
    }

    public init(now: TimeInterval, blinkGap: TimeInterval = 7, persona: PersonaVoice? = nil) {
        self.nextBlinkAt = now + blinkGap
        self.lastActiveAt = now
        self.persona = persona
    }

    /// 切模式、切角色或全屏/隐藏恢复时重置空闲节拍，避免恢复瞬间突然起跑或播动作
    public mutating func resetIdleState(now: TimeInterval) {
        idleSince = nil
        signatureStartedAt = nil
        currentSignature = nil
        currentActionDuration = Self.signatureDuration
        lastPickedIdleAction = nil
        nextIdleActionIsStroll = false
        wasStrolling = false
        wasSleeping = false
        isShortNapActive = false
        nextBlinkAt = nil
        lastActiveAt = now
    }

    /// - Parameters:
    ///   - reduceMotion: 系统开了「减弱动态效果」时只换姿势不蹦、不放小动作、不散步、不惊醒弹跳
    ///   - isStrolling: 正在执行空闲散步时压住眨眼与打盹，防止被拦腰砍断
    ///   - randomUnit: 可注入 [0, 1) 均匀随机数，方便单测精准覆盖加权防重随机
    public mutating func step(
        _ next: LiteInputs,
        now: TimeInterval,
        reduceMotion: Bool = false,
        isStrolling: Bool = false,
        blinkGap nextGap: TimeInterval = .random(in: blinkGap),
        randomUnit: Double = .random(in: 0..<1)
    ) -> Frame {
        let prevInputs = inputs
        if next != inputs {
            lastActiveAt = now
            if next.unreadCount > inputs.unreadCount, !reduceMotion { hopStartedAt = now }
            inputs = next
        }
        if wasStrolling && !isStrolling {
            lastActiveAt = now
            idleSince = nil
        }
        wasStrolling = isStrolling

        if inputs.isDragged { hopStartedAt = nil }
        if let start = hopStartedAt, now - start >= Self.hopDuration { hopStartedAt = nil }

        let basePose = restingPose(now: now, isStrolling: isStrolling)
        var frame = Frame(pose: basePose)
        var shortNapEndedNaturally = false

        if frame.pose == .idle {
            if isStrolling {
                idleSince = nil
                signatureStartedAt = nil
                currentSignature = nil
                isShortNapActive = false
            } else if let sigStart = signatureStartedAt, let sigPose = currentSignature {
                if !playsSignature || reduceMotion {
                    signatureStartedAt = nil
                    currentSignature = nil
                    isShortNapActive = false
                    idleSince = nil
                } else if now - sigStart < currentActionDuration {
                    frame.pose = sigPose
                } else {
                    shortNapEndedNaturally = (sigPose == .sleepy)
                    signatureStartedAt = nil
                    currentSignature = nil
                    isShortNapActive = false
                    idleSince = now
                    nextIdleActionIsStroll = allowsIdleStroll
                }
            } else if (playsSignature || allowsIdleStroll), !reduceMotion {
                let since = idleSince ?? now
                idleSince = since
                if now - since >= Self.signatureWait {
                    if allowsIdleStroll && nextIdleActionIsStroll {
                        frame.wantsStroll = true
                        nextIdleActionIsStroll = false
                        // 即使本轮因窄屏未能启动散步，也会在 35s 后自然进入下一轮小动作
                        idleSince = now
                    } else if playsSignature {
                        let picked = pickNextIdleAction(randomUnit: randomUnit)
                        currentSignature = picked
                        currentActionDuration = duration(for: picked)
                        signatureStartedAt = now
                        isShortNapActive = (picked == .sleepy)
                        idleSince = nil
                        // 一旦播过小动作就排下一轮散步，即使播到一半被 AI 打断也不至于永远卡死在原地
                        if allowsIdleStroll {
                            nextIdleActionIsStroll = true
                        }
                        frame.pose = picked
                    }
                }
            } else {
                idleSince = nil
            }
        } else {
            idleSince = nil
            signatureStartedAt = nil
            currentSignature = nil
            isShortNapActive = false
        }

        // 打盹惊醒判定：上一拍处于打盹态（长睡或偷眯），本拍被外部通知/干活/审批/报错/摸头叫醒（排除拖拽、小盹自然结束与减弱动态）
        let isNowSleeping = (frame.pose == .sleepy)
        let wokenByExternalEvent = (next != prevInputs) && !inputs.isDragged && !inputs.previewSleepy
            && (basePose != .idle || next.unreadCount > prevInputs.unreadCount)
        if wasSleeping && !isNowSleeping && !shortNapEndedNaturally && wokenByExternalEvent && !reduceMotion {
            frame.wantsWakeStartle = true
        }
        wasSleeping = isNowSleeping

        if frame.pose == .idle && !isStrolling && !frame.wantsStroll {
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

    private mutating func pickNextIdleAction(randomUnit: Double) -> LitePose {
        guard let persona else {
            let pose = LitePose.signatures[signatureIndex]
            signatureIndex = (signatureIndex + 1) % LitePose.signatures.count
            lastPickedIdleAction = pose
            return pose
        }
        // 严禁在存在未读红点时于随机池里抽中 .sleepy 打盹，遵守 unreadCount == 0 不打盹红线
        let rawPool = persona.idleRhythmProfile.weightedIdleActions.filter { item in
            !(item.pose == .sleepy && inputs.unreadCount > 0)
        }
        // 过滤掉刚播过的上一个动作，防连续撞车审美疲劳
        let nonRepeat = rawPool.filter { $0.pose != lastPickedIdleAction }
        let candidates = nonRepeat.isEmpty ? rawPool : nonRepeat
        let total = candidates.reduce(0.0) { $0 + max(0.0, $1.weight) }
        guard total > 0 else {
            lastPickedIdleAction = .stretch
            return .stretch
        }
        let clamped = max(0.0, min(0.999999, randomUnit))
        var cursor = clamped * total
        for item in candidates {
            cursor -= max(0.0, item.weight)
            if cursor < 0 {
                lastPickedIdleAction = item.pose
                return item.pose
            }
        }
        let fallback = candidates.last?.pose ?? .stretch
        lastPickedIdleAction = fallback
        return fallback
    }

    private func duration(for pose: LitePose) -> TimeInterval {
        if LitePose.commonIdleActions.contains(pose) {
            return Self.commonActionDuration
        }
        if persona == .whale && (pose == .special || pose == .special2) {
            return Self.whaleEatActionDuration
        }
        return Self.signatureDuration
    }

    /// 多久之后需要再调用一次 step
    public func delayUntilNextStep(now: TimeInterval, isStrolling: Bool = false) -> TimeInterval {
        if isStrolling || hopStartedAt != nil || inputs.isHeadpatted { return Self.animationInterval }
        guard restingPose(now: now, isStrolling: false) == .idle else { return .infinity }
        if let sigStart = signatureStartedAt, currentSignature != nil {
            return max(Self.animationInterval, sigStart + currentActionDuration - now)
        }
        // WHY-NOT: 方案 A 允许未读完成红点回落 .idle 但不打盹（unreadCount > 0），
        // 严禁在 unreadCount > 0 时把 lastActiveAt + sleepAfter 纳入 edge，否则满阈值后会锁死 30Hz 空转。
        var edge: TimeInterval = inputs.unreadCount == 0 ? (lastActiveAt + effectiveSleepAfter) : .infinity
        if let nextBlinkAt { edge = min(edge, now < nextBlinkAt ? nextBlinkAt : nextBlinkAt + Self.blinkDuration) }
        if (playsSignature || allowsIdleStroll), let idleSince {
            edge = min(edge, idleSince + Self.signatureWait)
        }
        return edge.isFinite ? max(Self.animationInterval, edge - now) : .infinity
    }

    private func restingPose(now: TimeInterval, isStrolling: Bool) -> LitePose {
        if inputs.isDragged { return .dragged }
        if inputs.isHeadpatted { return .headpat }
        if inputs.needsYou { return .waiting }
        if inputs.previewSleepy { return .sleepy }
        if let pose = Self.pose(for: inputs.mood) { return pose }
        // 简洁模式保留未读庆祝/道歉姿势；动画版仅锁住出错，完成 10s 后恢复待机（红点角标继续保留）
        if let unread = inputs.unreadMood, let pose = Self.pose(for: unread) {
            if !(releasesCelebratingUnread && unread == .celebrating) {
                return pose
            }
        }
        return !isStrolling && now - lastActiveAt >= effectiveSleepAfter && inputs.unreadCount == 0 ? .sleepy : .idle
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
