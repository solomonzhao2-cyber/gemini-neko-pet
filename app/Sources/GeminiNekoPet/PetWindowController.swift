import AppKit
import NekoAssets
import NekoCore
import SwiftUI

/// 管理主桌宠 Panel（3D VRM / 2D 动画）与独立气泡子 Panel；
/// 运动物理与追踪节流分别委派给 PetMotionController 与 PetTrackingCoordinator。
@MainActor
final class PetWindowController {
    var config: AppConfig
    let viewModel: PetViewModel
    let assetLoader: PetAssetLoader
    let vrmCatalog: VRMModelCatalog
    let onTapPet: (Double, Double, Bool) -> Void
    let onRightClickPet: () -> Void
    let onPokeRegion: (String) -> Void
    private let onContinuousPetting: () -> Void
    private let onWindowSittingChanged: (Bool, String?) -> Void
    private let onDragStateChanged: (Bool) -> Void
    private let onToyModeChanged: (PetToyMode) -> Void
    private let onToyCaught: (String) -> Void
    let onTapBubble: () -> Void
    let onBubbleAction: (BubbleActionKind) -> Void
    let onBubbleExpired: () -> Void
    let onRenderStatusChanged: (String) -> Void

    let petPanel: NonActivatingPanel
    let bubblePanel: NonActivatingPanel
    let live2DHostView: Live2DHostView
    let motionController: PetMotionController
    let trackingCoordinator: PetTrackingCoordinator
    let toyController = PetToyController()
    let roomEdgeDockController = RoomEdgeDockController()
    var roomDirector: PetRoomDirector
    var roomTimer: Timer?
    weak var roomHudHostingView: NSHostingView<RoomHudOverlayView>?
    var bubbleExpireTimer: Timer?
    private var lastSyncedActivity: PetActivity = .none
    private var lastSyncedPreviewSleepy: Bool = false
    private var lastWasActivelyWorking: Bool = false
    private var lastUnreadCount: Int = 0
    var isRoomEdgeDocked: Bool = false
    private var screenParamObserver: NSObjectProtocol?

    var activeVRMRelativePath: String?
    /// 最近一次 3D VRM 回退为 Q 版精灵的原始原因（仅内存，供诊断报告分类枚举）
    var lastVRMFallbackReason: String?
    weak var interactiveOverlay: PetInteractiveOverlayView?
    private var isSystemDarkAppearance: Bool = true
    var scrollZoomCommitWorkItem: DispatchWorkItem?
    private var alertPulseClearWorkItem: DispatchWorkItem?
    private var hasPendingScaleCommit: Bool = false
    var visibilityState = PetVisibilityState()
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
    var isPetPanelShouldBeVisible: Bool { !visibilityState.isEffectivelyHidden && !isRoomEdgeDocked }
    var isEdgeDockShouldBeVisible: Bool { !visibilityState.isEffectivelyHidden && isCozyRoomActive && isRoomEdgeDocked }

    static let bubblePanelSize = NSSize(width: 288, height: 172)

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
        onBubbleAction: @escaping (BubbleActionKind) -> Void,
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
        self.onBubbleAction = onBubbleAction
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
        motionController.onMotionFramesReady = { [weak self] in
            self?.trackingCoordinator.kickLite()
        }
        motionController.isIdleStrollAllowedProvider = { [weak self] in
            guard let self else { return false }
            return self.viewModel.animatesChibi
                && !self.visibilityState.isEffectivelyHidden
                && self.viewModel.activeSeat == .none
                && self.toyController.mode == .none
                && !self.viewModel.isHuggingToy
                && !self.config.interactionLocked
                && self.viewModel.snapshot.bubble == nil
                && self.viewModel.snapshot.mood == .idle
                && !self.viewModel.snapshot.previewSleepy
                && !self.viewModel.snapshot.hasBlockingErrorOrWaitingForAutonomy
                && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
        motionController.isThinkingPaceAllowedProvider = { [weak self] in
            guard let self else { return false }
            return self.viewModel.animatesChibi
                && !self.visibilityState.isEffectivelyHidden
                && self.viewModel.activeSeat == .none
                && self.toyController.mode == .none
                && !self.viewModel.isHuggingToy
                && !self.config.interactionLocked
                && self.viewModel.snapshot.bubble == nil
                && self.viewModel.snapshot.mood == .thinking
                && !self.viewModel.snapshot.previewSleepy
                && !self.viewModel.snapshot.hasBlockingErrorOrWaitingForAutonomy
                && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
        toyController.onStepChaseTarget = { [weak self] target, isYarnBall, dt in
            guard let self else { return }
            self.motionController.stepToyChase(target, isYarnBall: isYarnBall, dt: dt)
            if !isYarnBall, !self.viewModel.chaseFrames.isEmpty {
                self.toyController.setFeatherHeld(self.motionController.isHoldingFeather)
                if let push = self.motionController.featherPush { self.toyController.pushFeather(push) }
            } else {
                // 切到走 ChibiHopChase 兜底的角色（如大肥鱼）时立刻归还羽毛可见态，防隐身卡死
                if !isYarnBall { self.toyController.setFeatherHeld(false) }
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
        let shouldCancelMotion = modeChanged || reloadRenderer || displayModeChanged || scaleChanged || newConfig.interactionLocked
        syncLiteMode(cancelActiveMotion: shouldCancelMotion)
        if modeChanged {
            trackingCoordinator.resetLiteIdleState()
        }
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

    /// 报信语音命中动作台词时，临时切换到对应招牌动画（如抱尾巴 / 吃大米饭 / 顶锅干饭）
    func triggerVoiceMatchedPose(
        _ pose: LitePose,
        duration: TimeInterval = 7.0,
        allowInStaticLite: Bool = false,
        isUserTreat: Bool = false,
        allowDuringWaiting: Bool = false
    ) {
        let isWhaleEating = config.personaVoice == .whale && (pose == .special || pose == .special2)
        let effectiveDuration = isWhaleEating ? max(duration, VoicePoseOverridePolicy.whaleBowlFinishDuration) : duration
        trackingCoordinator.triggerVoicePoseOverride(
            pose,
            duration: effectiveDuration,
            allowInStaticLite: allowInStaticLite,
            isUserTreat: isUserTreat,
            allowDuringWaiting: allowDuringWaiting,
            mainClipLoops: !isWhaleEating
        )
    }

    /// 收到无动作匹配的新通知/摸头时清除残留的旧语音姿势覆写；force=false 时不误清用户主动点的加饭/投喂
    func clearVoiceMatchedPose(force: Bool = false) {
        trackingCoordinator.clearVoicePoseOverride(force: force)
    }

    /// 用户主动触发角色专属投喂/互动（统一唤醒、收起玩具/坐具、处理大肥鱼吃米饭与猫娘喂小鱼干全流程及吃撑拒绝）
    func triggerCharacterTreatFeedback(
        pose: LitePose,
        duration: TimeInterval,
        isTooFull: Bool = false,
        isUpgraded: Bool = false
    ) {
        wakeFromUser()
        viewModel.lastPokeRegion = "head"
        if config.renderMode == .vrm && viewModel.isLive2DActive {
            _ = wakeFromLoungeNapIfNeeded()
            playChatEmotion(isTooFull ? .shy : .happy, duration: min(duration, isTooFull ? 3.5 : 6.0))
            return
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let persona = config.personaVoice
        if isTooFull {
            stopToy()
            if viewModel.activeSeat != .none {
                viewModel.activeSeat = .none
            }
            let fullClip = (persona == .neko) ? VoicePoseOverridePolicy.nekoTooFullClip : VoicePoseOverridePolicy.whaleTooFullClip
            let useFullAnim = (persona == .whale || persona == .neko) && viewModel.animatesChibi && !reduceMotion
            trackingCoordinator.triggerVoicePoseOverride(
                .idle,
                duration: fullClip.duration,
                allowInStaticLite: true,
                isUserTreat: true,
                introClipName: useFullAnim ? fullClip.clipName : nil,
                introDuration: useFullAnim ? fullClip.duration : 0,
                mainClipLoops: true
            )
            return
        }

        // 在收起玩具/坐具前读取当前是否正捧着碗或啃着鱼干（有玩具或坐具时本就未持食物，结果同样为 false）
        let isWhale = persona == .whale
        let isNeko = persona == .neko
        let introClip: VoicePoseOverridePolicy.TreatIntroClip?
        let mainClipName: String?
        let mainFinishDuration: TimeInterval?

        if isWhale, viewModel.animatesChibi, !reduceMotion {
            let bowlState = trackingCoordinator.currentWhaleBowlState()
            introClip = VoicePoseOverridePolicy.whaleTreatIntroClip(
                wasHoldingBowl: bowlState.holding,
                wasWearingPot: bowlState.wearingPot,
                targetIsUpgraded: pose == .special2
            )
            mainClipName = nil
            mainFinishDuration = VoicePoseOverridePolicy.whaleBowlFinishDuration
        } else if isNeko, viewModel.animatesChibi, !reduceMotion {
            let fishState = trackingCoordinator.currentNekoFishState()
            introClip = VoicePoseOverridePolicy.nekoTreatIntroClip(
                wasHoldingFish: fishState.holding,
                wasHoldingBigFish: fishState.holdingBigFish,
                targetIsUpgraded: isUpgraded
            )
            mainClipName = VoicePoseOverridePolicy.nekoMainFishClipName(isUpgraded: isUpgraded)
            mainFinishDuration = VoicePoseOverridePolicy.nekoMainFishDuration(isUpgraded: isUpgraded)
        } else {
            introClip = nil
            mainClipName = nil
            mainFinishDuration = isWhale
                ? VoicePoseOverridePolicy.whaleBowlFinishDuration
                : (isNeko ? VoicePoseOverridePolicy.nekoMainFishDuration(isUpgraded: isUpgraded) : nil)
        }

        stopToy()
        if viewModel.activeSeat != .none {
            viewModel.activeSeat = .none
        }
        let totalDuration: TimeInterval
        if let introClip, let mainFinishDuration {
            totalDuration = introClip.duration + mainFinishDuration
        } else if let mainFinishDuration {
            totalDuration = max(duration, mainFinishDuration)
        } else {
            totalDuration = duration
        }
        trackingCoordinator.triggerVoicePoseOverride(
            pose,
            duration: totalDuration,
            allowInStaticLite: true,
            isUserTreat: true,
            introClipName: introClip?.clipName,
            introDuration: introClip?.duration ?? 0,
            mainClipName: mainClipName,
            mainClipLoops: !(isWhale || isNeko)
        )
    }

    /// 玩具和坐具只在 2D 模式里玩；3D 当摆件
    private var canPlay: Bool { config.renderMode == .lite && !visibilityState.isEffectivelyHidden }

    func toggleToy(_ mode: PetToyMode) {
        motionController.cancelIdleStroll()
        if toyController.mode == mode || mode == .none {
            toyController.stop()
        } else if canPlay {
            trackingCoordinator.clearVoicePoseOverride(force: true)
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
        motionController.cancelIdleStroll()
        if viewModel.activeSeat == kind || kind == .none {
            viewModel.activeSeat = .none
        } else if canPlay {
            trackingCoordinator.clearVoicePoseOverride(force: true)
            toyController.stop()
            viewModel.activeSeat = kind
        }
        trackingCoordinator.kickLite()
    }

    private func stopPlay() {
        motionController.cancelIdleStroll()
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

    /// 轻聊情绪反应（仅 3D 形象；其余形象由调用方沿用摸头反应）
    func playChatEmotion(_ emotion: QuickChatEmotion, duration: TimeInterval) {
        guard isPetPanelShouldBeVisible, config.renderMode == .vrm, viewModel.isLive2DActive else { return }
        _ = wakeFromLoungeNapIfNeeded()
        motionController.pauseWanderingBriefly(seconds: duration)
        live2DHostView.playChatEmotion(emotion, duration: duration)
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
        trackingCoordinator.kickLite()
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
}
