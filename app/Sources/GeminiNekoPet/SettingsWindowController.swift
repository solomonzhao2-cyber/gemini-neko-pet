import AppKit
import NekoCore
import Observation
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case appearance
    case gameplay
    case audio
    case companion
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: return "外观与模型"
        case .gameplay: return "桌面与互动"
        case .audio: return "声音与语音"
        case .companion: return "伴侣与 AI"
        case .about: return "关于"
        }
    }

    var systemImage: String {
        switch self {
        case .appearance: return "sparkles"
        case .gameplay: return "hand.tap.fill"
        case .audio: return "speaker.wave.2.fill"
        case .companion: return "cpu.fill"
        case .about: return "info.circle.fill"
        }
    }
}

/// 5 分栏原生偏好设置窗口状态模型（遵循 CLT 无 SwiftUIMacros 规则，全部状态归口 @Observable）
@MainActor
@Observable
final class SettingsViewModel {
    var selectedTab: SettingsTab = .appearance
    var expandedAdvancedTabs: Set<SettingsTab> = []
    var snapshot: PetSnapshot
    var config: AppConfig
    var renderStatus: String = "Q 版动画"
    var isVRMFailedFallback: Bool = false
    var isSittingOnWindow: Bool = false
    var isHiddenByUser: Bool = false
    var isHiddenByFullscreen: Bool = false
    var hotKeyStatus: HotKeyRegistrationStatus = .disabled
    var launchAtLoginStatus: LaunchAtLoginStatus = .notRegistered
    var ipcStartError: String?
    var availableVRMModels: [VRMModelDescriptor] = []
    var quickChatBaseURL: String
    var quickChatModel: String
    var quickChatAPIKey: String
    var quickChatProvider: QuickChatProvider
    var isTestingQuickChat: Bool = false
    var quickChatTestResult: QuickChatTestResult?
    let chatMemory: ChatMemoryModel
    let agentConnect = AgentConnectModel()
    var draftPetScale: Double
    var draftPetOpacity: Double
    var draftSoundVolume: Double
    var draftVRMStudio: VRMStudioConfig
    var avatarImage: NSImage?
    var appVersionDisplay: String = DiagnosticsCollector.currentVersionDisplay
    var isCopyingDiagnostics: Bool = false
    var diagnosticsCopyNotice: String?
    var lastDiagnosticsPreview: String?
    var showDiagnosticsPreview: Bool = false
    var uninstallCleanupNotice: String?

    init(snapshot: PetSnapshot, config: AppConfig, chatMemory: ChatMemoryModel, avatarImage: NSImage? = nil) {
        self.chatMemory = chatMemory
        self.snapshot = snapshot
        self.config = config
        self.quickChatBaseURL = config.quickChatBaseURL
        self.quickChatModel = config.quickChatModel
        self.quickChatProvider = QuickChatProvider.detect(baseURL: config.quickChatBaseURL)
        // WHY-NOT: 严禁在应用启动主线程同步读取 macOS Keychain（重签后可能触发系统钥匙串授权弹窗并永久阻塞 applicationDidFinishLaunching，
        // 卡死窗口展示、neko.sock 与 3D WebKit 初始化）；延后至用户真正打开偏好设置窗 show() 时懒加载。
        self.quickChatAPIKey = ""
        self.draftPetScale = config.petScale
        self.draftPetOpacity = config.petOpacity
        self.draftSoundVolume = Double(config.soundVolume)
        self.draftVRMStudio = config.vrmStudio
        self.avatarImage = avatarImage
    }
}

struct SettingsCallbacks {
    let onSelectRenderMode: (RenderMode) -> Void
    let onSelectVRMModel: (String?) -> Void
    let onSelectVRMQualityMode: (VRMQualityMode) -> Void
    let onOpenVRMFolder: () -> Void
    let onPreviewPetScale: (Double) -> Void
    let onCommitPetScale: (Double) -> Void
    let onPreviewPetOpacity: (Double) -> Void
    let onCommitPetOpacity: (Double) -> Void
    let onToggleInteractionLocked: () -> Void
    let onSelectRoomWindowSizePreset: (RoomWindowSizePreset) -> Void
    let onToggleRoomReadingDodge: () -> Void
    let onCommitVRMStudio: (VRMStudioConfig) -> Void

    let onSitOnFrontWindow: () -> Void
    let onDetachFromWindow: () -> Void
    let onToggleWander: () -> Void
    let onSelectDisplayMode: (PetDisplayMode) -> Void
    let onToggleWindowSitting: () -> Void
    let onToggleEdgePeeking: () -> Void
    let onUpdateLocomotionFeel: (PetLocomotionFeelConfig) -> Void
    let onResetPosition: () -> Void
    let onToggleHidePet: () -> Void
    let onToggleAutoHideFullscreen: () -> Void
    let onToggleBossKey: () -> Void
    let onSelectBossKeyShortcut: (BossKeyShortcut) -> Void
    let onToggleLaunchAtLogin: (Bool) -> Void
    let onOpenLoginItemsSettings: () -> Void

    let onSelectSoundMode: (SoundMode) -> Void
    let onUpdateSoundVolume: (Float) -> Void
    let onToggleVoice: () -> Void
    let onToggleOfflineFallbackSound: () -> Void
    let onToggleMuteWhenSourceAppActive: () -> Void
    let onPreviewMood: (PetMood) -> Void
    let onPreviewWaiting: () -> Void
    let onPreviewSleepy: () -> Void
    let onTestSedentary: () -> Void

    let onToggleApprovalReminder: () -> Void
    let onToggleReplyDigest: () -> Void
    let onToggleSedentary: () -> Void
    let onSaveQuickChatSettings: (String, String, String) -> Result<String, Error>
    let onToggleQuickChatLocalContext: () -> Void
    let onToggleQuickChatMemory: () -> Void
    let onOpenQuickChat: () -> Void

    let onAcknowledge: () -> Void
    let onOpenAppSupportFolder: () -> Void
    let onCopyDiagnostics: () -> Void
    let onOpenReleasesPage: () -> Void
    let onUninstallCleanup: () -> Void
}

/// 5 分栏原生 macOS 偏好设置窗口控制器（独立窗口，按需打开，不抢占桌宠悬浮层级）
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    let viewModel: SettingsViewModel
    private let callbacks: SettingsCallbacks
    private var window: NSWindow?
    private var lastSyncedBaseURL: String
    private var lastSyncedModel: String
    private var lastSyncedPetScale: Double
    private var lastSyncedPetOpacity: Double
    private var lastSyncedSoundVolume: Float
    private var lastSyncedVRMStudio: VRMStudioConfig
    private var diagnosticsNoticeClearTask: Task<Void, Never>?

    init(
        snapshot: PetSnapshot,
        config: AppConfig,
        chatMemory: ChatMemoryModel,
        avatarImage: NSImage? = nil,
        callbacks: SettingsCallbacks
    ) {
        self.viewModel = SettingsViewModel(snapshot: snapshot, config: config, chatMemory: chatMemory, avatarImage: avatarImage)
        self.callbacks = callbacks
        self.lastSyncedBaseURL = config.quickChatBaseURL
        self.lastSyncedModel = config.quickChatModel
        self.lastSyncedPetScale = config.petScale
        self.lastSyncedPetOpacity = config.petOpacity
        self.lastSyncedSoundVolume = config.soundVolume
        self.lastSyncedVRMStudio = config.vrmStudio
        super.init()
    }

    /// 桌面 ⌃ 拖拽或滚轮实时调节镜头时同步更新设置面板草稿，保持单向真相
    func syncLiveStudioDraft(_ studio: VRMStudioConfig) {
        viewModel.draftVRMStudio = studio
        lastSyncedVRMStudio = studio
    }

    /// 仅在窗口打开、点击重载或切换模型目录时扫描磁盘，彻底避免 1Hz 定时刷新在主线程递归扫盘
    func refreshCatalogs(availableVRMModels: [VRMModelDescriptor]) {
        if viewModel.availableVRMModels != availableVRMModels {
            viewModel.availableVRMModels = availableVRMModels
        }
    }

    func update(
        snapshot: PetSnapshot,
        config: AppConfig,
        renderStatus: String,
        isVRMFailedFallback: Bool = false,
        isSittingOnWindow: Bool,
        isHiddenByUser: Bool,
        isHiddenByFullscreen: Bool,
        hotKeyStatus: HotKeyRegistrationStatus,
        launchAtLoginStatus: LaunchAtLoginStatus,
        ipcStartError: String? = nil,
        avatarProvider: (() -> NSImage?)? = nil
    ) {
        if viewModel.snapshot != snapshot { viewModel.snapshot = snapshot }
        if viewModel.config != config { viewModel.config = config }
        if viewModel.renderStatus != renderStatus { viewModel.renderStatus = renderStatus }
        if viewModel.isVRMFailedFallback != isVRMFailedFallback { viewModel.isVRMFailedFallback = isVRMFailedFallback }
        if viewModel.isSittingOnWindow != isSittingOnWindow { viewModel.isSittingOnWindow = isSittingOnWindow }
        if viewModel.isHiddenByUser != isHiddenByUser { viewModel.isHiddenByUser = isHiddenByUser }
        if viewModel.isHiddenByFullscreen != isHiddenByFullscreen { viewModel.isHiddenByFullscreen = isHiddenByFullscreen }
        if viewModel.hotKeyStatus != hotKeyStatus { viewModel.hotKeyStatus = hotKeyStatus }
        if viewModel.launchAtLoginStatus != launchAtLoginStatus { viewModel.launchAtLoginStatus = launchAtLoginStatus }
        if viewModel.ipcStartError != ipcStartError { viewModel.ipcStartError = ipcStartError }

        if let avatarProvider {
            let image = avatarProvider()
            if viewModel.avatarImage !== image { viewModel.avatarImage = image }
        }

        // WHY-NOT: 仅当持久化的 config 本身相对上次同步发生变化时才更新草稿框，
        // 避免定时 refreshUI() 把用户正在输入的 Base URL / 模型名强行覆盖还原。
        if config.quickChatBaseURL != lastSyncedBaseURL {
            viewModel.quickChatBaseURL = config.quickChatBaseURL
            viewModel.quickChatProvider = QuickChatProvider.detect(baseURL: config.quickChatBaseURL)
            lastSyncedBaseURL = config.quickChatBaseURL
        }
        if config.quickChatModel != lastSyncedModel {
            viewModel.quickChatModel = config.quickChatModel
            lastSyncedModel = config.quickChatModel
        }
        if abs(config.petScale - lastSyncedPetScale) > 0.001 {
            viewModel.draftPetScale = config.petScale
            lastSyncedPetScale = config.petScale
        }
        if abs(config.petOpacity - lastSyncedPetOpacity) > 0.001 {
            viewModel.draftPetOpacity = config.petOpacity
            lastSyncedPetOpacity = config.petOpacity
        }
        if abs(config.soundVolume - lastSyncedSoundVolume) > 0.001 {
            viewModel.draftSoundVolume = Double(config.soundVolume)
            lastSyncedSoundVolume = config.soundVolume
        }
        if config.vrmStudio != lastSyncedVRMStudio {
            viewModel.draftVRMStudio = config.vrmStudio
            lastSyncedVRMStudio = config.vrmStudio
        }
    }

    func show(tab: SettingsTab? = nil) {
        if let tab {
            viewModel.selectedTab = tab
        }
        viewModel.launchAtLoginStatus = LaunchAtLoginManager.currentStatus()
        viewModel.agentConnect.refresh()
        // 正在换另一家、还没保存时，别把填到一半的内容冲掉
        if viewModel.quickChatProvider == QuickChatProvider.detect(baseURL: viewModel.config.quickChatBaseURL) {
            viewModel.resetQuickChatDraft()
        }

        if let existing = window {
            NSApp.activate()
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 744, height: 552),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.minSize = NSSize(width: 680, height: 500)
        win.maxSize = NSSize(width: 1120, height: 860)
        win.title = "双子猫娘 · 偏好设置"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        // WHY-NOT: 偏好设置窗含 Slider 与 TextField，禁止开启 isMovableByWindowBackground 避免拖动控件时误拖整窗
        win.isMovableByWindowBackground = false
        win.isReleasedWhenClosed = false
        win.center()
        win.delegate = self

        let rootView = SettingsRootView(viewModel: viewModel, callbacks: callbacks)
        win.contentView = NSHostingView(rootView: rootView)
        self.window = win
        NSApp.activate()
        win.makeKeyAndOrderFront(nil)
    }

    /// 写入诊断复制反馈并管理 2.5 秒自动清理（重复点击时先取消旧任务避免提前清掉新提示）
    func showDiagnosticsCopyResult(preview: String, notice: String) {
        diagnosticsNoticeClearTask?.cancel()
        viewModel.isCopyingDiagnostics = false
        viewModel.lastDiagnosticsPreview = preview
        viewModel.diagnosticsCopyNotice = notice
        diagnosticsNoticeClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            self?.viewModel.diagnosticsCopyNotice = nil
        }
    }

    func windowWillClose(_ notification: Notification) {
        diagnosticsNoticeClearTask?.cancel()
        diagnosticsNoticeClearTask = nil
        viewModel.diagnosticsCopyNotice = nil
    }

    func close() {
        diagnosticsNoticeClearTask?.cancel()
        diagnosticsNoticeClearTask = nil
        viewModel.diagnosticsCopyNotice = nil
        window?.orderOut(nil)
    }

    /// 供自动化视觉实拍验证使用：返回窗口引用（仅在已显示时非空）
    var currentWindow: NSWindow? { window }
}
