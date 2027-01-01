import AppKit
import NekoCore

// 鼠标拖拽抛掷、自由落体物理与 2D 玩具追逐状态衔接
extension PetMotionController {
    func handleDragMoved(tilt: Double) {
        if isCozyRoomActive {
            // 小房间模式硬互斥：左键拖拽仅用于平滑移窗，绝不触发拎起姿态与自由落体
            isDraggingPet = true
            onRepositionBubble()
            return
        }
        let wasDragging = isDraggingPet
        cancelIdleStroll()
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
            updateIdleStrollHomeX()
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

    /// 正在追玩具时该画成什么样；没在玩就是 nil
    var toyChaseState: SpriteRenderState? {
        guard isToyActiveProvider?() == true else { return nil }
        if usesPlayfulChase, let chase = playfulChase {
            let side: CGFloat = chase.facingLeft ? -1 : 1
            return SpriteRenderState(
                pose: chase.isAirborne ? .leap : .ready,
                scaleX: 1 / sqrt(chase.stretch),
                scaleY: chase.stretch,
                rotationDeg: chase.lean * Double(side),
                facingScaleX: side,
                chaseFrame: chase.frameName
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
        // 玩到一半换了角色，先落回地面再切状态机，避免悬空 lift 泄漏
        if chasePersona != config.personaVoice {
            restToyChase()
            chasePersona = config.personaVoice
            playfulChase = chasePersona.makeToyChase()
        }
        // 有事要告诉你、刚抓到在高兴时先不追；已经跳起来的把这一跳落完
        let isBusy = ![.ready, .leap, .idle, .blink, .coding1, .thinking, .sleepy].contains(viewModel.renderState.pose)
        let hostScreen = petPanel.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = hostScreen?.visibleFrame else { return }
        let bounds = visible.insetBy(dx: CGFloat(config.screenEdgeMargin), dy: CGFloat(config.screenEdgeMargin))
        let frame = petPanel.frame
        if usesPlayfulChase, var chase = playfulChase {
            guard !isBusy || chase.isAirborne else { return }
            let ground = CGPoint(x: frame.minX, y: frame.minY - chase.lift)
            // 素材 540×620，显示时占窗口九成
            let scale = min(frame.width * 0.9 / 540, frame.height * 0.9 / 620)
            let next = chase.step(ground: ground, toy: target, size: frame.size, bounds: bounds, scale: scale, canJump: !isYarnBall, dt: dt)
            playfulChase = chase
            let origin = CGPoint(x: next.x, y: next.y + chase.lift)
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
        let lift = usesPlayfulChase ? (playfulChase?.lift ?? 0) : hopChase.lift
        if lift > 0 {
            petPanel.setFrameOrigin(CGPoint(x: petPanel.frame.minX, y: petPanel.frame.minY - lift))
            onRepositionBubble()
        }
        if var chase = playfulChase {
            chase.rest()
            playfulChase = chase
        }
        hopChase = ChibiHopChase()
    }

    /// 玩具收起：落回地上停住，记住位置
    func finishToyChase() {
        let lift = usesPlayfulChase ? (playfulChase?.lift ?? 0) : hopChase.lift
        if lift > 0 {
            petPanel.setFrameOrigin(CGPoint(x: petPanel.frame.minX, y: petPanel.frame.minY - lift))
        }
        playfulChase = chasePersona.makeToyChase()
        hopChase = ChibiHopChase()
        saveCurrentPositionIfStable()
        updateIdleStrollHomeX()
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
}
