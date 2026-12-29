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
    public var backgroundWaitAlertSeconds: TimeInterval
    /// 摸头互动冷却时长（秒）
    public var headpatCooldownSeconds: TimeInterval
    /// 播放提示音/语音前拼接的静音头时长（毫秒），防止蓝牙设备唤醒吞音
    public var bluetoothLeadSilenceMs: Int
    /// 三档声音模式（默认全开）
    public var soundMode: SoundMode
    /// 是否开启猫娘语音播报（关闭时直接降级到第 4 级仅提示音）
    public var voiceEnabled: Bool
    /// 第 2 级 edge-tts 合成硬超时（秒）
    public var edgeTTSTimeoutSeconds: TimeInterval
    /// 提示音音量（0.0 ~ 1.0）
    public var soundVolume: Float
    /// 任务完成默认系统提示音路径
    public var completionSoundPath: String
    /// 异常/提醒默认系统提示音路径
    public var alertSoundPath: String
    /// 摸头轻柔提示音路径
    public var headpatSoundPath: String
    /// 形象渲染模式（默认 sprite：2D 精灵动画超省内存；支持 vrm 3D 模型）
    public var renderMode: RenderMode
    /// 当前选中的本地 Live2D 模型相对路径（nil 表示自动选用首个可运行模型）
    public var selectedLive2DModel: String?
    /// 当前选中的本地 3D VRM 模型相对路径（nil 表示自动选用首个 .vrm 模型）
    public var selectedVRMModel: String?
    /// 3D VRM Q 版头骨缩放验证开关（将 head 骨骼等比放大测试 Q 版比例与 SpringBone 表现）
    public var vrmChibiHeadScaleEnabled: Bool
    /// 3D VRM 程序化 Gemini 四角星发饰挂件预览开关
    /// 3D VRM 渲染质量与功耗档位（默认 balanced 降显存降功耗）
    public var vrmQualityMode: VRMQualityMode
    /// 3D VRM 影棚配置（自由旋转灯、镜头打光预设与 360° 视角）
    public var vrmStudio: VRMStudioConfig
    /// 成长形态选择策略（默认 auto 随成长值自动从 Q 版→元气→星辰 进化，也支持手动锁定任意阶段）
    public var growthSelection: PetGrowthSelection
    /// 累计成长经验值（持久化保存）
    public var growthXP: Int
    /// 进化为 Lv.2 少女所需经验阈值
    public var maidenGrowthXPThreshold: Int
    /// 进化为 Lv.3 星辰所需经验阈值
    public var matureGrowthXPThreshold: Int
    /// 每次任务完成奖励经验值
    public var xpPerTaskCompletion: Int
    /// 每次摸头/点戳互动奖励经验值
    public var xpPerHeadpat: Int
    /// 每次陪伴计时周期奖励经验值
    public var xpPerCompanionTick: Int
    /// 陪伴计时周期（秒，默认 5 分钟）
    public var companionTickSeconds: TimeInterval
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
    /// SessionStart 动态猫娘人设注入开关（默认关闭；绝不污染代码/注释/commit）
    public var personaInjectionEnabled: Bool
    /// 长期静默会话自动清理阈值（秒）
    public var sessionStaleSeconds: TimeInterval
    /// 活跃窗口顶边坐姿吸附开关（默认开启）
    public var windowSittingEnabled: Bool
    /// 拖拽贴屏边缘半身探头开关（默认开启）
    public var edgePeekingEnabled: Bool
    /// 可选 BongoCat 同步敲键开关（默认关闭；仅采匿名节拍脉冲，绝不读取字符）
    public var bongoCatTypingEnabled: Bool
    /// 番茄钟专注时长（分钟，默认 25）
    public var pomodoroFocusMinutes: Int
    /// 番茄钟短休时长（分钟，默认 5）
    public var pomodoroBreakMinutes: Int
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
        backgroundWaitAlertSeconds: TimeInterval = 180.0,
        headpatCooldownSeconds: TimeInterval = 1.0,
        bluetoothLeadSilenceMs: Int = 250,
        soundMode: SoundMode = .all,
        voiceEnabled: Bool = false,
        edgeTTSTimeoutSeconds: TimeInterval = 3.0,
        soundVolume: Float = 0.85,
        completionSoundPath: String = "/System/Library/Sounds/Glass.aiff",
        alertSoundPath: String = "/System/Library/Sounds/Pop.aiff",
        headpatSoundPath: String = "/System/Library/Sounds/Tink.aiff",
        renderMode: RenderMode = .sprite,
        selectedLive2DModel: String? = nil,
        selectedVRMModel: String? = nil,
        vrmChibiHeadScaleEnabled: Bool = false,
        vrmQualityMode: VRMQualityMode = .balanced,
        vrmStudio: VRMStudioConfig = .default,
        growthSelection: PetGrowthSelection = .auto,
        growthXP: Int = 0,
        maidenGrowthXPThreshold: Int = 100,
        matureGrowthXPThreshold: Int = 300,
        xpPerTaskCompletion: Int = 25,
        xpPerHeadpat: Int = 5,
        xpPerCompanionTick: Int = 5,
        companionTickSeconds: TimeInterval = 300.0,
        petWindowWidth: Double = 260,
        petWindowHeight: Double = 300,
        petHitRadius: Double = 92,
        screenEdgeMargin: Double = 24,
        edgeSnapThreshold: Double = 36,
        wanderEnabled: Bool = true,
        wanderSpeedPointsPerSecond: Double = 36.0,
        sedentaryReminderEnabled: Bool = true,
        sedentaryReminderIntervalSeconds: TimeInterval = 2700.0,
        personaInjectionEnabled: Bool = false,
        sessionStaleSeconds: TimeInterval = 1800,
        windowSittingEnabled: Bool = true,
        edgePeekingEnabled: Bool = true,
        bongoCatTypingEnabled: Bool = false,
        pomodoroFocusMinutes: Int = 25,
        pomodoroBreakMinutes: Int = 5,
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
        self.backgroundWaitAlertSeconds = backgroundWaitAlertSeconds
        self.headpatCooldownSeconds = headpatCooldownSeconds
        self.bluetoothLeadSilenceMs = bluetoothLeadSilenceMs
        self.soundMode = soundMode
        self.voiceEnabled = voiceEnabled
        self.edgeTTSTimeoutSeconds = edgeTTSTimeoutSeconds
        self.soundVolume = soundVolume
        self.completionSoundPath = completionSoundPath
        self.alertSoundPath = alertSoundPath
        self.headpatSoundPath = headpatSoundPath
        self.renderMode = renderMode
        self.selectedLive2DModel = selectedLive2DModel
        self.selectedVRMModel = selectedVRMModel
        self.vrmChibiHeadScaleEnabled = vrmChibiHeadScaleEnabled
        self.vrmQualityMode = vrmQualityMode
        self.vrmStudio = vrmStudio
        self.growthSelection = growthSelection
        self.growthXP = max(0, growthXP)
        self.maidenGrowthXPThreshold = max(1, maidenGrowthXPThreshold)
        self.matureGrowthXPThreshold = max(self.maidenGrowthXPThreshold + 1, matureGrowthXPThreshold)
        self.xpPerTaskCompletion = max(0, xpPerTaskCompletion)
        self.xpPerHeadpat = max(0, xpPerHeadpat)
        self.xpPerCompanionTick = max(0, xpPerCompanionTick)
        self.companionTickSeconds = max(30.0, companionTickSeconds)
        self.petWindowWidth = petWindowWidth
        self.petWindowHeight = petWindowHeight
        self.petHitRadius = petHitRadius
        self.screenEdgeMargin = screenEdgeMargin
        self.edgeSnapThreshold = edgeSnapThreshold
        self.wanderEnabled = wanderEnabled
        self.wanderSpeedPointsPerSecond = wanderSpeedPointsPerSecond
        self.sedentaryReminderEnabled = sedentaryReminderEnabled
        self.sedentaryReminderIntervalSeconds = sedentaryReminderIntervalSeconds
        self.personaInjectionEnabled = personaInjectionEnabled
        self.sessionStaleSeconds = sessionStaleSeconds
        self.windowSittingEnabled = windowSittingEnabled
        self.edgePeekingEnabled = edgePeekingEnabled
        self.bongoCatTypingEnabled = bongoCatTypingEnabled
        self.pomodoroFocusMinutes = max(1, min(120, pomodoroFocusMinutes))
        self.pomodoroBreakMinutes = max(1, min(60, pomodoroBreakMinutes))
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
        let decodedVersion = (try? c.decodeIfPresent(Int.self, forKey: .configVersion)) ?? 1
        self.debounceIntervalSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .debounceIntervalSeconds) ?? d.debounceIntervalSeconds
        let decodedFastTimeout = try c.decodeIfPresent(TimeInterval.self, forKey: .fastToolApprovalTimeoutSeconds) ?? d.fastToolApprovalTimeoutSeconds
        let decodedSlowTimeout = try c.decodeIfPresent(TimeInterval.self, forKey: .slowToolApprovalTimeoutSeconds) ?? d.slowToolApprovalTimeoutSeconds
        var decodedApprovalEnabled = try c.decodeIfPresent(Bool.self, forKey: .approvalReminderEnabled) ?? d.approvalReminderEnabled
        var decodedSlowKeywords = try c.decodeIfPresent([String].self, forKey: .slowToolNameKeywords) ?? d.slowToolNameKeywords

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
        self.nonApprovalToolKeywords = try c.decodeIfPresent([String].self, forKey: .nonApprovalToolKeywords) ?? d.nonApprovalToolKeywords
        self.approvalCheckIntervalSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .approvalCheckIntervalSeconds) ?? d.approvalCheckIntervalSeconds
        self.bubbleDisplaySeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .bubbleDisplaySeconds) ?? d.bubbleDisplaySeconds
        self.alertBubbleDisplaySeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .alertBubbleDisplaySeconds) ?? d.alertBubbleDisplaySeconds
        self.longTaskAlertDisplaySeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .longTaskAlertDisplaySeconds) ?? d.longTaskAlertDisplaySeconds
        self.replyDigestEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .replyDigestEnabled)) ?? d.replyDigestEnabled
        self.quickTaskSeconds = (try? c.decodeIfPresent(TimeInterval.self, forKey: .quickTaskSeconds)) ?? d.quickTaskSeconds
        self.awaySeconds = (try? c.decodeIfPresent(TimeInterval.self, forKey: .awaySeconds)) ?? d.awaySeconds
        self.seenAlertMinimumSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .seenAlertMinimumSeconds) ?? d.seenAlertMinimumSeconds
        self.conversationTitleRefreshSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .conversationTitleRefreshSeconds) ?? d.conversationTitleRefreshSeconds
        self.backgroundWaitAlertSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .backgroundWaitAlertSeconds) ?? d.backgroundWaitAlertSeconds
        self.headpatCooldownSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .headpatCooldownSeconds) ?? d.headpatCooldownSeconds
        self.bluetoothLeadSilenceMs = try c.decodeIfPresent(Int.self, forKey: .bluetoothLeadSilenceMs) ?? d.bluetoothLeadSilenceMs
        // WHY-NOT: 所有枚举字段必须用 try? decodeIfPresent 逐字段容错，
        // 避免跨版本/切分支遇到未知枚举 rawValue 时抛错回落 .default 导致 growthXP 等用户持久化数据归零。
        self.soundMode = (try? c.decodeIfPresent(SoundMode.self, forKey: .soundMode)) ?? d.soundMode
        self.voiceEnabled = try c.decodeIfPresent(Bool.self, forKey: .voiceEnabled) ?? d.voiceEnabled
        self.edgeTTSTimeoutSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .edgeTTSTimeoutSeconds) ?? d.edgeTTSTimeoutSeconds
        self.soundVolume = try c.decodeIfPresent(Float.self, forKey: .soundVolume) ?? d.soundVolume
        self.completionSoundPath = try c.decodeIfPresent(String.self, forKey: .completionSoundPath) ?? d.completionSoundPath
        self.alertSoundPath = try c.decodeIfPresent(String.self, forKey: .alertSoundPath) ?? d.alertSoundPath
        self.headpatSoundPath = try c.decodeIfPresent(String.self, forKey: .headpatSoundPath) ?? d.headpatSoundPath
        self.renderMode = (try? c.decodeIfPresent(RenderMode.self, forKey: .renderMode)) ?? d.renderMode
        self.selectedLive2DModel = try c.decodeIfPresent(String.self, forKey: .selectedLive2DModel)
        self.selectedVRMModel = try c.decodeIfPresent(String.self, forKey: .selectedVRMModel)
        self.vrmChibiHeadScaleEnabled = try c.decodeIfPresent(Bool.self, forKey: .vrmChibiHeadScaleEnabled) ?? d.vrmChibiHeadScaleEnabled
        self.vrmQualityMode = (try? c.decodeIfPresent(VRMQualityMode.self, forKey: .vrmQualityMode)) ?? d.vrmQualityMode
        self.vrmStudio = (try? c.decodeIfPresent(VRMStudioConfig.self, forKey: .vrmStudio)) ?? d.vrmStudio
        self.growthSelection = (try? c.decodeIfPresent(PetGrowthSelection.self, forKey: .growthSelection)) ?? d.growthSelection
        self.growthXP = max(0, try c.decodeIfPresent(Int.self, forKey: .growthXP) ?? d.growthXP)
        let decodedMaiden = max(1, try c.decodeIfPresent(Int.self, forKey: .maidenGrowthXPThreshold) ?? d.maidenGrowthXPThreshold)
        let decodedMature = max(decodedMaiden + 1, try c.decodeIfPresent(Int.self, forKey: .matureGrowthXPThreshold) ?? d.matureGrowthXPThreshold)
        self.maidenGrowthXPThreshold = decodedMaiden
        self.matureGrowthXPThreshold = decodedMature
        self.xpPerTaskCompletion = max(0, try c.decodeIfPresent(Int.self, forKey: .xpPerTaskCompletion) ?? d.xpPerTaskCompletion)
        self.xpPerHeadpat = max(0, try c.decodeIfPresent(Int.self, forKey: .xpPerHeadpat) ?? d.xpPerHeadpat)
        self.xpPerCompanionTick = max(0, try c.decodeIfPresent(Int.self, forKey: .xpPerCompanionTick) ?? d.xpPerCompanionTick)
        self.companionTickSeconds = max(30.0, try c.decodeIfPresent(TimeInterval.self, forKey: .companionTickSeconds) ?? d.companionTickSeconds)
        // 老版本保存的 176×192 紧凑画布自动平滑升级至 260×300 防裁边画布
        let decodedW = try c.decodeIfPresent(Double.self, forKey: .petWindowWidth) ?? d.petWindowWidth
        let decodedH = try c.decodeIfPresent(Double.self, forKey: .petWindowHeight) ?? d.petWindowHeight
        self.petWindowWidth = max(decodedW, 240)
        self.petWindowHeight = max(decodedH, 280)
        self.petHitRadius = try c.decodeIfPresent(Double.self, forKey: .petHitRadius) ?? d.petHitRadius
        self.screenEdgeMargin = try c.decodeIfPresent(Double.self, forKey: .screenEdgeMargin) ?? d.screenEdgeMargin
        self.edgeSnapThreshold = try c.decodeIfPresent(Double.self, forKey: .edgeSnapThreshold) ?? d.edgeSnapThreshold
        self.wanderEnabled = try c.decodeIfPresent(Bool.self, forKey: .wanderEnabled) ?? d.wanderEnabled
        self.wanderSpeedPointsPerSecond = try c.decodeIfPresent(Double.self, forKey: .wanderSpeedPointsPerSecond) ?? d.wanderSpeedPointsPerSecond
        self.sedentaryReminderEnabled = try c.decodeIfPresent(Bool.self, forKey: .sedentaryReminderEnabled) ?? d.sedentaryReminderEnabled
        self.sedentaryReminderIntervalSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .sedentaryReminderIntervalSeconds) ?? d.sedentaryReminderIntervalSeconds
        self.personaInjectionEnabled = try c.decodeIfPresent(Bool.self, forKey: .personaInjectionEnabled) ?? d.personaInjectionEnabled
        self.sessionStaleSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .sessionStaleSeconds) ?? d.sessionStaleSeconds
        self.windowSittingEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .windowSittingEnabled)) ?? d.windowSittingEnabled
        self.edgePeekingEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .edgePeekingEnabled)) ?? d.edgePeekingEnabled
        self.bongoCatTypingEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .bongoCatTypingEnabled)) ?? d.bongoCatTypingEnabled
        let decodedFocus = (try? c.decodeIfPresent(Int.self, forKey: .pomodoroFocusMinutes)) ?? d.pomodoroFocusMinutes
        let decodedBreak = (try? c.decodeIfPresent(Int.self, forKey: .pomodoroBreakMinutes)) ?? d.pomodoroBreakMinutes
        self.pomodoroFocusMinutes = max(1, min(120, decodedFocus))
        self.pomodoroBreakMinutes = max(1, min(60, decodedBreak))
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

/// 本地配置持久化存储（同步维护 Hook 读取的 persona_enabled 与 offline_fallback_enabled 极简开关文件）
public struct AppConfigStore: Sendable {
    public let fileURL: URL
    public let personaFlagURL: URL
    public let offlineFallbackFlagURL: URL

    public init(
        fileURL: URL = AppConfigStore.defaultURL,
        personaFlagURL: URL? = nil,
        offlineFallbackFlagURL: URL? = nil
    ) {
        self.fileURL = fileURL
        let dir = fileURL.deletingLastPathComponent()
        self.personaFlagURL = personaFlagURL ?? dir.appendingPathComponent("persona_enabled")
        self.offlineFallbackFlagURL = offlineFallbackFlagURL ?? dir.appendingPathComponent("offline_fallback_enabled")
    }

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GeminiNekoPet/config.json")
    }

    public func load() -> AppConfig {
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

    public func save(_ config: AppConfig) {
        let dir = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(config)
            try data.write(to: fileURL, options: .atomic)
            // 同步写入极简开关文件（1/0），供零依赖 Hook 毫秒级读取
            let flag = config.personaInjectionEnabled ? "1\n" : "0\n"
            try Data(flag.utf8).write(to: personaFlagURL, options: .atomic)
            let offlineActive = config.offlineFallbackSoundEnabled && config.soundMode != .muted
            let offlineFlag = offlineActive ? "1\n" : "0\n"
            try Data(offlineFlag.utf8).write(to: offlineFallbackFlagURL, options: .atomic)
        } catch {
            fputs("[AppConfigStore] 保存本地配置失败: \(error.localizedDescription)\n", stderr)
        }
    }
}
