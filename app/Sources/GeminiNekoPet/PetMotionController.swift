import AppKit
import NekoCore

/// 桌宠位移与物理运动协调器：负责脚底锚定缩放、桌面巡逻散步、松手自由落体缓冲与边缘吸附
@MainActor
final class PetMotionController {
    static let wanderTickSeconds: TimeInterval = 0.05

    unowned let petPanel: NonActivatingPanel
    let viewModel: PetViewModel
    let live2DHostView: Live2DHostView
    let onRepositionBubble: () -> Void
    var onWindowSittingChanged: ((Bool, String?) -> Void)?
    var onDragStateChanged: ((Bool) -> Void)?
    var onCheckCozyRoomEdgeDock: (() -> Bool)?
    var isToyActiveProvider: (() -> Bool)?

    var config: AppConfig
    let windowSittingTracker = WindowSittingTracker()
    let positionStore = PetPositionStore()
    var locomotion: PetLocomotionMachine
    var autonomyDirector = PetAutonomyDirector(initialDelay: 4.5)
    var activeStrollTargetX: CGFloat?
    var activeWindowJumpPlan: WindowJumpPlan?
    var airborneVelocity: CGVector = .zero
    var airbornePreferredWindow: UInt32?
    /// 仅手动拖拽抛掷/显式跳窗下落才允许落到第三方窗口顶边；其它下落禁止误吸窗口
    var allowWindowLandingOnDrop: Bool = false
    private var wanderTimer: Timer?
    private var isPaused = false

    var isDraggingPet = false
    var isFalling = false
    var isEdgePeeking = false
    var edgePeekSide: CGFloat = 0 // -1 左边缘, +1 右边缘
    var fallStartHeightAboveFloor: CGFloat = 0.0
    var hopChase = ChibiHopChase()
    /// 有专用图的角色用这一套；没有的还用上面的蹦跳
    var playfulChase: (any ToyChase)? = PetPlayfulChase()
    var chasePersona: PersonaVoice = .neko
    /// 动画版按需预解码帧槽归属，彻底防止散步与思考的同名 front.webp 串槽或加载死锁
    enum StrollFrameSlot: Equatable {
        case empty
        case idleStroll(PersonaVoice)
        case thinkingPace(PersonaVoice)
    }

    /// 动画版空闲小范围自主散步与 AI 思考慢踱步状态机
    var idleStroll = ChibiIdleStroll()
    var thinkingPace = ChibiThinkingPace()
    var strollFrameSlot: StrollFrameSlot = .empty
    var strollLoadGeneration: UInt64 = 0
    var isLoadingIdleStrollFrames = false
    var isLoadingThinkingPaceFrames = false
    var onMotionFramesReady: (() -> Void)?
    var isIdleStrollAllowedProvider: (() -> Bool)?
    var isThinkingPaceAllowedProvider: (() -> Bool)?
    var usesPlayfulChase: Bool { !viewModel.chaseFrames.isEmpty && playfulChase != nil }
    /// 羽毛在她手里
    var isHoldingFeather: Bool { usesPlayfulChase && (playfulChase?.isHolding ?? false) }
    /// 这一帧她碰到羽毛的力道
    var featherPush: CGVector? { usesPlayfulChase ? playfulChase?.featherPush : nil }

    var isSittingOnWindow: Bool {
        windowSittingTracker.isAttached
    }

    var currentLocomotionState: PetLocomotionState {
        locomotion.state
    }

    var isLoungingOnSofa: Bool {
        locomotion.state.isLoungeState
    }

    var isNappingOnSofa: Bool {
        locomotion.state == .loungeNap
    }

    var currentSitEmbedOffset: CGFloat {
        let base = PetPositionGeometry.sitEmbedOffset(forScale: config.petScale)
        if config.renderMode == .vrm && viewModel.isLive2DActive {
            // 3D VRM 臀部坐平面约在窗口高度 35% 处，下沉嵌入让裙摆/臀部真正坐在窗框上、双小腿自然垂出晃动
            return max(base, petPanel.frame.height * 0.35)
        }
        return base
    }

    init(
        petPanel: NonActivatingPanel,
        viewModel: PetViewModel,
        live2DHostView: Live2DHostView,
        config: AppConfig,
        onRepositionBubble: @escaping () -> Void
    ) {
        self.petPanel = petPanel
        self.viewModel = viewModel
        self.live2DHostView = live2DHostView
        self.config = config
        self.locomotion = PetLocomotionMachine(feel: config.locomotionFeel)
        self.onRepositionBubble = onRepositionBubble
    }

    func updateConfig(_ newConfig: AppConfig) {
        self.config = newConfig
        self.locomotion.feel = newConfig.locomotionFeel
        if !newConfig.wanderEnabled || !newConfig.locomotionFeel.autonomyEnabled {
            activeStrollTargetX = nil
            if locomotion.state.isGroundLocomotion && activeWindowJumpPlan == nil {
                locomotion.stopGroundMove()
                syncLocomotionToView()
            }
        }
        if !newConfig.windowSittingEnabled {
            activeWindowJumpPlan = nil
            if windowSittingTracker.isAttached {
                detachFromWindowAndDrop()
            }
        }
        if !newConfig.locomotionFeel.pocketFurnitureEnabled && locomotion.state.isLoungeState {
            locomotion.exitLounge()
            syncLocomotionToView()
        }
        if !newConfig.edgePeekingEnabled && isEdgePeeking {
            exitEdgePeekIfNeeded()
        }
        if newConfig.renderMode == .lite && windowSittingTracker.isAttached {
            windowSittingTracker.detach()
            onWindowSittingChanged?(false, nil)
        }
    }

    func startWanderTimer() {
        guard !isPaused, config.renderMode != .lite, !viewModel.isVRMFailedFallback, !isCozyRoomActive else { return }
        wanderTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: Self.wanderTickSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.stepWander()
            }
        }
        timer.tolerance = 0.01
        wanderTimer = timer
    }

    /// 隐藏态、小房间、简洁模式或 VRM 回退 2D 时彻底暂停 20Hz 漫游定时器，避免后台无意义空唤醒
    func setPaused(_ requested: Bool, dropIfAirborne: Bool = true) {
        let paused = requested || config.renderMode == .lite || viewModel.isVRMFailedFallback || isCozyRoomActive
        guard isPaused != paused else { return }
        isPaused = paused
        if paused {
            wanderTimer?.invalidate()
            wanderTimer = nil
            activeStrollTargetX = nil
            activeWindowJumpPlan = nil
            isFalling = false
            airborneVelocity = .zero
            airbornePreferredWindow = nil
            isDraggingPet = false
            locomotion.setDragged(false)
            locomotion.exitLoungeOrStretchImmediately()
            locomotion.stopGroundMove()
            syncLocomotionToView()
        } else {
            autonomyDirector.resetCooldown(seconds: 3.0)
            startWanderTimer()
            // 隐藏/全屏恢复时若停在半空，自动平滑落回地面；切出小房间时由缩窗流程控制，不触发惊慌下落
            if dropIfAirborne && !isCozyRoomActive && !windowSittingTracker.isAttached {
                if let visible = (petPanel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
                    let floorY = visible.minY + CGFloat(config.screenEdgeMargin)
                    if petPanel.frame.minY > floorY + 26.0 {
                        beginGravityDropOrSnap(allowWindowLanding: false)
                    }
                }
            }
        }
    }

    func stopAll() {
        wanderTimer?.invalidate()
        wanderTimer = nil
        windowSittingTracker.stop()
    }

    func pauseWanderingBriefly(seconds: TimeInterval) {
        activeStrollTargetX = nil
        if activeWindowJumpPlan == nil {
            locomotion.stopGroundMove()
            syncLocomotionToView()
        }
        autonomyDirector.resetCooldown(seconds: max(2.0, seconds))
    }

    /// 手动触发：在原地召唤 3D 口袋星月小沙发坐下
    func triggerLoungeSit() {
        guard !isPaused, !isDraggingPet, !isFalling else { return }
        if isEdgePeeking { exitEdgePeekIfNeeded() }
        if windowSittingTracker.isAttached {
            detachFromWindowAndDrop()
            return
        }
        activeStrollTargetX = nil
        activeWindowJumpPlan = nil
        if locomotion.beginLoungeSit() {
            autonomyDirector.resetCooldown(seconds: 22.0)
            syncLocomotionToView()
        }
    }

    /// 手动触发：在口袋小沙发上歪靠/蜷缩打盹
    func triggerLoungeNap() {
        guard !isPaused, !isDraggingPet, !isFalling else { return }
        if isEdgePeeking { exitEdgePeekIfNeeded() }
        if windowSittingTracker.isAttached {
            detachFromWindowAndDrop()
            return
        }
        activeStrollTargetX = nil
        activeWindowJumpPlan = nil
        if locomotion.beginLoungeNap() {
            autonomyDirector.resetCooldown(seconds: 26.0)
            syncLocomotionToView()
        }
    }

    /// 手动触发：从口袋小沙发起身并收起家具
    func standUpFromLounge() {
        activeStrollTargetX = nil
        if locomotion.exitLounge() {
            autonomyDirector.resetCooldown(seconds: 10.0)
            syncLocomotionToView()
        }
    }

    /// 打盹时被轻点/摸头：温柔惊醒并坐回沙发上
    @discardableResult
    func wakeFromLoungeNapIfNeeded() -> Bool {
        guard locomotion.state == .loungeNap else { return false }
        if locomotion.beginLoungeSit() {
            autonomyDirector.resetCooldown(seconds: 14.0)
            syncLocomotionToView()
            return true
        }
        return false
    }

    /// AI 工作态（thinking / coding / celebrating / apologizing）强优先级打断地面漫游、跳窗计划、伸懒腰、口袋沙发与潜行
    func interruptForWorkMood(_ mood: PetMood) {
        guard mood != .idle else { return }
        activeStrollTargetX = nil
        if let plan = activeWindowJumpPlan, plan.phase != .flyingToWindow {
            activeWindowJumpPlan = nil
        }
        autonomyDirector.resetCooldown(seconds: 5.0)
        if locomotion.interruptForWorkMood(mood) {
            syncLocomotionToView()
        }
    }

    /// 将 Locomotion FSM 状态与速度倍率同步至视图层与 3D VRM 引擎
    func syncLocomotionToView() {
        let snap = locomotion.snapshot
        let walkingNow = snap.state.isGroundLocomotion
        if viewModel.isWalking != walkingNow {
            viewModel.isWalking = walkingNow
        }
        if viewModel.facingLeft != snap.facingLeft {
            viewModel.facingLeft = snap.facingLeft
            if viewModel.isLive2DActive {
                live2DHostView.setFacingLeft(snap.facingLeft)
            }
        }
        live2DHostView.setLocomotion(snap.state, speedRatio: snap.speedRatio)
    }

    var isCozyRoomActive: Bool {
        config.displayMode == .cozyRoom && config.renderMode == .vrm && !viewModel.isVRMFailedFallback
    }

    /// 30Hz 统一物理与运动状态机推进（由 PetTrackingCoordinator 驱动）
    func stepPhysics(dt: TimeInterval) {
        guard !isPaused, !isCozyRoomActive else { return }

        // 1. 优先推进跳上窗沿序列（小跑至窗下 → 蓄力前摇 → 抛物线跃上 → 命中窗沿落座）
        if let plan = activeWindowJumpPlan {
            stepWindowJumpSequence(plan: plan, dt: dt)
        }

        // 2. 推进抛掷/自由落体抛物线与窗口顶边单向平台碰撞
        if isFalling {
            stepGravityDrop(dt: dt)
            return
        }

        let hostScreen = NSScreen.screens.first(where: { $0.frame.intersects(petPanel.frame) }) ?? NSScreen.main ?? NSScreen.screens.first
        let margin = CGFloat(config.screenEdgeMargin)
        let floorY = (hostScreen?.visibleFrame.minY ?? 0.0) + margin
        let isGrounded = petPanel.frame.minY <= floorY + 2.0

        // 3. 推进前摇计时、空中弧线、落地缓冲与坐姿进出衔接
        let prevState = locomotion.state
        let outcome = locomotion.step(dt: dt, isGrounded: isGrounded)

        if outcome.didLaunchJump && activeWindowJumpPlan?.phase == .waitingAnticipation {
            // 跳窗前摇结束，正式进入抛掷抛物线飞行以精准落到目标窗沿
            activeWindowJumpPlan?.phase = .flyingToWindow
            isFalling = true
            airborneVelocity = outcome.snapshot.velocity
            airbornePreferredWindow = activeWindowJumpPlan?.platform.windowNumber
            fallStartHeightAboveFloor = max(60.0, petPanel.frame.minY - floorY)
            syncLocomotionToView()
            return
        }

        if outcome.snapshot.state.isAirborne, let visible = hostScreen?.visibleFrame {
            let clampedDt = CGFloat(max(0.001, min(0.08, dt)))
            let minX = visible.minX + margin
            let maxX = max(minX, visible.maxX - petPanel.frame.width - margin)
            let maxY = max(floorY, visible.maxY - petPanel.frame.height - margin)

            var nextOrigin = petPanel.frame.origin
            nextOrigin.x = max(minX, min(maxX, nextOrigin.x + outcome.snapshot.velocity.dx * clampedDt))
            nextOrigin.y += outcome.snapshot.velocity.dy * clampedDt
            if nextOrigin.y >= maxY {
                nextOrigin.y = maxY
            } else if nextOrigin.y <= floorY {
                nextOrigin.y = floorY
                let impact = locomotion.notifyLanded(impactSpeedY: outcome.snapshot.velocity.dy)
                if impact > 0, viewModel.isLive2DActive, config.renderMode == .vrm {
                    live2DHostView.triggerVRMLandingImpact(impact)
                }
            }
            if abs(nextOrigin.x - petPanel.frame.origin.x) > 0.2 || abs(nextOrigin.y - petPanel.frame.origin.y) > 0.2 {
                petPanel.setFrameOrigin(nextOrigin)
                onRepositionBubble()
            }
        }

        if outcome.landingImpactIntensity > 0, viewModel.isLive2DActive, config.renderMode == .vrm {
            live2DHostView.triggerVRMLandingImpact(outcome.landingImpactIntensity)
        }
        if outcome.didCompleteSitExit && locomotion.state == .jumpFall {
            beginGravityDropOrSnap(initialVelocity: CGVector(dx: 0, dy: -40), graceful: true)
        }
        if prevState != locomotion.state || outcome.didLaunchJump || outcome.landingImpactIntensity > 0 {
            syncLocomotionToView()
        }
    }

    func animatePanelOrigin(to origin: NSPoint, duration: TimeInterval) {
        var nextFrame = petPanel.frame
        nextFrame.origin = origin
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            petPanel.animator().setFrame(nextFrame, display: true)
        } completionHandler: { [weak self] in
            Task { @MainActor in
                self?.onRepositionBubble()
            }
        }
    }

    func setFacingLeft(_ flag: Bool, dt: TimeInterval) {
        viewModel.facingLeft = flag
        if isFalling {
            stepGravityDrop(dt: dt)
        }
        if viewModel.isLive2DActive {
            live2DHostView.setFacingLeft(flag)
        }
    }
}
