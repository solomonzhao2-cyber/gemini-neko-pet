import AppKit
import NekoCore

// 窗沿跳跃与坐姿追踪、贴边半身探头
extension PetMotionController {
    func stepWindowJumpSequence(plan: WindowJumpPlan, dt: TimeInterval) {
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

    func beginJumpOntoWindow(_ platform: PetWindowPlatform) {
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

    func attachAndSit(on candidate: WindowSittingTracker.WindowCandidate, targetOriginY: CGFloat) {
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

    func trySnapToEdgePeek() -> Bool {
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
}
