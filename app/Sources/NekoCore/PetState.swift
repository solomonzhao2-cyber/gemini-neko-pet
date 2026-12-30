import Foundation

/// 展示层桌宠情绪状态
/// 聚合优先级严格固定为：apologizing > celebrating > coding > thinking > idle
public enum PetMood: String, Codable, Sendable, Equatable, Comparable {
    case idle
    case thinking
    case coding
    case celebrating
    case apologizing

    public var priority: Int {
        switch self {
        case .idle: return 0
        case .thinking: return 1
        case .coding: return 2
        case .celebrating: return 3
        case .apologizing: return 4
        }
    }

    public var displayName: String {
        switch self {
        case .idle: return "待机中"
        case .thinking: return "思考中"
        case .coding: return "干活中"
        case .celebrating: return "任务完成"
        case .apologizing: return "需要关注"
        }
    }

    public static func < (lhs: PetMood, rhs: PetMood) -> Bool {
        lhs.priority < rhs.priority
    }
}

/// 音频提示档位指令
public enum SoundCue: String, Sendable, Equatable {
    case completion
    case apology
    case attention
    case headpat
}

/// 预录角色语音触发键名
public enum VoicePhraseKey: String, Sendable, Equatable, CaseIterable {
    case stopOk = "stop_ok"
    case stopError = "stop_error"
    case approvalWait = "approval_wait"
    case headpat1 = "headpat_1"
    case headpat2 = "headpat_2"
    case sedentary = "sedentary"

    /// 映射到 5 种固定预录语音场合
    public var category: VoiceCategory {
        switch self {
        case .stopOk: return .done
        case .stopError: return .error
        case .approvalWait: return .ask
        case .headpat1, .headpat2: return .pat
        case .sedentary: return .sedentary
        }
    }
}

/// 内置预录语音的 5 种场合（每人共 10 句，轮着说）
public enum VoiceCategory: String, Sendable, Equatable, Hashable, CaseIterable {
    case done
    case ask
    case error
    case pat
    case sedentary

    /// 每个角色在该场合下的预录条数
    public var clipCount: Int {
        switch self {
        case .done: return 3
        case .ask: return 2
        case .error: return 2
        case .pat: return 2
        case .sedentary: return 1
        }
    }
}

/// 按「角色 + 场合」顺序轮播预录语音文件，避免连续重复同一句
public struct VoiceClipRotator: Sendable {
    private var cursors: [String: Int] = [:]

    public init() {}

    /// 返回相对于 voice/ 目录的路径，例如 "gemini/done_1.mp3"
    public mutating func nextRelativePath(for persona: PersonaVoice, phraseKey: VoicePhraseKey) -> String {
        nextRelativePath(for: persona, category: phraseKey.category)
    }

    public mutating func nextRelativePath(for persona: PersonaVoice, category: VoiceCategory) -> String {
        let folder = persona.voiceFolderName
        let count = max(1, category.clipCount)
        let bucket = "\(folder)/\(category.rawValue)"
        let current = cursors[bucket, default: 0]
        let index = (current % count) + 1
        cursors[bucket] = current &+ 1
        return "\(folder)/\(category.rawValue)_\(index).mp3"
    }
}

/// 单个挂起工具调用追踪（按 toolCallId 隔离，避免同一回合并行多工具互相覆盖）
public struct PendingToolCall: Sendable, Equatable {
    public let id: String
    public let name: String
    public var startedAt: Date
    public var alertFired: Bool
    /// 来源软件明确说了这一步要审批
    public var approvalRequested = false
    /// 是内部子智能体开的工具：主循环停下不代表它结束
    public var isInnerAgent = false

    public init(id: String, name: String, startedAt: Date, alertFired: Bool = false) {
        self.id = id
        self.name = name
        self.startedAt = startedAt
        self.alertFired = alertFired
    }
}

/// 单个 conversationId 对应的隔离状态机记录
public struct ConversationSessionState: Sendable, Equatable {
    public let conversationId: String
    public var mood: PetMood
    public var lastEventKind: PetEventKind
    public var lastUpdatedAt: Date
    public var lastDebouncedEventAt: Date?
    public var lastDebouncedToolCallId: String?
    public var project: String?
    /// 对话标题（来自来源软件，可能还没拿到）
    public var title: String?
    public var sourceApp: String?
    public var agent: AgentKind?
    public var toolName: String?
    public var statusMessage: String?
    /// 该会话尚未确认的未读提醒数（新回合 PreInvocation 开始时自动回收）
    public var unreadAlerts: Int
    /// 并行进行中的待审批追踪工具集合（按 toolCallId 索引）
    public var pendingTools: [String: PendingToolCall]
    /// 单调递增情绪代数（用于 CAS 安全自动回落，防止旧计时器覆盖新事件）
    public var moodGeneration: UInt64
    /// 本轮活跃工作开始时间（供小房间分级庆祝判断短任务/长任务）
    public var workStartedAt: Date?
    /// 主循环挂起等后台任务 / 子智能体唤醒中：此时超时回落不算本轮结束，计时要接着走
    public var awaitingBackground: Bool = false
    /// 最近一次未读提醒的气泡与时间（用于续跑撤回、看过即消）
    public var alertBubbleID: UUID?
    public var alertedAt: Date?
    /// 在等你拿主意的气泡：被别的气泡盖住后，还要再举起来
    public var heldBubble: BubbleMessage?
    /// 未读提醒属于哪一种（完成 / 出错 / 在等你）；情绪会自动回落，不能拿它反推
    public var alertPhase: ConversationPhase?
    /// 停下时还挂着后台命令，先不提醒；到点仍没动静才放行
    public var deferredStop: PetEvent?
    /// 已经提醒过「还没跑完」的后台命令，之后停下不再等它（多半是常驻服务）
    var reportedBackgroundIDs: Set<String> = []
    /// 当前提醒是在等你点允许：点完就能准确撤回
    var alertIsApproval = false

    public var hasPendingTools: Bool {
        !pendingTools.isEmpty
    }

    public init(
        conversationId: String,
        mood: PetMood,
        lastEventKind: PetEventKind,
        lastUpdatedAt: Date,
        lastDebouncedEventAt: Date? = nil,
        lastDebouncedToolCallId: String? = nil,
        project: String? = nil,
        sourceApp: String? = nil,
        toolName: String? = nil,
        statusMessage: String? = nil,
        unreadAlerts: Int = 0,
        pendingTools: [String: PendingToolCall] = [:],
        moodGeneration: UInt64 = 0,
        workStartedAt: Date? = nil
    ) {
        self.conversationId = conversationId
        self.mood = mood
        self.lastEventKind = lastEventKind
        self.lastUpdatedAt = lastUpdatedAt
        self.lastDebouncedEventAt = lastDebouncedEventAt
        self.lastDebouncedToolCallId = lastDebouncedToolCallId
        self.project = project
        self.sourceApp = sourceApp
        self.toolName = toolName
        self.statusMessage = statusMessage
        self.unreadAlerts = unreadAlerts
        self.pendingTools = pendingTools
        self.moodGeneration = moodGeneration
        self.workStartedAt = workStartedAt
    }
}

/// 独立气泡子 Panel 展示数据
public struct BubbleMessage: Sendable, Equatable, Identifiable {
    public let id: UUID
    public internal(set) var title: String
    public internal(set) var body: String
    public let mood: PetMood
    public let project: String?
    /// 触发该气泡的来源应用（用于点击气泡一键应用级切回 IDE）
    public let sourceApp: String?
    /// 来自哪个 AI 工具（决定名字标签与颜色）
    public let agent: AgentKind?
    public let createdAt: Date
    public let expiresAt: Date
    public let isAlert: Bool
    /// 来自哪个对话（点击时直达用）；久坐等桌宠自己的提醒为 nil
    public var conversationId: String?

    public init(
        id: UUID = UUID(),
        title: String,
        body: String,
        mood: PetMood,
        project: String? = nil,
        sourceApp: String? = nil,
        agent: AgentKind? = nil,
        createdAt: Date,
        expiresAt: Date,
        isAlert: Bool
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.mood = mood
        self.project = project
        self.sourceApp = sourceApp
        self.agent = agent
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.isAlert = isAlert
    }
}

/// 关键提醒环形历史条目（最多保留 20 条，供菜单栏「最近提醒」回看与一键切回来源应用）
public struct AlertHistoryItem: Sendable, Equatable, Identifiable {
    public let id: UUID
    public internal(set) var title: String
    public internal(set) var body: String
    public let mood: PetMood
    public let project: String?
    public let sourceApp: String?
    /// 来自哪个 AI 工具（决定名字标签与颜色）
    public let agent: AgentKind?
    public let createdAt: Date
    public private(set) var conversationId: String?

    public init(
        id: UUID = UUID(),
        title: String,
        body: String,
        mood: PetMood,
        project: String? = nil,
        sourceApp: String? = nil,
        agent: AgentKind? = nil,
        createdAt: Date
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.mood = mood
        self.project = project
        self.sourceApp = sourceApp
        self.agent = agent
        self.createdAt = createdAt
    }

    public init(from bubble: BubbleMessage) {
        self.id = bubble.id
        self.title = bubble.title
        self.body = bubble.body
        self.mood = bubble.mood
        self.project = bubble.project
        self.sourceApp = bubble.sourceApp
        self.agent = bubble.agent
        self.createdAt = bubble.createdAt
        self.conversationId = bubble.conversationId
    }
}

/// UI 渲染层只读快照
public struct PetSnapshot: Sendable, Equatable {
    public let mood: PetMood
    public let activity: PetActivity
    public let effectivePose: PetEffectivePose
    public let activeSessionCount: Int
    public let bubble: BubbleMessage?
    public let unreadCount: Int
    public let headpatCount: Int
    public let lastSourceApp: String?
    public let recentAlerts: [AlertHistoryItem]
    /// 哪些 AI 工具还有未读提醒（未读角标据此上色）
    public let unreadAgents: [AgentKind]
    /// 还没看的提醒（对应 recentAlerts 里的 id）
    public let unreadAlertIDs: Set<UUID>
    /// 每个对话一行：谁在跑、谁好了、谁在等你
    public let conversations: [ConversationSummary]
    /// 仅设置页试播「等你确认」时短暂为 true，用于驱动简洁模式等待立绘而不污染真实会话
    public let previewNeedsYou: Bool
    /// 仅设置页试播「打盹」时短暂为 true，用于驱动非 3D 模式打盹立绘
    public let previewSleepy: Bool
    public let lastUpdatedAt: Date

    public var hasUnreadAlert: Bool {
        unreadCount > 0
    }

    public init(
        mood: PetMood,
        activity: PetActivity = .none,
        effectivePose: PetEffectivePose? = nil,
        activeSessionCount: Int,
        bubble: BubbleMessage?,
        unreadCount: Int,
        headpatCount: Int = 0,
        lastSourceApp: String? = nil,
        recentAlerts: [AlertHistoryItem] = [],
        unreadAgents: [AgentKind] = [],
        unreadAlertIDs: Set<UUID> = [],
        conversations: [ConversationSummary] = [],
        previewNeedsYou: Bool = false,
        previewSleepy: Bool = false,
        lastUpdatedAt: Date
    ) {
        self.mood = mood
        self.activity = activity
        self.effectivePose = effectivePose ?? PetActivityMatrix.resolve(
            mood: mood,
            activity: activity,
            hasUnreadAlert: unreadCount > 0
        )
        self.activeSessionCount = activeSessionCount
        self.bubble = bubble
        self.unreadCount = unreadCount
        self.headpatCount = headpatCount
        self.lastSourceApp = lastSourceApp
        self.recentAlerts = recentAlerts
        self.unreadAgents = unreadAgents
        self.unreadAlertIDs = unreadAlertIDs
        self.conversations = conversations
        self.previewNeedsYou = previewNeedsYou
        self.previewSleepy = previewSleepy
        self.lastUpdatedAt = lastUpdatedAt
    }
}

/// 事件处理结果与副作用指令（UI/音频/语音层只按指令执行，不自行猜状态）
public struct EventEffect: Sendable, Equatable {
    public let debounced: Bool
    public let soundCue: SoundCue?
    public let voicePhraseKey: VoicePhraseKey?
    public let voiceText: String?
    public let bubble: BubbleMessage?
    public let snapshot: PetSnapshot

    public init(
        debounced: Bool,
        soundCue: SoundCue?,
        voicePhraseKey: VoicePhraseKey? = nil,
        voiceText: String? = nil,
        bubble: BubbleMessage?,
        snapshot: PetSnapshot
    ) {
        self.debounced = debounced
        self.soundCue = soundCue
        self.voicePhraseKey = voicePhraseKey
        self.voiceText = voiceText
        self.bubble = bubble
        self.snapshot = snapshot
    }
}
