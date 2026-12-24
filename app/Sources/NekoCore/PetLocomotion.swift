import CoreGraphics
import Foundation

/// P4 桌宠运动与物理手感外置可调参数表（全部标注 [HYPOTHESIS]，支持运行期调参与无损持久化）
public struct PetLocomotionFeelConfig: Codable, Sendable, Equatable {
    /// 散步参考速度（pt/s，默认 95，安全区间 60...160）
    public var walkSpeed: Double
    /// 小跑/追逐参考速度（pt/s，默认 220，安全区间 150...320）
    public var jogSpeed: Double
    /// 伏低潜行移动速度（pt/s，默认 62，安全区间 40...110）
    public var crouchWalkSpeed: Double
    /// 起跳前蹲下蓄力前摇时长（秒，默认 0.16，安全区间 0.10...0.26）
    public var jumpAnticipationSeconds: TimeInterval
    /// 落地屈膝缓冲恢复时长（秒，默认 0.22，安全区间 0.12...0.34）
    public var jumpLandRecoverySeconds: TimeInterval
    /// 主动扑击/跳跃的最大垂直高度（pt，默认 200，安全区间 120...280）
    public var maxPounceHeight: Double
    /// 拖拽松手抛掷合速度上限（pt/s，默认 900，安全区间 450...1300）
    public var throwMaxSpeed: Double
    /// 抛物线重力加速度（pt/s²，默认 1650，安全区间 1100...2400）
    public var gravity: Double
    /// 是否开启轻量自主生活节奏（默认 true，AI 工作态下强制礼让）
    public var autonomyEnabled: Bool
    /// 自主行为活跃倍率（默认 1.0，安全区间 0.4...1.8）
    public var autonomyFrequencyScale: Double
    /// 是否允许自主弹出 3D 口袋小沙发坐下/打盹（默认 true）
    public var pocketFurnitureEnabled: Bool

    public static let `default` = PetLocomotionFeelConfig()

    public init(
        walkSpeed: Double = 95.0,
        jogSpeed: Double = 220.0,
        crouchWalkSpeed: Double = 62.0,
        jumpAnticipationSeconds: TimeInterval = 0.16,
        jumpLandRecoverySeconds: TimeInterval = 0.22,
        maxPounceHeight: Double = 200.0,
        throwMaxSpeed: Double = 900.0,
        gravity: Double = 1650.0,
        autonomyEnabled: Bool = true,
        autonomyFrequencyScale: Double = 1.0,
        pocketFurnitureEnabled: Bool = true
    ) {
        self.walkSpeed = Self.clamp(walkSpeed, min: 60.0, max: 160.0, fallback: 95.0)
        self.jogSpeed = Self.clamp(jogSpeed, min: 150.0, max: 320.0, fallback: 220.0)
        self.crouchWalkSpeed = Self.clamp(crouchWalkSpeed, min: 40.0, max: 110.0, fallback: 62.0)
        self.jumpAnticipationSeconds = Self.clamp(jumpAnticipationSeconds, min: 0.10, max: 0.26, fallback: 0.16)
        self.jumpLandRecoverySeconds = Self.clamp(jumpLandRecoverySeconds, min: 0.12, max: 0.34, fallback: 0.22)
        self.maxPounceHeight = Self.clamp(maxPounceHeight, min: 120.0, max: 280.0, fallback: 200.0)
        self.throwMaxSpeed = Self.clamp(throwMaxSpeed, min: 450.0, max: 1300.0, fallback: 900.0)
        self.gravity = Self.clamp(gravity, min: 1100.0, max: 2400.0, fallback: 1650.0)
        self.autonomyEnabled = autonomyEnabled
        self.autonomyFrequencyScale = Self.clamp(autonomyFrequencyScale, min: 0.4, max: 1.8, fallback: 1.0)
        self.pocketFurnitureEnabled = pocketFurnitureEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PetLocomotionFeelConfig.default
        self.walkSpeed = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .walkSpeed)) ?? d.walkSpeed, min: 60.0, max: 160.0, fallback: d.walkSpeed)
        self.jogSpeed = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .jogSpeed)) ?? d.jogSpeed, min: 150.0, max: 320.0, fallback: d.jogSpeed)
        self.crouchWalkSpeed = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .crouchWalkSpeed)) ?? d.crouchWalkSpeed, min: 40.0, max: 110.0, fallback: d.crouchWalkSpeed)
        self.jumpAnticipationSeconds = Self.clamp((try? c.decodeIfPresent(TimeInterval.self, forKey: .jumpAnticipationSeconds)) ?? d.jumpAnticipationSeconds, min: 0.10, max: 0.26, fallback: d.jumpAnticipationSeconds)
        self.jumpLandRecoverySeconds = Self.clamp((try? c.decodeIfPresent(TimeInterval.self, forKey: .jumpLandRecoverySeconds)) ?? d.jumpLandRecoverySeconds, min: 0.12, max: 0.34, fallback: d.jumpLandRecoverySeconds)
        self.maxPounceHeight = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .maxPounceHeight)) ?? d.maxPounceHeight, min: 120.0, max: 280.0, fallback: d.maxPounceHeight)
        self.throwMaxSpeed = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .throwMaxSpeed)) ?? d.throwMaxSpeed, min: 450.0, max: 1300.0, fallback: d.throwMaxSpeed)
        self.gravity = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .gravity)) ?? d.gravity, min: 1100.0, max: 2400.0, fallback: d.gravity)
        self.autonomyEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .autonomyEnabled)) ?? d.autonomyEnabled
        self.autonomyFrequencyScale = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .autonomyFrequencyScale)) ?? d.autonomyFrequencyScale, min: 0.4, max: 1.8, fallback: d.autonomyFrequencyScale)
        self.pocketFurnitureEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .pocketFurnitureEnabled)) ?? d.pocketFurnitureEnabled
    }

    private static func clamp(_ value: Double, min lo: Double, max hi: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return Swift.max(lo, Swift.min(hi, value))
    }
}

/// 桌宠基础运动状态机（与 Hook 的 PetMood 正交，严格区分起跳前摇/升空/下落/落地与坐姿三段过渡）
public enum PetLocomotionState: String, Codable, Sendable, Equatable, CaseIterable {
    case idle
    case walk
    case jog
    case crouch
    case crouchWalk
    case jumpAnticipation
    case jumpAscend
    case jumpFall
    case jumpLand
    case sitEnter
    case sitIdle
    case sitExit
    case stretch
    case loungeSit
    case loungeNap
    case dragged

    /// 是否处于空中相位
    public var isAirborne: Bool {
        self == .jumpAscend || self == .jumpFall
    }

    /// 是否处于窗沿坐姿相关相位
    public var isSittingRelated: Bool {
        self == .sitEnter || self == .sitIdle || self == .sitExit
    }

    /// 是否处于地面口袋沙发小憩相关相位
    public var isLoungeState: Bool {
        self == .loungeSit || self == .loungeNap
    }

    /// 是否处于地面水平行进态
    public var isGroundLocomotion: Bool {
        self == .walk || self == .jog || self == .crouchWalk
    }

    /// 是否可被普通地面移动指令直接接管（起跳前摇、空中、落地硬直、被拖拽、坐姿过渡期均不可被普通移动打断）
    public var allowsGroundMoveOverride: Bool {
        switch self {
        case .idle, .walk, .jog, .crouch, .crouchWalk, .stretch:
            return true
        case .jumpAnticipation, .jumpAscend, .jumpFall, .jumpLand, .sitEnter, .sitIdle, .sitExit, .loungeSit, .loungeNap, .dragged:
            return false
        }
    }
}

/// 空中幻化坐具类型（悬浮发光弦月 / 星芒锚点短秋千）
public enum PetAerialSeatKind: String, Codable, Sendable, Equatable, CaseIterable {
    case none
    case crescentMoon
    case starSwing

    public var displayName: String {
        switch self {
        case .none: return "收起坐具"
        case .crescentMoon: return "悬浮弦月"
        case .starSwing: return "星月秋千"
        }
    }
}

/// 地面水平移动步态
public enum PetGroundGait: Sendable, Equatable {
    case walk
    case jog
    case crouchWalk
}

/// 运动状态机对外只读快照（供 AppKit / WebGL 渲染层直接消费）
public struct PetLocomotionSnapshot: Sendable, Equatable {
    public let state: PetLocomotionState
    /// 相对参考步速的归一化播放倍率（0 表示静止，行进时夹紧在 0.65...1.55 防滑步）
    public let speedRatio: Double
    public let facingLeft: Bool
    /// 当前速度向量（pt/s）
    public let velocity: CGVector
    /// 当前状态已停留时间（秒）
    public let stateElapsed: TimeInterval

    public init(
        state: PetLocomotionState,
        speedRatio: Double,
        facingLeft: Bool,
        velocity: CGVector,
        stateElapsed: TimeInterval
    ) {
        self.state = state
        self.speedRatio = speedRatio
        self.facingLeft = facingLeft
        self.velocity = velocity
        self.stateElapsed = stateElapsed
    }
}

/// 单步推进返回的离散事件（驱动音频/着陆缓冲/状态流转回调）
public struct PetLocomotionStepOutcome: Sendable, Equatable {
    public let snapshot: PetLocomotionSnapshot
    /// 本帧是否刚刚完成前摇并真正离地起跳
    public let didLaunchJump: Bool
    /// 本帧是否刚刚触地并进入落地缓冲（携带归一化冲击强度 0...1）
    public let landingImpactIntensity: Double
    /// 本帧是否刚完成 sitExit 准备脱离窗沿
    public let didCompleteSitExit: Bool

    public init(
        snapshot: PetLocomotionSnapshot,
        didLaunchJump: Bool = false,
        landingImpactIntensity: Double = 0.0,
        didCompleteSitExit: Bool = false
    ) {
        self.snapshot = snapshot
        self.didLaunchJump = didLaunchJump
        self.landingImpactIntensity = landingImpactIntensity
        self.didCompleteSitExit = didCompleteSitExit
    }
}

/// 确定性运动状态机：
/// 1) 强制起跳前摇（jumpAnticipation -> jumpAscend -> jumpFall -> jumpLand -> idle），彻底杜绝零前摇原地起飞；
/// 2) 强制坐姿三段过渡（sitEnter -> sitIdle -> sitExit）；
/// 3) 保证 dragged > AI 工作态 > 自主散步/潜行 的确定性优先级打断规则。
public struct PetLocomotionMachine: Sendable {
    public static let sitEnterDuration: TimeInterval = 0.48
    public static let sitExitDuration: TimeInterval = 0.36
    public static let stretchDuration: TimeInterval = 3.20

    public var feel: PetLocomotionFeelConfig
    public private(set) var state: PetLocomotionState = .idle
    public private(set) var facingLeft: Bool = false
    public private(set) var velocity: CGVector = .zero
    public private(set) var speedRatio: Double = 0.0
    public private(set) var stateElapsed: TimeInterval = 0.0

    /// 蓄力前摇结束后将要施加的发射速度向量
    private var pendingJumpVelocity: CGVector?
    /// sitExit 结束后是否应自动进入下落（例如高处窗沿起身跳下）
    private var fallAfterSitExit: Bool = false

    public init(feel: PetLocomotionFeelConfig = .default) {
        self.feel = feel
    }

    public var snapshot: PetLocomotionSnapshot {
        PetLocomotionSnapshot(
            state: state,
            speedRatio: speedRatio,
            facingLeft: facingLeft,
            velocity: velocity,
            stateElapsed: stateElapsed
        )
    }

    /// 计算从起点到目标高度的抛物线起跳初速（垂直高度严格受 maxPounceHeight 夹紧，禁止原地火箭垂直发射）
    public static func computeJumpVelocity(
        horizontalDelta: CGFloat,
        desiredRise: CGFloat,
        feel: PetLocomotionFeelConfig,
        allowCustomMaxRise: CGFloat? = nil
    ) -> CGVector {
        let g = CGFloat(feel.gravity)
        let riseCap = allowCustomMaxRise ?? CGFloat(feel.maxPounceHeight)
        let clampedRise = max(36.0, min(riseCap, desiredRise))
        let vy = sqrt(2.0 * g * clampedRise)
        let flightTime = max(0.24, (2.0 * vy) / g)
        // 水平方向按飞行时间估算自然前扑初速，并夹紧至合理范围防止超音速横飞
        let maxHorizSpeed = CGFloat(feel.jogSpeed) * 1.45
        let rawVx = horizontalDelta / flightTime
        let vx = max(-maxHorizSpeed, min(maxHorizSpeed, rawVx))
        return CGVector(dx: vx, dy: vy)
    }

    /// 最高优先级：拖拽拎起或松手
    public mutating func setDragged(_ isDragged: Bool) {
        if isDragged {
            pendingJumpVelocity = nil
            fallAfterSitExit = false
            velocity = .zero
            speedRatio = 0.0
            transition(to: .dragged)
        } else if state == .dragged {
            velocity = .zero
            speedRatio = 0.0
            transition(to: .idle)
        }
    }

    /// AI 工作态强优先级打断：当 Antigravity / Claude 进入思考、敲代码、庆祝或报错时，
    /// 立刻取消自由地面散步、潜行、伸懒腰、口袋沙发小憩与未起跳前摇，回归专注站姿（但绝不打断正在进行的拖拽、空中下落或端庄窗沿坐姿）。
    @discardableResult
    public mutating func interruptForWorkMood(_ mood: PetMood) -> Bool {
        guard mood != .idle else { return false }
        switch state {
        case .walk, .jog, .crouch, .crouchWalk, .jumpAnticipation, .stretch, .loungeSit, .loungeNap:
            pendingJumpVelocity = nil
            fallAfterSitExit = false
            velocity = .zero
            speedRatio = 0.0
            transition(to: .idle)
            return true
        case .idle, .jumpAscend, .jumpFall, .jumpLand, .sitEnter, .sitIdle, .sitExit, .dragged:
            return false
        }
    }

    /// 申请一次带前摇的抛物线起跳（仅在地面可起跳态受理；绝不跳过 jumpAnticipation）
    @discardableResult
    public mutating func requestJump(
        horizontalDelta: CGFloat,
        desiredRise: CGFloat,
        allowCustomMaxRise: CGFloat? = nil
    ) -> Bool {
        guard state.allowsGroundMoveOverride else { return false }
        let launch = Self.computeJumpVelocity(
            horizontalDelta: horizontalDelta,
            desiredRise: desiredRise,
            feel: feel,
            allowCustomMaxRise: allowCustomMaxRise
        )
        if abs(horizontalDelta) > 4.0 {
            facingLeft = horizontalDelta < 0
        }
        pendingJumpVelocity = launch
        velocity = .zero
        speedRatio = 0.0
        transition(to: .jumpAnticipation)
        return true
    }

    /// 申请指定初速的带前摇起跳（供切片 2 上窗沿精确轨迹使用；maxRiseHeight 允许按当前屏幕高度覆盖逗猫棒扑高上限）
    @discardableResult
    public mutating func requestJumpWithVelocity(_ launchVelocity: CGVector, maxRiseHeight: CGFloat = 1200.0) -> Bool {
        guard state.allowsGroundMoveOverride else { return false }
        let safeRiseCap = max(CGFloat(feel.maxPounceHeight), min(1400.0, maxRiseHeight))
        let maxVy = sqrt(2.0 * CGFloat(feel.gravity) * safeRiseCap)
        let clampedVx = max(-CGFloat(feel.throwMaxSpeed), min(CGFloat(feel.throwMaxSpeed), launchVelocity.dx))
        let clampedVy = max(140.0, min(maxVy, launchVelocity.dy))
        if abs(clampedVx) > 4.0 {
            facingLeft = clampedVx < 0
        }
        pendingJumpVelocity = CGVector(dx: clampedVx, dy: clampedVy)
        velocity = .zero
        speedRatio = 0.0
        transition(to: .jumpAnticipation)
        return true
    }

    /// 供外部抛掷/跳窗物理在空中每帧同步真实速度向量，保证过顶点后即时由 jumpAscend 切换为 jumpFall
    public mutating func syncAirborneVelocity(_ nextVelocity: CGVector) {
        guard state.isAirborne else { return }
        velocity = nextVelocity
        if abs(nextVelocity.dx) > 12.0 {
            facingLeft = nextVelocity.dx < 0
        }
        if state == .jumpAscend && nextVelocity.dy <= 0.0 {
            transition(to: .jumpFall)
        } else if state == .jumpFall && nextVelocity.dy > 40.0 {
            transition(to: .jumpAscend)
        }
    }

    /// 悬空直接进入自由下落/抛掷空中态（如松手、窗口关闭摔落）
    public mutating func beginAirborneFall(initialVelocity: CGVector = .zero) {
        guard state != .dragged else { return }
        pendingJumpVelocity = nil
        fallAfterSitExit = false
        let speed = hypot(initialVelocity.dx, initialVelocity.dy)
        let cap = CGFloat(feel.throwMaxSpeed)
        if speed > cap && speed > 0.001 {
            let s = cap / speed
            velocity = CGVector(dx: initialVelocity.dx * s, dy: initialVelocity.dy * s)
        } else {
            velocity = initialVelocity
        }
        if abs(velocity.dx) > 12.0 {
            facingLeft = velocity.dx < 0
        }
        speedRatio = 0.0
        transition(to: velocity.dy > 20.0 ? .jumpAscend : .jumpFall)
    }

    /// 地面移动意图（walk / jog / crouchWalk），自动按参考步速归一化 speedRatio 防滑步
    public mutating func setGroundMove(gait: PetGroundGait, facingLeft: Bool, actualSpeed: Double) {
        guard state.allowsGroundMoveOverride else { return }
        self.facingLeft = facingLeft
        let refSpeed: Double
        let targetState: PetLocomotionState
        switch gait {
        case .walk:
            refSpeed = max(1.0, feel.walkSpeed)
            targetState = .walk
        case .jog:
            refSpeed = max(1.0, feel.jogSpeed)
            targetState = .jog
        case .crouchWalk:
            refSpeed = max(1.0, feel.crouchWalkSpeed)
            targetState = .crouchWalk
        }
        let clampedSpeed = max(0.0, actualSpeed)
        if clampedSpeed < 4.0 {
            if state == .crouchWalk {
                transition(to: .crouch)
            } else {
                transition(to: .idle)
            }
            speedRatio = 0.0
            velocity = .zero
            return
        }
        speedRatio = max(0.65, min(1.55, clampedSpeed / refSpeed))
        velocity = CGVector(dx: facingLeft ? -clampedSpeed : clampedSpeed, dy: 0)
        if state != targetState {
            transition(to: targetState)
        }
    }

    /// 进入原地伏低蓄力/潜行瞄准（逗猫棒高悬或起跳前瞄准）
    public mutating func setCrouching(facingLeft: Bool) {
        guard state.allowsGroundMoveOverride else { return }
        self.facingLeft = facingLeft
        velocity = .zero
        speedRatio = 0.0
        if state != .crouch {
            transition(to: .crouch)
        }
    }

    /// 停止地面移动并回到待机（可选同时更新朝向，不破坏空中、前摇、落地缓冲、坐姿与拖拽）
    public mutating func stopGroundMove(facingLeft newFacingLeft: Bool? = nil) {
        if let newFacingLeft {
            self.facingLeft = newFacingLeft
        }
        guard state.allowsGroundMoveOverride else { return }
        velocity = .zero
        speedRatio = 0.0
        if state != .idle {
            transition(to: .idle)
        }
    }

    /// 进入窗沿三段坐姿（sitEnter -> 自动衔接 sitIdle）
    public mutating func beginSitTransition() {
        guard state != .dragged else { return }
        pendingJumpVelocity = nil
        fallAfterSitExit = false
        velocity = .zero
        speedRatio = 0.0
        if state != .sitEnter && state != .sitIdle {
            transition(to: .sitEnter)
        }
    }

    /// 从窗沿起身（sitExit -> 完成后按参数进下落或待机）
    public mutating func beginSitExit(dropAfterExit: Bool) {
        guard state == .sitEnter || state == .sitIdle || state.isLoungeState else { return }
        fallAfterSitExit = dropAfterExit
        velocity = .zero
        speedRatio = 0.0
        transition(to: .sitExit)
    }

    /// 原地伸大懒腰（约 3.2s 后自动回到 idle）
    @discardableResult
    public mutating func beginStretch() -> Bool {
        guard state == .idle || state == .walk || state == .jog || state == .crouch else { return false }
        pendingJumpVelocity = nil
        velocity = .zero
        speedRatio = 0.0
        transition(to: .stretch)
        return true
    }

    /// 地面召唤口袋小沙发坐下歇脚
    @discardableResult
    public mutating func beginLoungeSit() -> Bool {
        guard state != .dragged, !state.isAirborne, !state.isSittingRelated else { return false }
        pendingJumpVelocity = nil
        fallAfterSitExit = false
        velocity = .zero
        speedRatio = 0.0
        if state != .loungeSit {
            transition(to: .loungeSit)
        }
        return true
    }

    /// 在口袋小沙发上歪靠/蜷缩打盹
    @discardableResult
    public mutating func beginLoungeNap() -> Bool {
        guard state != .dragged, !state.isAirborne, !state.isSittingRelated else { return false }
        pendingJumpVelocity = nil
        fallAfterSitExit = false
        velocity = .zero
        speedRatio = 0.0
        if state != .loungeNap {
            transition(to: .loungeNap)
        }
        return true
    }

    /// 从口袋小沙发优雅起身并收起家具（经 sitExit 过渡回 idle）
    @discardableResult
    public mutating func exitLounge() -> Bool {
        guard state.isLoungeState else { return false }
        beginSitExit(dropAfterExit: false)
        return true
    }

    /// 立即退出伸懒腰/口袋沙发回到 idle（供玩具追逐、跳窗或关闭开关时瞬时切换）
    @discardableResult
    public mutating func exitLoungeOrStretchImmediately() -> Bool {
        guard state.isLoungeState || state == .stretch else { return false }
        pendingJumpVelocity = nil
        fallAfterSitExit = false
        velocity = .zero
        speedRatio = 0.0
        transition(to: .idle)
        return true
    }

    /// 立即强制退出坐姿相位（sitEnter / sitIdle / sitExit）回到 idle，供空中坐具被动收起/切玩具/重置位置时解除状态锁
    @discardableResult
    public mutating func exitSittingImmediately() -> Bool {
        guard state.isSittingRelated else { return false }
        pendingJumpVelocity = nil
        fallAfterSitExit = false
        velocity = .zero
        speedRatio = 0.0
        transition(to: .idle)
        return true
    }

    /// 外部物理判定触地时调用（进入落地屈膝缓冲 jumpLand）
    @discardableResult
    public mutating func notifyLanded(impactSpeedY: CGFloat) -> Double {
        guard state.isAirborne else { return 0.0 }
        let intensity = max(0.25, min(1.0, Double(abs(impactSpeedY)) / 1050.0))
        velocity = .zero
        speedRatio = 0.0
        transition(to: .jumpLand)
        return intensity
    }

    /// 推进单帧时间（负责前摇计时离地、空中重力推进、落地恢复与坐姿进出自动衔接）
    public mutating func step(dt: TimeInterval, isGrounded: Bool) -> PetLocomotionStepOutcome {
        let clampedDt = max(0.001, min(0.08, dt))
        stateElapsed += clampedDt

        switch state {
        case .jumpAnticipation:
            if stateElapsed >= feel.jumpAnticipationSeconds {
                let launch = pendingJumpVelocity ?? CGVector(dx: 0, dy: sqrt(2.0 * CGFloat(feel.gravity) * 80.0))
                pendingJumpVelocity = nil
                velocity = launch
                transition(to: .jumpAscend)
                return PetLocomotionStepOutcome(snapshot: snapshot, didLaunchJump: true)
            }
            return PetLocomotionStepOutcome(snapshot: snapshot)

        case .jumpAscend:
            velocity.dy -= CGFloat(feel.gravity * clampedDt)
            if velocity.dy <= 0.0 {
                transition(to: .jumpFall)
            }
            return PetLocomotionStepOutcome(snapshot: snapshot)

        case .jumpFall:
            velocity.dy -= CGFloat(feel.gravity * clampedDt)
            if isGrounded && velocity.dy <= 0.0 {
                let impact = notifyLanded(impactSpeedY: velocity.dy)
                return PetLocomotionStepOutcome(snapshot: snapshot, landingImpactIntensity: impact)
            }
            return PetLocomotionStepOutcome(snapshot: snapshot)

        case .jumpLand:
            if stateElapsed >= feel.jumpLandRecoverySeconds {
                transition(to: .idle)
            }
            return PetLocomotionStepOutcome(snapshot: snapshot)

        case .sitEnter:
            if stateElapsed >= Self.sitEnterDuration {
                transition(to: .sitIdle)
            }
            return PetLocomotionStepOutcome(snapshot: snapshot)

        case .sitExit:
            if stateElapsed >= Self.sitExitDuration {
                let shouldDrop = fallAfterSitExit
                fallAfterSitExit = false
                if shouldDrop {
                    transition(to: .jumpFall)
                } else {
                    transition(to: .idle)
                }
                return PetLocomotionStepOutcome(snapshot: snapshot, didCompleteSitExit: true)
            }
            return PetLocomotionStepOutcome(snapshot: snapshot)

        case .stretch:
            if stateElapsed >= Self.stretchDuration {
                transition(to: .idle)
            }
            return PetLocomotionStepOutcome(snapshot: snapshot)

        case .idle, .walk, .jog, .crouch, .crouchWalk, .sitIdle, .loungeSit, .loungeNap, .dragged:
            return PetLocomotionStepOutcome(snapshot: snapshot)
        }
    }

    private mutating func transition(to next: PetLocomotionState) {
        state = next
        stateElapsed = 0.0
    }
}
