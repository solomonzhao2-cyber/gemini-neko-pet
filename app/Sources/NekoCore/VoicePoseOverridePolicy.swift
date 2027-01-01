import Foundation

/// 动画版/简洁模式语音动作联动与主动投喂的姿势覆写裁决策略（纯值类型，零 AppKit 依赖）
public struct VoicePoseOverridePolicy: Sendable, Equatable {
    /// 角色投喂前奏过场小视频规格（如大肥鱼空手接新碗 / 光速扒光旧碗再接新碗）
    public struct TreatIntroClip: Sendable, Equatable {
        public let clipName: String
        public let duration: TimeInterval

        public init(clipName: String, duration: TimeInterval) {
            self.clipName = clipName
            self.duration = duration
        }
    }

    /// 步进裁决输出：包含最终姿势、可选一次性过场视频名、可选独立主视频名、主视频是否循环及连续触发重播令牌
    public struct Resolution: Sendable, Equatable {
        public let pose: LitePose
        /// 非 nil 时表示当前处于一次性过场阶段（播完停尾帧无缝衔接主姿势/主视频）
        public let oneShotClipName: String?
        /// 非 nil 时表示过场结束后不走 pose 对应默认视频，改播指定的 extraClip（如猫娘独立 fish_eat / fish_eat_big）
        public let mainClipName: String?
        /// 过场结束后主姿势视频是否循环（大肥鱼 4 口吃光收碗、猫娘 4 口啃光小鱼干均为 false，杜绝无限续杯）
        public let mainClipLoops: Bool
        /// 每次成功触发覆写单调递增，确保连点续碗/续鱼干时同一过场或单次主视频可从头重播
        public let playToken: UInt64

        public init(
            pose: LitePose,
            oneShotClipName: String? = nil,
            mainClipName: String? = nil,
            mainClipLoops: Bool = true,
            playToken: UInt64 = 0
        ) {
            self.pose = pose
            self.oneShotClipName = oneShotClipName
            self.mainClipName = mainClipName
            self.mainClipLoops = mainClipLoops
            self.playToken = playToken
        }
    }

    public struct Override: Sendable, Equatable {
        public let pose: LitePose
        public let expiresAt: TimeInterval
        public let allowInStaticLite: Bool
        /// true = 用户亲手触发的角色投喂/互动（不被后台 AI 工作态或自动完成音降级覆盖，但对审批/新报错立即让位）
        public let isUserTreat: Bool
        /// 自动语音联动是否允许在「等你确认（.waiting）」态下展示（仅大肥鱼「顶着锅等你」ask_2 为 true）
        public let allowDuringWaiting: Bool
        /// 可选一次性过场小视频名（仅 2D 动画版生效，到期自动无缝落回主姿势/主视频）
        public let introClipName: String?
        /// 过场截止时刻（<= expiresAt）
        public let introExpiresAt: TimeInterval?
        /// 可选独立主视频名（仅 2D 动画版生效，如猫娘 fish_eat / fish_eat_big，不占原招牌动作）
        public let mainClipName: String?
        /// 主姿势视频是否循环（大肥鱼/猫娘 4 口吃光收尾均为 false）
        public let mainClipLoops: Bool
        /// 单调递增重播令牌
        public let playToken: UInt64

        public init(
            pose: LitePose,
            expiresAt: TimeInterval,
            allowInStaticLite: Bool,
            isUserTreat: Bool,
            allowDuringWaiting: Bool = false,
            introClipName: String? = nil,
            introExpiresAt: TimeInterval? = nil,
            mainClipName: String? = nil,
            mainClipLoops: Bool = true,
            playToken: UInt64 = 0
        ) {
            self.pose = pose
            self.expiresAt = expiresAt
            self.allowInStaticLite = allowInStaticLite
            self.isUserTreat = isUserTreat
            self.allowDuringWaiting = allowDuringWaiting
            self.introClipName = introClipName
            self.introExpiresAt = introExpiresAt
            self.mainClipName = mainClipName
            self.mainClipLoops = mainClipLoops
            self.playToken = playToken
        }
    }

    public struct Context: Sendable, Equatable {
        public let now: TimeInterval
        public let animatesChibi: Bool
        public let isSuspended: Bool
        public let isDragging: Bool
        public let hasSeat: Bool
        public let hasToy: Bool
        public let basePose: LitePose
        /// 来自快照真值的审批/反问态（不依赖 basePose == .waiting，避免 1.35s 摸头窗口遮蔽）
        public let isWaiting: Bool
        /// 尚未衰减的新报错（覆盖设置页试播遮蔽真实会话报错的边界）
        public let hasFreshError: Bool

        public init(
            now: TimeInterval,
            animatesChibi: Bool,
            isSuspended: Bool = false,
            isDragging: Bool = false,
            hasSeat: Bool = false,
            hasToy: Bool = false,
            basePose: LitePose = .idle,
            isWaiting: Bool = false,
            hasFreshError: Bool = false
        ) {
            self.now = now
            self.animatesChibi = animatesChibi
            self.isSuspended = isSuspended
            self.isDragging = isDragging
            self.hasSeat = hasSeat
            self.hasToy = hasToy
            self.basePose = basePose
            self.isWaiting = isWaiting
            self.hasFreshError = hasFreshError
        }
    }

    public private(set) var current: Override?
    private var nextPlayToken: UInt64 = 0

    public init(current: Override? = nil) {
        self.current = current
        self.nextPlayToken = current?.playToken ?? 0
    }

    /// 大肥鱼 4 口吃光并收碗的完整单次时长（与 special.mov / special2.mov 严格同源）
    public static let whaleBowlFinishDuration: TimeInterval = 8.6
    /// 大肥鱼吃撑摸圆肚摆手拒绝动画
    public static let whaleTooFullClip = TreatIntroClip(clipName: "eat_full", duration: 3.6)

    /// 决定大肥鱼加饭过场：空手捧空碗等木饭铲添饭；手里正端碗时「光速扒光 → 亮空碗 → 木饭铲添满（按需扣锅）」
    public static func whaleTreatIntroClip(
        wasHoldingBowl: Bool,
        wasWearingPot: Bool,
        targetIsUpgraded: Bool
    ) -> TreatIntroClip {
        if !wasHoldingBowl {
            return targetIsUpgraded
                ? TreatIntroClip(clipName: "eat_serve_pot", duration: 2.0)
                : TreatIntroClip(clipName: "eat_serve", duration: 2.0)
        }
        if targetIsUpgraded {
            return wasWearingPot
                ? TreatIntroClip(clipName: "eat_refill_pot", duration: 2.8)
                : TreatIntroClip(clipName: "eat_refill_upgrade", duration: 2.9)
        }
        return TreatIntroClip(clipName: "eat_refill", duration: 2.8)
    }

    /// 双子猫娘（Gemini）4 口啃光小鱼干 / 抱大鱼干的完整单次时长（与 fish_eat.mov / fish_eat_big.mov 严格同源）
    public static let nekoFishFinishDuration: TimeInterval = 8.2
    public static let nekoBigFishFinishDuration: TimeInterval = 8.4
    /// 双子猫娘吃撑揉圆肚摆手拒绝动画
    public static let nekoTooFullClip = TreatIntroClip(clipName: "fish_full", duration: 3.6)

    public static func nekoMainFishClipName(isUpgraded: Bool) -> String {
        isUpgraded ? "fish_eat_big" : "fish_eat"
    }

    public static func nekoMainFishDuration(isUpgraded: Bool) -> TimeInterval {
        isUpgraded ? nekoBigFishFinishDuration : nekoFishFinishDuration
    }

    /// 决定双子猫娘小鱼干投喂过场：空手接飞入小/大鱼干；手里正啃时「光速啃光舔爪 → 接新小/大鱼干」
    public static func nekoTreatIntroClip(
        wasHoldingFish: Bool,
        wasHoldingBigFish: Bool,
        targetIsUpgraded: Bool
    ) -> TreatIntroClip {
        if !wasHoldingFish {
            return targetIsUpgraded
                ? TreatIntroClip(clipName: "fish_serve_big", duration: 2.0)
                : TreatIntroClip(clipName: "fish_serve", duration: 1.9)
        }
        if targetIsUpgraded {
            return wasHoldingBigFish
                ? TreatIntroClip(clipName: "fish_refill_big", duration: 2.6)
                : TreatIntroClip(clipName: "fish_refill_upgrade", duration: 2.8)
        }
        return TreatIntroClip(clipName: "fish_refill", duration: 2.6)
    }

    /// 尝试写入姿势覆写；若当前态已处高优让位或已有未过期用户投喂且新请求为自动语音，则即时拒绝，杜绝单帧闪烁
    @discardableResult
    public mutating func trigger(
        _ pose: LitePose,
        duration: TimeInterval = 7.0,
        allowInStaticLite: Bool = false,
        isUserTreat: Bool = false,
        allowDuringWaiting: Bool = false,
        introClipName: String? = nil,
        introDuration: TimeInterval = 0,
        mainClipName: String? = nil,
        mainClipLoops: Bool = true,
        context: Context
    ) -> Bool {
        guard !context.isSuspended,
              (context.animatesChibi || allowInStaticLite),
              !context.isDragging else {
            return false
        }
        // 正在播用户亲手点的加饭/小鱼干/泡茶时，不许后台延迟完成音以 isUserTreat=false 反向覆盖降级
        if !isUserTreat, let existing = current, existing.isUserTreat, context.now < existing.expiresAt {
            return false
        }
        let totalDuration = max(1.0, duration)
        let expiresAt = context.now + totalDuration
        let resolvedIntroName: String?
        let resolvedIntroExpiresAt: TimeInterval?
        if context.animatesChibi, let clip = introClipName, !clip.isEmpty, introDuration > 0 {
            resolvedIntroName = clip
            resolvedIntroExpiresAt = min(expiresAt, context.now + introDuration)
        } else {
            resolvedIntroName = nil
            resolvedIntroExpiresAt = nil
        }
        let resolvedMainClipName: String? = (context.animatesChibi && mainClipName?.isEmpty == false) ? mainClipName : nil
        let candidateToken = nextPlayToken &+ 1
        let candidate = Override(
            pose: pose,
            expiresAt: expiresAt,
            allowInStaticLite: allowInStaticLite,
            isUserTreat: isUserTreat,
            allowDuringWaiting: allowDuringWaiting,
            introClipName: resolvedIntroName,
            introExpiresAt: resolvedIntroExpiresAt,
            mainClipName: resolvedMainClipName,
            mainClipLoops: mainClipLoops,
            playToken: candidateToken
        )
        if Self.isInterrupted(candidate, context: context) {
            return false
        }
        nextPlayToken = candidateToken
        current = candidate
        return true
    }

    /// 清除当前覆写；force=false 时保护用户主动投喂不被无关通知顺手清掉
    @discardableResult
    public mutating func clear(force: Bool = false) -> Bool {
        guard let existing = current else { return false }
        if !force && existing.isUserTreat { return false }
        current = nil
        return true
    }

    /// 切出动画版回到静态简洁模式时，仅清掉动画版自动联动，保留用户主动触发的静态投喂展示
    @discardableResult
    public mutating func clearNonStatic() -> Bool {
        guard let existing = current, !existing.allowInStaticLite else { return false }
        current = nil
        return true
    }

    /// 步进裁决当前应展示的覆写姿势；过期或需让位时自动清空状态并返回 nil
    public mutating func resolve(context: Context) -> LitePose? {
        resolveDetailed(context: context)?.pose
    }

    /// 步进裁决完整覆写输出（含过场视频名、独立主视频名与重播令牌）；过场到点自动无缝衔接主视频或主循环姿势
    public mutating func resolveDetailed(context: Context) -> Resolution? {
        guard let existing = current else { return nil }
        let expired = context.now >= existing.expiresAt
        let modeDisallowed = !context.animatesChibi && !existing.allowInStaticLite
        if expired || modeDisallowed || context.isSuspended || context.isDragging || Self.isInterrupted(existing, context: context) {
            current = nil
            return nil
        }
        guard !context.hasSeat, !context.hasToy else { return nil }
        let oneShot: String?
        if context.animatesChibi,
           let clip = existing.introClipName,
           let introEnd = existing.introExpiresAt,
           context.now < introEnd {
            oneShot = clip
        } else {
            oneShot = nil
        }
        let mainClip = context.animatesChibi ? existing.mainClipName : nil
        return Resolution(
            pose: existing.pose,
            oneShotClipName: oneShot,
            mainClipName: mainClip,
            mainClipLoops: existing.mainClipLoops,
            playToken: existing.playToken
        )
    }

    public func delayUntilExpiry(now: TimeInterval, minimum: TimeInterval = LitePetDirector.animationInterval) -> TimeInterval {
        guard let existing = current else { return .infinity }
        if let introEnd = existing.introExpiresAt, now < introEnd {
            return max(minimum, introEnd - now)
        }
        return max(minimum, existing.expiresAt - now)
    }

    private static func isInterrupted(_ override: Override, context: Context) -> Bool {
        if override.isUserTreat {
            // 用户主动投喂：对审批等待与尚未衰减的新报错立即让位，不被后台工作态或陈年未读报错斩断
            return context.isWaiting || context.hasFreshError
        }
        if override.allowDuringWaiting {
            // 「顶着锅等你」(ask_2.mp3)：兼容 Codex/启发式卡审批同时置 mood=.apologizing 与 isWaiting=true，但对纯新报错/工作态让位
            return context.basePose == .working
                || context.basePose == .apologizing
                || (!context.isWaiting && context.hasFreshError)
        }
        return context.isWaiting
            || context.hasFreshError
            || context.basePose == .apologizing
            || context.basePose == .working
    }
}
