import Foundation

/// 番茄钟运行阶段
public enum PomodoroPhase: String, Codable, Sendable, Equatable {
    case idle
    case focusing
    case shortBreak
    case paused
}

/// 番茄钟只读快照（供胶囊展示与菜单同步）
public struct PomodoroSnapshot: Sendable, Equatable {
    public let phase: PomodoroPhase
    public let remainingSeconds: Int
    public let totalSeconds: Int
    public let completedCycles: Int
    /// 当前计时阶段的绝对结束时间（运行态非空，暂停或空闲为 nil；跨休眠精准对齐不漂移）
    public let endDate: Date?
    /// 可选关联的当前专注待办标题（为空表示自由番茄钟）
    public let focusTaskTitle: String?

    public init(
        phase: PomodoroPhase = .idle,
        remainingSeconds: Int = 0,
        totalSeconds: Int = 0,
        completedCycles: Int = 0,
        endDate: Date? = nil,
        focusTaskTitle: String? = nil
    ) {
        self.phase = phase
        self.remainingSeconds = max(0, remainingSeconds)
        self.totalSeconds = max(0, totalSeconds)
        self.completedCycles = max(0, completedCycles)
        self.endDate = endDate
        self.focusTaskTitle = focusTaskTitle
    }

    public var isRunning: Bool {
        phase == .focusing || phase == .shortBreak
    }

    public var isActive: Bool {
        phase != .idle
    }

    public var formattedRemaining: String {
        let mins = remainingSeconds / 60
        let secs = remainingSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    public var badgeText: String? {
        switch phase {
        case .idle:
            return nil
        case .focusing:
            return "🍅 \(formattedRemaining)"
        case .shortBreak:
            return "☕ \(formattedRemaining)"
        case .paused:
            return "⏸ \(formattedRemaining)"
        }
    }
}

/// 番茄钟状态切换事件
public enum PomodoroTickEvent: Sendable, Equatable {
    case focusCompleted(completedCycles: Int)
    case breakCompleted
}

/// 内置番茄钟专注陪跑引擎（纯逻辑、无定时器依赖，由 PetStateStore 统一驱动）
struct PomodoroEngine {
    private(set) var phase: PomodoroPhase = .idle
    private var pausedFromPhase: PomodoroPhase = .focusing
    private var targetEndDate: Date?
    private var pausedRemainingSeconds: TimeInterval = 0
    private var currentTotalSeconds: TimeInterval = 0
    private var breakDurationSeconds: TimeInterval = 300
    private(set) var completedCycles: Int = 0
    private(set) var focusTaskTitle: String?

    func snapshot(now: Date) -> PomodoroSnapshot {
        switch phase {
        case .idle:
            return PomodoroSnapshot(phase: .idle, remainingSeconds: 0, totalSeconds: 0, completedCycles: completedCycles, endDate: nil, focusTaskTitle: nil)
        case .paused:
            return PomodoroSnapshot(
                phase: .paused,
                remainingSeconds: Int(ceil(max(0, pausedRemainingSeconds))),
                totalSeconds: Int(currentTotalSeconds),
                completedCycles: completedCycles,
                endDate: nil,
                focusTaskTitle: focusTaskTitle
            )
        case .focusing, .shortBreak:
            let rem = targetEndDate.map { max(0, $0.timeIntervalSince(now)) } ?? 0
            return PomodoroSnapshot(
                phase: phase,
                remainingSeconds: Int(ceil(rem)),
                totalSeconds: Int(currentTotalSeconds),
                completedCycles: completedCycles,
                endDate: targetEndDate,
                focusTaskTitle: focusTaskTitle
            )
        }
    }

    mutating func startFocus(focusSeconds: TimeInterval, breakSeconds: TimeInterval, taskTitle: String? = nil, now: Date) {
        let safeFocus = max(10.0, focusSeconds)
        let safeBreak = max(10.0, breakSeconds)
        phase = .focusing
        pausedFromPhase = .focusing
        currentTotalSeconds = safeFocus
        breakDurationSeconds = safeBreak
        targetEndDate = now.addingTimeInterval(safeFocus)
        pausedRemainingSeconds = safeFocus
        setFocusTaskTitle(taskTitle)
    }

    mutating func setFocusTaskTitle(_ title: String?) {
        let clean = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        focusTaskTitle = clean.isEmpty ? nil : clean
    }

    mutating func pause(now: Date) {
        guard phase == .focusing || phase == .shortBreak else { return }
        pausedFromPhase = phase
        pausedRemainingSeconds = targetEndDate.map { max(1.0, $0.timeIntervalSince(now)) } ?? 1.0
        targetEndDate = nil
        phase = .paused
    }

    mutating func resume(now: Date) {
        guard phase == .paused else { return }
        phase = pausedFromPhase
        targetEndDate = now.addingTimeInterval(max(1.0, pausedRemainingSeconds))
    }

    mutating func stop() {
        phase = .idle
        targetEndDate = nil
        pausedRemainingSeconds = 0
        currentTotalSeconds = 0
        focusTaskTitle = nil
    }

    mutating func tick(now: Date) -> PomodoroTickEvent? {
        guard let end = targetEndDate else { return nil }
        guard now >= end else { return nil }

        switch phase {
        case .focusing:
            completedCycles += 1
            // 按绝对结束时间顺延短休结束时刻：若系统休眠过久导致短休也已过期，直接优雅收尾回到空闲态
            let breakEnd = end.addingTimeInterval(breakDurationSeconds)
            if now >= breakEnd {
                phase = .idle
                targetEndDate = nil
                pausedRemainingSeconds = 0
                currentTotalSeconds = 0
                focusTaskTitle = nil
            } else {
                phase = .shortBreak
                currentTotalSeconds = breakDurationSeconds
                targetEndDate = breakEnd
            }
            return .focusCompleted(completedCycles: completedCycles)
        case .shortBreak:
            phase = .idle
            targetEndDate = nil
            pausedRemainingSeconds = 0
            currentTotalSeconds = 0
            focusTaskTitle = nil
            return .breakCompleted
        case .idle, .paused:
            return nil
        }
    }
}
