import AppKit
import NekoCore

// 面板尺寸缩放、多屏位置持久化与自主桌面漫游
extension PetMotionController {
    /// 启动时优先恢复上次记忆的显示器（Display UUID）与相对坐标，未命中时落到当前屏右下角
    func restoreSavedPositionOrReset(dt: TimeInterval) {
        if let origin = positionStore.resolveSavedOrigin(
            petSize: petPanel.frame.size,
            edgeMargin: CGFloat(config.screenEdgeMargin)
        ) {
            petPanel.setFrameOrigin(origin)
            setFacingLeft(false, dt: dt)
            onRepositionBubble()
            updateIdleStrollHomeX()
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
        cancelIdleStroll()
        config.petScale = PetPositionGeometry.clampScale(scale)
        resizePanelForCurrentMode(animated: false)
        if windowSittingTracker.isAttached {
            stepSittingTrack()
        }
    }

    func resetPositionToBottomRight(dt: TimeInterval, persist: Bool = true) {
        cancelIdleStroll()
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
        updateIdleStrollHomeX()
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
        cancelIdleStroll()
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

    func stepWander() {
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

    func snapToNearestScreenEdgeIfClose() {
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
                self?.updateIdleStrollHomeX()
            }
        }
    }
}
