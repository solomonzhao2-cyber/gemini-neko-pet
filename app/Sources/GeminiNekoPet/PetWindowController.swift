import AppKit
import NekoAssets
import NekoCore
import SwiftUI

/// 管理主桌宠 Panel（3D VRM / 2D 动画）与独立气泡子 Panel；
/// 运动物理与追踪节流分别委派给 PetMotionController 与 PetTrackingCoordinator。
@MainActor
final class PetWindowController {
    private var config: AppConfig
    private let viewModel: PetViewModel
    private let assetLoader: PetAssetLoader
    private let vrmCatalog: VRMModelCatalog
    private let onTapPet: (Double, Double, Bool) -> Void
    private let onRightClickPet: () -> Void
    private let onPokeRegion: (String) -> Void
    private let onContinuousPetting: () -> Void
    private let onWindowSittingChanged: (Bool, String?) -> Void
    private let onDragStateChanged: (Bool) -> Void
    private let onToyModeChanged: (PetToyMode) -> Void
    private let onToyCaught: (String) -> Void
    private let onTapBubble: () -> Void
    private let onBubbleExpired: () -> Void
    private let onRenderStatusChanged: (String) -> Void

    private let petPanel: NonActivatingPanel
    private let bubblePanel: NonActivatingPanel
    private let live2DHostView: Live2DHostView
    private let motionController: PetMotionController
    private let trackingCoordinator: PetTrackingCoordinator
    private let toyController = PetToyController()
    private let roomEdgeDockController = RoomEdgeDockController()
    private var roomDirector: PetRoomDirector
    private var roomTimer: Timer?
    private weak var roomHudHostingView: NSHostingView<RoomHudOverlayView>?
    private var bubbleExpireTimer: Timer?
    private var lastSyncedActivity: PetActivity = .none
    private var lastSyncedPreviewSleepy: Bool = false
    private var lastWasActivelyWorking: Bool = false
    private var lastUnreadCount: Int = 0
    private var isRoomEdgeDocked: Bool = false
    private var screenParamObserver: NSObjectProtocol?

    private var activeVRMRelativePath: String?
    /// 最近一次 3D VRM 回退为 Q 版精灵的原始原因（仅内存，供诊断报告分类枚举）
    private(set) var lastVRMFallbackReason: String?
    private weak var interactiveOverlay: PetInteractiveOverlayView?
    private var isSystemDarkAppearance: Bool = true
    private var scrollZoomCommitWorkItem: DispatchWorkItem?
    private var alertPulseClearWorkItem: DispatchWorkItem?
    private var hasPendingScaleCommit: Bool = false
    private(set) var visibilityState = PetVisibilityState()
    var onEffectiveVisibilityChanged: ((Bool) -> Void)?
    var onOrbitPreviewStudio: ((VRMStudioConfig) -> Void)?
    var onOrbitCommitStudio: ((VRMStudioConfig) -> Void)?
    var onActiveVRMModelChanged: ((String?) -> Void)?
    var onRoomPreferencesChanged: ((RoomWeatherMode, RoomCameraPreset, Bool) -> Void)?
    var onRoomWindowSizePresetChanged: ((RoomWindowSizePreset) -> Void)?
    var onRoomReadingDodgeChanged: ((Bool) -> Void)?
    var onRestoreRoomInteraction: (() -> Void)?
    var onRequestDisplayModeChange: ((PetDisplayMode) -> Void)?
    /// 点了未读角标
    var onUnreadBadgeClicked: (() -> Void)?
    var onSignatureMove: ((LitePose) -> Void)?
    var onRoomBedroomDoorClicked: (() -> Void)?
    var onRoomSceneChanged: ((RoomSceneKind) -> Void)?
    var onRoomBedroomMirrorClicked: (() -> Void)?
    var onRoomBedNapClicked: (() -> Void)?

    var isCozyRoomActive: Bool { config.displayMode == .cozyRoom && config.renderMode == .vrm && !viewModel.isVRMFailedFallback }
    var isVRMFailedFallback: Bool { viewModel.isVRMFailedFallback }
    private var isPetPanelShouldBeVisible: Bool { !visibilityState.isEffectivelyHidden && !isRoomEdgeDocked }
    private var isEdgeDockShouldBeVisible: Bool { !visibilityState.isEffectivelyHidden && isCozyRoomActive && isRoomEdgeDocked }

    private static let bubblePanelSize = NSSize(width: 288, height: 148)

    var currentPetFrame: NSRect { petPanel.frame }
    var activeToyMode: PetToyMode { toyController.mode }
    var isSittingOnWindow: Bool { motionController.isSittingOnWindow }
    var activeAerialSeat: PetAerialSeatKind { viewModel.activeSeat }
    /// 房间里坐没坐下由房间导演说了算，桌面上才看移动状态机
    var isLoungingOnSofa: Bool {
        isCozyRoomActive ? [.sofaSit, .sofaNap].contains(roomDirector.currentActivity) : motionController.isLoungingOnSofa
    }
    var isNappingOnSofa: Bool {
        isCozyRoomActive ? roomDirector.currentActivity == .sofaNap : motionController.isNappingOnSofa
    }
    var isHiddenByUser: Bool { visibilityState.isHiddenByUser }
    var isHiddenByFullscreen: Bool { visibilityState.isHiddenByFullscreen }
    var isEffectivelyHidden: Bool { visibilityState.isEffectivelyHidden }

    init(
        config savedConfig: AppConfig,
        viewModel: PetViewModel,
        assetLoader: PetAssetLoader,
        vrmCatalog: VRMModelCatalog,
        voiceMouthProvider: @escaping () -> Double,
        onTapPet: @escaping (Double, Double, Bool) -> Void,
        onRightClickPet: @escaping () -> Void,
        onPokeRegion: @escaping (String) -> Void,
        onContinuousPetting: @escaping () -> Void,
        onWindowSittingChanged: @escaping (Bool, String?) -> Void,
        onDragStateChanged: @escaping (Bool) -> Void,
        onToyModeChanged: @escaping (PetToyMode) -> Void,
        onToyCaught: @escaping (String) -> Void,
        onTapBubble: @escaping () -> Void,
        onBubbleExpired: @escaping () -> Void,
        onRenderStatusChanged: @escaping (String) -> Void
    ) {
        let config = savedConfig.shown
        viewModel.renderMode = config.renderMode
        viewModel.animatesChibi = savedConfig.animatesChibi
        self.config = config
        self.viewModel = viewModel
        self.assetLoader = assetLoader
        self.vrmCatalog = vrmCatalog
        self.onTapPet = onTapPet
        self.onRightClickPet = onRightClickPet
        self.onPokeRegion = onPokeRegion
        self.onContinuousPetting = onContinuousPetting
        self.onWindowSittingChanged = onWindowSittingChanged
        self.onDragStateChanged = onDragStateChanged
        self.onToyModeChanged = onToyModeChanged
        self.onToyCaught = onToyCaught
        self.onTapBubble = onTapBubble
        self.onBubbleExpired = onBubbleExpired
        self.onRenderStatusChanged = onRenderStatusChanged

        let initialSize = PetMotionController.panelSize(for: config, animatesChibi: viewModel.animatesChibi)
        self.roomDirector = PetRoomDirector(
            weather: config.roomWeatherMode,
            cameraPreset: config.roomCameraPreset,
            lampOn: config.roomLampOn,
            roomScene: config.roomScene
        )
        self.petPanel = NonActivatingPanel(contentRect: NSRect(origin: .zero, size: initialSize))
        self.bubblePanel = NonActivatingPanel(contentRect: NSRect(origin: .zero, size: Self.bubblePanelSize))
        self.live2DHostView = Live2DHostView(
            frame: NSRect(origin: .zero, size: initialSize),
            localVRMRoot: vrmCatalog.rootURL,
            bundledVRMRoot: vrmCatalog.bundledRootURL
        )

        var repositionHook: (() -> Void)?
        self.motionController = PetMotionController(
            petPanel: petPanel,
            viewModel: viewModel,
            live2DHostView: live2DHostView,
            config: config,
            onRepositionBubble: { repositionHook?() }
        )
        self.trackingCoordinator = PetTrackingCoordinator(
            petPanel: petPanel,
            viewModel: viewModel,
            live2DHostView: live2DHostView,
            motionController: motionController,
            voiceMouthProvider: voiceMouthProvider
        )
        repositionHook = { [weak self] in
            self?.repositionBubbleRelativeToPet()
        }

        motionController.isToyActiveProvider = { [weak self] in
            (self?.toyController.mode ?? .none) != .none
        }
        motionController.onWindowSittingChanged = { [weak self] sitting, owner in
            self?.onWindowSittingChanged(sitting, owner)
        }
        motionController.onDragStateChanged = { [weak self] dragged in
            if dragged {
                self?.toyController.stop()
            }
            self?.onDragStateChanged(dragged)
        }
        motionController.onCheckCozyRoomEdgeDock = { [weak self] in
            self?.tryDockRoomAfterDrag() ?? false
        }
        roomEdgeDockController.onRequestExpand = { [weak self] in
            self?.expandRoomFromEdgeDock()
        }
        screenParamObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleScreenParametersChanged()
            }
        }
        trackingCoordinator.onSignatureMove = { [weak self] pose in self?.onSignatureMove?(pose) }
        trackingCoordinator.onContinuousPetting = { [weak self] in
            self?.onContinuousPetting()
        }
        toyController.onStepChaseTarget = { [weak self] target, isYarnBall, dt in
            guard let self else { return }
            self.motionController.stepToyChase(target, isYarnBall: isYarnBall, dt: dt)
            if !isYarnBall, !self.viewModel.chaseFrames.isEmpty {
                self.toyController.setFeatherHeld(self.motionController.isHoldingFeather)
                if let push = self.motionController.featherPush { self.toyController.pushFeather(push) }
            } else {
                self.toyController.evaluateCatch(petFrame: self.petPanel.frame)
            }
        }
        toyController.onToyCaught = { [weak self] toyName in
            self?.onToyCaught(toyName)
        }
        toyController.onHugChanged = { [weak self] hugging in
            self?.viewModel.isHuggingToy = hugging
            if hugging { self?.motionController.restToyChase() }
            self?.trackingCoordinator.kickLite()
        }
        toyController.onModeChanged = { [weak self] mode in
            if mode == .none {
                self?.motionController.finishToyChase()
                self?.viewModel.chaseFrames = [:]
            } else if let self {
                self.viewModel.chaseFrames = PetAssetLoader.chaseFrames(for: self.config.personaVoice)
            }
            self?.trackingCoordinator.kickLite()
            self?.onToyModeChanged(mode)
        }

        setupWebEngineBridge()
        setupPetPanel(size: initialSize)
        setupBubblePanel()
        viewModel.displayMode = config.displayMode
        viewModel.roomWindowSizePreset = config.roomWindowSizePreset
        viewModel.roomReadingDodgeEnabled = config.roomReadingDodgeEnabled
        viewModel.interactionLocked = config.interactionLocked
        viewModel.roomSnapshot = roomDirector.currentSnapshot()
        roomEdgeDockController.updateStatus(mood: viewModel.snapshot.mood, unreadCount: viewModel.snapshot.unreadCount)
        self.isSystemDarkAppearance = Self.detectSystemDarkAppearance()
        live2DHostView.setVRMStudioParamsJSON(config.vrmStudio.toBridgeJSONString(isSystemDark: isSystemDarkAppearance))
        applyFullscreenOverlayBehavior(autoHideInFullscreen: config.autoHideInFullscreen)
        trackingCoordinator.interactionLocked = config.interactionLocked
        trackingCoordinator.readingDodgeEnabled = config.roomReadingDodgeEnabled
        trackingCoordinator.syncBaseOpacity(CGFloat(PetPositionGeometry.clampOpacity(config.petOpacity)))
        syncLiteMode()
        applyDisplayModeState(resizePanel: false)
        motionController.restoreSavedPositionOrReset(dt: PetTrackingCoordinator.trackingTickSeconds)
        motionController.startWanderTimer()
        trackingCoordinator.start()
        applyRenderMode(forceReload: false)
    }

    func updateConfig(_ savedConfig: AppConfig, reloadRenderer: Bool = false) {
        let newConfig = savedConfig.shown
        let modeChanged = newConfig.renderMode != config.renderMode
            || savedConfig.animatesChibi != viewModel.animatesChibi
            || newConfig.selectedVRMModel != config.selectedVRMModel
        let displayModeChanged = newConfig.displayMode != config.displayMode
        let roomPrefsChanged = newConfig.roomWeatherMode != config.roomWeatherMode
            || newConfig.roomCameraPreset != config.roomCameraPreset
            || newConfig.roomLampOn != config.roomLampOn
            || newConfig.roomScene != config.roomScene
        let roomSizePresetChanged = newConfig.roomWindowSizePreset != config.roomWindowSizePreset
        let readingDodgeChanged = newConfig.roomReadingDodgeEnabled != config.roomReadingDodgeEnabled
        let qualityChanged = newConfig.vrmQualityMode != config.vrmQualityMode
        let studioChanged = newConfig.vrmStudio != config.vrmStudio
        let autoHideFullscreenChanged = newConfig.autoHideInFullscreen != config.autoHideInFullscreen
        let scaleChanged = abs(newConfig.petScale - config.petScale) > 0.001
        let opacityChanged = abs(newConfig.petOpacity - config.petOpacity) > 0.001
        self.config = newConfig
        viewModel.renderMode = newConfig.renderMode
        if newConfig.renderMode != .lite { stopPlay() }
        viewModel.animatesChibi = savedConfig.animatesChibi
        syncLiteMode()
        viewModel.displayMode = newConfig.displayMode
        if displayModeChanged { viewModel.isRoomCloseUp = false }
        viewModel.roomWindowSizePreset = newConfig.roomWindowSizePreset
        viewModel.roomReadingDodgeEnabled = newConfig.roomReadingDodgeEnabled
        viewModel.interactionLocked = newConfig.interactionLocked
        motionController.updateConfig(newConfig)
        trackingCoordinator.interactionLocked = newConfig.interactionLocked
        trackingCoordinator.readingDodgeEnabled = newConfig.roomReadingDodgeEnabled
        if readingDodgeChanged && !newConfig.roomReadingDodgeEnabled {
            trackingCoordinator.resetReadingDodgeIfNeeded()
        }
        if opacityChanged {
            trackingCoordinator.syncBaseOpacity(CGFloat(PetPositionGeometry.clampOpacity(newConfig.petOpacity)))
        }
        if autoHideFullscreenChanged {
            applyFullscreenOverlayBehavior(autoHideInFullscreen: newConfig.autoHideInFullscreen)
        }
        if roomPrefsChanged {
            var updated = false
            updated = roomDirector.setWeather(newConfig.roomWeatherMode) || updated
            updated = roomDirector.setCameraPreset(newConfig.roomCameraPreset) || updated
            updated = roomDirector.setLampOn(newConfig.roomLampOn) || updated
            updated = roomDirector.setRoomScene(newConfig.roomScene) || updated
            if updated {
                pushRoomSnapshot()
            }
        }

        if modeChanged || reloadRenderer {
            hasPendingScaleCommit = false
            // 重载或切模式前先清掉旧回退标记，确保若新模型可用能正确进入 3D/小房间流程；缺失时 fallbackToSprite 会立刻重新置位并同步
            viewModel.isVRMFailedFallback = false
            applyDisplayModeState(resizePanel: true)
            applyRenderMode(forceReload: reloadRenderer)
            return
        }

        if displayModeChanged {
            hasPendingScaleCommit = false
            applyDisplayModeState(resizePanel: true)
            repositionBubbleRelativeToPet()
            motionController.saveCurrentPositionIfStable()
        } else if roomSizePresetChanged && isCozyRoomActive {
            hasPendingScaleCommit = false
            motionController.resizePanelForCurrentMode(animated: true)
            repositionBubbleRelativeToPet()
            motionController.saveCurrentPositionIfStable()
        } else if (scaleChanged || hasPendingScaleCommit) && !isCozyRoomActive {
            hasPendingScaleCommit = false
            motionController.resizePanelForCurrentMode(animated: false)
            repositionBubbleRelativeToPet()
            motionController.saveCurrentPositionIfStable()
        } else {
            hasPendingScaleCommit = false
        }

        if qualityChanged && config.renderMode == .vrm {
            live2DHostView.setVRMQualityMode(newConfig.vrmQualityMode)
        }
        if studioChanged {
            live2DHostView.setVRMStudioParamsJSON(newConfig.vrmStudio.toBridgeJSONString(isSystemDark: isSystemDarkAppearance))
        }
    }

    func triggerNativePoke(region: String) {
        viewModel.lastPokeRegion = region
        trackingCoordinator.kickLite()
    }

    func previewSleepy() {
        motionController.pauseWanderingBriefly(seconds: 12.0)
        if viewModel.isLive2DActive {
            lastSyncedPreviewSleepy = true
            live2DHostView.setSleepy(true)
        } else {
            trackingCoordinator.kickLite()
        }
    }

    /// 玩具和坐具只在 2D 模式里玩；3D 当摆件
    private var canPlay: Bool { config.renderMode == .lite && !visibilityState.isEffectivelyHidden }

    func toggleToy(_ mode: PetToyMode) {
        if toyController.mode == mode || mode == .none {
            toyController.stop()
        } else if canPlay {
            // 直切不同玩具时先完整收口旧玩具（落回高度、重置羽毛/抓球状态），再开启新玩具
            if toyController.mode != .none {
                toyController.stop()
            }
            viewModel.activeSeat = .none
            toyController.start(mode: mode, near: petPanel.frame)
            trackingCoordinator.kickLite()
        }
    }

    func stopToy() {
        toyController.stop()
    }

    /// 坐上月亮或秋千；再点一次下来
    func toggleSeat(_ kind: PetAerialSeatKind) {
        if viewModel.activeSeat == kind || kind == .none {
            viewModel.activeSeat = .none
        } else if canPlay {
            toyController.stop()
            viewModel.activeSeat = kind
        }
        trackingCoordinator.kickLite()
    }

    private func stopPlay() {
        toyController.stop()
        viewModel.activeSeat = .none
    }

    @discardableResult
    func sitOnFrontmostWindow() -> String? {
        guard !visibilityState.isEffectivelyHidden, !isCozyRoomActive else { return nil }
        toyController.stop()
        return motionController.sitOnFrontmostWindow()
    }

    func detachFromWindow() {
        motionController.detachFromWindowAndDrop()
    }

    func triggerLoungeSit() {
        guard !visibilityState.isEffectivelyHidden else { return }
        if isCozyRoomActive {
            if roomDirector.commandSitSofa() { pushRoomSnapshot() }
            return
        }
        toyController.stop()
        motionController.triggerLoungeSit()
    }

    func triggerLoungeNap() {
        guard !visibilityState.isEffectivelyHidden else { return }
        if isCozyRoomActive {
            if roomDirector.commandNapSofa() { pushRoomSnapshot() }
            return
        }
        toyController.stop()
        motionController.triggerLoungeNap()
    }

    func standUpFromLounge() {
        if isCozyRoomActive {
            if roomDirector.commandStretch() { pushRoomSnapshot() }
            return
        }
        motionController.standUpFromLounge()
    }

    @discardableResult
    func wakeFromLoungeNapIfNeeded() -> Bool {
        if isCozyRoomActive {
            if roomDirector.wakeFromNapIfNeeded() {
                pushRoomSnapshot()
                return true
            }
            return false
        }
        return motionController.wakeFromLoungeNapIfNeeded()
    }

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
    private func tryDockRoomAfterDrag() -> Bool {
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

    private func handleScreenParametersChanged() {
        if isRoomEdgeDocked {
            roomEdgeDockController.repositionOnAvailableScreen()
        }
    }

    private static func rect2D(from rect: NSRect) -> ScreenRect2D {
        ScreenRect2D(
            minX: Double(rect.minX),
            minY: Double(rect.minY),
            width: Double(rect.width),
            height: Double(rect.height)
        )
    }

    private func pushRoomSnapshot() {
        let snap = roomDirector.currentSnapshot()
        viewModel.roomSnapshot = snap
        live2DHostView.setRoomSnapshotJSON(snap.toBridgeJSONString())
    }

    private func startRoomTimerIfNeeded() {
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
    private func applyDisplayModeState(resizePanel: Bool) {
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

    /// 轻聊情绪反应（仅 3D 形象；其余形象由调用方沿用摸头反应）
    func playChatEmotion(_ emotion: QuickChatEmotion, duration: TimeInterval) {
        guard isPetPanelShouldBeVisible, config.renderMode == .vrm, viewModel.isLive2DActive else { return }
        _ = wakeFromLoungeNapIfNeeded()
        motionController.pauseWanderingBriefly(seconds: duration)
        live2DHostView.playChatEmotion(emotion, duration: duration)
    }

    func show() {
        syncPanelAndDockVisibility(notifyVisibilityChanged: false)
    }

    /// 切换用户手动隐藏态（由菜单栏或 Carbon 老板键触发）
    func toggleHiddenByUser() {
        let changed = visibilityState.toggleUserHidden()
        applyEffectiveVisibility(changed: changed)
    }

    /// 显式设置用户手动隐藏态
    func setHiddenByUser(_ hidden: Bool) {
        let changed = visibilityState.setUserHidden(hidden)
        applyEffectiveVisibility(changed: changed)
    }

    /// 显式设置全屏自动隐藏态（批次 2.2 全屏检测接入）
    func setHiddenByFullscreen(_ hidden: Bool) {
        let changed = visibilityState.setFullscreenHidden(hidden)
        applyEffectiveVisibility(changed: changed)
    }

    private func applyFullscreenOverlayBehavior(autoHideInFullscreen: Bool) {
        let allowOverlay = !autoHideInFullscreen
        petPanel.setAllowFullscreenOverlay(allowOverlay)
        bubblePanel.setAllowFullscreenOverlay(allowOverlay)
        roomEdgeDockController.setAllowFullscreenOverlay(allowOverlay)
    }

    /// 二次启动或主动互动时解除用户手动隐藏（并自动展开贴边耳签，但不破坏全屏自动隐藏）
    func wakeFromUser() {
        let changed = visibilityState.wakeFromUser()
        if isRoomEdgeDocked {
            expandRoomFromEdgeDock()
        }
        applyEffectiveVisibility(changed: changed)
        if isPetPanelShouldBeVisible {
            petPanel.orderFrontRegardless()
            syncBubbleVisibility()
        }
    }

    private func applyEffectiveVisibility(changed: Bool) {
        guard changed else { return }
        syncPanelAndDockVisibility(notifyVisibilityChanged: true)
    }

    /// 统一显隐与 WebGL 挂起收口：严禁绕过此方法单独 orderFront/setSuspendReason，彻底杜绝全屏/老板键/耳签双窗重叠
    private func syncPanelAndDockVisibility(notifyVisibilityChanged: Bool, dropIfAirborne: Bool = true) {
        trackingCoordinator.setSuspendReason(.userOrFullscreenHidden, active: visibilityState.isEffectivelyHidden)
        trackingCoordinator.setSuspendReason(.edgeDocked, active: isRoomEdgeDocked)

        if isPetPanelShouldBeVisible {
            petPanel.orderFrontRegardless()
            motionController.setPaused(false, dropIfAirborne: dropIfAirborne)
            startRoomTimerIfNeeded()
            if isCozyRoomActive {
                pushRoomSnapshot()
            }
            syncBubbleVisibility()
        } else {
            toyController.stop()
            roomTimer?.invalidate()
            roomTimer = nil
            motionController.setPaused(true)
            if bubblePanel.parent === petPanel {
                petPanel.removeChildWindow(bubblePanel)
            }
            bubblePanel.orderOut(nil)
            petPanel.orderOut(nil)
        }

        roomEdgeDockController.setVisible(isEdgeDockShouldBeVisible)

        if notifyVisibilityChanged {
            onEffectiveVisibilityChanged?(visibilityState.isEffectivelyHidden)
        }
    }

    func update(
        snapshot: PetSnapshot,
        soundMode: SoundMode,
        headpatTriggered: Bool = false
    ) {
        let prevMood = viewModel.snapshot.mood

        viewModel.snapshot = snapshot
        viewModel.soundMode = soundMode
        defer { trackingCoordinator.kickLite() }
        roomEdgeDockController.updateStatus(mood: snapshot.mood, unreadCount: snapshot.unreadCount)

        // 未读提醒到达时记录脉冲起始时间，并在 8.1s 后自动置 nil 触发 body 重算卸载 30fps TimelineView
        if snapshot.unreadCount > lastUnreadCount {
            let pulseDate = Date()
            viewModel.lastAlertPulseAt = pulseDate
            alertPulseClearWorkItem?.cancel()
            let clearItem = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.alertPulseClearWorkItem = nil
                if self.viewModel.lastAlertPulseAt == pulseDate {
                    self.viewModel.lastAlertPulseAt = nil
                }
            }
            alertPulseClearWorkItem = clearItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.1, execute: clearItem)
        } else if snapshot.unreadCount == 0 {
            alertPulseClearWorkItem?.cancel()
            alertPulseClearWorkItem = nil
            viewModel.lastAlertPulseAt = nil
        }
        lastUnreadCount = snapshot.unreadCount

        if headpatTriggered {
            let patDate = Date()
            viewModel.lastHeadpatDate = patDate
            _ = wakeFromLoungeNapIfNeeded()
            motionController.pauseWanderingBriefly(seconds: 3.5)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.35) { [weak self] in
                guard let self else { return }
                if self.viewModel.lastHeadpatDate == patDate {
                    self.viewModel.lastHeadpatDate = nil
                }
            }
        }

        // WHY-NOT: 必须按“活跃工作态（thinking/coding）边沿进入”触发打断，绝不可用 mood != .idle 电平判断；
        // 否则 Stop 完成后的 celebrating 会在每次 refreshUI 时 10ms 秒杀用户刚点的玩具、口袋沙发与自主节奏！
        let isActivelyWorking = (snapshot.mood == .thinking || snapshot.mood == .coding)
        let enteredActiveWork = !lastWasActivelyWorking && isActivelyWorking
        lastWasActivelyWorking = isActivelyWorking

        if isCozyRoomActive {
            let roomDirty = roomDirector.syncWorkSignal(
                isActivelyWorking: isActivelyWorking,
                workMood: snapshot.mood
            )
            if roomDirty {
                pushRoomSnapshot()
            }
        } else {
            if enteredActiveWork {
                if toyController.mode != .none {
                    toyController.stop()
                }
                motionController.interruptForWorkMood(snapshot.mood)
            }
            if isActivelyWorking {
                motionController.pauseWanderingBriefly(seconds: 0.2)
            }
        }

        if prevMood != snapshot.mood && viewModel.isLive2DActive {
            live2DHostView.setMood(snapshot.mood)
        }
        let targetVisualActivity = snapshot.effectivePose.visualActivity
        if targetVisualActivity != lastSyncedActivity {
            lastSyncedActivity = targetVisualActivity
            if viewModel.isLive2DActive {
                live2DHostView.setActivity(targetVisualActivity)
            }
        }
        // 单一真相源同步试播打盹状态：不门控 isLive2DActive，确保切模式或 12s 过期/被点戳后必定清理 Live2DHostView.lastSleepy
        if snapshot.previewSleepy != lastSyncedPreviewSleepy {
            lastSyncedPreviewSleepy = snapshot.previewSleepy
            live2DHostView.setSleepy(snapshot.previewSleepy)
        }
        if snapshot.hasUnreadAlert && motionController.isEdgePeeking {
            motionController.exitEdgePeekIfNeeded()
        }
        syncBubbleVisibility()
        scheduleBubbleExpiration(for: snapshot.bubble)
    }

    /// 滑块拖动时的 80ms 节流实时缩放预览（保持 config.petScale 同步供气泡定位，并用 hasPendingScaleCommit 确保松手必存位置）
    func applyLiveScale(_ scale: Double) {
        let clamped = PetPositionGeometry.clampScale(scale)
        config.petScale = clamped
        hasPendingScaleCommit = true
        motionController.applyLiveScale(clamped)
        repositionBubbleRelativeToPet()
    }

    /// 滑块拖动时的实时透明度预览（仅作用于桌宠本体，保持气泡 100% 清晰可读）
    func applyLiveOpacity(_ opacity: Double) {
        let clamped = PetPositionGeometry.clampOpacity(opacity)
        config.petOpacity = clamped
        trackingCoordinator.syncBaseOpacity(CGFloat(clamped))
    }

    /// 滑块拖动或触控打光盘实时预览（不写盘，松手后通过 updateConfig 统一落盘）
    func applyLiveVRMStudio(_ studio: VRMStudioConfig, isSystemDark: Bool? = nil) {
        if let isSystemDark {
            isSystemDarkAppearance = isSystemDark
        }
        config.vrmStudio = studio
        live2DHostView.setVRMStudioParamsJSON(studio.toBridgeJSONString(isSystemDark: isSystemDarkAppearance))
    }

    /// 响应系统明暗外观切换（仅当用户开启「跟随系统明暗」时实时同步 3D 影棚灯光）
    func setSystemAppearance(isDark: Bool) {
        guard isSystemDarkAppearance != isDark else { return }
        isSystemDarkAppearance = isDark
        if config.vrmStudio.autoFollowSystemAppearance {
            live2DHostView.setVRMStudioParamsJSON(config.vrmStudio.toBridgeJSONString(isSystemDark: isDark))
        }
    }

    private static func detectSystemDarkAppearance() -> Bool {
        let best = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
        return best == .darkAqua
    }

    func resetPositionToBottomRight() {
        toyController.stop()
        motionController.resetPositionToBottomRight(dt: PetTrackingCoordinator.trackingTickSeconds)
    }

    func closeAll() {
        scrollZoomCommitWorkItem?.cancel()
        scrollZoomCommitWorkItem = nil
        alertPulseClearWorkItem?.cancel()
        alertPulseClearWorkItem = nil
        if let observer = screenParamObserver {
            NotificationCenter.default.removeObserver(observer)
            screenParamObserver = nil
        }
        roomTimer?.invalidate()
        roomTimer = nil
        trackingCoordinator.isOrbitingCamera = false
        toyController.stop()
        trackingCoordinator.stop()
        motionController.stopAll()
        bubbleExpireTimer?.invalidate()
        bubbleExpireTimer = nil
        live2DHostView.unload()
        if bubblePanel.parent === petPanel {
            petPanel.removeChildWindow(bubblePanel)
        }
        bubblePanel.orderOut(nil)
        petPanel.orderOut(nil)
    }

    private func setupWebEngineBridge() {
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

    /// 房间内直接点击 3D 物件的自然互动（台灯开关 / 窗切天气 / 沙发唤坐 / 书桌干活 / 发光信封消未读）
    private func handleRoomObjectInteract(_ target: String) {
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

    private func applyRenderMode(forceReload: Bool) {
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
    private func syncLiteMode() {
        assetLoader.litePersona = config.personaVoice
        if !viewModel.chaseFrames.isEmpty || toyController.mode != .none {
            viewModel.chaseFrames = toyController.mode == .none ? [:] : PetAssetLoader.chaseFrames(for: config.personaVoice)
        }
        trackingCoordinator.setLiteMode(config.renderMode == .lite || viewModel.isVRMFailedFallback)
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

    private func setupPetPanel(size: NSSize) {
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

    private func setupBubblePanel() {
        let container = BubbleInteractiveContainerView(frame: NSRect(origin: .zero, size: Self.bubblePanelSize))
        container.onTap = { [weak self] in
            self?.onTapBubble()
        }
        let hosting = NSHostingView(rootView: BubbleContentView(viewModel: viewModel))
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        bubblePanel.contentView = container
    }

    private func syncBubbleVisibility() {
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

    private func repositionBubbleRelativeToPet() {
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

        if let visible = (PetPositionStore.screenContaining(petFrame: petFrame) ?? NSScreen.screens.first)?.visibleFrame {
            x = max(visible.minX + 8.0, min(x, visible.maxX - bubbleSize.width - 8.0))
            if y + bubbleSize.height > visible.maxY - 8.0 {
                y = max(visible.minY + 8.0, petFrame.minY - bubbleSize.height + bottomOverlap)
            }
        }

        bubblePanel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func scheduleBubbleExpiration(for bubble: BubbleMessage?) {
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
