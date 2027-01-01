import AppKit
import Darwin
import NekoAssets
import NekoCore
import NekoIPC

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let configStore = AppConfigStore()
    lazy var chatMemory = ChatMemoryModel()
    let vrmCatalog = VRMModelCatalog(
        bundledRootURL: Bundle.main.resourceURL?.appendingPathComponent("vrm_bundle", isDirectory: true)
    )
    lazy var config = configStore.load()
    lazy var stateStore = PetStateStore(config: config)
    lazy var audioManager = AudioManager(config: config)
    lazy var voiceEngine = VoiceEngine(config: config, audioManager: audioManager)
    lazy var assetLoader = PetAssetLoader()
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
    var pendingCompletionSoundItems: [String: (token: UUID, item: DispatchWorkItem)] = [:]
    var ipcStartError: String?
    /// 本次启动以来各 AI 工具收到的提醒事件计数（仅内存，供「复制诊断信息」排查是否收到过 Hook）
    var agentEventStats: [AgentKind: (count: Int, lastAt: Date)] = [:]
    var appearanceObservation: NSKeyValueObservation?
    var lastSignatureLineAt: Date = .distantPast
    /// 招牌动作气泡与轻声配音冷却（3 分钟），保证能自然听见又绝不反复打扰
    static let signatureLineCooldown: TimeInterval = 180

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 无 Dock 图标后台常驻双保险（配合 Info.plist LSUIElement=YES）
        NSApp.setActivationPolicy(.accessory)

        // 禁用 macOS App Nap，避免长时间待机后本地 IPC 延迟或定时提醒停摆
        syncPowerActivity()

        // 启动时同步落盘本地 VRM 目录结构与配置（发布包内置 3D 模型直读 vrm_bundle，不再双份拷贝 61MB 到用户目录）
        let isFirstLaunch = !FileManager.default.fileExists(atPath: configStore.fileURL.path)
        vrmCatalog.ensureDirectoriesExist()
        vrmCatalog.removeSupersededUserCopies()
        if let connect = Bundle.main.resourceURL?.appendingPathComponent("connect", isDirectory: true) {
            ConnectKitInstaller.install(from: connect, to: NekoIPCDefaults.socketDirectoryURL.appendingPathComponent("connect", isDirectory: true))
        }
        // 没选过角色，或 3D 模式下所选模型缺失 / 停用老模型：换成 Gemini 娘；非 3D 模式保留内置 4 角色
        let models = vrmCatalog.scanModels().map(\.relativePath)
        if models.contains(VRMModelCatalog.defaultModelFilename) {
            if isFirstLaunch { config.renderMode = .vrm }
            if VRMModelCatalog.shouldResetSelectedVRMModel(
                selected: config.selectedVRMModel,
                availableModels: models,
                renderMode: config.renderMode,
                isFirstLaunch: isFirstLaunch
            ) {
                config.selectedVRMModel = VRMModelCatalog.defaultModelFilename
            }
        }
        // 首次启动切入 .vrm 后立即重算电源防休眠策略，避免首会话缺少 .latencyCritical
        syncPowerActivity()
        configStore.save(config)
        lastNonMutedSoundMode = (config.soundMode == .muted) ? .all : config.soundMode
        launchAtLoginStatus = LaunchAtLoginManager.currentStatus()

        let initialSnapshot = stateStore.snapshot()
        assetLoader.litePersona = config.personaVoice
        let initialPack = (config.renderMode == .vrm)
            ? PetAssetLoader.emptyPack
            : assetLoader.spritePack()
        let viewModel = PetViewModel(
            snapshot: initialSnapshot,
            soundMode: config.soundMode,
            renderMode: config.renderMode,
            spritePack: initialPack
        )


        let windowController = makePetWindowController(viewModel: viewModel)
        self.windowController = windowController
        windowController.onSignatureMove = { [weak self] pose in self?.speakSignatureLine(for: pose) }
        voiceEngine.onVoiceClipStarted = { [weak self] relativePath, duration, targetBubbleID in
            guard let self else { return }
            let expectedPrefix = "\(self.config.personaVoice.voiceFolderName)/"
            guard relativePath.hasPrefix(expectedPrefix) else { return }
            if let pose = VoiceClipRotator.matchedPose(forVoiceRelativePath: relativePath) {
                let holdDuration = max(6.5, duration + 3.5)
                let allowDuringWaiting = VoiceClipRotator.allowsMatchedPoseDuringWaiting(forVoiceRelativePath: relativePath)
                self.windowController?.triggerVoiceMatchedPose(
                    pose,
                    duration: holdDuration,
                    allowInStaticLite: false,
                    allowDuringWaiting: allowDuringWaiting
                )
            } else {
                self.windowController?.clearVoiceMatchedPose()
            }
            if self.config.personaVoice == .whale,
               let action = VoiceClipRotator.matchedBubbleAction(forVoiceRelativePath: relativePath),
               let bubbleID = targetBubbleID,
               let updated = self.stateStore.attachBubbleAction(
                   action,
                   toBubbleID: bubbleID,
                   minRemainingDuration: max(duration + 3.0, 6.0)
               ) {
                self.refreshUI(with: updated)
            }
        }
        self.statusBarController = makeStatusBarController()
        self.settingsWindowController = makeSettingsWindowController(initialSnapshot: initialSnapshot)
        self.quickActionController = makeQuickActionController(initialSnapshot: initialSnapshot)

        windowController.show()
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
                body: "右键点我打开面板，接 AI 去「设置 → 伴侣与 AI」。嫌 3D 占内存可右键切简洁模式，想听我说话去「声音与语音」开语音！",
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
        cancelAllPendingCompletionSounds(reason: "app_terminate")
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        fullscreenMonitor?.stop()
        fullscreenMonitor = nil
        globalHotKeyManager.teardown()
        quickActionController?.hide()
        settingsWindowController?.close()
        quickChatController?.close()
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
            availableVRMModels: vrmCatalog.scanModels()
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
        let saveError = configStore.save(config)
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
        if saveError != nil, windowController?.isEffectivelyHidden == false {
            let snap = stateStore.showCustomBubble(
                title: "设置没保存成功",
                body: "写入本地配置文件失败，请检查数据目录读写权限。",
                mood: .apologizing,
                duration: 5
            )
            refreshUI(with: snap)
        } else {
            refreshUI(with: stateStore.snapshot())
        }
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

    func refreshUI(
        with snapshot: PetSnapshot,
        headpatTriggered: Bool = false
    ) {
        windowController?.update(
            snapshot: snapshot,
            soundMode: config.soundMode,
            headpatTriggered: headpatTriggered
        )
        let activeToy = windowController?.activeToyMode ?? .none
        let sitting = windowController?.isSittingOnWindow ?? false
        let aerialSeat = windowController?.activeAerialSeat ?? .none
        let hiddenByUser = windowController?.isHiddenByUser ?? false
        let hiddenByFullscreen = windowController?.isHiddenByFullscreen ?? false
        let isMuted = (config.soundMode == .muted)
        let isVRMFallback = windowController?.isVRMFailedFallback ?? false
        let isCozyRoom = windowController?.isCozyRoomActive ?? (config.displayMode == .cozyRoom && config.renderMode == .vrm)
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
            canPlay: config.shown.renderMode == .lite,
            bossKeyEnabled: config.bossKeyEnabled,
            bossKeyShortcut: config.bossKeyShortcut,
            hotKeyStatus: hotKeyStatus,
            ipcStartError: ipcStartError,
            callName: config.personaVoice.inlineName
        )
        quickActionController?.update(
            snapshot: snapshot,
            renderMode: config.shown.renderMode,
            animatesChibi: config.animatesChibi,
            isVRMFailedFallback: isVRMFallback,
            displayMode: config.displayMode,
            roomScene: config.roomScene,
            activeToyMode: activeToy,
            activeAerialSeat: aerialSeat,
            isLoungingOnSofa: windowController?.isLoungingOnSofa ?? false,
            isNappingOnSofa: windowController?.isNappingOnSofa ?? false,
            isCloseUp: windowController?.isCloseUp ?? false,
            personaVoice: config.personaVoice,
            dailyTreatCount: stateStore.dailyTreatCount(for: config.personaVoice)
        )
        settingsWindowController?.update(
            snapshot: snapshot,
            config: config,
            renderStatus: renderStatusText,
            isVRMFailedFallback: isVRMFallback,
            isSittingOnWindow: sitting,
            isHiddenByUser: hiddenByUser,
            isHiddenByFullscreen: hiddenByFullscreen,
            hotKeyStatus: hotKeyStatus,
            launchAtLoginStatus: launchAtLoginStatus,
            ipcStartError: ipcStartError,
            avatarProvider: { [weak self] in
                guard let self else { return nil }
                return self.assetLoader.portraitImage(for: self.config.personaVoice)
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
