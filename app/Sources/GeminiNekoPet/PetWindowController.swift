import AppKit
import NekoCore
import SwiftUI

/// 管理主桌宠 Panel（3D VRM / 外部 Live2D / 2D 精灵动画）与独立气泡子 Panel；
/// 运动物理与追踪节流分别委派给 PetMotionController 与 PetTrackingCoordinator。
@MainActor
final class PetWindowController {
    private var config: AppConfig
    private let viewModel: PetViewModel
    private let assetLoader: PetAssetLoader
    private let live2DCatalog: Live2DModelCatalog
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
    private let spriteAnimator = SpriteAnimator()
    private let motionController: PetMotionController
    private let trackingCoordinator: PetTrackingCoordinator
    private let toyController = PetToyController()
    private let roomEdgeDockController = RoomEdgeDockController()
    private var roomDirector: PetRoomDirector
    private var roomTimer: Timer?
    private weak var roomHudHostingView: NSHostingView<RoomHudOverlayView>?
    private var bubbleExpireTimer: Timer?
    private var lastSyncedActivity: PetActivity = .none
    private var lastWasActivelyWorking: Bool = false
    private var lastUnreadCount: Int = 0
    private var isRoomEdgeDocked: Bool = false
    private var screenParamObserver: NSObjectProtocol?

    private var activeVRMRelativePath: String?
    private var pendingVRMEvolutionBurst = false
    private weak var interactiveOverlay: PetInteractiveOverlayView?
    private var isSystemDarkAppearance: Bool = true
    private var scrollZoomCommitWorkItem: DispatchWorkItem?
    private(set) var visibilityState = PetVisibilityState()
    var onEffectiveVisibilityChanged: ((Bool) -> Void)?
    var onOrbitPreviewStudio: ((VRMStudioConfig) -> Void)?
    var onOrbitCommitStudio: ((VRMStudioConfig) -> Void)?
    var onActiveVRMModelChanged: ((String?) -> Void)?
    var onAccessoryLoadFailed: ((String) -> Void)?
    var onRoomPreferencesChanged: ((RoomWeatherMode, RoomCameraPreset, Bool) -> Void)?
    var onRoomWindowSizePresetChanged: ((RoomWindowSizePreset) -> Void)?
    var onRoomReadingDodgeChanged: ((Bool) -> Void)?
    var onRestoreRoomInteraction: (() -> Void)?
    var onRequestDisplayModeChange: ((PetDisplayMode) -> Void)?
    /// 点了未读角标
    var onUnreadBadgeClicked: (() -> Void)?
    var onRoomBedroomDoorClicked: (() -> Void)?
    var onRoomSceneChanged: ((RoomSceneKind) -> Void)?
    var onRoomBedroomMirrorClicked: (() -> Void)?
    var onRoomBedNapClicked: (() -> Void)?

    var currentActiveVRMModelID: String? { activeVRMRelativePath }
    var isCozyRoomActive: Bool { config.displayMode == .cozyRoom && config.renderMode == .vrm }
    private var isPetPanelShouldBeVisible: Bool { !visibilityState.isEffectivelyHidden && !isRoomEdgeDocked }
    private var isEdgeDockShouldBeVisible: Bool { !visibilityState.isEffectivelyHidden && isCozyRoomActive && isRoomEdgeDocked }

    var isStudioObserveMode: Bool = false {
        didSet {
            interactiveOverlay?.isStudioObserveMode = isStudioObserveMode
        }
    }

    private static let bubblePanelSize = NSSize(width: 288, height: 148)

    var currentPetFrame: NSRect { petPanel.frame }
    var activeToyMode: PetToyMode { toyController.mode }
    var onAerialSeatChanged: ((PetAerialSeatKind) -> Void)?
    var isSittingOnWindow: Bool { motionController.isSittingOnWindow }
    var activeAerialSeat: PetAerialSeatKind { motionController.activeAerialSeat }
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
        config: AppConfig,
        viewModel: PetViewModel,
        assetLoader: PetAssetLoader,
        live2DCatalog: Live2DModelCatalog,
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
        self.config = config
        self.viewModel = viewModel
        self.assetLoader = assetLoader
        self.live2DCatalog = live2DCatalog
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

        let initialSize = PetMotionController.panelSize(for: config, stage: viewModel.currentStage)
        self.roomDirector = PetRoomDirector(
            weather: config.roomWeatherMode,
            cameraPreset: config.roomCameraPreset,
            lampOn: config.roomLampOn,
            roomScene: config.roomScene,
            bedroomUnlocked: false
        )
        self.petPanel = NonActivatingPanel(contentRect: NSRect(origin: .zero, size: initialSize))
        self.bubblePanel = NonActivatingPanel(contentRect: NSRect(origin: .zero, size: Self.bubblePanelSize))
        self.live2DHostView = Live2DHostView(
            frame: NSRect(origin: .zero, size: initialSize),
            localLive2DRoot: live2DCatalog.rootURL,
            localVRMRoot: vrmCatalog.rootURL
        )

        var repositionHook: (() -> Void)?
        self.motionController = PetMotionController(
            petPanel: petPanel,
            viewModel: viewModel,
            live2DHostView: live2DHostView,
            spriteAnimator: spriteAnimator,
            config: config,
            onRepositionBubble: { repositionHook?() }
        )
        self.trackingCoordinator = PetTrackingCoordinator(
            petPanel: petPanel,
            viewModel: viewModel,
            live2DHostView: live2DHostView,
            spriteAnimator: spriteAnimator,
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
        motionController.onAerialSeatChanged = { [weak self] seat in
            self?.onAerialSeatChanged?(seat)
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
        trackingCoordinator.onContinuousPetting = { [weak self] in
            self?.onContinuousPetting()
        }
        toyController.onStepChaseTarget = { [weak self] target, isYarnBall, dt in
            guard let self else { return }
            self.motionController.stepChaseTarget(target, isYarnBall: isYarnBall, dt: dt)
            self.toyController.evaluateCatch(petFrame: self.petPanel.frame)
        }
        toyController.onPawSwat = { [weak self] facingLeft in
            self?.motionController.triggerToyPawSwat(facingLeft: facingLeft)
        }
        toyController.onToyCaught = { [weak self] toyName in
            self?.onToyCaught(toyName)
        }
        toyController.onModeChanged = { [weak self] mode in
            if mode == .none {
                self?.motionController.finishChasingAndLandIfNeeded()
            }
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
        applyDisplayModeState(resizePanel: false)
        motionController.restoreSavedPositionOrReset(dt: PetTrackingCoordinator.trackingTickSeconds)
        motionController.startWanderTimer()
        trackingCoordinator.start()
        applyRenderMode(forceReload: false, playEvolutionBurst: false)
    }

    func updateConfig(_ newConfig: AppConfig, reloadRenderer: Bool = false) {
        let modeChanged = newConfig.renderMode != config.renderMode
            || newConfig.selectedLive2DModel != config.selectedLive2DModel
            || newConfig.selectedVRMModel != config.selectedVRMModel
        let displayModeChanged = newConfig.displayMode != config.displayMode
        let roomPrefsChanged = newConfig.roomWeatherMode != config.roomWeatherMode
            || newConfig.roomCameraPreset != config.roomCameraPreset
            || newConfig.roomLampOn != config.roomLampOn
            || newConfig.roomScene != config.roomScene
        let roomSizePresetChanged = newConfig.roomWindowSizePreset != config.roomWindowSizePreset
        let readingDodgeChanged = newConfig.roomReadingDodgeEnabled != config.roomReadingDodgeEnabled
        let selectionChanged = newConfig.growthSelection != config.growthSelection
        let chibiChanged = newConfig.vrmChibiHeadScaleEnabled != config.vrmChibiHeadScaleEnabled
        let starChanged = newConfig.vrmShowStarClip != config.vrmShowStarClip
        let qualityChanged = newConfig.vrmQualityMode != config.vrmQualityMode
        let studioChanged = newConfig.vrmStudio != config.vrmStudio
        let autoHideFullscreenChanged = newConfig.autoHideInFullscreen != config.autoHideInFullscreen
        let scaleChanged = abs(newConfig.petScale - config.petScale) > 0.001
        let opacityChanged = abs(newConfig.petOpacity - config.petOpacity) > 0.001
        self.config = newConfig
        viewModel.renderMode = newConfig.renderMode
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
            applyDisplayModeState(resizePanel: true)
            applyRenderMode(forceReload: reloadRenderer, playEvolutionBurst: false)
            return
        }

        if displayModeChanged {
            applyDisplayModeState(resizePanel: true)
            repositionBubbleRelativeToPet()
            motionController.saveCurrentPositionIfStable()
        } else if roomSizePresetChanged && isCozyRoomActive {
            motionController.resizePanelForCurrentMode(animated: true)
            repositionBubbleRelativeToPet()
            motionController.saveCurrentPositionIfStable()
        } else if scaleChanged && !isCozyRoomActive {
            motionController.resizePanelForCurrentMode(animated: false)
            repositionBubbleRelativeToPet()
            motionController.saveCurrentPositionIfStable()
        }

        if chibiChanged && config.renderMode == .vrm {
            live2DHostView.setVRMChibiHeadScale(newConfig.vrmChibiHeadScaleEnabled)
        }
        if starChanged && config.renderMode == .vrm {
            live2DHostView.setVRMShowStarClip(newConfig.vrmShowStarClip)
        }
        if qualityChanged && config.renderMode == .vrm {
            live2DHostView.setVRMQualityMode(newConfig.vrmQualityMode)
        }
        if studioChanged {
            live2DHostView.setVRMStudioParamsJSON(newConfig.vrmStudio.toBridgeJSONString(isSystemDark: isSystemDarkAppearance))
        }
        if selectionChanged {
            let targetStage = newConfig.growthSelection.resolvedStage(
                forXP: newConfig.growthXP,
                maidenThreshold: newConfig.maidenGrowthXPThreshold,
                matureThreshold: newConfig.matureGrowthXPThreshold
            )
            viewModel.spritePack = assetLoader.spritePack(for: targetStage)
            motionController.resizePanelForCurrentMode(stageOverride: targetStage, animated: true)
            if config.renderMode == .vrm {
                switchVRMForStageIfNeeded(targetStage, playBurst: true)
            } else if config.renderMode == .sprite {
                onRenderStatusChanged("2D 精灵动画 · \(targetStage.shortLabel)")
            }
        }
    }

    func reloadLive2DModel() {
        applyRenderMode(forceReload: true, playEvolutionBurst: false)
    }

    func triggerEvolutionSparkle() {
        if motionController.isFalling {
            motionController.stepGravityDrop(dt: PetTrackingCoordinator.trackingTickSeconds)
        }
        if viewModel.isLive2DActive {
            live2DHostView.triggerEvolutionEffect()
        } else {
            spriteAnimator.triggerPoke(region: "head")
            viewModel.lastPokeRegion = "head"
            viewModel.lastHeadpatDate = Date()
        }
    }

    func triggerNativePoke(region: String) {
        viewModel.lastPokeRegion = region
        spriteAnimator.triggerPoke(region: region)
    }

    func previewSleepy() {
        motionController.pauseWanderingBriefly(seconds: 12.0)
        if viewModel.isLive2DActive {
            live2DHostView.setSleepy(true)
        } else {
            spriteAnimator.triggerManualSleepy()
            let now = Date().timeIntervalSinceReferenceDate
            viewModel.renderState = spriteAnimator.step(now: now)
            viewModel.fxClock = now
        }
    }

    func playVRMAAnimation(filename: String) {
        motionController.pauseWanderingBriefly(seconds: 6.0)
        live2DHostView.playVRMAAnimation(filename: filename)
    }

    /// 演绎亲密度里程碑解锁的三引擎专属动作（3D VRM / Live2D / 2D 精灵 + SwiftUI 光效）
    func performSpecialAction(_ action: IntimacySpecialAction) {
        guard !visibilityState.isEffectivelyHidden else { return }
        motionController.pauseWanderingBriefly(seconds: action.durationSeconds + 0.8)
        let startedAt = Date()
        viewModel.activeSpecialAction = action
        viewModel.specialActionStartedAt = startedAt
        if viewModel.isLive2DActive {
            live2DHostView.playSpecialAction(action)
        } else {
            spriteAnimator.triggerSpecialAction(action)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + action.durationSeconds + 0.12) { [weak self] in
            guard let self else { return }
            if self.viewModel.specialActionStartedAt == startedAt {
                self.viewModel.activeSpecialAction = nil
                self.viewModel.specialActionStartedAt = nil
            }
        }
    }

    func toggleToy(_ mode: PetToyMode) {
        if toyController.mode == mode || mode == .none {
            toyController.stop()
        } else {
            guard !visibilityState.isEffectivelyHidden, !isCozyRoomActive else { return }
            motionController.exitEdgePeekIfNeeded()
            toyController.start(mode: mode, near: petPanel.frame)
        }
    }

    func stopToy() {
        toyController.stop()
    }

    @discardableResult
    func toggleAerialSeat(_ kind: PetAerialSeatKind) -> PetMotionController.AerialSeatToggleResult {
        guard !visibilityState.isEffectivelyHidden else { return .busy }
        if kind == .none || motionController.activeAerialSeat == kind {
            return motionController.toggleAerialSeat(kind)
        }
        if isCozyRoomActive { return .unavailableInCozyRoom }
        guard config.renderMode == .vrm && viewModel.isLive2DActive else { return .requiresVRM }
        toyController.stop()
        return motionController.toggleAerialSeat(kind)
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

    func triggerStretch() {
        guard !visibilityState.isEffectivelyHidden else { return }
        if isCozyRoomActive {
            if roomDirector.commandStretch() { pushRoomSnapshot() }
            return
        }
        toyController.stop()
        motionController.triggerStretch()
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

    func triggerRoomLookWindow() {
        guard isCozyRoomActive else { return }
        if roomDirector.commandLookWindow() { pushRoomSnapshot() }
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

    func syncBedroomUnlock(intimacy: Int) {
        let unlocked = PetRoomDirector.isBedroomUnlocked(intimacy: intimacy)
        var changed = roomDirector.setBedroomUnlocked(unlocked)
        if unlocked && config.roomScene == .bedroom && roomDirector.roomScene != .bedroom {
            changed = roomDirector.setRoomScene(.bedroom) || changed
        }
        if changed && isCozyRoomActive {
            pushRoomSnapshot()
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
        roomTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.stepRoomDirector()
            }
        }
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
            motionController.dismissAerialSeat(dropToFloor: false)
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
        syncPanelAndDockVisibility(notifyVisibilityChanged: false)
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

    func triggerTypingPulse() {
        guard isPetPanelShouldBeVisible else { return }
        if viewModel.isLive2DActive {
            live2DHostView.triggerTypingPulse()
        } else {
            spriteAnimator.triggerTypingPulse()
        }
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
    private func syncPanelAndDockVisibility(notifyVisibilityChanged: Bool) {
        trackingCoordinator.setSuspendReason(.userOrFullscreenHidden, active: visibilityState.isEffectivelyHidden)
        trackingCoordinator.setSuspendReason(.edgeDocked, active: isRoomEdgeDocked)

        if isPetPanelShouldBeVisible {
            petPanel.orderFrontRegardless()
            motionController.setPaused(false)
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
        headpatTriggered: Bool = false,
        evolved: Bool = false
    ) {
        let prevMood = viewModel.snapshot.mood
        let prevStage = viewModel.snapshot.growth.effectiveStage
        let newStage = snapshot.growth.effectiveStage

        viewModel.snapshot = snapshot
        viewModel.soundMode = soundMode
        roomEdgeDockController.updateStatus(mood: snapshot.mood, unreadCount: snapshot.unreadCount)

        // 未读提醒到达时记录脉冲起始时间（仅前 8 秒做脉动动画，随后静态常亮消灭 30fps 空转）
        if snapshot.unreadCount > lastUnreadCount {
            viewModel.lastAlertPulseAt = Date()
        } else if snapshot.unreadCount == 0 {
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
                workMood: snapshot.mood,
                isPomodoroFocusing: snapshot.pomodoro.phase == .focusing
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

        if prevStage != newStage {
            viewModel.spritePack = assetLoader.spritePack(for: newStage)
            motionController.resizePanelForCurrentMode(stageOverride: newStage, animated: true)
            if config.renderMode == .vrm {
                switchVRMForStageIfNeeded(newStage, playBurst: evolved)
            } else if config.renderMode == .sprite {
                onRenderStatusChanged("2D 精灵动画 · \(newStage.shortLabel)")
            }
        } else if evolved && viewModel.isLive2DActive {
            live2DHostView.triggerEvolutionEffect()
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
        if snapshot.hasUnreadAlert && motionController.isEdgePeeking {
            motionController.exitEdgePeekIfNeeded()
        }
        syncBubbleVisibility()
        scheduleBubbleExpiration(for: snapshot.bubble)
    }

    /// 滑块拖动时的 80ms 节流实时缩放预览（不写盘，松手后通过 updateConfig 统一落盘）
    func applyLiveScale(_ scale: Double) {
        let clamped = PetPositionGeometry.clampScale(scale)
        config.petScale = clamped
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

    /// 下发当前 3D 模型对应的换装 JSON（支持单模型独立穿搭记忆）
    func applyVRMWardrobeJSON(_ json: String) {
        live2DHostView.setVRMWardrobeJSON(json)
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
            self.viewModel.isRoomCloseUp = false
            self.viewModel.isVRMFailedFallback = false
            self.viewModel.isLive2DActive = true
            self.interactiveOverlay?.isOrbitInteractionAvailable = true
            self.live2DHostView.isHidden = false
            self.live2DHostView.setActivity(self.viewModel.snapshot.effectivePose.visualActivity)
            let kTris = String(format: "%.1fk", Double(tris) / 1000.0)
            self.onRenderStatusChanged("3D VRM: \(model.displayName) (v\(ver) · \(kTris)面)")
            self.onActiveVRMModelChanged?(model.relativePath)
            if self.pendingVRMEvolutionBurst {
                self.pendingVRMEvolutionBurst = false
                self.live2DHostView.triggerEvolutionEffect()
            }
        }
        live2DHostView.onVRMFailed = { [weak self] reason in
            guard let self else { return }
            fputs("[PetWindowController] 3D VRM 加载回退 2D 精灵: \(reason)\n", stderr)
            self.activeVRMRelativePath = nil
            self.pendingVRMEvolutionBurst = false
            self.viewModel.isVRMFailedFallback = true
            self.viewModel.isLive2DActive = false
            self.interactiveOverlay?.isOrbitInteractionAvailable = false
            self.trackingCoordinator.isOrbitingCamera = false
            self.live2DHostView.isHidden = true
            self.trackingCoordinator.webAlphaMask = nil
            self.motionController.dismissAerialSeat(dropToFloor: true)
            self.onRenderStatusChanged("2D 精灵动画（VRM 回退）")
        }
        live2DHostView.onModelReady = { [weak self] model in
            guard let self else { return }
            self.viewModel.isLive2DActive = true
            self.interactiveOverlay?.isOrbitInteractionAvailable = false
            self.trackingCoordinator.isOrbitingCamera = false
            self.live2DHostView.isHidden = false
            self.live2DHostView.setActivity(self.viewModel.snapshot.effectivePose.visualActivity)
            self.onRenderStatusChanged("Live2D: \(model.displayName)")
        }
        live2DHostView.onModelFailed = { [weak self] reason in
            guard let self else { return }
            fputs("[PetWindowController] Live2D 加载回退 2D 精灵: \(reason)\n", stderr)
            self.viewModel.isLive2DActive = false
            self.live2DHostView.isHidden = true
            self.trackingCoordinator.webAlphaMask = nil
            self.onRenderStatusChanged("2D 精灵动画（Live2D 回退）")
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
        live2DHostView.onAccessoryLoadFailed = { [weak self] reason in
            self?.onAccessoryLoadFailed?(reason)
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

    private func switchVRMForStageIfNeeded(_ stage: PetGrowthStage, playBurst: Bool) {
        guard config.renderMode == .vrm else { return }
        guard let nextVRM = vrmCatalog.resolveModel(for: stage, preferredRelativePath: config.selectedVRMModel) else {
            return
        }
        if nextVRM.relativePath == activeVRMRelativePath {
            if playBurst && viewModel.isLive2DActive {
                live2DHostView.triggerEvolutionEffect()
            }
            return
        }
        activeVRMRelativePath = nextVRM.relativePath
        pendingVRMEvolutionBurst = playBurst
        live2DHostView.isHidden = false
        live2DHostView.loadVRM(
            model: nextVRM,
            facingLeft: viewModel.facingLeft,
            chibiHead: config.vrmChibiHeadScaleEnabled,
            showStarClip: config.vrmShowStarClip,
            qualityMode: config.vrmQualityMode
        )
    }

    private func applyRenderMode(forceReload: Bool, playEvolutionBurst: Bool) {
        live2DCatalog.ensureDirectoriesExist()
        vrmCatalog.ensureDirectoriesExist()

        switch config.renderMode {
        case .vrm:
            guard let activeVRM = vrmCatalog.resolveModel(
                for: viewModel.currentStage,
                preferredRelativePath: config.selectedVRMModel
            ) else {
                fallbackToSprite(status: "2D 精灵动画（未放 .vrm 模型）")
                return
            }
            activeVRMRelativePath = activeVRM.relativePath
            pendingVRMEvolutionBurst = playEvolutionBurst
            viewModel.isVRMFailedFallback = false
            live2DHostView.isHidden = false
            if forceReload {
                live2DHostView.reloadPageAndVRM(
                    model: activeVRM,
                    facingLeft: viewModel.facingLeft,
                    chibiHead: config.vrmChibiHeadScaleEnabled,
                    showStarClip: config.vrmShowStarClip,
                    qualityMode: config.vrmQualityMode
                )
            } else {
                live2DHostView.loadVRM(
                    model: activeVRM,
                    facingLeft: viewModel.facingLeft,
                    chibiHead: config.vrmChibiHeadScaleEnabled,
                    showStarClip: config.vrmShowStarClip,
                    qualityMode: config.vrmQualityMode
                )
            }

        case .sprite:
            fallbackToSprite(status: "2D 精灵动画 · \(viewModel.currentStage.shortLabel)")

        case .auto:
            activeVRMRelativePath = nil
            pendingVRMEvolutionBurst = false
            motionController.dismissAerialSeat(dropToFloor: true)
            guard let activeModel = live2DCatalog.resolveActiveModel(preferredRelativePath: config.selectedLive2DModel) else {
                fallbackToSprite(status: "2D 精灵动画（未放 Live2D）")
                return
            }
            live2DHostView.isHidden = false
            if forceReload {
                live2DHostView.reloadPageAndModel(model: activeModel, facingLeft: viewModel.facingLeft)
            } else {
                live2DHostView.load(model: activeModel, facingLeft: viewModel.facingLeft)
            }
        }
    }

    private func fallbackToSprite(status: String) {
        activeVRMRelativePath = nil
        pendingVRMEvolutionBurst = false
        viewModel.isVRMFailedFallback = (config.renderMode == .vrm)
        viewModel.isLive2DActive = false
        interactiveOverlay?.isOrbitInteractionAvailable = false
        trackingCoordinator.isOrbitingCamera = false
        live2DHostView.isHidden = true
        live2DHostView.unload()
        trackingCoordinator.webAlphaMask = nil
        motionController.dismissAerialSeat(dropToFloor: true)
        viewModel.spritePack = assetLoader.spritePack(for: viewModel.currentStage)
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
        }
        overlay.onDragEnded = { [weak self] releaseVelocity in
            self?.motionController.handleDragEnded(releaseVelocity: releaseVelocity)
        }
        overlay.onRightClick = { [weak self] in
            self?.onRightClickPet()
        }
        overlay.isStudioObserveMode = isStudioObserveMode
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
