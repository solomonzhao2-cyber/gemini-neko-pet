import Foundation

/// 对话列表里一行的状态；声明顺序即排序优先级（越靠前越需要你）
public enum ConversationPhase: Int, Sendable, Equatable, Comparable {
    case needsYou
    case failed
    case done
    case working
    case background
    /// 好一会儿没动静：可能在跑很久的命令，也可能被中断了没通知到
    case quiet

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    public var label: String {
        switch self {
        case .needsYou: return "在等你"
        case .failed: return "出错了"
        case .done: return "完成了"
        case .working: return "在跑"
        case .background: return "等后台"
        case .quiet: return "没动静"
        }
    }

    /// 是否属于还没看过的提醒
    public var isAlert: Bool { self <= .done }
}

/// 对话列表的一行（只读展示数据）
public struct ConversationSummary: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let agent: AgentKind?
    public let sourceApp: String?
    public let phase: ConversationPhase
    /// 提醒类为提醒时刻，其余为本轮开始时刻
    public let since: Date

    public func timeText(now: Date = Date()) -> String {
        let seconds = max(0.0, now.timeIntervalSince(since))
        guard seconds >= 60 else { return phase.isAlert ? "刚刚" : "刚开始" }
        return PetStateStore.durationText(seconds) + (phase.isAlert ? "前" : "")
    }
}

/// 来源软件自己记的「你看过这个对话吗」
public struct ConversationView: Sendable, Equatable {
    /// 你上次点开这个对话的时间
    public let viewedAt: Date
    /// 是否就是该软件里你现在停留的对话
    public let isCurrent: Bool

    public init(viewedAt: Date, isCurrent: Bool) {
        self.viewedAt = viewedAt
        self.isCurrent = isCurrent
    }
}

/// 无法直达具体对话的应用（如 Antigravity）切回后的定位引导判定：
/// 规避切对话时「离开与点开记成完全同一纳秒」导致的并列 isCurrent 误判。
public enum ConversationLocatorPolicy {
    /// 只有当目标对话是所有记录中「唯一」标记为当前停留的对话时才视为已在看、无需引导；
    /// 出现并列最新时间戳或不在当前页时一律弹出定位提示。
    public static func shouldShowLocator(
        targetId: String,
        views: [String: ConversationView]
    ) -> Bool {
        guard views[targetId]?.isCurrent == true else { return true }
        let currentCount = views.values.filter(\.isCurrent).count
        return currentCount != 1
    }

    /// 只有目标对话的查看时间相对弹出引导瞬间「严格变新」时，才判定用户刚刚在左侧点中了它。
    public static func hasUserOpenedTarget(
        targetId: String,
        baselineViewedAt: Date?,
        views: [String: ConversationView]
    ) -> Bool {
        guard let latestView = views[targetId] else { return false }
        if let baselineViewedAt {
            return latestView.viewedAt > baselineViewedAt
        }
        return latestView.isCurrent
    }
}

extension ConversationSessionState {
    /// 给人看的名字：优先对话标题，没有就用项目名
    var displayName: String? { title ?? project }

    func summary(staleBefore cutoff: Date) -> ConversationSummary? {
        // 设置页里的「预览」不是真对话
        guard conversationId != "preview" else { return nil }
        let phase: ConversationPhase
        if unreadAlerts > 0 {
            phase = alertPhase ?? .done
        } else if lastUpdatedAt < cutoff && deferredStop == nil {
            return nil
        } else if mood == .thinking || mood == .coding {
            phase = awaitingBackground ? .background : .working
        } else if workStartedAt != nil {
            phase = awaitingBackground ? .background : .quiet
        } else {
            return nil
        }
        return ConversationSummary(
            id: conversationId,
            name: displayName ?? "未命名对话",
            agent: agent,
            sourceApp: sourceApp,
            phase: phase,
            since: (phase.isAlert ? alertedAt : workStartedAt) ?? lastUpdatedAt
        )
    }
}

extension PetStateStore {
    func conversationSummaries(now: Date) -> [ConversationSummary] {
        let cutoff = now.addingTimeInterval(-config.sessionStaleSeconds)
        return sessions.values.compactMap { $0.summary(staleBefore: cutoff) }.sorted {
            if $0.phase != $1.phase { return $0.phase < $1.phase }
            // 用开始时刻而不是最近动静排序，否则几个对话同时跑时会不停换位置
            if $0.since != $1.since { return $0.since > $1.since }
            return $0.id < $1.id
        }
    }

    /// 补上 / 更新对话标题，返回 nil 表示没有变化
    public func updateConversationTitles(_ titles: [String: String], now: Date = Date()) -> PetSnapshot? {
        var changed = false
        for (id, title) in titles where sessions[id] != nil && sessions[id]?.title != title {
            sessions[id]?.title = title
            changed = true
        }
        return changed ? snapshot(now: now) : nil
    }

    /// 只把这一个对话标为看过，别的对话不动
    @discardableResult
    public func acknowledgeConversation(_ id: String, now: Date = Date()) -> PetSnapshot {
        if var session = sessions[id], session.unreadAlerts > 0 {
            markSeen(&session, now: now)
            sessions[id] = session
            lastUpdatedAt = now
        }
        return snapshot(now: now)
    }

    /// 点了气泡：只消这条气泡所属的对话；不是对话发来的（番茄钟等）只收掉自己。返回所属对话 ID
    public func acknowledgeCurrentBubble(now: Date = Date()) -> String? {
        // 正在试播气泡时，点气泡只收掉试播，绝不误消下面真正的未读提醒
        if let preview = previewOverride, preview.expiresAt > now, preview.bubble != nil {
            previewOverride = nil
            return nil
        }
        guard let bubble = currentBubble else { return nil }
        currentBubble = nil
        lastUpdatedAt = now
        if let owner = sessions.first(where: { $0.value.alertBubbleID == bubble.id })?.key {
            acknowledgeConversation(owner, now: now)
            raiseHeldBubble(now: now)
            return owner
        }
        if bubble.isAlert { systemUnreadAlerts = 0 }
        return nil
    }

    func markSeen(_ session: inout ConversationSessionState, now: Date) {
        session.unreadAlerts = 0
        if session.mood == .celebrating || session.mood == .apologizing {
            session.mood = session.hasPendingTools ? .coding : .idle
            session.lastUpdatedAt = now
        }
        retractAlertBubble(of: session)
    }
}
