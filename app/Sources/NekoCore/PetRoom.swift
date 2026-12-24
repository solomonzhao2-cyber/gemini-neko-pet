import Foundation

/// 治愈小房间独立窗口画幅档位（与透明桌宠 petScale 完全解耦，防看小说/写文档遮挡正文）
public enum RoomWindowSizePreset: String, Codable, Sendable, Equatable, CaseIterable {
    /// 迷你角窗：适合看小说、刷文档时塞到角落
    case compact
    /// 标准陪伴窗：默认日常写代码尺寸
    case standard
    /// 赏景大窗：专门赏房、看微表情与互动
    case large

    public var width: Double {
        switch self {
        case .compact: return 260.0
        case .standard: return 400.0
        case .large: return 540.0
        }
    }

    public var height: Double {
        switch self {
        case .compact: return 170.0
        case .standard: return 250.0
        case .large: return 338.0
        }
    }

    public var displayName: String {
        switch self {
        case .compact: return "迷你角窗"
        case .standard: return "标准陪伴"
        case .large: return "赏景大窗"
        }
    }

    public var shortLabel: String {
        switch self {
        case .compact: return "小"
        case .standard: return "中"
        case .large: return "大"
        }
    }

    public var next: RoomWindowSizePreset {
        switch self {
        case .compact: return .standard
        case .standard: return .large
        case .large: return .compact
        }
    }
}

/// 小房间贴边收纳抽屉的停靠外侧边
public enum RoomEdgeDockSide: String, Codable, Sendable, Equatable {
    case left
    case right
}

/// 桌宠 WebGL/追踪挂起原因集合（统一收口防全屏、老板键、遮挡与贴边收纳互相踩踏）
public enum PetSuspendReason: Hashable, Sendable {
    case systemPower
    case userOrFullscreenHidden
    case edgeDocked
    case windowOccluded
}

/// 小房间交互与阅读防遮挡纯函数状态机输入
public struct RoomPanelInteractionInput: Sendable, Equatable {
    public let interactionLocked: Bool
    public let readingDodgeEnabled: Bool
    public let optionKeyHeld: Bool
    public let isDraggingOrOrbiting: Bool
    public let isMouseButtonDown: Bool
    public let isMouseInsidePanel: Bool
    /// 指针在窗口底边工具条区域：避让开启时也要留住这一条，否则关掉它的按钮永远点不到
    public let isMouseInHudStrip: Bool
    public let isCurrentlyDodging: Bool
    public let mouseOutsideElapsedSec: TimeInterval
    public let baseOpacity: Double

    public init(
        interactionLocked: Bool,
        readingDodgeEnabled: Bool,
        optionKeyHeld: Bool,
        isDraggingOrOrbiting: Bool,
        isMouseButtonDown: Bool,
        isMouseInsidePanel: Bool,
        isMouseInHudStrip: Bool = false,
        isCurrentlyDodging: Bool,
        mouseOutsideElapsedSec: TimeInterval,
        baseOpacity: Double
    ) {
        self.interactionLocked = interactionLocked
        self.readingDodgeEnabled = readingDodgeEnabled
        self.optionKeyHeld = optionKeyHeld
        self.isDraggingOrOrbiting = isDraggingOrOrbiting
        self.isMouseButtonDown = isMouseButtonDown
        self.isMouseInsidePanel = isMouseInsidePanel
        self.isMouseInHudStrip = isMouseInHudStrip
        self.isCurrentlyDodging = isCurrentlyDodging
        self.mouseOutsideElapsedSec = mouseOutsideElapsedSec
        self.baseOpacity = baseOpacity
    }
}

/// 小房间交互与阅读防遮挡纯函数状态机输出
public struct RoomPanelInteractionOutput: Sendable, Equatable {
    public let ignoresMouseEvents: Bool
    public let isDodging: Bool
    public let showHud: Bool
    public let targetAlpha: Double

    public init(ignoresMouseEvents: Bool, isDodging: Bool, showHud: Bool, targetAlpha: Double) {
        self.ignoresMouseEvents = ignoresMouseEvents
        self.isDodging = isDodging
        self.showHud = showHud
        self.targetAlpha = targetAlpha
    }
}

/// 统一裁决小房间穿透、阅读淡出与 HUD 显隐（消除多写入方每帧打架与 Option 破穿 5pt 断链）
public enum RoomPanelInteractionEvaluator {
    public static let dodgeAlpha: Double = 0.14
    public static let dodgeLeaveHysteresisSec: TimeInterval = 0.18
    public static let hudStripHeight: Double = 46

    public static func evaluate(_ input: RoomPanelInteractionInput) -> RoomPanelInteractionOutput {
        let clampedBase = PetPositionGeometry.clampOpacity(input.baseOpacity)
        let locked = input.interactionLocked && !input.optionKeyHeld
        let inHudStrip = input.isMouseInsidePanel && input.isMouseInHudStrip

        // 正在拖拽/旋转，或指针位于面板内且鼠标键已按下：锁定交互会话防松开 Option 断拖
        if input.isDraggingOrOrbiting || (input.isMouseButtonDown && !input.isCurrentlyDodging && input.isMouseInsidePanel) {
            return RoomPanelInteractionOutput(
                ignoresMouseEvents: false,
                isDodging: false,
                showHud: input.isMouseInsidePanel && !input.isDraggingOrOrbiting && (!locked || inHudStrip),
                targetAlpha: clampedBase
            )
        }

        // 全局穿透锁定（非 Option 破穿）。WHY-NOT: 底边工具条不能一起锁，否则「恢复正常显示」点不到，看着像死机
        if locked && !inHudStrip {
            return RoomPanelInteractionOutput(
                ignoresMouseEvents: true,
                isDodging: false,
                showHud: false,
                targetAlpha: clampedBase
            )
        }

        // 阅读防遮挡模式（光标移入自动淡出并鼠标穿透，带 0.18s 离开滞回防边缘闪烁；按住 Option 临时破穿恢复交互）
        if input.readingDodgeEnabled && !input.optionKeyHeld && !inHudStrip {
            let dodgeActive = input.isMouseInsidePanel
                || (input.isCurrentlyDodging && input.mouseOutsideElapsedSec < dodgeLeaveHysteresisSec)
            if dodgeActive {
                return RoomPanelInteractionOutput(
                    ignoresMouseEvents: true,
                    isDodging: true,
                    showHud: false,
                    targetAlpha: min(clampedBase, dodgeAlpha)
                )
            }
            return RoomPanelInteractionOutput(
                ignoresMouseEvents: true,
                isDodging: false,
                showHud: false,
                targetAlpha: clampedBase
            )
        }

        // 常规小房间（或按住 Option 破穿、避让时移到底边工具条）：鼠标在窗内整窗响应并显示 HUD
        return RoomPanelInteractionOutput(
            ignoresMouseEvents: !input.isMouseInsidePanel,
            isDodging: false,
            showHud: input.isMouseInsidePanel,
            targetAlpha: clampedBase
        )
    }
}

/// 纯几何外侧屏边检测（用于多显示器安全贴边收纳，绝不在双屏内侧拼接边误触发）
public struct ScreenRect2D: Sendable, Equatable {
    public let minX: Double
    public let minY: Double
    public let width: Double
    public let height: Double

    public var maxX: Double { minX + width }
    public var maxY: Double { minY + height }
    public var midX: Double { minX + width * 0.5 }
    public var midY: Double { minY + height * 0.5 }

    public init(minX: Double, minY: Double, width: Double, height: Double) {
        self.minX = minX
        self.minY = minY
        self.width = width
        self.height = height
    }
}

public enum RoomOuterEdgeHelper {
    /// 当窗口主动拖出当前屏幕外侧边 >= pushOutThreshold（默认 28pt）且该侧无相邻显示器时返回可收纳侧
    public static func detectOuterDockSide(
        windowFrame: ScreenRect2D,
        currentScreenFrame: ScreenRect2D,
        allScreenFrames: [ScreenRect2D],
        pushOutThreshold: Double = 28.0
    ) -> RoomEdgeDockSide? {
        let hasLeftNeighbor = hasAdjacentScreen(to: currentScreenFrame, side: .left, allScreenFrames: allScreenFrames)
        let hasRightNeighbor = hasAdjacentScreen(to: currentScreenFrame, side: .right, allScreenFrames: allScreenFrames)

        let pushedLeft = currentScreenFrame.minX - windowFrame.minX
        let pushedRight = windowFrame.maxX - currentScreenFrame.maxX

        if !hasLeftNeighbor && pushedLeft >= pushOutThreshold {
            return .left
        }
        if !hasRightNeighbor && pushedRight >= pushOutThreshold {
            return .right
        }
        return nil
    }

    /// 供「点击 HUD 一键收纳」挑选最靠近的可用外侧屏边（无相邻显示器优先）
    public static func preferredOuterSide(
        windowFrame: ScreenRect2D,
        currentScreenFrame: ScreenRect2D,
        allScreenFrames: [ScreenRect2D]
    ) -> RoomEdgeDockSide {
        let hasLeftNeighbor = hasAdjacentScreen(to: currentScreenFrame, side: .left, allScreenFrames: allScreenFrames)
        let hasRightNeighbor = hasAdjacentScreen(to: currentScreenFrame, side: .right, allScreenFrames: allScreenFrames)
        let distLeft = abs(windowFrame.midX - currentScreenFrame.minX)
        let distRight = abs(currentScreenFrame.maxX - windowFrame.midX)

        if !hasLeftNeighbor && !hasRightNeighbor {
            return distLeft < distRight ? .left : .right
        }
        if !hasRightNeighbor {
            return .right
        }
        if !hasLeftNeighbor {
            return .left
        }
        return distLeft < distRight ? .left : .right
    }

    public static func hasAdjacentScreen(
        to screen: ScreenRect2D,
        side: RoomEdgeDockSide,
        allScreenFrames: [ScreenRect2D]
    ) -> Bool {
        for other in allScreenFrames {
            if other == screen { continue }
            let verticalOverlap = min(screen.maxY, other.maxY) - max(screen.minY, other.minY)
            guard verticalOverlap > 16.0 else { continue }
            switch side {
            case .left:
                if abs(other.maxX - screen.minX) <= 8.0 {
                    return true
                }
            case .right:
                if abs(other.minX - screen.maxX) <= 8.0 {
                    return true
                }
            }
        }
        return false
    }
}

/// 小房间当前所在场景（P8 好感度 Lv.3 / intimacy >= 100 解锁第二间专属卧室）
public enum RoomSceneKind: String, Codable, Sendable, Equatable, CaseIterable {
    case livingRoom = "living_room"
    case bedroom = "bedroom"

    public var displayName: String {
        switch self {
        case .livingRoom: return "温馨客厅"
        case .bedroom: return "专属卧室"
        }
    }

    public var shortLabel: String {
        switch self {
        case .livingRoom: return "客厅"
        case .bedroom: return "卧室"
        }
    }

    public var toggled: RoomSceneKind {
        self == .livingRoom ? .bedroom : .livingRoom
    }
}

/// 桌宠展示形态模式（双模式硬互斥，支持设置与快捷面板一键无损切换）
public enum PetDisplayMode: String, Codable, Sendable, Equatable, CaseIterable {
    /// 治愈微缩 3D 书房小房间模式（默认主推：零窗口穿帮、固定家具、主播机位、室内自由走动）
    case cozyRoom = "cozy_room"
    /// 经典透明悬浮桌宠模式（透明无边框，支持桌面散步、逗猫棒、毛线球与窗沿坐姿）
    case desktopFloat = "desktop_float"

    public var displayName: String {
        switch self {
        case .cozyRoom: return "星辰小房间（推荐）"
        case .desktopFloat: return "透明桌面桌宠"
        }
    }

    public var shortLabel: String {
        switch self {
        case .cozyRoom: return "小房间"
        case .desktopFloat: return "透明桌宠"
        }
    }
}

/// 小房间窗外天气与时段氛围
public enum RoomWeatherMode: String, Codable, Sendable, Equatable, CaseIterable {
    case auto
    case day
    case sunset
    case night
    case rainyNight = "rainy_night"

    public var displayName: String {
        switch self {
        case .auto: return "自动时段"
        case .day: return "午后晴空"
        case .sunset: return "橘子晚霞"
        case .night: return "治愈星夜"
        case .rainyNight: return "滴答雨夜"
        }
    }

    public var next: RoomWeatherMode {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .auto }
        return all[(idx + 1) % all.count]
    }

    /// 将 `.auto` 按本地小时解析为具体渲染天气（06-16 晴空 / 16-19 晚霞 / 19-06 星夜）
    public func resolved(forHour hour: Int) -> RoomWeatherMode {
        guard self == .auto else { return self }
        if hour >= 6 && hour < 16 {
            return .day
        } else if hour >= 16 && hour < 19 {
            return .sunset
        } else {
            return .night
        }
    }
}

/// 小房间导演镜头机位预设
public enum RoomCameraPreset: String, Codable, Sendable, Equatable, CaseIterable {
    /// 默认：中景柔跟导演相机（人物占画高 55%~65%，清晰展现 57 维面部微表情）
    case smartFollow = "smart_follow"
    /// 全景微缩书房
    case overview
    /// 主播机位书桌近景
    case deskClose = "desk_close"
    /// 飘窗猫耳沙发近景
    case sofaClose = "sofa_close"

    public var displayName: String {
        switch self {
        case .smartFollow: return "柔跟中景"
        case .overview: return "全景小窝"
        case .deskClose: return "书桌近景"
        case .sofaClose: return "沙发近景"
        }
    }

    public var next: RoomCameraPreset {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .smartFollow }
        return all[(idx + 1) % all.count]
    }
}

/// 小房间四大精确功能锚点（家具侧拆 ApproachPoint + StandPoint + SeatPoint，杜绝穿椅背与穿茶几）
public enum RoomAnchor: String, Codable, Sendable, Equatable, CaseIterable {
    case desk
    case sofa
    case window
    case rug

    public var isSeatedAnchor: Bool {
        self == .desk || self == .sofa
    }
}

/// 室内猫娘行为剧本状态
public enum RoomActivityKind: String, Codable, Sendable, Equatable, CaseIterable {
    case deskCoding = "desk_coding"
    case deskThinking = "desk_thinking"
    case sofaSit = "sofa_sit"
    case sofaNap = "sofa_nap"
    case windowGaze = "window_gaze"
    case rugStretch = "rug_stretch"
    case rugIdle = "rug_idle"
    /// P8.2 专属卧室：对着猫耳梳妆镜偏头理发臭美
    case bedroomMirror = "bedroom_mirror"
    case celebrating
    case apologizing

    public var targetAnchor: RoomAnchor {
        switch self {
        case .deskCoding, .deskThinking, .bedroomMirror:
            return .desk
        case .sofaSit, .sofaNap:
            return .sofa
        case .windowGaze:
            return .window
        case .rugStretch, .rugIdle, .celebrating, .apologizing:
            return .rug
        }
    }
}

/// Native → JS 唯一权威幂等快照（含单调递增 seq、绝对时间戳与进出座权威分段时长，彻底消灭停帧/重载死锁与穿凳）
public struct RoomSnapshot: Codable, Sendable, Equatable {
    public let seq: Int
    public let anchor: RoomAnchor
    public let fromAnchor: RoomAnchor
    public let activity: RoomActivityKind
    public let startedAtUnixMs: Int64
    /// 整段迁徙总时长（sitExit + 纯步行 + sitEnter），与 Native oneShotUntil 严格一致
    public let walkDurationSec: Double
    /// 离座站起过渡时长（秒，起点非坐姿锚点为 0）
    public let sitExitDurationSec: Double
    /// 抵达侧方站位后入座过渡时长（秒，终点非坐姿锚点为 0）
    public let sitEnterDurationSec: Double
    public let weather: RoomWeatherMode
    public let resolvedWeather: RoomWeatherMode
    public let cameraPreset: RoomCameraPreset
    public let lampOn: Bool
    /// 分级庆祝：短任务在当前位置微笑点头致意，长任务才起身欢呼
    public let celebrateInPlace: Bool
    /// P8 当前所在房间场景（客厅 / 专属卧室）
    public let roomScene: RoomSceneKind
    /// P8 专属卧室是否已由好感度解锁（Lv.3 / intimacy >= 100）
    public let bedroomUnlocked: Bool

    public init(
        seq: Int,
        anchor: RoomAnchor,
        fromAnchor: RoomAnchor,
        activity: RoomActivityKind,
        startedAtUnixMs: Int64,
        walkDurationSec: Double,
        sitExitDurationSec: Double = 0.0,
        sitEnterDurationSec: Double = 0.0,
        weather: RoomWeatherMode,
        resolvedWeather: RoomWeatherMode,
        cameraPreset: RoomCameraPreset,
        lampOn: Bool,
        celebrateInPlace: Bool,
        roomScene: RoomSceneKind = .livingRoom,
        bedroomUnlocked: Bool = false
    ) {
        self.seq = seq
        self.anchor = anchor
        self.fromAnchor = fromAnchor
        self.activity = activity
        self.startedAtUnixMs = startedAtUnixMs
        self.walkDurationSec = walkDurationSec
        self.sitExitDurationSec = sitExitDurationSec
        self.sitEnterDurationSec = sitEnterDurationSec
        self.weather = weather
        self.resolvedWeather = resolvedWeather
        self.cameraPreset = cameraPreset
        self.lampOn = lampOn
        self.celebrateInPlace = celebrateInPlace
        self.roomScene = roomScene
        self.bedroomUnlocked = bedroomUnlocked
    }

    public func toBridgeJSONString() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }
}

/// 治愈小房间权威生活导演（纯值类型，100% 无头可单测）：
/// 1) 活跃工作态（thinking / coding / 番茄专注）驱动前往主播机位书桌干活，离开工作态带 2.5s 迟滞防工具间隙鬼畜起身；
/// 2) 庆祝与报错作为一次性消费事件，按任务时长分级（<60s 原位点头微笑，>=60s 欢呼），不被 mood 自动回落截断；
/// 3) 空闲时按自然生活节奏在「沙发坐晃腿 → 沙发打盹 → 地毯伸懒腰 → 飘窗看景 → 地毯自由微动」间自主切换；
/// 4) 任何状态变更只产出带 seq 的幂等 RoomSnapshot，零高频 IPC，停帧恢复或重载直接按时间戳就位。
public struct PetRoomDirector: Sendable {
    /// 离开工作态的迟滞时间（秒），防止工具调用间隙短暂 idle 引发“坐下→站起→坐下”抖动
    public static let workExitHysteresisSeconds: TimeInterval = 2.5
    /// 判定“长任务”从而起身欢呼的持续时长阈值（秒）
    public static let longTaskCelebrationThreshold: TimeInterval = 60.0
    /// 单次欢呼/关切事件演出保持时长（秒）
    public static let oneShotEventHoldSeconds: TimeInterval = 3.8
    /// 地毯伸懒腰保持时长（秒）
    public static let stretchHoldSeconds: TimeInterval = 3.4
    /// 卧室里从睡着到起床、换回衣服所需时间（秒），与前端 vrm_bedroom_sleep.js 的起床各步总长对应
    public static let bedWakeSeconds: TimeInterval = 1.2
    /// 卧室躺床睡觉至少持续多久才自主换活动（秒）；含换睡衣过场，太短会不停换衣服
    public static let bedSleepHoldSeconds: TimeInterval = 150.0
    /// 进卧室所需好感度。测试版设为 0，一开始就能进；以后想恢复门槛改这一个数（原来是 100，对应亲密 Lv.3）
    public static let bedroomUnlockIntimacy: Int = 0

    public static func isBedroomUnlocked(intimacy: Int) -> Bool {
        intimacy >= bedroomUnlockIntimacy
    }

    /// P8.2 卧室床边分时段治愈问候（早安 / 午后小憩 / 晚安哄睡）
    public static func bedtimeGreeting(forHour hour: Int) -> (title: String, body: String) {
        let h = ((hour % 24) + 24) % 24
        if h >= 5 && h < 11 {
            return ("早安赖床时间 ☀️", "再让我窝在星空被窝里伸个小懒腰喵，马上精神满满陪你写代码～")
        }
        if h >= 11 && h < 18 {
            return ("午后床边小憩 ☁️", "阳光晒得被子暖烘烘的，闭上眼睛眯一会儿再继续冲刺吧喵～")
        }
        return ("星夜晚安哄睡 🌙", "辛苦了一整天啦，夜灯亮着呢，陪我在星空床边安安心心休息吧，晚安喵～")
    }

    public private(set) var seq: Int = 1
    public private(set) var currentAnchor: RoomAnchor = .sofa
    public private(set) var fromAnchor: RoomAnchor = .sofa
    public private(set) var currentActivity: RoomActivityKind = .sofaSit
    public private(set) var startedAt: Date
    public private(set) var walkDurationSec: Double = 0.0
    public private(set) var sitExitDurationSec: Double = 0.0
    public private(set) var sitEnterDurationSec: Double = 0.0
    public private(set) var weather: RoomWeatherMode
    public private(set) var cameraPreset: RoomCameraPreset
    public private(set) var lampOn: Bool
    public private(set) var celebrateInPlace: Bool = false
    public private(set) var roomScene: RoomSceneKind = .livingRoom
    public private(set) var bedroomUnlocked: Bool = false

    private var isWorkLatched: Bool = false
    /// AI 干活时用户又亲自安排她去别处：听用户的，这一轮活干完之前不再拉回书桌
    private var isPlacedByUser: Bool = false
    private var workIdlePendingSince: Date?
    private var activeWorkMood: PetMood = .idle
    private var oneShotUntil: Date = .distantPast
    private var nextAutoDecisionIn: TimeInterval = 14.0
    private var activityElapsed: TimeInterval = 0.0
    private var lastAutoHour: Int = -1

    public init(
        weather: RoomWeatherMode = .auto,
        cameraPreset: RoomCameraPreset = .smartFollow,
        lampOn: Bool = true,
        roomScene: RoomSceneKind = .livingRoom,
        bedroomUnlocked: Bool = false,
        now: Date = Date()
    ) {
        self.weather = weather
        self.cameraPreset = cameraPreset
        self.lampOn = lampOn
        self.bedroomUnlocked = bedroomUnlocked
        self.roomScene = bedroomUnlocked ? roomScene : .livingRoom
        self.startedAt = now
        self.lastAutoHour = Calendar.current.component(.hour, from: now)
    }

    public func currentSnapshot(now: Date = Date()) -> RoomSnapshot {
        let hour = Calendar.current.component(.hour, from: now)
        return RoomSnapshot(
            seq: seq,
            anchor: currentAnchor,
            fromAnchor: fromAnchor,
            activity: currentActivity,
            startedAtUnixMs: Int64(startedAt.timeIntervalSince1970 * 1000.0),
            walkDurationSec: walkDurationSec,
            sitExitDurationSec: sitExitDurationSec,
            sitEnterDurationSec: sitEnterDurationSec,
            weather: weather,
            resolvedWeather: weather.resolved(forHour: hour),
            cameraPreset: cameraPreset,
            lampOn: lampOn,
            celebrateInPlace: celebrateInPlace,
            roomScene: roomScene,
            bedroomUnlocked: bedroomUnlocked
        )
    }

    /// 同步专属卧室好感度解锁状态（若回退未解锁且当前在卧室则自动回退客厅）
    @discardableResult
    public mutating func setBedroomUnlocked(_ unlocked: Bool, now: Date = Date()) -> Bool {
        var changed = false
        if bedroomUnlocked != unlocked {
            bedroomUnlocked = unlocked
            changed = true
        }
        if !unlocked && roomScene == .bedroom {
            roomScene = .livingRoom
            currentAnchor = .sofa
            fromAnchor = .sofa
            currentActivity = .sofaSit
            startedAt = now
            walkDurationSec = 0.0
            sitExitDurationSec = 0.0
            sitEnterDurationSec = 0.0
            celebrateInPlace = false
            oneShotUntil = .distantPast
            activityElapsed = 0.0
            nextAutoDecisionIn = 18.0
            changed = true
        }
        if changed {
            seq += 1
        }
        return changed
    }

    /// 切换房间场景（客厅 ↔ 专属卧室）；未解锁时拒绝切入卧室并返回 false
    @discardableResult
    public mutating func setRoomScene(_ scene: RoomSceneKind, now: Date = Date()) -> Bool {
        if scene == .bedroom && !bedroomUnlocked {
            return false
        }
        guard roomScene != scene else { return false }
        roomScene = scene
        // 切房瞬间直接就位于新房间的核心舒适锚点（客厅沙发 / 卧室星空床边），杜绝跨房穿墙步行
        currentAnchor = .sofa
        fromAnchor = .sofa
        currentActivity = .sofaSit
        startedAt = now
        walkDurationSec = 0.0
        sitExitDurationSec = 0.0
        sitEnterDurationSec = 0.0
        celebrateInPlace = false
        oneShotUntil = .distantPast
        activityElapsed = 0.0
        nextAutoDecisionIn = 18.0
        seq += 1
        return true
    }

    public static func estimatedSitExitSeconds(from a: RoomAnchor, to b: RoomAnchor) -> Double {
        (a != b && a.isSeatedAnchor) ? 0.50 : 0.0
    }

    public static func estimatedSitEnterSeconds(from a: RoomAnchor, to b: RoomAnchor) -> Double {
        (a != b && b.isSeatedAnchor) ? 0.55 : 0.0
    }

    /// 估算两锚点之间整段迁徙的权威耗时（含离座起身 + 扩容客厅折线步行 + 侧向入座）
    public static func estimatedWalkSeconds(from a: RoomAnchor, to b: RoomAnchor) -> Double {
        if a == b { return 0.0 }
        let pureWalk: Double
        switch (a, b) {
        case (.desk, .sofa), (.sofa, .desk):
            pureWalk = 2.65
        case (.desk, .window), (.window, .desk):
            pureWalk = 2.25
        case (.sofa, .window), (.window, .sofa):
            pureWalk = 1.95
        default:
            pureWalk = 1.75
        }
        return pureWalk + estimatedSitExitSeconds(from: a, to: b) + estimatedSitEnterSeconds(from: a, to: b)
    }

    /// 同步工作状态（多会话活跃工作布尔量 + 2.5s 离开迟滞）
    @discardableResult
    public mutating func syncWorkSignal(
        isActivelyWorking: Bool,
        workMood: PetMood,
        isPomodoroFocusing: Bool,
        now: Date = Date()
    ) -> Bool {
        let wantWork = isActivelyWorking || isPomodoroFocusing
        if wantWork {
            workIdlePendingSince = nil
            let desiredActivity: RoomActivityKind = (workMood == .thinking && !isPomodoroFocusing) ? .deskThinking : .deskCoding
            activeWorkMood = workMood
            if !isWorkLatched {
                isWorkLatched = true
                isPlacedByUser = false
                // 正在播短时庆祝且还没结束时，工作到来立即平滑赴桌
                oneShotUntil = .distantPast
                transition(to: desiredActivity, anchor: .desk, inPlace: false, now: now)
                return true
            }
            if currentActivity != desiredActivity && now >= oneShotUntil && !isPlacedByUser {
                // WHY-NOT: 不能固定当作原地换动作，她人不在书桌时会瞬移过去
                transition(to: desiredActivity, anchor: .desk, inPlace: currentAnchor == .desk, now: now)
                return true
            }
            return false
        }

        // 不再处于活跃工作：先启动 2.5s 迟滞计时，避免工具调用间隙反复站起坐下
        if isWorkLatched {
            if let pending = workIdlePendingSince {
                if now.timeIntervalSince(pending) >= Self.workExitHysteresisSeconds {
                    isWorkLatched = false
                    workIdlePendingSince = nil
                    activeWorkMood = .idle
                    if now >= oneShotUntil && (currentActivity == .deskCoding || currentActivity == .deskThinking) {
                        // 结束工作后保持一小会余裕再去休闲，不立刻弹跳
                        nextAutoDecisionIn = 5.5
                    }
                }
            } else {
                workIdlePendingSince = now
            }
        }
        return false
    }

    /// 一次性消费任务完成庆祝事件（分级：短任务原位微笑点头，长任务赴地毯欢呼）
    @discardableResult
    public mutating func triggerCelebration(taskDurationSeconds: TimeInterval, now: Date = Date()) -> Bool {
        let inPlace = taskDurationSeconds < Self.longTaskCelebrationThreshold
        let targetAnchor: RoomAnchor = inPlace ? currentAnchor : .rug
        oneShotUntil = now.addingTimeInterval(pendingWakeSeconds + Self.oneShotEventHoldSeconds + (inPlace ? 0.0 : Self.estimatedWalkSeconds(from: currentAnchor, to: targetAnchor)))
        transition(to: .celebrating, anchor: targetAnchor, inPlace: inPlace, now: now)
        return true
    }

    /// 一次性消费任务异常关切事件
    @discardableResult
    public mutating func triggerApology(now: Date = Date()) -> Bool {
        oneShotUntil = now.addingTimeInterval(pendingWakeSeconds + Self.oneShotEventHoldSeconds)
        transition(to: .apologizing, anchor: currentAnchor, inPlace: true, now: now)
        return true
    }

    // MARK: - 用户显式指令（HUD / 家具直接点击 / 右键菜单）

    @discardableResult
    public mutating func commandGoToDesk(now: Date = Date()) -> Bool {
        isPlacedByUser = false
        oneShotUntil = .distantPast
        nextAutoDecisionIn = 24.0
        transition(to: .deskCoding, anchor: .desk, inPlace: currentAnchor == .desk, now: now)
        return true
    }

    @discardableResult
    public mutating func commandSitSofa(now: Date = Date()) -> Bool {
        isPlacedByUser = true
        oneShotUntil = .distantPast
        nextAutoDecisionIn = 22.0
        transition(to: .sofaSit, anchor: .sofa, inPlace: currentAnchor == .sofa, now: now)
        return true
    }

    @discardableResult
    public mutating func commandNapSofa(now: Date = Date()) -> Bool {
        isPlacedByUser = true
        oneShotUntil = .distantPast
        nextAutoDecisionIn = roomScene == .bedroom ? Self.bedSleepHoldSeconds : 28.0
        transition(to: .sofaNap, anchor: .sofa, inPlace: currentAnchor == .sofa, now: now)
        return true
    }

    /// P8.2 卧室专属：唤猫娘去猫耳梳妆镜前照镜子臭美（客厅安全拒绝）
    @discardableResult
    public mutating func commandBedroomMirror(now: Date = Date()) -> Bool {
        guard roomScene == .bedroom else { return false }
        isPlacedByUser = true
        oneShotUntil = .distantPast
        nextAutoDecisionIn = 18.0
        transition(to: .bedroomMirror, anchor: .desk, inPlace: currentAnchor == .desk, now: now)
        return true
    }

    @discardableResult
    public mutating func commandLookWindow(now: Date = Date()) -> Bool {
        isPlacedByUser = true
        oneShotUntil = .distantPast
        nextAutoDecisionIn = 18.0
        transition(to: .windowGaze, anchor: .window, inPlace: currentAnchor == .window, now: now)
        return true
    }

    @discardableResult
    public mutating func commandStretch(now: Date = Date()) -> Bool {
        isPlacedByUser = true
        let walk = Self.estimatedWalkSeconds(from: currentAnchor, to: .rug)
        oneShotUntil = now.addingTimeInterval(pendingWakeSeconds + walk + Self.stretchHoldSeconds)
        nextAutoDecisionIn = 14.0
        transition(to: .rugStretch, anchor: .rug, inPlace: currentAnchor == .rug, now: now)
        return true
    }

    @discardableResult
    public mutating func wakeFromNapIfNeeded(now: Date = Date()) -> Bool {
        guard currentActivity == .sofaNap else { return false }
        nextAutoDecisionIn = 16.0
        transition(to: .sofaSit, anchor: .sofa, inPlace: true, now: now)
        return true
    }

    @discardableResult
    public mutating func toggleLamp() -> Bool {
        lampOn.toggle()
        seq += 1
        return true
    }

    @discardableResult
    public mutating func setLampOn(_ on: Bool) -> Bool {
        guard lampOn != on else { return false }
        lampOn = on
        seq += 1
        return true
    }

    @discardableResult
    public mutating func setWeather(_ next: RoomWeatherMode, now: Date = Date()) -> Bool {
        guard weather != next else { return false }
        weather = next
        lastAutoHour = Calendar.current.component(.hour, from: now)
        seq += 1
        return true
    }

    @discardableResult
    public mutating func cycleWeather(now: Date = Date()) -> Bool {
        setWeather(weather.next, now: now)
    }

    @discardableResult
    public mutating func setCameraPreset(_ preset: RoomCameraPreset) -> Bool {
        guard cameraPreset != preset else { return false }
        cameraPreset = preset
        seq += 1
        return true
    }

    /// 1Hz~2Hz 定时步进推进室内自主生活剧本、自动时段变更与单次演出回收（返回 true 表示快照已更新）
    @discardableResult
    public mutating func step(
        dt: TimeInterval,
        autonomyEnabled: Bool,
        frequencyScale: Double = 1.0,
        now: Date = Date(),
        randomRoll: Double = 0.5
    ) -> Bool {
        let clampedDt = max(0.0, min(5.0, dt))
        var changed = false

        // 1. 自动时段随真实系统小时切换（每小时检查一次）
        if weather == .auto {
            let hour = Calendar.current.component(.hour, from: now)
            if hour != lastAutoHour {
                let prevResolved = weather.resolved(forHour: lastAutoHour)
                let nextResolved = weather.resolved(forHour: hour)
                lastAutoHour = hour
                if prevResolved != nextResolved {
                    seq += 1
                    changed = true
                }
            }
        }

        // 2. 处理工作态离开迟滞到期
        if isWorkLatched, let pending = workIdlePendingSince,
           now.timeIntervalSince(pending) >= Self.workExitHysteresisSeconds {
            isWorkLatched = false
            workIdlePendingSince = nil
            activeWorkMood = .idle
            nextAutoDecisionIn = min(nextAutoDecisionIn, 5.0)
        }

        // 3. 一次性演出（庆祝/报错/地毯伸懒腰）到期后自然衔接下一日常态
        if oneShotUntil > .distantPast && now >= oneShotUntil {
            oneShotUntil = .distantPast
            if isWorkLatched && !isPlacedByUser {
                let workAct: RoomActivityKind = (activeWorkMood == .thinking) ? .deskThinking : .deskCoding
                transition(to: workAct, anchor: .desk, inPlace: currentAnchor == .desk, now: now)
            } else if currentActivity == .rugStretch {
                transition(to: .rugIdle, anchor: .rug, inPlace: true, now: now)
                nextAutoDecisionIn = 10.0
            } else if currentAnchor == .sofa {
                transition(to: .sofaSit, anchor: .sofa, inPlace: true, now: now)
                nextAutoDecisionIn = 16.0
            } else if currentAnchor == .desk {
                transition(to: .sofaSit, anchor: .sofa, inPlace: false, now: now)
                nextAutoDecisionIn = 18.0
            } else {
                transition(to: .rugIdle, anchor: .rug, inPlace: true, now: now)
                nextAutoDecisionIn = 12.0
            }
            return true
        }

        // 工作态或一次性演出期间不触发自主换点
        if (isWorkLatched && !isPlacedByUser) || oneShotUntil > now {
            return changed
        }

        activityElapsed += clampedDt
        guard autonomyEnabled else { return changed }

        let safeScale = max(0.4, min(1.8, frequencyScale))
        nextAutoDecisionIn -= clampedDt * safeScale
        guard nextAutoDecisionIn <= 0.0 else { return changed }

        let r = max(0.0, min(0.9999, randomRoll))
        switch currentActivity {
        case .sofaSit:
            if roomScene == .bedroom {
                // 卧室专属自主节奏：床边小憩 / 照猫耳梳妆镜 / 窗边赏星夜
                if r < 0.44 {
                    transition(to: .sofaNap, anchor: .sofa, inPlace: true, now: now)
                    nextAutoDecisionIn = Self.bedSleepHoldSeconds
                } else if r < 0.78 {
                    transition(to: .bedroomMirror, anchor: .desk, inPlace: false, now: now)
                    nextAutoDecisionIn = 18.0
                } else {
                    transition(to: .windowGaze, anchor: .window, inPlace: false, now: now)
                    nextAutoDecisionIn = 18.0
                }
            } else if r < 0.42 {
                transition(to: .sofaNap, anchor: .sofa, inPlace: true, now: now)
                nextAutoDecisionIn = 26.0
            } else if r < 0.72 {
                let walk = Self.estimatedWalkSeconds(from: .sofa, to: .rug)
                oneShotUntil = now.addingTimeInterval(walk + Self.stretchHoldSeconds)
                transition(to: .rugStretch, anchor: .rug, inPlace: false, now: now)
                nextAutoDecisionIn = 15.0
            } else {
                transition(to: .windowGaze, anchor: .window, inPlace: false, now: now)
                nextAutoDecisionIn = 18.0
            }
            return true

        case .bedroomMirror:
            if r < 0.58 {
                transition(to: .sofaSit, anchor: .sofa, inPlace: false, now: now)
                nextAutoDecisionIn = 22.0
            } else {
                transition(to: .windowGaze, anchor: .window, inPlace: false, now: now)
                nextAutoDecisionIn = 18.0
            }
            return true

        case .sofaNap:
            if r < 0.55 {
                transition(to: .sofaSit, anchor: .sofa, inPlace: true, now: now)
                nextAutoDecisionIn = 16.0
            } else {
                let walk = Self.estimatedWalkSeconds(from: .sofa, to: .rug)
                oneShotUntil = now.addingTimeInterval(pendingWakeSeconds + walk + Self.stretchHoldSeconds)
                transition(to: .rugStretch, anchor: .rug, inPlace: false, now: now)
                nextAutoDecisionIn = 15.0
            }
            return true

        case .windowGaze:
            if r < 0.55 {
                transition(to: .sofaSit, anchor: .sofa, inPlace: false, now: now)
                nextAutoDecisionIn = 22.0
            } else {
                transition(to: .rugIdle, anchor: .rug, inPlace: false, now: now)
                nextAutoDecisionIn = 14.0
            }
            return true

        case .rugIdle, .deskCoding, .deskThinking:
            if r < 0.48 {
                transition(to: .sofaSit, anchor: .sofa, inPlace: false, now: now)
                nextAutoDecisionIn = 22.0
            } else if r < 0.78 {
                transition(to: .windowGaze, anchor: .window, inPlace: false, now: now)
                nextAutoDecisionIn = 18.0
            } else {
                let walk = Self.estimatedWalkSeconds(from: currentAnchor, to: .rug)
                oneShotUntil = now.addingTimeInterval(walk + Self.stretchHoldSeconds)
                transition(to: .rugStretch, anchor: .rug, inPlace: currentAnchor == .rug, now: now)
                nextAutoDecisionIn = 14.0
            }
            return true

        case .rugStretch, .celebrating, .apologizing:
            return changed
        }
    }

    /// 她正躺在卧室床上时，限时演出要多留出起床换衣的时间，否则还没演就到点了
    private var pendingWakeSeconds: TimeInterval {
        roomScene == .bedroom && currentActivity == .sofaNap ? Self.bedWakeSeconds : 0.0
    }

    private mutating func transition(
        to nextActivity: RoomActivityKind,
        anchor targetAnchor: RoomAnchor,
        inPlace: Bool,
        now: Date
    ) {
        let prevAnchor = currentAnchor
        fromAnchor = inPlace ? targetAnchor : prevAnchor
        currentAnchor = targetAnchor
        currentActivity = nextActivity
        startedAt = now
        sitExitDurationSec = inPlace ? 0.0 : Self.estimatedSitExitSeconds(from: prevAnchor, to: targetAnchor)
        sitEnterDurationSec = inPlace ? 0.0 : Self.estimatedSitEnterSeconds(from: prevAnchor, to: targetAnchor)
        walkDurationSec = inPlace ? 0.0 : Self.estimatedWalkSeconds(from: prevAnchor, to: targetAnchor)
        celebrateInPlace = (nextActivity == .celebrating) ? inPlace : false
        activityElapsed = 0.0
        seq += 1
    }
}
