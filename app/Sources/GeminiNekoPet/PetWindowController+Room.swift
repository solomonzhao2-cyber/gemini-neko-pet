import AppKit
import NekoCore

// 3D 小房间控制、场景/灯光/天气/相机切换、屏边耳签收纳与家具交互
extension PetWindowController {
    /// 小房间一次性任务完成事件（按持续时长分级庆祝，不因 mood 自动回落被截断）
    func notifyRoomTaskCompleted(durationSeconds: TimeInterval) {
        guard isCozyRoomActive else { return }
        if roomDirector.triggerCelebration(taskDurationSeconds: durationSeconds) {
            pushRoomSnapshot()
        }
    }

    /// 小房间一次性任务异常关切事件
    func notifyRoomTaskFailed() {
        guard isCozyRoomActive else { return }
        if roomDirector.triggerApology() {
            pushRoomSnapshot()
        }
    }

    func triggerRoomGoToDesk() {
        guard isCozyRoomActive else { return }
        if roomDirector.commandGoToDesk() { pushRoomSnapshot() }
    }

    /// 「看脸」开关：房间里推近镜头，桌面上切换影棚焦距
    var isCloseUp: Bool {
        isCozyRoomActive ? viewModel.isRoomCloseUp : config.vrmStudio.isCloseUp
    }

    func toggleCloseUp() {
        guard config.renderMode == .vrm else { return }
        if isCozyRoomActive {
            viewModel.isRoomCloseUp.toggle()
            live2DHostView.setRoomCloseUp(viewModel.isRoomCloseUp)
        } else {
            let next = config.vrmStudio.togglingCloseUp()
            applyLiveVRMStudio(next)
            onOrbitCommitStudio?(next)
        }
    }

    func cycleRoomCameraPreset() {
        guard isCozyRoomActive else { return }
        viewModel.isRoomCloseUp = false
        let next = roomDirector.cameraPreset.next
        if roomDirector.setCameraPreset(next) {
            pushRoomSnapshot()
            onRoomPreferencesChanged?(roomDirector.weather, roomDirector.cameraPreset, roomDirector.lampOn)
        }
    }

    func cycleRoomWeatherMode() {
        guard isCozyRoomActive else { return }
        if roomDirector.cycleWeather() {
            pushRoomSnapshot()
            onRoomPreferencesChanged?(roomDirector.weather, roomDirector.cameraPreset, roomDirector.lampOn)
        }
    }

    func toggleRoomLamp() {
        guard isCozyRoomActive else { return }
        if roomDirector.toggleLamp() {
            pushRoomSnapshot()
            onRoomPreferencesChanged?(roomDirector.weather, roomDirector.cameraPreset, roomDirector.lampOn)
        }
    }

    @discardableResult
    func toggleRoomScene() -> RoomSceneKind? {
        guard isCozyRoomActive else { return nil }
        let target = roomDirector.roomScene.toggled
        guard roomDirector.setRoomScene(target) else { return nil }
        config.roomScene = target
        pushRoomSnapshot()
        onRoomSceneChanged?(target)
        return target
    }

    func cycleRoomWindowSizePreset() {
        guard isCozyRoomActive else { return }
        let next = config.roomWindowSizePreset.next
        config.roomWindowSizePreset = next
        viewModel.roomWindowSizePreset = next
        motionController.updateConfig(config)
        motionController.resizePanelForCurrentMode(animated: true)
        repositionBubbleRelativeToPet()
        motionController.saveCurrentPositionIfStable()
        onRoomWindowSizePresetChanged?(next)
    }

    func toggleRoomReadingDodge() {
        guard isCozyRoomActive else { return }
        let next = !config.roomReadingDodgeEnabled
        config.roomReadingDodgeEnabled = next
        viewModel.roomReadingDodgeEnabled = next
        trackingCoordinator.readingDodgeEnabled = next
        if !next {
            trackingCoordinator.resetReadingDodgeIfNeeded()
        }
        onRoomReadingDodgeChanged?(next)
    }

    /// 点击 HUD 一键贴边收纳成猫耳小耳签（自动选择无相邻显示器的外侧边，0fps 真省电）
    func dockRoomToNearestOuterEdge() {
        guard isCozyRoomActive, !isRoomEdgeDocked else { return }
        let screen = PetPositionStore.screenContaining(petFrame: petPanel.frame)
            ?? NSScreen.screens.first
        guard let screen else { return }
        let allFrames = NSScreen.screens.map { Self.rect2D(from: $0.frame) }
        let side = RoomOuterEdgeHelper.preferredOuterSide(
            windowFrame: Self.rect2D(from: petPanel.frame),
            currentScreenFrame: Self.rect2D(from: screen.frame),
            allScreenFrames: allFrames
        )
        enterRoomEdgeDock(side: side, screen: screen)
    }

    /// 拖拽松手时检查是否主动推挤出当前屏幕外侧边 >= 28pt（双屏内侧拼接边永不误收纳）
    func tryDockRoomAfterDrag() -> Bool {
        guard isCozyRoomActive, !isRoomEdgeDocked else { return false }
        let screen = PetPositionStore.screenContaining(petFrame: petPanel.frame)
            ?? PetPositionStore.screenContainingMouse()
            ?? NSScreen.screens.first
        guard let screen else { return false }
        let allFrames = NSScreen.screens.map { Self.rect2D(from: $0.frame) }
        guard let side = RoomOuterEdgeHelper.detectOuterDockSide(
            windowFrame: Self.rect2D(from: petPanel.frame),
            currentScreenFrame: Self.rect2D(from: screen.visibleFrame),
            allScreenFrames: allFrames,
            pushOutThreshold: 28.0
        ) else {
            return false
        }
        enterRoomEdgeDock(side: side, screen: screen)
        return true
    }

    private func enterRoomEdgeDock(side: RoomEdgeDockSide, screen: NSScreen) {
        isRoomEdgeDocked = true
        viewModel.isRoomHudVisible = false
        roomEdgeDockController.updateStatus(
            mood: viewModel.snapshot.mood,
            unreadCount: viewModel.snapshot.unreadCount
        )
        roomEdgeDockController.configureDock(side: side, anchorMidY: petPanel.frame.midY, screen: screen)
        syncPanelAndDockVisibility(notifyVisibilityChanged: false)
    }

    func expandRoomFromEdgeDock() {
        guard isRoomEdgeDocked else { return }
        isRoomEdgeDocked = false
        let targetOrigin = roomEdgeDockController.expandedOrigin(
            for: petPanel.frame.size,
            edgeMargin: CGFloat(config.screenEdgeMargin)
        )
        petPanel.setFrameOrigin(targetOrigin)
        trackingCoordinator.resetReadingDodgeIfNeeded()
        syncPanelAndDockVisibility(notifyVisibilityChanged: false)
        motionController.saveCurrentPositionIfStable()
    }

    func handleScreenParametersChanged() {
        motionController.cancelIdleStroll()
        motionController.clearIdleStrollHomeX()
        if isRoomEdgeDocked {
            roomEdgeDockController.repositionOnAvailableScreen()
        } else if !isCozyRoomActive {
            motionController.clampPanelToAvailableScreen()
        }
        trackingCoordinator.kickLite()
    }

    private static func rect2D(from rect: NSRect) -> ScreenRect2D {
        ScreenRect2D(
            minX: Double(rect.minX),
            minY: Double(rect.minY),
            width: Double(rect.width),
            height: Double(rect.height)
        )
    }

    func pushRoomSnapshot() {
        let snap = roomDirector.currentSnapshot()
        viewModel.roomSnapshot = snap
        live2DHostView.setRoomSnapshotJSON(snap.toBridgeJSONString())
    }

    func startRoomTimerIfNeeded() {
        roomTimer?.invalidate()
        roomTimer = nil
        guard isCozyRoomActive, isPetPanelShouldBeVisible else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.stepRoomDirector()
            }
        }
        timer.tolerance = 0.2
        roomTimer = timer
    }

    private func stepRoomDirector() {
        guard isCozyRoomActive, isPetPanelShouldBeVisible else { return }
        if roomDirector.step(
            dt: 1.0,
            autonomyEnabled: config.locomotionFeel.autonomyEnabled,
            frequencyScale: config.locomotionFeel.autonomyFrequencyScale,
            randomRoll: Double.random(in: 0..<1)
        ) {
            pushRoomSnapshot()
        }
    }

    /// 双模式硬互斥协调器：切换 cozyRoom ↔ desktopFloat 时彻底停用对侧控制器并切换原生圆角与阴影
    func applyDisplayModeState(resizePanel: Bool) {
        let cozy = isCozyRoomActive
        if !cozy && isRoomEdgeDocked {
            isRoomEdgeDocked = false
        }
        trackingCoordinator.isCozyRoomMode = cozy
        interactiveOverlay?.isCozyRoomMode = cozy
        roomHudHostingView?.isHidden = !cozy
        if cozy {
            toyController.stop()
            if motionController.isSittingOnWindow {
                motionController.detachFromWindowAndDrop()
            }
            motionController.exitEdgePeekIfNeeded()
            petPanel.hasShadow = true
            petPanel.contentView?.layer?.cornerRadius = 18.0
            petPanel.contentView?.layer?.masksToBounds = true
            live2DHostView.setDisplayMode(.cozyRoom)
            pushRoomSnapshot()
            startRoomTimerIfNeeded()
        } else {
            roomTimer?.invalidate()
            roomTimer = nil
            viewModel.isRoomHudVisible = false
            trackingCoordinator.resetReadingDodgeIfNeeded()
            petPanel.hasShadow = false
            petPanel.contentView?.layer?.cornerRadius = 0.0
            petPanel.contentView?.layer?.masksToBounds = false
            live2DHostView.setDisplayMode(.desktopFloat)
        }
        syncPanelAndDockVisibility(notifyVisibilityChanged: false, dropIfAirborne: false)
        if resizePanel {
            motionController.resizePanelForCurrentMode(animated: true)
        }
    }

    /// 房间内直接点击 3D 物件的自然互动（台灯开关 / 窗切天气 / 沙发唤坐 / 书桌干活 / 发光信封消未读）
    func handleRoomObjectInteract(_ target: String) {
        guard isCozyRoomActive else { return }
        switch target {
        case "lamp":
            toggleRoomLamp()
        case "window":
            cycleRoomWeatherMode()
        case "sofa":
            if roomDirector.currentActivity == .sofaNap {
                _ = wakeFromLoungeNapIfNeeded()
            } else if roomDirector.roomScene == .bedroom && roomDirector.currentActivity == .sofaSit {
                triggerLoungeNap()
                onRoomBedNapClicked?()
            } else {
                triggerLoungeSit()
            }
        case "desk":
            triggerRoomGoToDesk()
        case "vanity_mirror":
            if roomDirector.commandBedroomMirror() {
                pushRoomSnapshot()
                onRoomBedroomMirrorClicked?()
            }
        case "bedroom_door":
            onRoomBedroomDoorClicked?()
        default:
            break
        }
    }
}
