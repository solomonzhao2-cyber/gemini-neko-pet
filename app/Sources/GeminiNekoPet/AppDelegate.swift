import AppKit
import Darwin
import NekoCore
import NekoIPC

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let configStore = AppConfigStore()
    let careStateStore = CareStateStore()
    let todoStore = TodoStore()
    lazy var chatMemory = ChatMemoryModel()
    let live2DCatalog = Live2DModelCatalog()
    let vrmCatalog = VRMModelCatalog()
    lazy var config = configStore.load()
    lazy var todoState = todoStore.load()
    lazy var stateStore = PetStateStore(config: config, careState: careStateStore.load())
    lazy var audioManager = AudioManager(config: config)
    lazy var voiceEngine = VoiceEngine(config: config, audioManager: audioManager)
    lazy var assetLoader = PetAssetLoader()
    let typingPulseMonitor = TypingPulseMonitor()
    let globalHotKeyManager = GlobalHotKeyManager()

    var windowController: PetWindowController?
    var fullscreenMonitor: FullscreenMonitor?
    var statusBarController: StatusBarController?
    var settingsWindowController: SettingsWindowController?
    var quickActionController: QuickActionOverlayController?
    let conversationRecordReader = ConversationRecordReader()
    var conversationRecords: [String: ConversationRecord] = [:]
    var conversationRecordsReadAt = Date.distantPast
    /// 你离开时最后一次动键鼠的时刻；nil 表示人在
    var awaySince: Date?
    var quickChatController: QuickChatWindowController?
    var todoController: TodoWindowController?
    var socketServer: UnixSocketServer?
    var periodicCheckTimer: Timer?
    var appNapActivityToken: NSObjectProtocol?
    private var isPowerRelaxed = false
    /// 进房间前用的模式，回桌面时换回去；只记在内存里
    var modeBeforeRoom: RenderMode?
    var signalSources: [DispatchSourceSignal] = []
    var renderStatusText: String = "Q 版动画"
    var lastNonMutedSoundMode: SoundMode = .all
    var hotKeyStatus: HotKeyRegistrationStatus = .disabled
    var launchAtLoginStatus: LaunchAtLoginStatus = .notRegistered
    var lastScalePreviewAt: TimeInterval = 0
    var pendingScaleThrottleItem: DispatchWorkItem?
    var pendingScalePreviewValue: Double?
    var lastStudioPreviewAt: TimeInterval = 0
    var pendingStudioThrottleItem: DispatchWorkItem?
    var pendingStudioPreviewValue: VRMStudioConfig?
    var pendingCompletionSoundItems: [String: DispatchWorkItem] = [:]
    var appearanceObservation: NSKeyValueObservation?
    var lastSignatureLineAt: Date = .distantPast
    static let signatureLineCooldown: TimeInterval = 600

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 无 Dock 图标后台常驻双保险（配合 Info.plist LSUIElement=YES）
        NSApp.setActivationPolicy(.accessory)

        // 禁用 macOS App Nap，避免长时间待机后本地 IPC 延迟或定时提醒停摆
        syncPowerActivity()

        // 启动时同步落盘 persona_enabled 标记与本地 Live2D / VRM 目录结构
        let isFirstLaunch = !FileManager.default.fileExists(atPath: configStore.fileURL.path)
        vrmCatalog.ensureDirectoriesExist()
        // 只有发布版安装包里有 vrm_bundle；自己编译的版本没有，这里什么也不做
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("vrm_bundle", isDirectory: true) {
            vrmCatalog.installBundledAssets(from: bundled)
        }
        if let connect = Bundle.main.resourceURL?.appendingPathComponent("connect", isDirectory: true) {
            ConnectKitInstaller.install(from: connect, to: NekoIPCDefaults.socketDirectoryURL.appendingPathComponent("connect", isDirectory: true))
        }
        // 没选过角色，或选的模型已经停用、被删：换成 Gemini 娘。口吻和设置里的「使用中」都看这一项
        let models = vrmCatalog.scanModels().map(\.relativePath)
        if models.contains(VRMModelCatalog.defaultModelFilename) {
            if isFirstLaunch { config.renderMode = .vrm }
            if isFirstLaunch || config.selectedVRMModel.map({ !models.contains($0) }) ?? true {
                config.selectedVRMModel = VRMModelCatalog.defaultModelFilename
            }
        }
        configStore.save(config)
        lastNonMutedSoundMode = (config.soundMode == .muted) ? .all : config.soundMode
        launchAtLoginStatus = LaunchAtLoginManager.currentStatus()

        let initialSnapshot = stateStore.snapshot()
        let initialPack = assetLoader.spritePack(for: initialSnapshot.growth.effectiveStage)
        let viewModel = PetViewModel(
            snapshot: initialSnapshot,
            soundMode: config.soundMode,
            renderMode: config.renderMode,
            spritePack: initialPack
        )


        let windowController = makePetWindowController(viewModel: viewModel)
        self.windowController = windowController
        windowController.onSignatureMove = { [weak self] pose in self?.speakSignatureLine(for: pose) }
        self.statusBarController = makeStatusBarController()
        self.settingsWindowController = makeSettingsWindowController(initialSnapshot: initialSnapshot)
        self.quickActionController = makeQuickActionController(initialSnapshot: initialSnapshot)

        windowController.show()
        setupTypingMonitor()
        setupGlobalHotKey()
        setupFullscreenMonitor()
        setupAppearanceObserver()
        refreshSettingsCatalogs()
        refreshUI(with: initialSnapshot)

        installSignalHandlers()
        startPeriodicTimer()
        startIPCServer()
        if isFirstLaunch { scheduleFirstLaunchHint() }
    }

    /// 新用户多半不知道提醒要先接上 AI 工具，等房间加载好了说一句
    private func scheduleFirstLaunchHint() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self else { return }
            self.refreshUI(with: self.stateStore.showCustomBubble(
                title: "我住下啦喵～",
                body: "右键点我能打开面板。想让我在 AI 跑完时叫你，去「设置 → 伴侣与 AI」点一下「接入」就好！",
                mood: .celebrating,
                duration: 15
            ))
        }
    }


    func applicationWillTerminate(_ notification: Notification) {
        periodicCheckTimer?.invalidate()
        periodicCheckTimer = nil
        pendingScaleThrottleItem?.cancel()
        pendingScaleThrottleItem = nil
        pendingStudioThrottleItem?.cancel()
        pendingStudioThrottleItem = nil
        cancelAllPendingCompletionSounds(reason: "app_terminate")
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        fullscreenMonitor?.stop()
        fullscreenMonitor = nil
        globalHotKeyManager.teardown()
        typingPulseMonitor.stop()
        quickActionController?.hide()
        settingsWindowController?.close()
        quickChatController?.close()
        todoController?.close()
        voiceEngine.stopSpeaking()
        socketServer?.stop()
        socketServer = nil
        windowController?.closeAll()
        if let token = appNapActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            appNapActivityToken = nil
        }
        for source in signalSources {
            source.cancel()
        }
        signalSources.removeAll()
    }


    func refreshSettingsCatalogs() {
        settingsWindowController?.refreshCatalogs(
            availableVRMModels: vrmCatalog.scanModels(),
            availableVRMAnimations: vrmCatalog.scanAnimations()
        )
    }


    func mutateConfig(reloadRenderer: Bool = false, _ update: (inout AppConfig) -> Void) {
        update(&config)
        if config.soundMode == .muted {
            cancelAllPendingCompletionSounds(reason: "sound_muted")
            voiceEngine.stopSpeaking()
        } else {
            lastNonMutedSoundMode = config.soundMode
        }
        configStore.save(config)
        stateStore.updateConfig(config)
        audioManager.updateConfig(config)
        voiceEngine.updateConfig(config)
        syncPowerActivity()
        windowController?.updateConfig(config, reloadRenderer: reloadRenderer)
        quickChatController?.updateConfig(config)
        fullscreenMonitor?.setEnabled(config.autoHideInFullscreen)
        if reloadRenderer {
            refreshSettingsCatalogs()
        }
        refreshUI(with: stateStore.snapshot())
    }

    /// 始终不让系统把我们打入休眠（否则提醒会迟到）；简洁模式放宽延迟要求，让系统合并唤醒来省电
    private func syncPowerActivity() {
        let relaxed = config.shown.renderMode == .lite
        guard appNapActivityToken == nil || relaxed != isPowerRelaxed else { return }
        if let old = appNapActivityToken { ProcessInfo.processInfo.endActivity(old) }
        isPowerRelaxed = relaxed
        appNapActivityToken = ProcessInfo.processInfo.beginActivity(
            options: relaxed ? .userInitiatedAllowingIdleSystemSleep : [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "Keep GeminiNekoPet local Unix Socket and floating overlay responsive"
        )
    }

    func copySocketPathToPasteboard() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(NekoIPCDefaults.socketPath, forType: .string)
    }

    func refreshUI(
        with snapshot: PetSnapshot,
        headpatTriggered: Bool = false,
        evolved: Bool = false
    ) {
        windowController?.syncBedroomUnlock(intimacy: snapshot.care.intimacy)
        windowController?.update(
            snapshot: snapshot,
            soundMode: config.soundMode,
            headpatTriggered: headpatTriggered,
            evolved: evolved
        )
        let activeToy = windowController?.activeToyMode ?? .none
        let sitting = windowController?.isSittingOnWindow ?? false
        let aerialSeat = windowController?.activeAerialSeat ?? .none
        let hiddenByUser = windowController?.isHiddenByUser ?? false
        let hiddenByFullscreen = windowController?.isHiddenByFullscreen ?? false
        let isMuted = (config.soundMode == .muted)
        let isCozyRoom = (config.displayMode == .cozyRoom && config.renderMode == .vrm)
        statusBarController?.update(
            snapshot: snapshot,
            renderStatus: renderStatusText,
            isCozyRoomActive: isCozyRoom,
            roomScene: config.roomScene,
            activeToyMode: activeToy,
            isSittingOnWindow: sitting,
            activeAerialSeat: aerialSeat,
            isHiddenByUser: hiddenByUser,
            isHiddenByFullscreen: hiddenByFullscreen,
            isMuted: isMuted,
            isInteractionLocked: config.interactionLocked,
            isLiteMode: config.renderMode == .lite,
            hidesDesktopPlay: config.shown.renderMode == .lite,
            pomodoroFocusMinutes: config.pomodoroFocusMinutes,
            pendingTodoCount: todoState.pendingCount,
            bossKeyEnabled: config.bossKeyEnabled,
            bossKeyShortcut: config.bossKeyShortcut,
            hotKeyStatus: hotKeyStatus,
            callName: config.personaVoice.callName
        )
        quickActionController?.update(
            snapshot: snapshot,
            renderMode: config.shown.renderMode,
            animatesChibi: config.animatesChibi,
            displayMode: config.displayMode,
            roomScene: config.roomScene,
            renderStatus: renderStatusText,
            activeToyMode: activeToy,
            activeAerialSeat: aerialSeat,
            isLoungingOnSofa: windowController?.isLoungingOnSofa ?? false,
            isNappingOnSofa: windowController?.isNappingOnSofa ?? false,
            pomodoroFocusMinutes: config.pomodoroFocusMinutes,
            pendingTodoCount: todoState.pendingCount,
            isCloseUp: windowController?.isCloseUp ?? false
        )
        todoController?.update(
            todoState: todoState,
            snapshot: snapshot,
            avatarImage: assetLoader.image(for: snapshot.growth.effectiveStage, mood: .idle)
        )
        settingsWindowController?.update(
            snapshot: snapshot,
            config: config,
            renderStatus: renderStatusText,
            activeToyMode: activeToy,
            isSittingOnWindow: sitting,
            isHiddenByUser: hiddenByUser,
            isHiddenByFullscreen: hiddenByFullscreen,
            hotKeyStatus: hotKeyStatus,
            launchAtLoginStatus: launchAtLoginStatus,
            avatarProvider: { [weak self] stage in
                self?.assetLoader.image(for: stage, mood: .idle)
            }
        )
    }

    func installSignalHandlers() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                NSApp.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
