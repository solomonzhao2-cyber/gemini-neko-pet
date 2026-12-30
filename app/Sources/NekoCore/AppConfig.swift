import Foundation

/// 声音档位（三档控制；任何档位均不影响不可静音的未读视觉角标）
public enum SoundMode: String, Codable, Sendable, Equatable, CaseIterable {
    /// 全开：完成、报错、卡审批、普通提醒、摸头均响提示音/语音
    case all
    /// 仅重要：仅完成、报错、卡审批、久坐提醒发声，摸头静音
    case importantOnly = "important_only"
    /// 静音：所有声音与语音静音，视觉未读角标与气泡保持常亮
    case muted

    public var displayName: String {
        switch self {
        case .all: return "声音：全开"
        case .importantOnly: return "声音：仅重要提醒"
        case .muted: return "声音：静音（角标常亮）"
        }
    }

    public func allows(cue: SoundCue) -> Bool {
        switch self {
        case .all:
            return true
        case .importantOnly:
            switch cue {
            case .completion, .apology, .attention:
                return true
            case .headpat:
                return false
            }
        case .muted:
            return false
        }
    }
}

/// 3D VRM 渲染质量与显存/功耗档位
public enum VRMQualityMode: String, Codable, Sendable, Equatable, CaseIterable {
    /// 极致省电：DPR 1.0、贴图 512px、15/8/0fps
    case eco
    /// 均衡推荐：DPR 1.5、非面部贴图降采样 768px、60/30/0fps
    case balanced
    /// 高清原图：DPR 2.0、原始贴图不降采样、60/30/0fps
    case high

    public var displayName: String {
        switch self {
        case .eco: return "3D 画质：极致省电 (512px · 15/8fps)"
        case .balanced: return "3D 画质：均衡流畅 (60/30fps · 推荐)"
        case .high: return "3D 画质：高清原图 (60/30fps · 高显存)"
        }
    }
}

/// 业务可调参数配置（与结构常量分离，支持向后兼容持久化到 Application Support）
public struct AppConfig: Codable, Sendable, Equatable {
    /// 当前配置架构版本号（v2：卡审批默认关闭、老默认配置一次性迁移并补齐 slowToolNameKeywords 中的 mcp）
    public static let currentConfigVersion: Int = 2

    /// 持久化配置版本号（用于安全执行一次性配置迁移，避免反复覆盖用户手动设置）
    public var configVersion: Int
    /// PreInvocation / PreToolUse 防抖窗口（秒）；Stop 事件永不受此限制
    public var debounceIntervalSeconds: TimeInterval
    /// 快速工具卡审批提醒阈值（秒）
    public var fastToolApprovalTimeoutSeconds: TimeInterval
    /// 慢速工具（命令执行/外部工具等）卡审批提醒阈值（秒）
    public var slowToolApprovalTimeoutSeconds: TimeInterval
    /// 是否启用卡审批启发式提醒
    public var approvalReminderEnabled: Bool
    /// 判定为慢速工具的名称关键词（小写子串匹配）
    public var slowToolNameKeywords: [String]
    /// 不会触发权限审批或本身为长耗时异步的工具关键词（跳过卡审批提醒以防误报）
    public var nonApprovalToolKeywords: [String]
    /// 卡审批后台巡检间隔（秒）
    public var approvalCheckIntervalSeconds: TimeInterval
    /// 普通状态气泡自动停留时长（秒）
    public var bubbleDisplaySeconds: TimeInterval
    /// 完成/出错强提醒气泡停留时长（秒）
    public var alertBubbleDisplaySeconds: TimeInterval
    /// 长任务（满 60 秒）结束的气泡停留时长（秒）：人多半不在屏幕前，留到点掉为止，半小时兜底收起
    public var longTaskAlertDisplaySeconds: TimeInterval
    /// 完成提醒里带上 AI 最后说的那句话（只在本机提炼）
    public var replyDigestEnabled: Bool
    /// 不到这么久就跑完的小活只冒气泡，不出声
    public var quickTaskSeconds: TimeInterval
    /// 键鼠停了这么久算离开，回来时汇总这段时间的提醒
    public var awaySeconds: TimeInterval
    /// 回到来源软件后，提醒至少露面这么久才自动消掉
    public var seenAlertMinimumSeconds: TimeInterval
    /// 没有未读时，隔多久读一次来源软件里的对话标题
    public var conversationTitleRefreshSeconds: TimeInterval
    /// Claude Code 挂着后台命令停下时，等多久没动静才提醒
    public var backgroundWaitLimitSeconds: TimeInterval
    /// Claude Code 弹出权限窗后等多久叫你（秒）：留一点点时间给自动放行的
    public var approvalPromptGraceSeconds: TimeInterval
    /// 摸头互动冷却时长（秒）
    public var headpatCooldownSeconds: TimeInterval
    /// 播放提示音/语音前拼接的静音头时长（毫秒），防止蓝牙设备唤醒吞音
    public var bluetoothLeadSilenceMs: Int
    /// 三档声音模式（默认全开）
    public var soundMode: SoundMode
    /// 是否开启角色语音（默认关闭；关着时只响提示音、点桌宠不出声）
    public var voiceEnabled: Bool
    /// 保留旧字段兼容历史 config.json 解码（现已改为纯本地预录角色语音，不再联网合成）
    public var edgeTTSTimeoutSeconds: TimeInterval
    /// 提示音与语音音量（0.0 ~ 1.0）
    public var soundVolume: Float
    /// 自定义任务完成提示音路径（留空或旧默认 Glass.aiff 时使用内置共用提示音）
    public var completionSoundPath: String
    /// 自定义异常/提醒提示音路径（留空或旧默认 Pop.aiff 时使用内置共用提示音）
    public var alertSoundPath: String
    /// 自定义摸头提示音路径（留空或旧默认 Tink.aiff 时摸头不响提示音）
    public var headpatSoundPath: String
    /// 形象渲染模式（默认 sprite：2D 精灵动画超省内存；支持 vrm 3D 模型）
    public var renderMode: RenderMode
    /// 当前选中的本地 3D VRM 模型相对路径（nil 表示自动选用首个 .vrm 模型）
    public var selectedVRMModel: String?
    /// 3D VRM 渲染质量与功耗档位（默认 balanced 降显存降功耗）
    public var vrmQualityMode: VRMQualityMode
    /// 3D VRM 影棚配置（自由旋转灯、镜头打光预设与 360° 视角）
    public var vrmStudio: VRMStudioConfig
    /// 桌宠主窗体宽度（pt）
    public var petWindowWidth: Double
    /// 桌宠主窗体高度（pt）
    public var petWindowHeight: Double
    /// 桌宠点击/拖拽热区半径基准（pt），热区外透明区域点击穿透
    public var petHitRadius: Double
    /// 默认停靠屏幕边缘留白（pt）
    public var screenEdgeMargin: Double
    /// 拖拽松手后触发贴边吸附的距离阈值（pt）
    public var edgeSnapThreshold: Double
    /// 桌面散步开关
    public var wanderEnabled: Bool
    /// 桌面散步水平移动速度（pt/秒）
    public var wanderSpeedPointsPerSecond: Double
    /// 久坐提醒开关
    public var sedentaryReminderEnabled: Bool
    /// 久坐提醒周期（秒，默认 45 分钟）
    public var sedentaryReminderIntervalSeconds: TimeInterval
    /// 长期静默会话自动清理阈值（秒）
    public var sessionStaleSeconds: TimeInterval
    /// 活跃窗口顶边坐姿吸附开关（默认开启）
    public var windowSittingEnabled: Bool
    /// 拖拽贴屏边缘半身探头开关（默认开启）
    public var edgePeekingEnabled: Bool
    /// 按需快捷轻聊功能开关（默认关闭，零后台开销）
    public var quickChatEnabled: Bool
    /// 按需轻聊 OpenAI 兼容端点 Base URL（默认指向本机 Ollama）
    public var quickChatBaseURL: String
    /// 按需轻聊模型名称
    public var quickChatModel: String
    /// 按需轻聊可选本机回环事件上下文注入（默认关闭，仅限本机回环地址，防止向远程接口外泄隐私）
    public var quickChatInjectLocalContext: Bool
    /// 轻聊长期记忆：开启时要点存本机并随聊天发给所配置的模型；关闭后不记也不发
    public var quickChatMemoryEnabled: Bool
    /// 是否启用全局老板键（一键隐藏/恢复桌宠）
    public var bossKeyEnabled: Bool
    /// 全局老板键快捷键组合（默认 ⌃⌥⌘H，支持无 ⌘ 组合）
    public var bossKeyShortcut: BossKeyShortcut
    /// 全屏应用 / 视频 / 演示自动隐藏开关（默认开启，优先撤 .fullScreenAuxiliary 实现 0ms 隐藏）
    public var autoHideInFullscreen: Bool
    /// 桌宠自由缩放倍率（0.70 ~ 1.35，默认 1.0）
    public var petScale: Double
    /// 桌宠窗口透明度（0.35 ~ 1.0，默认 1.0；气泡保持高可读不随压暗）
    public var petOpacity: Double
    /// 锁定位置与点击穿透开关（开启后鼠标穿透桌宠，按住 ⌥ Option 临时破穿操作）
    public var interactionLocked: Bool
    /// 桌宠未运行时是否允许 Stop Hook 走离线 afplay 兜底响铃（默认关闭，仅在非静音时同步写 offline_fallback_enabled=1）
    public var offlineFallbackSoundEnabled: Bool
    /// 来源 IDE 在最前台活跃时是否静音普通任务完成音（默认关闭，仅应用级识别，报错提醒不受影响）
    public var muteWhenSourceAppActive: Bool
    /// 普通任务完成音的短暂延迟取消窗口（秒，默认 1.2s；期间若同会话被 Stop Guard 拦截续跑新 PreInvocation 则取消出声）
    public var stopSoundDebounceSeconds: TimeInterval
    /// P4 桌宠运动与物理手感外置可调参数（走速/跑速/起跳前摇/最大扑高/自主活跃度）
    public var locomotionFeel: PetLocomotionFeelConfig
    /// P6 桌宠展示形态模式（cozyRoom 治愈微缩 3D 小房间 / desktopFloat 经典透明桌宠）
    public var displayMode: PetDisplayMode
    /// P6 小房间窗外天气与时段氛围
    public var roomWeatherMode: RoomWeatherMode
    /// P6 小房间导演镜头机位预设
    public var roomCameraPreset: RoomCameraPreset
    /// P6 小房间暖光书桌台灯开关
    public var roomLampOn: Bool
    /// P6.1 小房间独立画幅档位（compact 260×170 / standard 400×250 / large 540×338，与透明桌宠 petScale 解耦）
    public var roomWindowSizePreset: RoomWindowSizePreset
    /// P6.1 小房间阅读防遮挡模式（光标移入自动淡出穿透看正文，按住 ⌥ Option 可破穿交互）
    public var roomReadingDodgeEnabled: Bool
    /// P8 小房间当前场景（livingRoom 客厅 / bedroom 专属卧室，未解锁时运行期自动回退客厅）
    public var roomScene: RoomSceneKind

    public init(
        configVersion: Int = AppConfig.currentConfigVersion,
        debounceIntervalSeconds: TimeInterval = 0.35,
        fastToolApprovalTimeoutSeconds: TimeInterval = 15.0,
        slowToolApprovalTimeoutSeconds: TimeInterval = 60.0,
        approvalReminderEnabled: Bool = false,
        slowToolNameKeywords: [String] = [
            "run_command", "command", "bash", "shell", "terminal",
            "browser", "mcp", "build", "test"
        ],
        nonApprovalToolKeywords: [String] = [
            "invoke_subagent", "subagent", "read_file", "view_file",
            "search_web", "grep", "find", "list", "update_steps",
            "update_focus", "schedule", "run_workflow", "image", "manage_task"
        ],
        approvalCheckIntervalSeconds: TimeInterval = 1.0,
        bubbleDisplaySeconds: TimeInterval = 5.5,
        alertBubbleDisplaySeconds: TimeInterval = 10.0,
        longTaskAlertDisplaySeconds: TimeInterval = 1800.0,
        replyDigestEnabled: Bool = true,
        quickTaskSeconds: TimeInterval = 10.0,
        awaySeconds: TimeInterval = 180.0,
        seenAlertMinimumSeconds: TimeInterval = 4.0,
        conversationTitleRefreshSeconds: TimeInterval = 10.0,
        backgroundWaitLimitSeconds: TimeInterval = 1800.0,
        approvalPromptGraceSeconds: TimeInterval = 1.5,
        headpatCooldownSeconds: TimeInterval = 1.0,
        bluetoothLeadSilenceMs: Int = 250,
        soundMode: SoundMode = .all,
        voiceEnabled: Bool = false,
        edgeTTSTimeoutSeconds: TimeInterval = 3.0,
        soundVolume: Float = 0.85,
        completionSoundPath: String = "",
        alertSoundPath: String = "",
        headpatSoundPath: String = "",
        renderMode: RenderMode = .sprite,
        selectedVRMModel: String? = nil,
        vrmQualityMode: VRMQualityMode = .balanced,
        vrmStudio: VRMStudioConfig = .default,
        petWindowWidth: Double = 260,
        petWindowHeight: Double = 300,
        petHitRadius: Double = 92,
        screenEdgeMargin: Double = 24,
        edgeSnapThreshold: Double = 36,
        wanderEnabled: Bool = true,
        wanderSpeedPointsPerSecond: Double = 36.0,
        sedentaryReminderEnabled: Bool = true,
        sedentaryReminderIntervalSeconds: TimeInterval = 2700.0,
        sessionStaleSeconds: TimeInterval = 1800,
        windowSittingEnabled: Bool = true,
        edgePeekingEnabled: Bool = true,
        quickChatEnabled: Bool = false,
        quickChatBaseURL: String = "http://localhost:11434/v1",
        quickChatModel: String = "qwen2.5:7b",
        quickChatInjectLocalContext: Bool = false,
        quickChatMemoryEnabled: Bool = true,
        bossKeyEnabled: Bool = true,
        bossKeyShortcut: BossKeyShortcut = .default,
        autoHideInFullscreen: Bool = true,
        petScale: Double = 1.0,
        petOpacity: Double = 1.0,
        interactionLocked: Bool = false,
        offlineFallbackSoundEnabled: Bool = false,
        muteWhenSourceAppActive: Bool = false,
        stopSoundDebounceSeconds: TimeInterval = 1.2,
        locomotionFeel: PetLocomotionFeelConfig = .default,
        displayMode: PetDisplayMode = .cozyRoom,
        roomWeatherMode: RoomWeatherMode = .auto,
        roomCameraPreset: RoomCameraPreset = .smartFollow,
        roomLampOn: Bool = true,
        roomWindowSizePreset: RoomWindowSizePreset = .standard,
        roomReadingDodgeEnabled: Bool = false,
        roomScene: RoomSceneKind = .livingRoom
    ) {
        self.configVersion = max(1, configVersion)
        self.debounceIntervalSeconds = debounceIntervalSeconds
        self.fastToolApprovalTimeoutSeconds = fastToolApprovalTimeoutSeconds
        self.slowToolApprovalTimeoutSeconds = slowToolApprovalTimeoutSeconds
        self.approvalReminderEnabled = approvalReminderEnabled
        self.slowToolNameKeywords = slowToolNameKeywords
        self.nonApprovalToolKeywords = nonApprovalToolKeywords
        self.approvalCheckIntervalSeconds = approvalCheckIntervalSeconds
        self.bubbleDisplaySeconds = bubbleDisplaySeconds
        self.alertBubbleDisplaySeconds = alertBubbleDisplaySeconds
        self.longTaskAlertDisplaySeconds = longTaskAlertDisplaySeconds
        self.replyDigestEnabled = replyDigestEnabled
        self.quickTaskSeconds = quickTaskSeconds
        self.awaySeconds = awaySeconds
        self.seenAlertMinimumSeconds = seenAlertMinimumSeconds
        self.conversationTitleRefreshSeconds = conversationTitleRefreshSeconds
        self.backgroundWaitLimitSeconds = backgroundWaitLimitSeconds
        self.approvalPromptGraceSeconds = approvalPromptGraceSeconds
        self.headpatCooldownSeconds = headpatCooldownSeconds
        self.bluetoothLeadSilenceMs = max(0, min(2000, bluetoothLeadSilenceMs))
        self.soundMode = soundMode
        self.voiceEnabled = voiceEnabled
        self.edgeTTSTimeoutSeconds = edgeTTSTimeoutSeconds
        self.soundVolume = soundVolume.isFinite ? max(0.0, min(1.0, soundVolume)) : 0.85
        self.completionSoundPath = completionSoundPath
        self.alertSoundPath = alertSoundPath
        self.headpatSoundPath = headpatSoundPath
        self.renderMode = renderMode
        self.selectedVRMModel = selectedVRMModel
        self.vrmQualityMode = vrmQualityMode
        self.vrmStudio = vrmStudio
        self.petWindowWidth = petWindowWidth
        self.petWindowHeight = petWindowHeight
        self.petHitRadius = petHitRadius
        self.screenEdgeMargin = screenEdgeMargin
        self.edgeSnapThreshold = edgeSnapThreshold
        self.wanderEnabled = wanderEnabled
        self.wanderSpeedPointsPerSecond = wanderSpeedPointsPerSecond
        self.sedentaryReminderEnabled = sedentaryReminderEnabled
        self.sedentaryReminderIntervalSeconds = sedentaryReminderIntervalSeconds
        self.sessionStaleSeconds = sessionStaleSeconds
        self.windowSittingEnabled = windowSittingEnabled
        self.edgePeekingEnabled = edgePeekingEnabled
        self.quickChatEnabled = quickChatEnabled
        let trimmedBase = quickChatBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.quickChatBaseURL = trimmedBase.isEmpty ? "http://localhost:11434/v1" : trimmedBase
        let trimmedModel = quickChatModel.trimmingCharacters(in: .whitespacesAndNewlines)
        self.quickChatModel = trimmedModel.isEmpty ? "qwen2.5:7b" : trimmedModel
        self.quickChatInjectLocalContext = quickChatInjectLocalContext
        self.quickChatMemoryEnabled = quickChatMemoryEnabled
        self.bossKeyEnabled = bossKeyEnabled
        self.bossKeyShortcut = bossKeyShortcut.isValid ? bossKeyShortcut : .default
        self.autoHideInFullscreen = autoHideInFullscreen
        self.petScale = PetPositionGeometry.clampScale(petScale)
        self.petOpacity = PetPositionGeometry.clampOpacity(petOpacity)
        self.interactionLocked = interactionLocked
        self.offlineFallbackSoundEnabled = offlineFallbackSoundEnabled
        self.muteWhenSourceAppActive = muteWhenSourceAppActive
        self.stopSoundDebounceSeconds = stopSoundDebounceSeconds.isFinite
            ? max(0.0, min(5.0, stopSoundDebounceSeconds))
            : 1.2
        self.locomotionFeel = locomotionFeel
        self.displayMode = displayMode
        self.roomWeatherMode = roomWeatherMode
        self.roomCameraPreset = roomCameraPreset
        self.roomLampOn = roomLampOn
        self.roomWindowSizePreset = roomWindowSizePreset
        self.roomReadingDodgeEnabled = roomReadingDodgeEnabled
        self.roomScene = roomScene
    }

    /// 向后兼容解码：老版本 config.json 缺少新增字段时自动回退默认值，并执行一次性版本迁移
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppConfig.default
        // WHY-NOT: 全部字段必须用 try? decodeIfPresent 逐字段容错并对关键数值做有限范围裁剪，
        // 避免跨版本/手改单字段类型错误时整份 config.json 抛错重置为 .default。
        let decodedVersion = (try? c.decodeIfPresent(Int.self, forKey: .configVersion)) ?? 1
        let rawDebounce = (try? c.decodeIfPresent(TimeInterval.self, forKey: .debounceIntervalSeconds)) ?? d.debounceIntervalSeconds
        self.debounceIntervalSeconds = rawDebounce.isFinite ? max(0.0, min(10.0, rawDebounce)) : d.debounceIntervalSeconds
        let rawFastTimeout = (try? c.decodeIfPresent(TimeInterval.self, forKey: .fastToolApprovalTimeoutSeconds)) ?? d.fastToolApprovalTimeoutSeconds
        let decodedFastTimeout = rawFastTimeout.isFinite ? max(1.0, min(3600.0, rawFastTimeout)) : d.fastToolApprovalTimeoutSeconds
        let rawSlowTimeout = (try? c.decodeIfPresent(TimeInterval.self, forKey: .slowToolApprovalTimeoutSeconds)) ?? d.slowToolApprovalTimeoutSeconds
        let decodedSlowTimeout = rawSlowTimeout.isFinite ? max(1.0, min(7200.0, rawSlowTimeout)) : d.slowToolApprovalTimeoutSeconds
        var decodedApprovalEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .approvalReminderEnabled)) ?? d.approvalReminderEnabled
        var decodedSlowKeywords = (try? c.decodeIfPresent([String].self, forKey: .slowToolNameKeywords)) ?? d.slowToolNameKeywords

        // v1 -> v2 一次性无损迁移：仅当旧配置仍是历史默认组合（enabled=true && 15s/60s）时迁为默认关闭，
        // 保留用户自定义阈值，同时补齐旧配置漂移缺失的 "mcp" 慢工具关键词。
        if decodedVersion < 2 {
            if decodedApprovalEnabled
                && abs(decodedFastTimeout - 15.0) < 0.001
                && abs(decodedSlowTimeout - 60.0) < 0.001 {
                decodedApprovalEnabled = false
            }
            if !decodedSlowKeywords.contains(where: { $0.lowercased() == "mcp" }) {
                decodedSlowKeywords.append("mcp")
            }
        }

        self.configVersion = max(decodedVersion, Self.currentConfigVersion)
        self.fastToolApprovalTimeoutSeconds = decodedFastTimeout
        self.slowToolApprovalTimeoutSeconds = decodedSlowTimeout
        self.approvalReminderEnabled = decodedApprovalEnabled
        self.slowToolNameKeywords = decodedSlowKeywords
        self.nonApprovalToolKeywords = (try? c.decodeIfPresent([String].self, forKey: .nonApprovalToolKeywords)) ?? d.nonApprovalToolKeywords
        let rawCheckInt = (try? c.decodeIfPresent(TimeInterval.self, forKey: .approvalCheckIntervalSeconds)) ?? d.approvalCheckIntervalSeconds
        self.approvalCheckIntervalSeconds = rawCheckInt.isFinite ? max(0.5, min(60.0, rawCheckInt)) : d.approvalCheckIntervalSeconds
        let rawBubble = (try? c.decodeIfPresent(TimeInterval.self, forKey: .bubbleDisplaySeconds)) ?? d.bubbleDisplaySeconds
        self.bubbleDisplaySeconds = rawBubble.isFinite ? max(1.0, min(120.0, rawBubble)) : d.bubbleDisplaySeconds
        let rawAlertBubble = (try? c.decodeIfPresent(TimeInterval.self, forKey: .alertBubbleDisplaySeconds)) ?? d.alertBubbleDisplaySeconds
        self.alertBubbleDisplaySeconds = rawAlertBubble.isFinite ? max(1.0, min(300.0, rawAlertBubble)) : d.alertBubbleDisplaySeconds
        let rawLongAlert = (try? c.decodeIfPresent(TimeInterval.self, forKey: .longTaskAlertDisplaySeconds)) ?? d.longTaskAlertDisplaySeconds
        self.longTaskAlertDisplaySeconds = rawLongAlert.isFinite ? max(5.0, min(86400.0, rawLongAlert)) : d.longTaskAlertDisplaySeconds
        self.replyDigestEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .replyDigestEnabled)) ?? d.replyDigestEnabled
        let rawQuick = (try? c.decodeIfPresent(TimeInterval.self, forKey: .quickTaskSeconds)) ?? d.quickTaskSeconds
        self.quickTaskSeconds = rawQuick.isFinite ? max(0.0, min(300.0, rawQuick)) : d.quickTaskSeconds
        let rawAway = (try? c.decodeIfPresent(TimeInterval.self, forKey: .awaySeconds)) ?? d.awaySeconds
        self.awaySeconds = rawAway.isFinite ? max(10.0, min(7200.0, rawAway)) : d.awaySeconds
        let rawSeenMin = (try? c.decodeIfPresent(TimeInterval.self, forKey: .seenAlertMinimumSeconds)) ?? d.seenAlertMinimumSeconds
        self.seenAlertMinimumSeconds = rawSeenMin.isFinite ? max(0.0, min(120.0, rawSeenMin)) : d.seenAlertMinimumSeconds
        let rawTitleRefresh = (try? c.decodeIfPresent(TimeInterval.self, forKey: .conversationTitleRefreshSeconds)) ?? d.conversationTitleRefreshSeconds
        self.conversationTitleRefreshSeconds = rawTitleRefresh.isFinite ? max(1.0, min(300.0, rawTitleRefresh)) : d.conversationTitleRefreshSeconds
        let rawBgLimit = (try? c.decodeIfPresent(TimeInterval.self, forKey: .backgroundWaitLimitSeconds)) ?? d.backgroundWaitLimitSeconds
        self.backgroundWaitLimitSeconds = rawBgLimit.isFinite ? max(10.0, min(86400.0, rawBgLimit)) : d.backgroundWaitLimitSeconds
        let rawGrace = (try? c.decodeIfPresent(TimeInterval.self, forKey: .approvalPromptGraceSeconds)) ?? d.approvalPromptGraceSeconds
        self.approvalPromptGraceSeconds = rawGrace.isFinite ? max(0.0, min(60.0, rawGrace)) : d.approvalPromptGraceSeconds
        let rawHeadpatCD = (try? c.decodeIfPresent(TimeInterval.self, forKey: .headpatCooldownSeconds)) ?? d.headpatCooldownSeconds
        self.headpatCooldownSeconds = rawHeadpatCD.isFinite ? max(0.0, min(60.0, rawHeadpatCD)) : d.headpatCooldownSeconds
        let rawSilenceMs = (try? c.decodeIfPresent(Int.self, forKey: .bluetoothLeadSilenceMs)) ?? d.bluetoothLeadSilenceMs
        self.bluetoothLeadSilenceMs = max(0, min(2000, rawSilenceMs))
        self.soundMode = (try? c.decodeIfPresent(SoundMode.self, forKey: .soundMode)) ?? d.soundMode
        self.voiceEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .voiceEnabled)) ?? d.voiceEnabled
        let rawEdgeTimeout = (try? c.decodeIfPresent(TimeInterval.self, forKey: .edgeTTSTimeoutSeconds)) ?? d.edgeTTSTimeoutSeconds
        self.edgeTTSTimeoutSeconds = rawEdgeTimeout.isFinite ? max(0.5, min(60.0, rawEdgeTimeout)) : d.edgeTTSTimeoutSeconds
        let rawVol = (try? c.decodeIfPresent(Float.self, forKey: .soundVolume)) ?? d.soundVolume
        self.soundVolume = rawVol.isFinite ? max(0.0, min(1.0, rawVol)) : d.soundVolume
        self.completionSoundPath = (try? c.decodeIfPresent(String.self, forKey: .completionSoundPath)) ?? d.completionSoundPath
        self.alertSoundPath = (try? c.decodeIfPresent(String.self, forKey: .alertSoundPath)) ?? d.alertSoundPath
        self.headpatSoundPath = (try? c.decodeIfPresent(String.self, forKey: .headpatSoundPath)) ?? d.headpatSoundPath
        self.renderMode = (try? c.decodeIfPresent(RenderMode.self, forKey: .renderMode)) ?? d.renderMode
        self.selectedVRMModel = (try? c.decodeIfPresent(String.self, forKey: .selectedVRMModel)) ?? nil
        self.vrmQualityMode = (try? c.decodeIfPresent(VRMQualityMode.self, forKey: .vrmQualityMode)) ?? d.vrmQualityMode
        self.vrmStudio = (try? c.decodeIfPresent(VRMStudioConfig.self, forKey: .vrmStudio)) ?? d.vrmStudio
        // 老版本保存的 176×192 紧凑画布自动平滑升级至 260×300 防裁边画布
        let rawW = (try? c.decodeIfPresent(Double.self, forKey: .petWindowWidth)) ?? d.petWindowWidth
        let rawH = (try? c.decodeIfPresent(Double.self, forKey: .petWindowHeight)) ?? d.petWindowHeight
        let decodedW = rawW.isFinite ? min(1200.0, rawW) : d.petWindowWidth
        let decodedH = rawH.isFinite ? min(1200.0, rawH) : d.petWindowHeight
        self.petWindowWidth = max(decodedW, 240)
        self.petWindowHeight = max(decodedH, 280)
        let rawHit = (try? c.decodeIfPresent(Double.self, forKey: .petHitRadius)) ?? d.petHitRadius
        self.petHitRadius = rawHit.isFinite ? max(24.0, min(400.0, rawHit)) : d.petHitRadius
        let rawMargin = (try? c.decodeIfPresent(Double.self, forKey: .screenEdgeMargin)) ?? d.screenEdgeMargin
        self.screenEdgeMargin = rawMargin.isFinite ? max(0.0, min(200.0, rawMargin)) : d.screenEdgeMargin
        let rawSnap = (try? c.decodeIfPresent(Double.self, forKey: .edgeSnapThreshold)) ?? d.edgeSnapThreshold
        self.edgeSnapThreshold = rawSnap.isFinite ? max(0.0, min(200.0, rawSnap)) : d.edgeSnapThreshold
        self.wanderEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .wanderEnabled)) ?? d.wanderEnabled
        let rawWanderSpeed = (try? c.decodeIfPresent(Double.self, forKey: .wanderSpeedPointsPerSecond)) ?? d.wanderSpeedPointsPerSecond
        self.wanderSpeedPointsPerSecond = rawWanderSpeed.isFinite ? max(5.0, min(500.0, rawWanderSpeed)) : d.wanderSpeedPointsPerSecond
        self.sedentaryReminderEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .sedentaryReminderEnabled)) ?? d.sedentaryReminderEnabled
        let rawSedentary = (try? c.decodeIfPresent(TimeInterval.self, forKey: .sedentaryReminderIntervalSeconds)) ?? d.sedentaryReminderIntervalSeconds
        self.sedentaryReminderIntervalSeconds = rawSedentary.isFinite ? max(60.0, min(86400.0, rawSedentary)) : d.sedentaryReminderIntervalSeconds
        let rawStale = (try? c.decodeIfPresent(TimeInterval.self, forKey: .sessionStaleSeconds)) ?? d.sessionStaleSeconds
        self.sessionStaleSeconds = rawStale.isFinite ? max(60.0, min(86400.0, rawStale)) : d.sessionStaleSeconds
        self.windowSittingEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .windowSittingEnabled)) ?? d.windowSittingEnabled
        self.edgePeekingEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .edgePeekingEnabled)) ?? d.edgePeekingEnabled
        self.quickChatEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .quickChatEnabled)) ?? d.quickChatEnabled
        let decodedBase = ((try? c.decodeIfPresent(String.self, forKey: .quickChatBaseURL)) ?? d.quickChatBaseURL).trimmingCharacters(in: .whitespacesAndNewlines)
        self.quickChatBaseURL = decodedBase.isEmpty ? d.quickChatBaseURL : decodedBase
        let decodedModel = ((try? c.decodeIfPresent(String.self, forKey: .quickChatModel)) ?? d.quickChatModel).trimmingCharacters(in: .whitespacesAndNewlines)
        self.quickChatModel = decodedModel.isEmpty ? d.quickChatModel : decodedModel
        self.quickChatInjectLocalContext = (try? c.decodeIfPresent(Bool.self, forKey: .quickChatInjectLocalContext)) ?? d.quickChatInjectLocalContext
        self.quickChatMemoryEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .quickChatMemoryEnabled)) ?? d.quickChatMemoryEnabled
        self.bossKeyEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .bossKeyEnabled)) ?? d.bossKeyEnabled
        let decodedShortcut = (try? c.decodeIfPresent(BossKeyShortcut.self, forKey: .bossKeyShortcut)) ?? d.bossKeyShortcut
        self.bossKeyShortcut = decodedShortcut.isValid ? decodedShortcut : d.bossKeyShortcut
        self.autoHideInFullscreen = (try? c.decodeIfPresent(Bool.self, forKey: .autoHideInFullscreen)) ?? d.autoHideInFullscreen
        let decodedScale = (try? c.decodeIfPresent(Double.self, forKey: .petScale)) ?? d.petScale
        self.petScale = PetPositionGeometry.clampScale(decodedScale)
        let decodedOpacity = (try? c.decodeIfPresent(Double.self, forKey: .petOpacity)) ?? d.petOpacity
        self.petOpacity = PetPositionGeometry.clampOpacity(decodedOpacity)
        self.interactionLocked = (try? c.decodeIfPresent(Bool.self, forKey: .interactionLocked)) ?? d.interactionLocked
        self.offlineFallbackSoundEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .offlineFallbackSoundEnabled)) ?? d.offlineFallbackSoundEnabled
        self.muteWhenSourceAppActive = (try? c.decodeIfPresent(Bool.self, forKey: .muteWhenSourceAppActive)) ?? d.muteWhenSourceAppActive
        let decodedStopDebounce = (try? c.decodeIfPresent(TimeInterval.self, forKey: .stopSoundDebounceSeconds)) ?? d.stopSoundDebounceSeconds
        self.stopSoundDebounceSeconds = decodedStopDebounce.isFinite
            ? max(0.0, min(5.0, decodedStopDebounce))
            : d.stopSoundDebounceSeconds
        self.locomotionFeel = (try? c.decodeIfPresent(PetLocomotionFeelConfig.self, forKey: .locomotionFeel)) ?? d.locomotionFeel
        self.displayMode = (try? c.decodeIfPresent(PetDisplayMode.self, forKey: .displayMode)) ?? d.displayMode
        self.roomWeatherMode = (try? c.decodeIfPresent(RoomWeatherMode.self, forKey: .roomWeatherMode)) ?? d.roomWeatherMode
        self.roomCameraPreset = (try? c.decodeIfPresent(RoomCameraPreset.self, forKey: .roomCameraPreset)) ?? d.roomCameraPreset
        self.roomLampOn = (try? c.decodeIfPresent(Bool.self, forKey: .roomLampOn)) ?? d.roomLampOn
        self.roomWindowSizePreset = (try? c.decodeIfPresent(RoomWindowSizePreset.self, forKey: .roomWindowSizePreset)) ?? d.roomWindowSizePreset
        self.roomReadingDodgeEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .roomReadingDodgeEnabled)) ?? d.roomReadingDodgeEnabled
        self.roomScene = (try? c.decodeIfPresent(RoomSceneKind.self, forKey: .roomScene)) ?? d.roomScene
    }

    /// 旧版本默认写入的系统提示音路径：旧存档读到这些路径时当作没改过，自动切到内置新提示音
    public static let legacyDefaultCompletionSoundPath = "/System/Library/Sounds/Glass.aiff"
    public static let legacyDefaultAlertSoundPath = "/System/Library/Sounds/Pop.aiff"
    public static let legacyDefaultHeadpatSoundPath = "/System/Library/Sounds/Tink.aiff"

    /// 返回用户明确自定义过的提示音路径；留空或仍是历史系统默认路径时返回 nil（走内置共用提示音）
    public func customSoundPath(for cue: SoundCue) -> String? {
        let raw: String
        let legacy: String
        switch cue {
        case .completion:
            raw = completionSoundPath
            legacy = Self.legacyDefaultCompletionSoundPath
        case .attention, .apology:
            raw = alertSoundPath
            legacy = Self.legacyDefaultAlertSoundPath
        case .headpat:
            raw = headpatSoundPath
            legacy = Self.legacyDefaultHeadpatSoundPath
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != legacy else { return nil }
        return trimmed
    }

    public func shouldPlaySound(for cue: SoundCue) -> Bool {
        soundMode.allows(cue: cue)
    }

    /// 几秒就跑完的小活：不出声。0 表示不知道跑了多久，照常响
    public func isQuickTask(seconds: TimeInterval) -> Bool {
        seconds > 0 && seconds < quickTaskSeconds
    }

    /// 判断某工具是否可能触发用户审批（排除只读/子智能体/异步状态更新等工具以防误报）
    public func shouldTrackApproval(forToolName toolName: String?) -> Bool {
        guard approvalReminderEnabled else { return false }
        guard let name = toolName?.lowercased(), !name.isEmpty else {
            return false
        }
        return !nonApprovalToolKeywords.contains { keyword in
            !keyword.isEmpty && name.contains(keyword.lowercased())
        }
    }

    /// 按工具名分级判定卡审批超时阈值（快速工具 15s / 慢速工具 60s）
    public func approvalTimeout(forToolName toolName: String?) -> TimeInterval {
        guard let name = toolName?.lowercased(), !name.isEmpty else {
            return fastToolApprovalTimeoutSeconds
        }
        let isSlow = slowToolNameKeywords.contains { keyword in
            !keyword.isEmpty && name.contains(keyword.lowercased())
        }
        return isSlow ? slowToolApprovalTimeoutSeconds : fastToolApprovalTimeoutSeconds
    }

    public static let `default` = AppConfig()
}

/// 本地配置持久化存储（同步维护 Hook 读取的 offline_fallback_enabled 开关文件，并清理已下线的旧 persona_enabled）
public struct AppConfigStore: Sendable {
    public let fileURL: URL
    public let offlineFallbackFlagURL: URL
    private let legacyPersonaFlagURL: URL

    public init(
        fileURL: URL = AppConfigStore.defaultURL,
        offlineFallbackFlagURL: URL? = nil
    ) {
        self.fileURL = fileURL
        let dir = fileURL.deletingLastPathComponent()
        self.offlineFallbackFlagURL = offlineFallbackFlagURL ?? dir.appendingPathComponent("offline_fallback_enabled")
        self.legacyPersonaFlagURL = dir.appendingPathComponent("persona_enabled")
    }

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GeminiNekoPet/config.json")
    }

    public func load() -> AppConfig {
        cleanupLegacyPersonaFlag()
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return .default
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            // 非解码类 I/O 错误不移动原文件，防止偶发读取失败破坏正常配置
            fputs("[AppConfigStore] 读取本地配置 I/O 失败，已回退默认配置: \(error.localizedDescription)\n", stderr)
            return .default
        }
        do {
            return try JSONDecoder().decode(AppConfig.self, from: data)
        } catch {
            Self.backupCorruptFile(at: fileURL, maxBackups: 3)
            fputs("[AppConfigStore] 配置 JSON 解析失败，已移至 .corrupt 备份并回退默认配置: \(error.localizedDescription)\n", stderr)
            return .default
        }
    }

    /// 原子重命名损坏配置文件并仅保留最近 maxBackups 份，防止数据清零及备份无限堆积
    static func backupCorruptFile(at fileURL: URL, maxBackups: Int = 3) {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        let baseName = fileURL.lastPathComponent
        let ts = Int(Date().timeIntervalSince1970)
        let suffix = String(format: "%04x", UInt16.random(in: 0...UInt16.max))
        let backupURL = dir.appendingPathComponent("\(baseName).corrupt.\(ts)-\(suffix)")
        do {
            try fm.moveItem(at: fileURL, to: backupURL)
        } catch {
            fputs("[CorruptBackup] 备份损坏文件失败 (\(baseName)): \(error.localizedDescription)\n", stderr)
            return
        }

        let prefix = "\(baseName).corrupt."
        guard let entries = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let backups = entries
            .filter { $0.lastPathComponent.hasPrefix(prefix) }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if da != db { return da > db }
                return a.lastPathComponent > b.lastPathComponent
            }
        if backups.count > maxBackups {
            for old in backups.dropFirst(maxBackups) {
                try? fm.removeItem(at: old)
            }
        }
    }

    @discardableResult
    public func save(_ config: AppConfig) -> Error? {
        let dir = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(config)
            try data.write(to: fileURL, options: .atomic)
            cleanupLegacyPersonaFlag()
            let offlineActive = config.offlineFallbackSoundEnabled && config.soundMode != .muted
            let offlineFlag = offlineActive ? "1\n" : "0\n"
            try Data(offlineFlag.utf8).write(to: offlineFallbackFlagURL, options: .atomic)
            return nil
        } catch {
            fputs("[AppConfigStore] 保存本地配置失败: \(error.localizedDescription)\n", stderr)
            return error
        }
    }

    private func cleanupLegacyPersonaFlag() {
        if FileManager.default.fileExists(atPath: legacyPersonaFlagURL.path) {
            try? FileManager.default.removeItem(at: legacyPersonaFlagURL)
        }
    }
}
