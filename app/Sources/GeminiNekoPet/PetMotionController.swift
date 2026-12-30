import AppKit
import NekoCore

/// 桌宠位移与物理运动协调器：负责脚底锚定缩放、桌面巡逻散步、松手自由落体缓冲与边缘吸附
@MainActor
final class PetMotionController {
    private static let wanderTickSeconds: TimeInterval = 0.05

    private unowned let petPanel: NonActivatingPanel
    private let viewModel: PetViewModel
    private let live2DHostView: Live2DHostView
    private let onRepositionBubble: () -> Void
    var onWindowSittingChanged: ((Bool, String?) -> Void)?
    var onDragStateChanged: ((Bool) -> Void)?
    var onCheckCozyRoomEdgeDock: (() -> Bool)?
    var isToyActiveProvider: (() -> Bool)?

    private var config: AppConfig
    private let windowSittingTracker = WindowSittingTracker()
    private let positionStore = PetPositionStore()
    private var locomotion: PetLocomotionMachine
    private var autonomyDirector = PetAutonomyDirector(initialDelay: 4.5)
    private var activeStrollTargetX: CGFloat?
    private var activeWindowJumpPlan: WindowJumpPlan?
    private var airborneVelocity: CGVector = .zero
    private var airbornePreferredWindow: UInt32?
    /// 仅手动拖拽抛掷/显式跳窗下落才允许落到第三方窗口顶边；其它下落禁止误吸窗口
    private var allowWindowLandingOnDrop: Bool = false
    private var wanderTimer: Timer?
    private var isPaused = false

    var isDraggingPet = false
    private(set) var isFalling = false
    private(set) var isEdgePeeking = false
    private var edgePeekSide: CGFloat = 0 // -1 左边缘, +1 右边缘
    private var fallStartHeightAboveFloor: CGFloat = 0.0
    private var hopChase = ChibiHopChase()
    /// 有专用图的角色用这一套；没有的还用上面的蹦跳
    private var playfulChase: any ToyChase = PetPlayfulChase()
    private var chasePersona: PersonaVoice = .neko
    private var usesPlayfulChase: Bool { !viewModel.chaseFrames.isEmpty }
    /// 羽毛在她手里
    var isHoldingFeather: Bool { usesPlayfulChase && playfulChase.isHolding }
    /// 这一帧她碰到羽毛的力道
    var featherPush: CGVector? { usesPlayfulChase ? playfulChase.featherPush : nil }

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

    private var currentSitEmbedOffset: CGFloat {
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
    private func syncLocomotionToView() {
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

    private var isCozyRoomActive: Bool {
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

    private func stepWindowJumpSequence(plan: WindowJumpPlan, dt: TimeInterval) {
        guard !isDraggingPet, !windowSittingTracker.isAttached else {
            activeWindowJumpPlan = nil
            return
        }
        guard plan.phase == .approachingTakeoff else { return }
        guard let visible = (petPanel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else {
            activeWindowJumpPlan = nil
            return
        }

        let clampedDt = CGFloat(max(0.001, min(0.08, dt)))
        let margin = CGFloat(config.screenEdgeMargin)
        let floorY = visible.minY + margin
        let dx = plan.takeoffOriginX - petPanel.frame.minX

        if abs(dx) > 22.0 {
            let dir: CGFloat = dx >= 0 ? 1.0 : -1.0
            let runSpeed = CGFloat(max(config.locomotionFeel.jogSpeed, 170.0))
            let stepX = dir * min(abs(dx), runSpeed * clampedDt)
            let nextX = petPanel.frame.minX + stepX
            let actualSpeed = abs(stepX) / max(0.001, clampedDt)
            petPanel.setFrameOrigin(NSPoint(x: nextX, y: min(petPanel.frame.minY, floorY + 2.0) == floorY + 2.0 ? petPanel.frame.minY : floorY))
            onRepositionBubble()
            locomotion.setGroundMove(gait: .jog, facingLeft: dir < 0, actualSpeed: Double(actualSpeed))
            syncLocomotionToView()
        } else {
            // 已抵达窗下起跳点：进入 0.16s 蹲蓄前摇，随后发射抛物线跃上目标窗沿
            let launch = plan.computeLaunchVelocity(
                from: petPanel.frame.origin,
                petHeight: petPanel.frame.height,
                visibleFrame: visible,
                edgeMargin: margin,
                gravity: CGFloat(config.locomotionFeel.gravity)
            )
            let maxScreenRise = max(400.0, visible.height - petPanel.frame.height)
            if locomotion.requestJumpWithVelocity(launch, maxRiseHeight: maxScreenRise) {
                activeWindowJumpPlan?.phase = .waitingAnticipation
                syncLocomotionToView()
            } else {
                activeWindowJumpPlan = nil
            }
        }
    }

    func handleDragMoved(tilt: Double) {
        if isCozyRoomActive {
            // 小房间模式硬互斥：左键拖拽仅用于平滑移窗，绝不触发拎起姿态与自由落体
            isDraggingPet = true
            onRepositionBubble()
            return
        }
        let wasDragging = isDraggingPet
        isDraggingPet = true
        isFalling = false
        isEdgePeeking = false
        airborneVelocity = .zero
        airbornePreferredWindow = nil
        activeStrollTargetX = nil
        activeWindowJumpPlan = nil
        if windowSittingTracker.isAttached {
            windowSittingTracker.detach()
            onWindowSittingChanged?(false, nil)
        }
        locomotion.setDragged(true)
        syncLocomotionToView()
        if !wasDragging {
            onDragStateChanged?(true)
        }
        onRepositionBubble()
        if viewModel.isLive2DActive {
            live2DHostView.setGrabState(isGrabbed: true, tiltRad: tilt)
        }
    }

    func handleDragEnded(releaseVelocity: CGVector = .zero) {
        if isCozyRoomActive {
            isDraggingPet = false
            if onCheckCozyRoomEdgeDock?() == true {
                return
            }
            snapToNearestScreenEdgeIfClose()
            return
        }
        isDraggingPet = false
        locomotion.setDragged(false)
        syncLocomotionToView()
        onDragStateChanged?(false)
        pauseWanderingBriefly(seconds: 4.5)

        if viewModel.isLive2DActive {
            live2DHostView.setGrabState(isGrabbed: false, tiltRad: 0)
        }

        // 简洁模式 / VRM 回退 2D：放哪儿就待在哪儿
        if config.renderMode == .lite || viewModel.isVRMFailedFallback {
            snapToNearestScreenEdgeIfClose()
            saveCurrentPositionIfStable()
            return
        }

        // 按配置上限限幅松手抛掷速度
        let maxThrow = CGFloat(config.locomotionFeel.throwMaxSpeed)
        let rawSpeed = hypot(releaseVelocity.dx, releaseVelocity.dy)
        let clampedVelocity: CGVector
        if rawSpeed > maxThrow && rawSpeed > 0.001 {
            let s = maxThrow / rawSpeed
            clampedVelocity = CGVector(dx: releaseVelocity.dx * s, dy: releaseVelocity.dy * s)
        } else {
            clampedVelocity = releaseVelocity
        }
        let hasThrowImpulse = hypot(clampedVelocity.dx, clampedVelocity.dy) >= 85.0

        // 若无明显甩出冲量，优先原地贴近吸附到窗口顶边或屏边探头
        if !hasThrowImpulse {
            if config.windowSittingEnabled,
               let match = windowSittingTracker.findSnapCandidate(for: petPanel.frame, sitEmbedOffset: currentSitEmbedOffset) {
                attachAndSit(on: match.candidate, targetOriginY: match.targetOriginY)
                return
            }
            if config.edgePeekingEnabled && trySnapToEdgePeek() {
                return
            }
        }

        if viewModel.isLive2DActive {
            if config.renderMode == .vrm {
                beginGravityDropOrSnap(initialVelocity: clampedVelocity, allowWindowLanding: true)
            } else {
                snapToNearestScreenEdgeIfClose()
            }
        } else {
            beginGravityDropOrSnap(initialVelocity: clampedVelocity, allowWindowLanding: true)
        }
    }

    /// 触发「坐到当前最靠前的可见窗口顶边」：优先选上方留有净空的可见窗口，若全为贴顶最大化窗口则依然真坐其顶边安全区（绝不偷换成坐沙发）
    @discardableResult
    func sitOnFrontmostWindow() -> String? {
        let platforms = windowSittingTracker.visibleWindowPlatforms(
            petHeight: petPanel.frame.height,
            petWidth: petPanel.frame.width,
            sitEmbedOffset: currentSitEmbedOffset,
            allowTopEdgeFallback: true
        )
        guard let platform = platforms.first else {
            return nil
        }
        beginJumpOntoWindow(platform)
        return platform.ownerName
    }

    private func beginJumpOntoWindow(_ platform: PetWindowPlatform) {
        guard let visible = (petPanel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else {
            return
        }
        isFalling = false
        isEdgePeeking = false
        activeStrollTargetX = nil
        if windowSittingTracker.isAttached {
            windowSittingTracker.detach()
            onWindowSittingChanged?(false, nil)
        }
        locomotion.exitLoungeOrStretchImmediately()
        autonomyDirector.resetCooldown(seconds: 8.0)
        var plan = WindowJumpPlan.make(
            petFrame: petPanel.frame,
            platform: platform,
            visibleFrame: visible,
            edgeMargin: CGFloat(config.screenEdgeMargin)
        )
        // 若已在目标落座点附近（≤ 260pt），直接原地起跳飞上窗沿，不再绕路跑到起跳点
        if abs(petPanel.frame.minX - plan.landingOriginX) <= 260.0 {
            plan = WindowJumpPlan(
                platform: platform,
                takeoffOriginX: petPanel.frame.minX,
                landingOriginX: plan.landingOriginX,
                phase: .approachingTakeoff
            )
        }
        activeWindowJumpPlan = plan
    }

    func detachFromWindowAndDrop() {
        guard windowSittingTracker.isAttached else { return }
        windowSittingTracker.detach()
        // 先切 sitExit 动捕再通知 activity 退出坐姿，让 Sitting_Exit 从 Sitting_Idle_Loop 直接交叉淡入
        locomotion.beginSitExit(dropAfterExit: true)
        syncLocomotionToView()
        onWindowSittingChanged?(false, nil)
    }

    /// 10Hz 巡检已坐窗口位置，跟随拖动；切 Space 期间自动冻结，窗口真消失则平滑下落
    func stepSittingTrack() {
        guard windowSittingTracker.isAttached, !isDraggingPet else { return }
        switch windowSittingTracker.pollAttachedWindow() {
        case .frozen:
            return
        case .attached(let nsFrame, _):
            let desired = windowSittingTracker.targetPetOrigin(
                for: nsFrame,
                petSize: petPanel.frame.size,
                sitEmbedOffset: currentSitEmbedOffset
            )
            let cur = petPanel.frame.origin
            if abs(desired.x - cur.x) > 1.0 || abs(desired.y - cur.y) > 1.0 {
                petPanel.setFrameOrigin(desired)
                onRepositionBubble()
            }
        case .detached:
            onWindowSittingChanged?(false, nil)
            beginGravityDropOrSnap()
        }
    }

    /// 退出贴边半身探头，优雅滑回屏幕内侧完整现身
    func exitEdgePeekIfNeeded() {
        guard isEdgePeeking else { return }
        isEdgePeeking = false
        edgePeekSide = 0
        snapToNearestScreenEdgeIfClose()
    }

    /// 正在追玩具时该画成什么样；没在玩就是 nil
    var toyChaseState: SpriteRenderState? {
        guard isToyActiveProvider?() == true else { return nil }
        if usesPlayfulChase {
            let side: CGFloat = playfulChase.facingLeft ? -1 : 1
            return SpriteRenderState(
                pose: playfulChase.isAirborne ? .leap : .ready,
                scaleX: 1 / sqrt(playfulChase.stretch),
                scaleY: playfulChase.stretch,
                rotationDeg: playfulChase.lean * Double(side),
                facingScaleX: side,
                chaseFrame: playfulChase.frameName
            )
        }
        let facing: CGFloat = hopChase.facingLeft ? -1 : 1
        return SpriteRenderState(
            pose: hopChase.pose == .leap ? .leap : .ready,
            scaleX: 2 - hopChase.stretch,
            scaleY: hopChase.stretch,
            rotationDeg: hopChase.tilt * Double(facing),
            facingScaleX: facing
        )
    }

    /// 2D 模式追玩具：一跳一跳地扑过去。逗猫棒追鼠标，毛线球回到桌面底边去够
    func stepToyChase(_ target: NSPoint, isYarnBall: Bool, dt: TimeInterval) {
        guard !isDraggingPet else {
            hopChase = ChibiHopChase()
            playfulChase = chasePersona.makeToyChase()
            return
        }
        // 玩到一半换了角色，动作也要跟着换
        if chasePersona != config.personaVoice {
            chasePersona = config.personaVoice
            playfulChase = chasePersona.makeToyChase()
        }
        // 有事要告诉你、刚抓到在高兴时先不追；已经跳起来的把这一跳落完
        let isBusy = ![.ready, .leap, .idle, .blink, .coding1, .thinking, .sleepy].contains(viewModel.renderState.pose)
        let hostScreen = petPanel.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = hostScreen?.visibleFrame else { return }
        let bounds = visible.insetBy(dx: CGFloat(config.screenEdgeMargin), dy: CGFloat(config.screenEdgeMargin))
        let frame = petPanel.frame
        if usesPlayfulChase {
            guard !isBusy || playfulChase.isAirborne else { return }
            let ground = CGPoint(x: frame.minX, y: frame.minY - playfulChase.lift)
            // 素材 540×620，显示时占窗口九成
            let scale = min(frame.width * 0.9 / 540, frame.height * 0.9 / 620)
            let next = playfulChase.step(ground: ground, toy: target, size: frame.size, bounds: bounds, scale: scale, canJump: !isYarnBall, dt: dt)
            let origin = CGPoint(x: next.x, y: next.y + playfulChase.lift)
            if origin != frame.origin {
                petPanel.setFrameOrigin(origin)
                onRepositionBubble()
            }
            if !isBusy, let state = toyChaseState, state != viewModel.renderState { viewModel.renderState = state }
            return
        }
        let ground = CGPoint(x: frame.minX, y: frame.minY - hopChase.lift)
        let desired = isYarnBall
            ? CGPoint(x: target.x - frame.width * 0.5, y: bounds.minY)
            : CGPoint(x: target.x - frame.width * 0.5, y: target.y - frame.height * PetLaserPlayEngine.catchPointHeightRatio)
        let next = hopChase.step(origin: ground, desired: isBusy ? ground : desired, size: frame.size, bounds: bounds, dt: dt)
        let origin = CGPoint(x: next.x, y: next.y + hopChase.lift)
        if origin != frame.origin {
            petPanel.setFrameOrigin(origin)
            onRepositionBubble()
        }
        if !isBusy, let state = toyChaseState, state != viewModel.renderState { viewModel.renderState = state }
    }

    func restToyChase() {
        let lift = usesPlayfulChase ? playfulChase.lift : hopChase.lift
        if lift > 0 {
            petPanel.setFrameOrigin(CGPoint(x: petPanel.frame.minX, y: petPanel.frame.minY - lift))
            onRepositionBubble()
        }
        playfulChase.rest()
        if !usesPlayfulChase {
            hopChase = ChibiHopChase()
        }
    }

    /// 玩具收起：落回地上停住，记住位置
    func finishToyChase() {
        let lift = usesPlayfulChase ? playfulChase.lift : hopChase.lift
        if lift > 0 {
            petPanel.setFrameOrigin(CGPoint(x: petPanel.frame.minX, y: petPanel.frame.minY - lift))
        }
        playfulChase = chasePersona.makeToyChase()
        hopChase = ChibiHopChase()
        saveCurrentPositionIfStable()
    }

    private func attachAndSit(on candidate: WindowSittingTracker.WindowCandidate, targetOriginY: CGFloat) {
        isFalling = false
        isEdgePeeking = false
        windowSittingTracker.attach(to: candidate, petMidX: petPanel.frame.midX)
        locomotion.beginSitTransition()
        syncLocomotionToView()
        let clampedX = max(
            candidate.nsFrame.minX + 8.0,
            min(petPanel.frame.origin.x, candidate.nsFrame.maxX - petPanel.frame.width - 8.0)
        )
        animatePanelOrigin(to: NSPoint(x: clampedX, y: targetOriginY), duration: 0.18)
        onWindowSittingChanged?(true, candidate.ownerName)
    }

    private func trySnapToEdgePeek() -> Bool {
        guard let visible = (petPanel.screen ?? NSScreen.main)?.visibleFrame else { return false }
        let frame = petPanel.frame
        let margin = CGFloat(config.screenEdgeMargin)
        let peekThreshold: CGFloat = max(18.0, CGFloat(config.edgeSnapThreshold) * 0.65)
        let nearLeft = frame.minX <= visible.minX + peekThreshold
        let nearRight = frame.maxX >= visible.maxX - peekThreshold
        guard nearLeft || nearRight else { return false }

        let hideOffset = frame.width * 0.34
        let targetX = nearLeft ? (visible.minX - hideOffset) : (visible.maxX - frame.width + hideOffset)
        let minY = visible.minY + margin
        let maxY = max(minY, visible.maxY - frame.height - margin)
        let targetY = max(minY, min(frame.origin.y, maxY))

        isEdgePeeking = true
        edgePeekSide = nearLeft ? -1.0 : 1.0
        // 贴左壁面朝右看屏幕内侧；贴右壁面朝左看屏幕内侧
        setFacingLeft(!nearLeft, dt: PetTrackingCoordinator.trackingTickSeconds)
        animatePanelOrigin(to: NSPoint(x: targetX, y: targetY), duration: 0.20)
        return true
    }

    private func animatePanelOrigin(to origin: NSPoint, duration: TimeInterval) {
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

    /// 启动时优先恢复上次记忆的显示器（Display UUID）与相对坐标，未命中时落到当前屏右下角
    func restoreSavedPositionOrReset(dt: TimeInterval) {
        if let origin = positionStore.resolveSavedOrigin(
            petSize: petPanel.frame.size,
            edgeMargin: CGFloat(config.screenEdgeMargin)
        ) {
            petPanel.setFrameOrigin(origin)
            setFacingLeft(false, dt: dt)
            onRepositionBubble()
            return
        }
        resetPositionToBottomRight(dt: dt, persist: false)
    }

    /// 仅在桌面着陆稳定后（非拖拽、非下落、非坐窗、非探头）持久化位置至 UserDefaults
    func saveCurrentPositionIfStable() {
        guard !isDraggingPet, !isFalling, !windowSittingTracker.isAttached, !isEdgePeeking else {
            return
        }
        positionStore.save(petFrame: petPanel.frame, edgeMargin: CGFloat(config.screenEdgeMargin))
    }

    /// 80ms 节流期间的轻量实时缩放（无动画脚底锚定，不触发全量 UI 刷新与写盘）
    func applyLiveScale(_ scale: Double) {
        config.petScale = PetPositionGeometry.clampScale(scale)
        resizePanelForCurrentMode(animated: false)
        if windowSittingTracker.isAttached {
            stepSittingTrack()
        }
    }

    func resetPositionToBottomRight(dt: TimeInterval, persist: Bool = true) {
        if windowSittingTracker.isAttached {
            windowSittingTracker.detach()
            onWindowSittingChanged?(false, nil)
        }
        isEdgePeeking = false
        edgePeekSide = 0
        // WHY-NOT: 严禁用 NSScreen.main 选屏（.accessory 无焦点桌宠下主屏判定常指向错误副屏）；
        // 优先取桌宠当前所在屏，离屏时回退鼠标所在屏，再退回主显示器 screens.first。
        let screen = PetPositionStore.screenContaining(petFrame: petPanel.frame)
            ?? PetPositionStore.screenContainingMouse()
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let margin = CGFloat(config.screenEdgeMargin)
        let origin = PetPositionGeometry.bottomRightOrigin(
            visibleFrame: visible,
            petSize: petPanel.frame.size,
            edgeMargin: margin
        )
        petPanel.setFrameOrigin(origin)
        setFacingLeft(false, dt: dt)
        onRepositionBubble()
        if persist {
            saveCurrentPositionIfStable()
        }
    }

    /// 透明桌面 3D 统一基准画幅（受 petScale 自由缩放）
    static let defaultDesktop3DSize = NSSize(width: 256, height: 314)

    static func panelSize(for config: AppConfig, animatesChibi: Bool, isVRMFailedFallback: Bool = false) -> NSSize {
        if config.displayMode == .cozyRoom && config.renderMode == .vrm && !isVRMFailedFallback {
            // 治愈客厅模式：使用独立三档画幅（compact 260×170 / standard 400×250 / large 540×338），彻底与透明桌宠 petScale 解耦
            return NSSize(
                width: config.roomWindowSizePreset.width.rounded(),
                height: config.roomWindowSizePreset.height.rounded()
            )
        }
        let scale = PetPositionGeometry.clampScale(config.petScale)
        let baseSize: NSSize
        switch config.renderMode {
        case .vrm, .sprite:
            baseSize = Self.defaultDesktop3DSize
        case .lite:
            baseSize = animatesChibi ? NSSize(width: 240, height: 276) : NSSize(width: 176, height: 202)
        }
        return NSSize(
            width: (baseSize.width * scale).rounded(),
            height: (baseSize.height * scale).rounded()
        )
    }

    /// 脚底中点锚定平滑缩放并自动夹紧屏幕可见边界
    func resizePanelForCurrentMode(animated: Bool) {
        let targetSize = Self.panelSize(
            for: config,
            animatesChibi: viewModel.animatesChibi,
            isVRMFailedFallback: viewModel.isVRMFailedFallback
        )
        let currentFrame = petPanel.frame
        guard abs(currentFrame.width - targetSize.width) > 1.0 || abs(currentFrame.height - targetSize.height) > 1.0 else {
            return
        }

        var nextOrigin = NSPoint(
            x: currentFrame.midX - targetSize.width / 2.0,
            y: currentFrame.minY
        )

        if let visible = (petPanel.screen ?? NSScreen.main)?.visibleFrame {
            let margin = CGFloat(config.screenEdgeMargin)
            let minX = visible.minX + margin
            let maxX = max(minX, visible.maxX - targetSize.width - margin)
            let minY = visible.minY + margin
            let maxY = max(minY, visible.maxY - targetSize.height - margin)
            nextOrigin.x = max(minX, min(nextOrigin.x, maxX))
            nextOrigin.y = max(minY, min(nextOrigin.y, maxY))
        }

        let targetFrame = NSRect(origin: nextOrigin, size: targetSize)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                petPanel.animator().setFrame(targetFrame, display: true)
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    self?.onRepositionBubble()
                }
            }
        } else {
            petPanel.setFrame(targetFrame, display: true)
            onRepositionBubble()
        }
    }

    /// 松手后判断：若悬空高于桌面底边 > 26pt 或带有抛掷初速，则进入抛物线抛掷物理。
    /// graceful：她自己主动跳下 / 收工落回，不播惊慌下落与摔地反应
    func beginGravityDropOrSnap(initialVelocity: CGVector = .zero, allowWindowLanding: Bool = false, graceful: Bool = false) {
        self.allowWindowLandingOnDrop = allowWindowLanding
        guard let visible = (petPanel.screen ?? NSScreen.main)?.visibleFrame else {
            snapToNearestScreenEdgeIfClose()
            return
        }
        let margin = CGFloat(config.screenEdgeMargin)
        let floorY = visible.minY + margin
        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - petPanel.frame.width - margin)
        let clampedX = max(minX, min(petPanel.frame.origin.x, maxX))
        if abs(clampedX - petPanel.frame.origin.x) > 0.5 {
            petPanel.setFrameOrigin(NSPoint(x: clampedX, y: petPanel.frame.origin.y))
        }

        let heightAboveFloor = petPanel.frame.origin.y - floorY
        let hasThrowSpeed = hypot(initialVelocity.dx, initialVelocity.dy) >= 85.0
        if heightAboveFloor > 26.0 || hasThrowSpeed {
            isFalling = true
            airborneVelocity = initialVelocity
            if heightAboveFloor <= 26.0 && airborneVelocity.dy < 160.0 {
                // 贴地水平甩出时给一个小弧度起跳，不至于贴地干滑
                airborneVelocity.dy = 220.0
            }
            fallStartHeightAboveFloor = max(heightAboveFloor, 60.0)
            locomotion.beginAirborneFall(initialVelocity: airborneVelocity)
            syncLocomotionToView()
            if viewModel.isLive2DActive && !graceful {
                live2DHostView.beginVRMFreeFall()
            }
        } else {
            isFalling = false
            airborneVelocity = .zero
            airbornePreferredWindow = nil
            _ = locomotion.exitSittingImmediately()
            locomotion.stopGroundMove()
            syncLocomotionToView()
            if viewModel.isLive2DActive {
                live2DHostView.triggerVRMLandingImpact(0.32)
            }
            snapToNearestScreenEdgeIfClose()
        }
    }

    func stepGravityDrop(dt: TimeInterval) {
        guard let visible = (petPanel.screen ?? NSScreen.main)?.visibleFrame else {
            isFalling = false
            airborneVelocity = .zero
            airbornePreferredWindow = nil
            activeWindowJumpPlan = nil
            locomotion.stopGroundMove()
            syncLocomotionToView()
            return
        }
        let margin = CGFloat(config.screenEdgeMargin)
        let shouldCheckWindows = config.windowSittingEnabled && (allowWindowLandingOnDrop || airbornePreferredWindow != nil)
        let platforms: [PetWindowPlatform] = shouldCheckWindows
            ? windowSittingTracker.visibleWindowPlatforms(
                petHeight: petPanel.frame.height,
                petWidth: petPanel.frame.width,
                sitEmbedOffset: currentSitEmbedOffset,
                allowTopEdgeFallback: airbornePreferredWindow != nil
            )
            : []

        let outcome = PetThrowPhysics.step(
            petFrame: petPanel.frame,
            velocity: airborneVelocity,
            visibleFrame: visible,
            edgeMargin: margin,
            platforms: platforms,
            preferredWindowNumber: airbornePreferredWindow,
            gravity: CGFloat(config.locomotionFeel.gravity),
            dt: dt
        )

        switch outcome {
        case .airborne(let origin, let nextVel):
            airborneVelocity = nextVel
            petPanel.setFrameOrigin(origin)
            onRepositionBubble()
            let prevLoco = locomotion.state
            locomotion.syncAirborneVelocity(nextVel)
            if prevLoco != locomotion.state {
                syncLocomotionToView()
            }

        case .landedOnWindow(let platform, let origin, let impactSpeedY):
            isFalling = false
            airborneVelocity = .zero
            airbornePreferredWindow = nil
            activeWindowJumpPlan = nil
            petPanel.setFrameOrigin(origin)
            onRepositionBubble()
            windowSittingTracker.attach(toPlatform: platform, petMidX: origin.x + petPanel.frame.width * 0.5)
            locomotion.beginSitTransition()
            syncLocomotionToView()
            let impact = max(0.25, min(0.8, Double(impactSpeedY) / 1100.0))
            if viewModel.isLive2DActive {
                live2DHostView.triggerVRMLandingImpact(impact)
            }
            onWindowSittingChanged?(true, platform.ownerName)

        case .landedOnFloor(let origin, let impactSpeedY):
            isFalling = false
            airborneVelocity = .zero
            airbornePreferredWindow = nil
            activeWindowJumpPlan = nil
            petPanel.setFrameOrigin(origin)
            onRepositionBubble()
            _ = locomotion.notifyLanded(impactSpeedY: impactSpeedY)
            syncLocomotionToView()
            let impact = max(0.32, min(1.0, Double(max(impactSpeedY / 1000.0, fallStartHeightAboveFloor / 260.0))))
            if viewModel.isLive2DActive {
                live2DHostView.triggerVRMLandingImpact(impact)
            }
            snapToNearestScreenEdgeIfClose()
        }
    }

    private func stepWander() {
        guard !isCozyRoomActive, !isDraggingPet, !isFalling, !isEdgePeeking else {
            return
        }
        guard let visible = (petPanel.screen ?? NSScreen.main)?.visibleFrame else { return }

        // 正在执行跳窗序列时让位给 30Hz stepPhysics
        if activeWindowJumpPlan != nil {
            return
        }

        let isToyActive = isToyActiveProvider?() ?? false
        // 窗口顶边吸附仅保留“手动拖拽松手吸附”，自主漫游不再擅自跳上第三方窗口挡字
        let windows: [PetWindowPlatform] = []

        let ctx = PetAutonomyContext(
            mood: viewModel.snapshot.mood,
            activity: viewModel.snapshot.activity,
            hasUnreadAlert: viewModel.snapshot.hasUnreadAlert,
            yieldOnUnreadAlert: false,
            hasActiveBubble: viewModel.snapshot.bubble != nil,
            isDragging: isDraggingPet,
            isAirborne: isFalling || locomotion.state.isAirborne,
            isToyActive: isToyActive,
            isSleepy: viewModel.renderState.isSleepy,
            isSittingOnWindow: windowSittingTracker.isAttached,
            locomotionState: locomotion.state,
            wanderEnabled: config.wanderEnabled,
            windowSittingEnabled: config.windowSittingEnabled,
            feel: config.locomotionFeel,
            petFrame: petPanel.frame,
            visibleFrame: visible,
            edgeMargin: CGFloat(config.screenEdgeMargin),
            availableWindows: windows
        )

        let decision = autonomyDirector.step(
            dt: Self.wanderTickSeconds,
            context: ctx,
            randomRoll: Double.random(in: 0..<1),
            secondaryRoll: Double.random(in: 0..<1)
        )

        switch decision {
        case .yieldToWork:
            activeStrollTargetX = nil
            if locomotion.state.isGroundLocomotion {
                locomotion.stopGroundMove()
                syncLocomotionToView()
            }
            return
        case .rest:
            activeStrollTargetX = nil
            if locomotion.state.isGroundLocomotion {
                locomotion.stopGroundMove()
                syncLocomotionToView()
            }
            return
        case .stretch:
            activeStrollTargetX = nil
            if locomotion.beginStretch() {
                syncLocomotionToView()
            }
            return
        case .loungeOnSofa:
            activeStrollTargetX = nil
            if locomotion.beginLoungeSit() {
                syncLocomotionToView()
            }
            return
        case .napOnSofa:
            activeStrollTargetX = nil
            if locomotion.beginLoungeNap() {
                syncLocomotionToView()
            }
            return
        case .standUpFromSofa:
            activeStrollTargetX = nil
            if locomotion.exitLounge() {
                syncLocomotionToView()
            }
            return
        case .stroll(let targetX):
            activeStrollTargetX = targetX
        case .sitOnWindow(let platform):
            activeStrollTargetX = nil
            beginJumpOntoWindow(platform)
            return
        case .hopDownFromWindow:
            activeStrollTargetX = nil
            detachFromWindowAndDrop()
            return
        case .keepCurrent:
            break
        }

        // 执行当前自主漫步目标点
        guard let targetX = activeStrollTargetX,
              !windowSittingTracker.isAttached,
              locomotion.state.allowsGroundMoveOverride else {
            return
        }

        let margin = CGFloat(config.screenEdgeMargin)
        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - petPanel.frame.width - margin)
        let clampedTarget = max(minX, min(maxX, targetX))
        let dx = clampedTarget - petPanel.frame.origin.x
        if abs(dx) <= 6.0 {
            activeStrollTargetX = nil
            locomotion.stopGroundMove()
            syncLocomotionToView()
            saveCurrentPositionIfStable()
            return
        }

        let dir: CGFloat = dx >= 0 ? 1.0 : -1.0
        let walkSpeed = max(45.0, config.locomotionFeel.walkSpeed)
        let stepX = dir * min(abs(dx), CGFloat(walkSpeed * Self.wanderTickSeconds))
        let nextX = max(minX, min(maxX, petPanel.frame.origin.x + stepX))
        let actualSpeed = abs(nextX - petPanel.frame.origin.x) / CGFloat(Self.wanderTickSeconds)
        locomotion.setGroundMove(
            gait: .walk,
            facingLeft: dir < 0,
            actualSpeed: Double(actualSpeed)
        )
        syncLocomotionToView()
        petPanel.setFrameOrigin(NSPoint(x: nextX, y: petPanel.frame.origin.y))
    }

    private func snapToNearestScreenEdgeIfClose() {
        guard let visible = (PetPositionStore.screenContaining(petFrame: petPanel.frame) ?? NSScreen.screens.first)?.visibleFrame else { return }
        var frame = petPanel.frame
        let margin = CGFloat(config.screenEdgeMargin)
        let snapThreshold = CGFloat(config.edgeSnapThreshold)

        let minX = visible.minX + margin
        let maxX = visible.maxX - frame.width - margin
        let minY = visible.minY + margin
        let maxY = visible.maxY - frame.height - margin

        var targetX = max(minX, min(frame.origin.x, maxX))
        var targetY = max(minY, min(frame.origin.y, maxY))

        if abs(targetX - minX) <= snapThreshold {
            targetX = minX
        } else if abs(maxX - targetX) <= snapThreshold {
            targetX = maxX
        }
        if abs(targetY - minY) <= snapThreshold {
            targetY = minY
        }

        frame.origin = NSPoint(x: targetX, y: targetY)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            petPanel.animator().setFrame(frame, display: true)
        } completionHandler: { [weak self] in
            Task { @MainActor in
                self?.onRepositionBubble()
                self?.saveCurrentPositionIfStable()
            }
        }
    }
}
