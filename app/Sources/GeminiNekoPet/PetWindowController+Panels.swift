import AppKit
import NekoAssets
import NekoCore
import SwiftUI

// WebView 3D 引擎桥接、渲染模式切换与降级、主悬浮窗及气泡子 Panel 装配
extension PetWindowController {
    func setupWebEngineBridge() {
        live2DHostView.onVRMReady = { [weak self] model, ver, tris in
            guard let self else { return }
            self.activeVRMRelativePath = model.relativePath
            self.lastVRMFallbackReason = nil
            self.viewModel.isRoomCloseUp = false
            let wasFallback = self.viewModel.isVRMFailedFallback
            self.viewModel.isVRMFailedFallback = false
            self.viewModel.isLive2DActive = true
            self.syncLiteMode()
            if wasFallback || self.trackingCoordinator.isCozyRoomMode != self.isCozyRoomActive {
                self.applyDisplayModeState(resizePanel: true)
            } else {
                self.syncPanelAndDockVisibility(notifyVisibilityChanged: false, dropIfAirborne: false)
            }
            self.interactiveOverlay?.isOrbitInteractionAvailable = true
            self.live2DHostView.isHidden = false
            self.live2DHostView.setActivity(self.viewModel.snapshot.effectivePose.visualActivity)
            self.assetLoader.releaseCache()
            self.viewModel.spritePack = PetAssetLoader.emptyPack
            let kTris = String(format: "%.1fk", Double(tris) / 1000.0)
            self.onRenderStatusChanged("3D VRM: \(model.displayName) (v\(ver) · \(kTris)面)")
            self.onActiveVRMModelChanged?(model.relativePath)
        }
        live2DHostView.onVRMFailed = { [weak self] reason in
            guard let self else { return }
            fputs("[PetWindowController] 3D VRM 加载回退 Q 版精灵: \(reason)\n", stderr)
            self.activeVRMRelativePath = nil
            self.lastVRMFallbackReason = reason
            self.viewModel.isVRMFailedFallback = true
            self.viewModel.isLive2DActive = false
            self.interactiveOverlay?.isOrbitInteractionAvailable = false
            self.trackingCoordinator.isOrbitingCamera = false
            self.live2DHostView.unload()
            self.live2DHostView.isHidden = true
            self.trackingCoordinator.webAlphaMask = nil
            self.viewModel.spritePack = self.assetLoader.spritePack()
            self.syncLiteMode()
            self.applyDisplayModeState(resizePanel: true)
            self.trackingCoordinator.kickLite()
            self.onRenderStatusChanged("Q 版图片（VRM 回退）")
        }
        live2DHostView.onAlphaMaskUpdated = { [weak self] mask in
            self?.trackingCoordinator.webAlphaMask = mask
        }
        live2DHostView.onPokeResult = { [weak self] region, _ in
            self?.onPokeRegion(region)
        }
        live2DHostView.onRoomInteract = { [weak self] target in
            self?.handleRoomObjectInteract(target)
        }
    }

    func applyRenderMode(forceReload: Bool) {
        vrmCatalog.ensureDirectoriesExist()

        switch config.renderMode {
        case .vrm:
            guard let activeVRM = vrmCatalog.resolveActiveModel(preferredRelativePath: config.selectedVRMModel) else {
                fallbackToSprite(status: "Q 版图片（未放 .vrm 模型）")
                return
            }
            activeVRMRelativePath = activeVRM.relativePath
            viewModel.isVRMFailedFallback = false
            live2DHostView.isHidden = false
            if forceReload {
                live2DHostView.reloadPageAndVRM(
                    model: activeVRM,
                    facingLeft: viewModel.facingLeft,
                    qualityMode: config.vrmQualityMode
                )
            } else {
                live2DHostView.loadVRM(
                    model: activeVRM,
                    facingLeft: viewModel.facingLeft,
                    qualityMode: config.vrmQualityMode
                )
            }

        case .sprite:
            fallbackToSprite(status: "Q 版图片")

        case .lite:
            fallbackToSprite(status: viewModel.animatesChibi ? "Q 版动画" : "简洁模式")
        }
    }

    /// 换图和换计时方式都要赶在重新渲染之前（3D 加载失败临时回退 2D 时同样改由事件驱动的 LitePetDirector 接管）
    func syncLiteMode(cancelActiveMotion: Bool = true) {
        let personaChanged = assetLoader.litePersona != config.personaVoice
        assetLoader.litePersona = config.personaVoice
        let mustCancelMotion = cancelActiveMotion || personaChanged || !viewModel.animatesChibi || config.renderMode != .lite
        if mustCancelMotion {
            motionController.cancelIdleStroll()
        }
        if (personaChanged || cancelActiveMotion || config.renderMode != .lite),
           (!viewModel.chaseFrames.isEmpty || toyController.mode != .none) {
            // 换角/切模式前先归零跳跃 lift 并释放羽毛抓取态，避免切到兜底蹦跳角色时窗口悬空或羽毛隐身；
            // 修改音量/久坐等无关配置时跳过此段，避免玩玩具期间主线程同步重解码 36 帧
            motionController.restToyChase()
            toyController.setFeatherHeld(false)
            viewModel.chaseFrames = toyController.mode == .none ? [:] : PetAssetLoader.chaseFrames(for: config.personaVoice)
        }
        trackingCoordinator.setLiteMode(config.renderMode == .lite || viewModel.isVRMFailedFallback)
        if personaChanged {
            trackingCoordinator.clearVoicePoseOverride(force: true)
            trackingCoordinator.resetLiteIdleState()
            motionController.clearThinkingPaceCooldown()
        } else if !viewModel.animatesChibi {
            trackingCoordinator.clearNonStaticVoicePoseOverride()
            trackingCoordinator.resetLiteIdleState()
            motionController.clearThinkingPaceCooldown()
        }
    }

    private func fallbackToSprite(status: String) {
        activeVRMRelativePath = nil
        viewModel.isVRMFailedFallback = (config.renderMode == .vrm)
        viewModel.isLive2DActive = false
        interactiveOverlay?.isOrbitInteractionAvailable = false
        trackingCoordinator.isOrbitingCamera = false
        live2DHostView.isHidden = true
        live2DHostView.unload()
        trackingCoordinator.webAlphaMask = nil
        viewModel.spritePack = assetLoader.spritePack()
        syncLiteMode()
        if trackingCoordinator.isCozyRoomMode != isCozyRoomActive {
            applyDisplayModeState(resizePanel: true)
        } else {
            syncPanelAndDockVisibility(notifyVisibilityChanged: false, dropIfAirborne: false)
        }
        trackingCoordinator.kickLite()
        onRenderStatusChanged(status)
    }

    func setupPetPanel(size: NSSize) {
        let root = NSView(frame: NSRect(origin: .zero, size: size))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.clear.cgColor

        live2DHostView.frame = root.bounds
        live2DHostView.autoresizingMask = [.width, .height]
        live2DHostView.isHidden = true
        root.addSubview(live2DHostView)

        let hosting = NSHostingView(rootView: PetRendererView(viewModel: viewModel))
        hosting.frame = root.bounds
        hosting.autoresizingMask = [.width, .height]
        root.addSubview(hosting)

        let overlay = PetInteractiveOverlayView(frame: root.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.onMouseDown = { [weak self] in
            self?.motionController.cancelIdleStroll()
            self?.trackingCoordinator.kickLite()
        }
        overlay.onTap = { [weak self] nx, nyTopDown in
            self?.handleOverlayClick(nx: nx, nyTopDown: nyTopDown, isDoubleClick: false)
        }
        overlay.onDoubleTap = { [weak self] nx, nyTopDown in
            self?.handleOverlayClick(nx: nx, nyTopDown: nyTopDown, isDoubleClick: true)
        }
        overlay.onDragMoved = { [weak self] tilt in
            self?.motionController.handleDragMoved(tilt: tilt)
            self?.trackingCoordinator.kickLite()
        }
        overlay.onDragEnded = { [weak self] releaseVelocity in
            self?.motionController.handleDragEnded(releaseVelocity: releaseVelocity)
            self?.trackingCoordinator.kickLite()
        }
        overlay.onRightClick = { [weak self] in
            self?.onRightClickPet()
        }
        overlay.isOrbitInteractionAvailable = (config.renderMode == .vrm && viewModel.isLive2DActive)
        overlay.onOrbitDragBegan = { [weak self] in
            guard let self else { return }
            self.trackingCoordinator.isOrbitingCamera = true
            self.motionController.pauseWanderingBriefly(seconds: 6.0)
        }
        overlay.onOrbitDragMoved = { [weak self] dx, dy in
            guard let self else { return }
            if self.isCozyRoomActive {
                self.live2DHostView.roomOrbitDelta(dx: dx, dy: dy)
                return
            }
            // 水平拖拽 1pt ≈ 0.85°，垂直拖拽 1pt ≈ 0.35°（符合 3D 轨道球手势直觉）
            let next = self.config.vrmStudio.orbiting(deltaYawDeg: dx * 0.85, deltaPitchDeg: -dy * 0.35)
            self.applyLiveVRMStudio(next)
            self.onOrbitPreviewStudio?(next)
        }
        overlay.onOrbitDragEnded = { [weak self] in
            guard let self else { return }
            self.trackingCoordinator.isOrbitingCamera = false
            if !self.isCozyRoomActive {
                self.onOrbitCommitStudio?(self.config.vrmStudio)
            }
        }
        overlay.onOrbitScrollZoom = { [weak self] delta in
            guard let self else { return }
            if self.isCozyRoomActive {
                self.live2DHostView.roomZoomDelta(delta)
                return
            }
            let next = self.config.vrmStudio.zooming(delta: delta)
            self.applyLiveVRMStudio(next)
            self.onOrbitPreviewStudio?(next)
            self.scrollZoomCommitWorkItem?.cancel()
            let commitItem = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.onOrbitCommitStudio?(self.config.vrmStudio)
            }
            self.scrollZoomCommitWorkItem = commitItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: commitItem)
        }
        self.interactiveOverlay = overlay
        root.addSubview(overlay)

        // 治愈小房间底部 46pt 极简悬停 HUD（物理置于 interactiveOverlay 之上，绝不吞按钮点击）
        let hudCallbacks = RoomHudCallbacks(
            onCycleSizePreset: { [weak self] in self?.cycleRoomWindowSizePreset() },
            onToggleReadingDodge: { [weak self] in self?.toggleRoomReadingDodge() },
            onRestoreInteraction: { [weak self] in self?.onRestoreRoomInteraction?() },
            onDockToEdge: { [weak self] in self?.dockRoomToNearestOuterEdge() },
            onToggleCloseUp: { [weak self] in self?.toggleCloseUp() },
            onCycleCamera: { [weak self] in self?.cycleRoomCameraPreset() },
            onCycleWeather: { [weak self] in self?.cycleRoomWeatherMode() },
            onToggleLamp: { [weak self] in self?.toggleRoomLamp() },
            onGoToDesk: { [weak self] in self?.triggerRoomGoToDesk() },
            onSitSofa: { [weak self] in self?.triggerLoungeSit() },
            onNapSofa: { [weak self] in self?.triggerLoungeNap() },
            onToggleRoomScene: { [weak self] in self?.onRoomBedroomDoorClicked?() },
            onSwitchToFloat: { [weak self] in self?.onRequestDisplayModeChange?(.desktopFloat) }
        )
        let hudHost = NSHostingView(rootView: RoomHudOverlayView(viewModel: viewModel, callbacks: hudCallbacks))
        hudHost.frame = NSRect(x: 0, y: 0, width: size.width, height: 46)
        hudHost.autoresizingMask = [.width, .maxYMargin]
        hudHost.isHidden = !isCozyRoomActive
        self.roomHudHostingView = hudHost
        root.addSubview(hudHost)

        petPanel.contentView = root
    }

    private func handleOverlayClick(nx: Double, nyTopDown: Double, isDoubleClick: Bool) {
        if viewModel.isOnUnreadBadge(nx: nx, nyTopDown: nyTopDown, size: petPanel.frame.size) {
            onUnreadBadgeClicked?()
            return
        }
        if isCozyRoomActive && viewModel.isLive2DActive {
            // 小房间模式下走精准 3D 命中测试：点中猫娘走 pokeResult，点中家具走 roomInteract，点中墙壁静默
            live2DHostView.roomTap(nx: nx, nyTopDown: nyTopDown)
            return
        }
        if viewModel.isLive2DActive && !viewModel.snapshot.hasUnreadAlert {
            live2DHostView.poke(nx: nx, nyTopDown: nyTopDown)
            return
        }
        onTapPet(nx, nyTopDown, isDoubleClick)
    }

    func setupBubblePanel() {
        let hosting = NSHostingView(rootView: BubbleContentView(
            viewModel: viewModel,
            onTapBubble: onTapBubble,
            onBubbleAction: onBubbleAction
        ))
        hosting.frame = NSRect(origin: .zero, size: Self.bubblePanelSize)
        hosting.autoresizingMask = [.width, .height]
        bubblePanel.contentView = hosting
    }

    func syncBubbleVisibility() {
        if isPetPanelShouldBeVisible && viewModel.snapshot.bubble != nil {
            repositionBubbleRelativeToPet()
            if bubblePanel.parent !== petPanel {
                petPanel.addChildWindow(bubblePanel, ordered: .above)
            }
            bubblePanel.orderFrontRegardless()
        } else {
            if bubblePanel.parent === petPanel {
                petPanel.removeChildWindow(bubblePanel)
            }
            bubblePanel.orderOut(nil)
        }
    }

    func repositionBubbleRelativeToPet() {
        let petFrame = petPanel.frame
        let bubbleSize = bubblePanel.frame.size
        let topOverlap: CGFloat = isCozyRoomActive
            ? 8.0
            : PetPositionGeometry.bubbleVerticalOverlap(forScale: config.petScale, invertedBelow: false)
        let bottomOverlap: CGFloat = isCozyRoomActive
            ? 8.0
            : PetPositionGeometry.bubbleVerticalOverlap(forScale: config.petScale, invertedBelow: true)
        var x = petFrame.midX - bubbleSize.width / 2.0
        var y = petFrame.maxY - topOverlap

        var flippedBelow = false
        if let visible = (PetPositionStore.screenContaining(petFrame: petFrame) ?? NSScreen.screens.first)?.visibleFrame {
            x = max(visible.minX + 8.0, min(x, visible.maxX - bubbleSize.width - 8.0))
            // 用完整面板高度判顶边翻转，杜绝透明 .statusBar 顶边探入系统菜单栏；下翻时切顶对齐消除短气泡断层
            if y + bubbleSize.height > visible.maxY - 4.0 {
                y = max(visible.minY + 8.0, petFrame.minY - bubbleSize.height + bottomOverlap)
                flippedBelow = true
            }
        }
        if viewModel.isBubbleFlippedBelow != flippedBelow {
            viewModel.isBubbleFlippedBelow = flippedBelow
        }

        bubblePanel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func scheduleBubbleExpiration(for bubble: BubbleMessage?) {
        bubbleExpireTimer?.invalidate()
        bubbleExpireTimer = nil
        guard let bubble else { return }

        let delay = max(0.1, bubble.expiresAt.timeIntervalSinceNow)
        bubbleExpireTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.onBubbleExpired()
            }
        }
    }
}
