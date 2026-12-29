import AppKit
import NekoCore

/// 桌宠位移与物理运动协调器：负责脚底锚定缩放、桌面巡逻散步、松手自由落体缓冲与边缘吸附
@MainActor
final class PetMotionController {
    private static let wanderTickSeconds: TimeInterval = 0.05

    private unowned let petPanel: NonActivatingPanel
    private let viewModel: PetViewModel
    private let live2DHostView: Live2DHostView
    private let spriteAnimator: SpriteAnimator
    private let onRepositionBubble: () -> Void
    var onWindowSittingChanged: ((Bool, String?) -> Void)?
    var onAerialSeatChanged: ((PetAerialSeatKind) -> Void)?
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
    /// 仅手动拖拽抛掷/显式跳窗下落才允许落到第三方窗口顶边；收起坐具或逗猫棒结束下落禁止误吸窗口
    private var allowWindowLandingOnDrop: Bool = false
    private var wanderTimer: Timer?
    private var isPaused = false

    var isDraggingPet = false
    private(set) var isFalling = false
    private(set) var isEdgePeeking = false
    private var edgePeekSide: CGFloat = 0 // -1 左边缘, +1 右边缘
    private var fallStartHeightAboveFloor: CGFloat = 0.0
    private var chaseJumpCooldown: TimeInterval = 0.0
    private var isStarFloatChasing: Bool = false
    private var starTakeoffHopRemain: TimeInterval = 0.0
    private var chaseVelocity: CGVector = .zero
    private var chaseReactionRemaining: TimeInterval = 0.0
    private var lastChaseAnchorTarget: NSPoint?
    private var isActivelyChasingLaser: Bool = false
    private(set) var activeAerialSeat: PetAerialSeatKind = .none
    private var aerialFlightTarget: NSPoint?
    private var aerialPendingSeat: PetAerialSeatKind = .none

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
        spriteAnimator: SpriteAnimator,
        config: AppConfig,
        onRepositionBubble: @escaping () -> Void
    ) {
        self.petPanel = petPanel
        self.viewModel = viewModel
        self.live2DHostView = live2DHostView
        self.spriteAnimator = spriteAnimator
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
        if newConfig.renderMode != .vrm && (activeAerialSeat != .none || aerialFlightTarget != nil) {
            dismissAerialSeat(dropToFloor: true)
        }
    }

    func startWanderTimer() {
        guard !isPaused else { return }
        wanderTimer?.invalidate()
        wanderTimer = Timer.scheduledTimer(withTimeInterval: Self.wanderTickSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.stepWander()
            }
        }
    }

    /// 隐藏态暂停或恢复漫游定时器与位移状态，避免后台空转改坐标
    /// 简洁模式不溜达、不下落，一直按暂停算
    func setPaused(_ requested: Bool) {
        let paused = requested || config.renderMode == .lite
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
            chaseJumpCooldown = 0
            resetLaserChaseKinematics()
            dismissAerialSeat(dropToFloor: false)
            locomotion.setDragged(false)
            locomotion.exitLoungeOrStretchImmediately()
            locomotion.stopGroundMove()
            syncLocomotionToView()
        } else {
            autonomyDirector.resetCooldown(seconds: 3.0)
            startWanderTimer()
            // 隐藏/全屏恢复时若之前因收起空中坐具停在半空，自动平滑落回地面，杜绝滞空踩空
            if !isCozyRoomActive && !windowSittingTracker.isAttached && activeAerialSeat == .none && aerialFlightTarget == nil {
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

    /// 手动触发：原地伸个大懒腰
    func triggerStretch() {
        guard !isPaused, !isDraggingPet, !isFalling else { return }
        if isEdgePeeking { exitEdgePeekIfNeeded() }
        if activeAerialSeat != .none || aerialFlightTarget != nil {
            dismissAerialSeat(dropToFloor: true)
            return
        }
        if windowSittingTracker.isAttached {
            detachFromWindowAndDrop()
            return
        }
        activeStrollTargetX = nil
        activeWindowJumpPlan = nil
        if locomotion.state.isLoungeState {
            locomotion.exitLoungeOrStretchImmediately()
        }
        if locomotion.beginStretch() {
            autonomyDirector.resetCooldown(seconds: 9.0)
            syncLocomotionToView()
        }
    }

    /// 手动触发：在原地召唤 3D 口袋星月小沙发坐下
    func triggerLoungeSit() {
        guard !isPaused, !isDraggingPet, !isFalling else { return }
        if isEdgePeeking { exitEdgePeekIfNeeded() }
        if activeAerialSeat != .none || aerialFlightTarget != nil {
            dismissAerialSeat(dropToFloor: true)
            return
        }
        if windowSittingTracker.isAttached {
            windowSittingTracker.detach()
            onWindowSittingChanged?(false, nil)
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
        if activeAerialSeat != .none || aerialFlightTarget != nil {
            dismissAerialSeat(dropToFloor: true)
            return
        }
        if windowSittingTracker.isAttached {
            windowSittingTracker.detach()
            onWindowSittingChanged?(false, nil)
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
        config.displayMode == .cozyRoom && config.renderMode == .vrm
    }

    /// 30Hz 统一物理与运动状态机推进（由 PetTrackingCoordinator 驱动）
    func stepPhysics(dt: TimeInterval) {
        guard !isPaused, !isCozyRoomActive else { return }

        // 0. 优先推进空中幻化坐具的御风飞升到位序列
        if let targetOrigin = aerialFlightTarget {
            stepAerialSeatFlight(to: targetOrigin, dt: dt)
            return
        }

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
        chaseJumpCooldown = 0
        resetLaserChaseKinematics()
        dismissAerialSeat(dropToFloor: false)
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
        } else {
            spriteAnimator.setFalling(false)
            spriteAnimator.setDragState(isDragged: true, tiltRad: tilt)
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
        } else {
            spriteAnimator.setDragState(isDragged: false, tiltRad: 0)
        }

        // 简洁模式：放哪儿就待在哪儿
        if config.renderMode == .lite {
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

    enum AerialSeatToggleResult: Equatable {
        case activated(PetAerialSeatKind)
        case flyingTo(PetAerialSeatKind)
        case dismissed
        case unavailableInCozyRoom
        case requiresVRM
        case busy
    }

    /// 切换空中幻化坐具（悬浮发光弦月 / 星芒锚点短秋千）：
    /// - 点击当前已坐或正在飞向的坐具 → 立即取消/收起并平滑落回桌面；
    /// - 点击另一种坐具 → 若已在半空则原地无缝切换，若在地面则御风轻盈飞至上方安全区后幻化落座。
    @discardableResult
    func toggleAerialSeat(_ kind: PetAerialSeatKind) -> AerialSeatToggleResult {
        // 已坐或正在飞向同一坐具（或显式传入 .none）时优先放行收起，防止切模式后菜单项打勾却关不掉
        if kind == .none || activeAerialSeat == kind || aerialPendingSeat == kind {
            dismissAerialSeat(dropToFloor: !isCozyRoomActive)
            return .dismissed
        }
        if isCozyRoomActive { return .unavailableInCozyRoom }
        guard config.renderMode == .vrm && viewModel.isLive2DActive else { return .requiresVRM }
        guard !isPaused, !isDraggingPet else { return .busy }

        isFalling = false
        isEdgePeeking = false
        activeStrollTargetX = nil
        activeWindowJumpPlan = nil
        resetLaserChaseKinematics()
        if windowSittingTracker.isAttached {
            windowSittingTracker.detach()
            onWindowSittingChanged?(false, nil)
        }
        locomotion.exitLoungeOrStretchImmediately()
        autonomyDirector.resetCooldown(seconds: 24.0)

        let screen = petPanel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let margin = CGFloat(config.screenEdgeMargin)
        let floorY = visible.minY + margin

        // 若已在半空（例如刚坐着另一种坐具或悬空），直接原地幻化切换
        if activeAerialSeat != .none || petPanel.frame.minY >= floorY + visible.height * 0.36 {
            aerialFlightTarget = nil
            aerialPendingSeat = .none
            activateAerialSeatInPlace(kind)
            return .activated(kind)
        }

        // 在地面时：先夹上界再夹下界，保证小屏/大缩放下绝不冲出可见区顶边
        let minX = visible.minX + margin + 12.0
        let maxX = max(minX, visible.maxX - petPanel.frame.width - margin - 12.0)
        let preferRight = petPanel.frame.midX >= visible.midX
        let targetX = preferRight ? max(minX, maxX - 24.0) : min(maxX, minX + 24.0)
        let upperY = max(floorY + 24.0, visible.maxY - petPanel.frame.height - 48.0)
        let desiredY = visible.minY + visible.height * 0.60
        let targetY = min(upperY, max(floorY + 80.0, desiredY))

        aerialPendingSeat = kind
        aerialFlightTarget = NSPoint(x: targetX, y: targetY)
        chaseVelocity = .zero
        return .flyingTo(kind)
    }

    func dismissAerialSeat(dropToFloor: Bool) {
        let hadSeat = (activeAerialSeat != .none) || (aerialFlightTarget != nil)
        aerialFlightTarget = nil
        aerialPendingSeat = .none
        if activeAerialSeat != .none {
            activeAerialSeat = .none
            live2DHostView.setAerialSeat(.none)
            onAerialSeatChanged?(.none)
        }
        live2DHostView.setFlightVelocity(vx: 0, vy: 0)
        if hadSeat && dropToFloor && !isDraggingPet && !isPaused {
            // 直接退出坐姿态并进入自由落体（不叠加 beginSitExit 双重驱动），且下落禁止误吸第三方窗口
            _ = locomotion.exitSittingImmediately()
            beginGravityDropOrSnap(initialVelocity: CGVector(dx: 0, dy: -35), allowWindowLanding: false)
        } else if hadSeat && locomotion.exitSittingImmediately() {
            // 被动收起（开玩具、重置位置、切小房间、拖拽）必须同步退出 .sitIdle 回 .idle，杜绝后续动作早退卡死
            syncLocomotionToView()
        }
    }

    private func activateAerialSeatInPlace(_ kind: PetAerialSeatKind) {
        activeAerialSeat = kind
        live2DHostView.setFlightVelocity(vx: 0, vy: 0)
        live2DHostView.setAerialSeat(kind)
        locomotion.beginSitTransition()
        syncLocomotionToView()
        onAerialSeatChanged?(kind)
    }

    private func stepAerialSeatFlight(to targetOrigin: NSPoint, dt: TimeInterval) {
        let clampedDt = CGFloat(max(0.001, min(0.08, dt)))
        let dx = targetOrigin.x - petPanel.frame.minX
        let dy = targetOrigin.y - petPanel.frame.minY
        let dist = hypot(dx, dy)
        if dist <= 10.0 {
            petPanel.setFrameOrigin(targetOrigin)
            onRepositionBubble()
            let seatToOpen = aerialPendingSeat != .none ? aerialPendingSeat : .crescentMoon
            aerialFlightTarget = nil
            aerialPendingSeat = .none
            chaseVelocity = .zero
            activateAerialSeatInPlace(seatToOpen)
            return
        }

        let maxSpeed: CGFloat = 240.0
        let desiredSpeed = max(55.0, maxSpeed * min(1.0, dist / 110.0))
        let desiredVx = (dx / dist) * desiredSpeed
        let desiredVy = (dy / dist) * desiredSpeed
        let maxDv: CGFloat = 520.0 * clampedDt
        let dvx = desiredVx - chaseVelocity.dx
        let dvy = desiredVy - chaseVelocity.dy
        let dvLen = hypot(dvx, dvy)
        if dvLen > maxDv && dvLen > 0.001 {
            chaseVelocity.dx += (dvx / dvLen) * maxDv
            chaseVelocity.dy += (dvy / dvLen) * maxDv
        } else {
            chaseVelocity.dx = desiredVx
            chaseVelocity.dy = desiredVy
        }

        let nextOrigin = NSPoint(
            x: petPanel.frame.minX + chaseVelocity.dx * clampedDt,
            y: petPanel.frame.minY + chaseVelocity.dy * clampedDt
        )
        petPanel.setFrameOrigin(nextOrigin)
        onRepositionBubble()

        let facingLeft = chaseVelocity.dx < -8.0 ? true : (chaseVelocity.dx > 8.0 ? false : viewModel.facingLeft)
        if viewModel.facingLeft != facingLeft {
            viewModel.facingLeft = facingLeft
            if viewModel.isLive2DActive { live2DHostView.setFacingLeft(facingLeft) }
        }
        if viewModel.isWalking { viewModel.isWalking = false }
        live2DHostView.setFlightVelocity(vx: Double(chaseVelocity.dx / maxSpeed), vy: Double(chaseVelocity.dy / maxSpeed))
        live2DHostView.setLocomotion(chaseVelocity.dy < -10.0 ? .jumpFall : .jumpAscend, speedRatio: 0.0)
    }

    /// 触发「坐到当前最靠前的可见窗口顶边」：优先选上方留有净空的可见窗口，若全为贴顶最大化窗口则依然真坐其顶边安全区（绝不偷换成坐沙发）
    @discardableResult
    func sitOnFrontmostWindow() -> String? {
        if activeAerialSeat != .none || aerialFlightTarget != nil {
            dismissAerialSeat(dropToFloor: false)
        }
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

    /// 追逐玩具模式下的地面猫式潜行扑击与毛线球追拍步进（杜绝高悬目标原地垂直起飞）
    func stepChaseTarget(_ target: NSPoint, isYarnBall: Bool = false, dt: TimeInterval) {
        guard !isDraggingPet else { return }
        if isEdgePeeking {
            exitEdgePeekIfNeeded()
        }
        if activeAerialSeat != .none || aerialFlightTarget != nil {
            dismissAerialSeat(dropToFloor: false)
        }
        if windowSittingTracker.isAttached {
            windowSittingTracker.detach()
            onWindowSittingChanged?(false, nil)
        }
        if locomotion.state.isLoungeState || locomotion.state == .stretch {
            locomotion.exitLoungeOrStretchImmediately()
            syncLocomotionToView()
        }
        activeWindowJumpPlan = nil
        activeStrollTargetX = nil

        let hostScreen = NSScreen.screens.first(where: { $0.frame.intersects(petPanel.frame) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = hostScreen?.visibleFrame else { return }

        let clampedDt = CGFloat(max(0.001, min(0.08, dt)))
        let margin = CGFloat(config.screenEdgeMargin)
        let floorY = visible.minY + margin
        chaseJumpCooldown = max(0.0, chaseJumpCooldown - Double(clampedDt))

        // 起跳前摇、滞空或落地缓冲期间，交由 30Hz stepPhysics 完整走完三段跳闭环（无重力星光飞行模式不受此阻断）
        if !isStarFloatChasing && !locomotion.state.allowsGroundMoveOverride {
            return
        }

        if isYarnBall {
            // 毛线球模式：沿地面自然追跑靠近球旁，停步准备伸爪拍飞（绝不对高空抛出的球做鬼畜垂直起飞）
            let minX = visible.minX + margin
            let maxX = max(minX, visible.maxX - petPanel.frame.width - margin)
            let dx = target.x - petPanel.frame.midX
            let absDx = abs(dx)
            let facingLeft = dx < 0

            if absDx > 52.0 {
                let dir: CGFloat = dx >= 0 ? 1.0 : -1.0
                let useJog = absDx > 130.0
                let gait: PetGroundGait = useJog ? .jog : .walk
                let speed = CGFloat(useJog ? config.locomotionFeel.jogSpeed : config.locomotionFeel.walkSpeed)
                let stepX = dir * min(absDx - 44.0, speed * clampedDt)
                let nextX = max(minX, min(maxX, petPanel.frame.minX + stepX))
                let actualSpeed = abs(nextX - petPanel.frame.minX) / max(0.001, clampedDt)
                if abs(nextX - petPanel.frame.minX) > 0.2 || abs(petPanel.frame.minY - floorY) > 0.5 {
                    petPanel.setFrameOrigin(NSPoint(x: nextX, y: floorY))
                    onRepositionBubble()
                }
                locomotion.setGroundMove(gait: gait, facingLeft: facingLeft, actualSpeed: Double(actualSpeed))
                syncLocomotionToView()
            } else {
                // 已跑至球旁，若球还在上方下落则伏低等待，落到地面后由 evaluateCatch 伸爪拍飞
                if target.y > petPanel.frame.minY + 110.0 {
                    locomotion.setCrouching(facingLeft: facingLeft)
                } else {
                    locomotion.stopGroundMove(facingLeft: facingLeft)
                }
                syncLocomotionToView()
            }
            return
        }

        // 星光逗猫棒模式：真实「看一眼反应 0.28s → 平滑加速起步 → 温和限速追随 → 靠近减速停下」
        // 告别无延迟磁铁瞬吸与 220pt/s 僵硬狂奔；走路与漂浮严格分离
        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - petPanel.frame.width - margin)
        let maxY = max(floorY, visible.maxY - petPanel.frame.height - margin)
        let dx = target.x - petPanel.frame.midX
        let facingLeft = dx < 0
        let desiredOriginX = max(minX, min(maxX, target.x - petPanel.frame.width * 0.5))
        let desiredOriginY = max(floorY, min(maxY, target.y - petPanel.frame.height * 0.58))
        let distToDesired = hypot(desiredOriginX - petPanel.frame.minX, desiredOriginY - petPanel.frame.minY)

        // 反应时间机制：静止停步时，逗猫棒拉开到 > 68pt 才触发 0.28s 观察反应，期间只转头盯住不瞬间吸过去
        if !isActivelyChasingLaser && !isStarFloatChasing {
            if distToDesired <= 68.0 {
                lastChaseAnchorTarget = nil
                chaseReactionRemaining = 0.0
                chaseVelocity = .zero
                locomotion.stopGroundMove(facingLeft: facingLeft)
                syncLocomotionToView()
                return
            }
            if lastChaseAnchorTarget == nil {
                lastChaseAnchorTarget = target
                chaseReactionRemaining = 0.28
            }
            if chaseReactionRemaining > 0.0 {
                chaseReactionRemaining = max(0.0, chaseReactionRemaining - Double(clampedDt))
                // 反应期先转头看逗猫棒，不急着动身
                locomotion.stopGroundMove(facingLeft: facingLeft)
                syncLocomotionToView()
                return
            }
            isActivelyChasingLaser = true
        } else if distToDesired <= 46.0 && desiredOriginY <= floorY + 12.0 && petPanel.frame.minY <= floorY + 6.0 {
            // 已平稳走到逗猫棒旁：停步进入待机观察，下次鼠标大幅移走再触发反应时间
            isActivelyChasingLaser = false
            isStarFloatChasing = false
            starTakeoffHopRemain = 0.0
            lastChaseAnchorTarget = nil
            chaseVelocity = .zero
            locomotion.stopGroundMove(facingLeft: facingLeft)
            syncLocomotionToView()
            return
        }

        // 迟滞阈值：进入漂浮需离地 > 48pt；已在漂浮则等降回 <= 14pt 且脚底接近地面再落地切走路
        let wantsFloat: Bool = isStarFloatChasing
            ? (desiredOriginY > floorY + 14.0 || petPanel.frame.minY > floorY + 6.0)
            : (desiredOriginY > floorY + 48.0)

        if wantsFloat {
            if !isStarFloatChasing {
                isStarFloatChasing = true
                starTakeoffHopRemain = (petPanel.frame.minY <= floorY + 8.0) ? 0.14 : 0.0
            }
            if starTakeoffHopRemain > 0 {
                starTakeoffHopRemain = max(0.0, starTakeoffHopRemain - Double(clampedDt))
            }
            // 真实惯性限速漂浮：最高 185 pt/s，柔和加速度 420 pt/s²；
            // 当目标已降回地面附近（<= floorY + 14）时强制降落到 floorY 且不套用 12pt 死区，彻底杜绝离地 11pt 悬空死锁
            let landingRequested = desiredOriginY <= floorY + 14.0
            let effectiveTargetY = landingRequested ? floorY : desiredOriginY
            let deltaX = desiredOriginX - petPanel.frame.minX
            let deltaY = effectiveTargetY - petPanel.frame.minY
            let dist = hypot(deltaX, deltaY)
            let maxFloatSpeed: CGFloat = 185.0
            let arriveSlowRadius: CGFloat = 95.0
            let desiredSpeed: CGFloat
            if !landingRequested && dist < 12.0 {
                desiredSpeed = 0.0
            } else {
                desiredSpeed = max(landingRequested ? 65.0 : 0.0, maxFloatSpeed * min(1.0, dist / arriveSlowRadius))
            }
            let desiredVx: CGFloat = dist > 0.1 ? (deltaX / dist) * desiredSpeed : 0.0
            let desiredVy: CGFloat = dist > 0.1 ? (deltaY / dist) * desiredSpeed : 0.0
            let maxDeltaV: CGFloat = 420.0 * clampedDt
            let dvx = desiredVx - chaseVelocity.dx
            let dvy = desiredVy - chaseVelocity.dy
            let dvLen = hypot(dvx, dvy)
            if dvLen > maxDeltaV && dvLen > 0.001 {
                chaseVelocity.dx += (dvx / dvLen) * maxDeltaV
                chaseVelocity.dy += (dvy / dvLen) * maxDeltaV
            } else {
                chaseVelocity.dx = desiredVx
                chaseVelocity.dy = desiredVy
            }

            let takeoffBoost: CGFloat = starTakeoffHopRemain > 0 ? (CGFloat(starTakeoffHopRemain / 0.14) * 2.2) : 0.0
            let nextX = max(minX, min(maxX, petPanel.frame.minX + chaseVelocity.dx * clampedDt))
            let nextY = max(floorY, min(maxY, petPanel.frame.minY + chaseVelocity.dy * clampedDt + takeoffBoost))
            let dyStep = nextY - petPanel.frame.minY

            if abs(nextX - petPanel.frame.minX) > 0.15 || abs(nextY - petPanel.frame.minY) > 0.15 {
                petPanel.setFrameOrigin(NSPoint(x: nextX, y: nextY))
                onRepositionBubble()
            }

            if landingRequested && nextY <= floorY + 6.0 {
                petPanel.setFrameOrigin(NSPoint(x: nextX, y: floorY))
                onRepositionBubble()
                isStarFloatChasing = false
                starTakeoffHopRemain = 0.0
                chaseVelocity.dy = 0.0
                live2DHostView.setFlightVelocity(vx: 0, vy: 0)
                locomotion.stopGroundMove(facingLeft: facingLeft)
                syncLocomotionToView()
            } else {
                let floatState: PetLocomotionState = starTakeoffHopRemain > 0.07
                    ? .jumpAnticipation
                    : (dyStep < -1.5 ? .jumpFall : .jumpAscend)
                if viewModel.facingLeft != facingLeft {
                    viewModel.facingLeft = facingLeft
                    if viewModel.isLive2DActive {
                        live2DHostView.setFacingLeft(facingLeft)
                    }
                }
                if viewModel.isWalking {
                    viewModel.isWalking = false
                }
                live2DHostView.setFlightVelocity(vx: Double(chaseVelocity.dx / maxFloatSpeed), vy: Double(chaseVelocity.dy / maxFloatSpeed))
                live2DHostView.setLocomotion(floatState, speedRatio: 0.0)
            }
            return
        }

        isStarFloatChasing = false
        starTakeoffHopRemain = 0.0
        chaseVelocity.dy = 0.0
        live2DHostView.setFlightVelocity(vx: 0, vy: 0)
        // 地面温和走路跟进：使用 clamp 后的目标 X 防止贴屏边原地踏步，且只要有前进意图即平滑起步（消除 30Hz 首帧 10.67 <= 12.0 死锁）
        let clampedDx = desiredOriginX - petPanel.frame.minX
        let absClampedDx = abs(clampedDx)
        let dir: CGFloat = clampedDx >= 0 ? 1.0 : -1.0
        let maxWalkChaseSpeed = CGFloat(min(115.0, max(82.0, config.locomotionFeel.walkSpeed * 1.15)))
        let desiredVx: CGFloat
        if absClampedDx <= 40.0 {
            desiredVx = 0.0
        } else {
            let slowFactor = min(1.0, (absClampedDx - 36.0) / 68.0)
            desiredVx = dir * max(42.0, maxWalkChaseSpeed * slowFactor)
        }
        let maxAccelX: CGFloat = 420.0 * clampedDt
        let dvx = desiredVx - chaseVelocity.dx
        if abs(dvx) > maxAccelX {
            chaseVelocity.dx += (dvx >= 0 ? 1.0 : -1.0) * maxAccelX
        } else {
            chaseVelocity.dx = desiredVx
        }

        if abs(desiredVx) > 1.0 || abs(chaseVelocity.dx) > 6.0 {
            let nextX = max(minX, min(maxX, petPanel.frame.minX + chaseVelocity.dx * clampedDt))
            let movedX = abs(nextX - petPanel.frame.minX)
            let actualSpeed = movedX / max(0.001, clampedDt)
            if movedX > 0.15 || abs(petPanel.frame.minY - floorY) > 0.5 {
                petPanel.setFrameOrigin(NSPoint(x: nextX, y: floorY))
                onRepositionBubble()
                locomotion.setGroundMove(gait: .walk, facingLeft: chaseVelocity.dx < 0, actualSpeed: Double(max(actualSpeed, 45.0)))
                syncLocomotionToView()
            } else {
                // 已贴到屏幕左右边界无法再前进，清零虚假惯性并自然停步
                chaseVelocity.dx = 0.0
                locomotion.stopGroundMove(facingLeft: facingLeft)
                syncLocomotionToView()
            }
        } else {
            chaseVelocity.dx = 0.0
            isActivelyChasingLaser = false
            lastChaseAnchorTarget = nil
            locomotion.stopGroundMove(facingLeft: facingLeft)
            syncLocomotionToView()
        }
    }

    private func resetLaserChaseKinematics() {
        isStarFloatChasing = false
        starTakeoffHopRemain = 0.0
        chaseVelocity = .zero
        chaseReactionRemaining = 0.0
        lastChaseAnchorTarget = nil
        isActivelyChasingLaser = false
        live2DHostView.setFlightVelocity(vx: 0, vy: 0)
    }

    /// 猫娘跑近毛线球后伸爪拍飞动作联动（3D 播放 CC0 Punch_Jab.vrma）
    func triggerToyPawSwat(facingLeft: Bool) {
        locomotion.stopGroundMove(facingLeft: facingLeft)
        syncLocomotionToView()
        if viewModel.isLive2DActive && config.renderMode == .vrm {
            live2DHostView.playVRMAAnimation(filename: "Punch_Jab.vrma")
        }
    }

    /// 玩具收起时重置追逐状态；若猫娘恰好停在半空则自然平滑落回桌面
    func finishChasingAndLandIfNeeded() {
        chaseJumpCooldown = 0
        resetLaserChaseKinematics()
        if locomotion.state.allowsGroundMoveOverride {
            locomotion.stopGroundMove()
            syncLocomotionToView()
        }
        guard !isDraggingPet, !windowSittingTracker.isAttached, !isPaused else { return }
        let hostScreen = NSScreen.screens.first(where: { $0.frame.intersects(petPanel.frame) }) ?? NSScreen.main ?? NSScreen.screens.first
        if let visible = hostScreen?.visibleFrame {
            let floorY = visible.minY + CGFloat(config.screenEdgeMargin)
            if petPanel.frame.minY > floorY + 3.0 {
                beginGravityDropOrSnap(graceful: true)
            }
        }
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

    /// 仅在桌面着陆稳定后（非拖拽、非下落、非坐窗、非空中坐具/飞升、非探头）持久化位置至 UserDefaults
    func saveCurrentPositionIfStable() {
        guard !isDraggingPet, !isFalling, !windowSittingTracker.isAttached, activeAerialSeat == .none, aerialFlightTarget == nil, !isEdgePeeking else {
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
        dismissAerialSeat(dropToFloor: false)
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

    static func panelSize(for config: AppConfig, stage: PetGrowthStage, animatesChibi: Bool) -> NSSize {
        if config.displayMode == .cozyRoom && config.renderMode == .vrm {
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
            baseSize = NSSize(width: stage.windowWidth, height: stage.windowHeight)
        case .lite:
            baseSize = animatesChibi ? NSSize(width: 240, height: 276) : NSSize(width: 176, height: 202)
        }
        return NSSize(
            width: (baseSize.width * scale).rounded(),
            height: (baseSize.height * scale).rounded()
        )
    }

    /// 脚底中点锚定平滑缩放：形态从 Q 版 → 元气 → 星辰 成长时脚底稳稳踩住原位往上长高
    func resizePanelForCurrentMode(stageOverride: PetGrowthStage? = nil, animated: Bool) {
        let targetStage = stageOverride ?? viewModel.currentStage
        let targetSize = Self.panelSize(for: config, stage: targetStage, animatesChibi: viewModel.animatesChibi)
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
            if !viewModel.isLive2DActive {
                spriteAnimator.setFalling(true)
            } else if !graceful {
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
            } else {
                spriteAnimator.setFalling(false)
                spriteAnimator.triggerLandingImpact(impactRatio: 0.32)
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
            spriteAnimator.setFalling(false)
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
            } else {
                spriteAnimator.setFalling(false)
                spriteAnimator.triggerLandingImpact(impactRatio: impact)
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
            } else {
                spriteAnimator.setFalling(false)
                spriteAnimator.triggerLandingImpact(impactRatio: impact)
            }
            snapToNearestScreenEdgeIfClose()
        }
    }

    private func stepWander() {
        guard !isCozyRoomActive, !isDraggingPet, !isFalling, !isEdgePeeking, activeAerialSeat == .none, aerialFlightTarget == nil else {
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
