import Foundation

/// 提醒的撤回、看过即消与后台等待
extension PetStateStore {
    /// 收掉该会话自己的提醒气泡，不动别家的
    func retractAlertBubble(of session: ConversationSessionState) {
        if let id = session.alertBubbleID, currentBubble?.id == id {
            currentBubble = nil
        }
    }

    /// 提醒之后它又自己接着干了（被拦下续跑 / 你已点了允许）：撤回提醒。
    /// WHY-NOT: 还有并行工具没结束时不撤，可能正是那一个在等你确认；内部子智能体的动静也不算。
    func withdrawAlertIfResumed(_ session: inout ConversationSessionState, by event: PetEvent) {
        guard session.unreadAlerts > 0, !event.isInnerAgent, session.pendingTools.isEmpty else { return }
        session.unreadAlerts = 0
        retractAlertBubble(of: session)
    }

    /// 看过哪个对话就消哪个，返回 nil 表示没有变化。
    /// - 来源软件记了你看过哪个对话（views 里有）：提醒之后点开过它，或正停在它上面且动过键鼠，才算看过
    /// - 没有记录（如终端里跑的）：分不清是哪个，只要回到那个软件动过键鼠就算看过
    public func acknowledgeSeenAlerts(
        lastInputAt: Date,
        now: Date = Date(),
        views: [String: ConversationView] = [:],
        isFrontmost: (String) -> Bool
    ) -> PetSnapshot? {
        var changed = false
        for (id, var session) in sessions where session.unreadAlerts > 0 {
            guard let alertedAt = session.alertedAt,
                  now.timeIntervalSince(alertedAt) >= config.seenAlertMinimumSeconds else { continue }
            let isBackInApp = lastInputAt > alertedAt && session.sourceApp.map(isFrontmost) == true
            if let view = views[id] {
                guard view.viewedAt > alertedAt || (view.isCurrent && isBackInApp) else { continue }
            } else if !isBackInApp {
                continue
            }
            markSeen(&session, now: now)
            sessions[id] = session
            changed = true
        }
        guard changed else { return nil }
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    /// 取出等后台命令已满时限的停顿，交给正常完成流程提醒
    public func takeDueDeferredStops(now: Date = Date()) -> [PetEvent] {
        var due: [PetEvent] = []
        for (id, var session) in sessions {
            guard let stop = session.deferredStop else { continue }
            let waited = now.timeIntervalSince(stop.timestamp)
            guard waited >= config.backgroundWaitAlertSeconds else { continue }
            session.deferredStop = nil
            // 等待的这段不算进「这次跑了多久」
            session.workStartedAt = session.workStartedAt?.addingTimeInterval(waited)
            sessions[id] = session
            due.append(stop.releasedFromBackgroundWait(at: now))
        }
        return due
    }
}
