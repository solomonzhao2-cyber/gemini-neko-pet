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
        guard session.unreadAlerts > 0 else { return }
        if session.alertIsApproval {
            // 明确知道是哪几个在等你点，点完就撤，不用管别的工具
            guard !session.pendingTools.values.contains(where: \.approvalRequested) else { return }
        } else {
            guard !event.isInnerAgent, session.pendingTools.isEmpty else { return }
        }
        session.unreadAlerts = 0
        session.alertIsApproval = false
        retractAlertBubble(of: session)
    }

    /// 还在等你拿主意、气泡没过期的对话，最近的在前
    private func heldBubbles(now: Date) -> [(id: String, bubble: BubbleMessage)] {
        sessions.compactMap { id, session in
            guard session.unreadAlerts > 0, session.alertPhase == .needsYou,
                  let bubble = session.heldBubble, bubble.id == session.alertBubbleID, bubble.expiresAt > now else { return nil }
            return (id, bubble)
        }.sorted { $0.bubble.createdAt > $1.bubble.createdAt }
    }

    func hasHeldBubble(except id: String, now: Date) -> Bool {
        heldBubbles(now: now).contains { $0.id != id }
    }

    /// 别的气泡收掉后，把还在等你的那条重新举起来
    func raiseHeldBubble(now: Date) {
        guard currentBubble == nil else { return }
        currentBubble = heldBubbles(now: now).first?.bubble
    }

    /// 你离开后又回来：这段时间有两个以上对话找过你，就用一条气泡说完；只有一个时它自己的气泡已经够了
    public func welcomeBack(awaySince: Date, now: Date = Date()) -> PetSnapshot? {
        let missed = conversationSummaries(now: now).filter { $0.phase.isAlert && $0.since > awaySince }
        guard missed.count >= 2, let top = missed.first else { return nil }
        let parts: [(ConversationPhase, String)] = [(.needsYou, "个在等你"), (.failed, "个出错了"), (.done, "个跑完了")]
        let counts = parts.compactMap { phase, label -> String? in
            let count = missed.count { $0.phase == phase }
            return count > 0 ? "\(count) \(label)" : nil
        }
        let detail = top.phase == .needsYou ? sessions[top.id]?.heldBubble?.body.split(separator: "\n").first : nil
        var bubble = makeBubble(
            title: "你不在的时候",
            body: counts.joined(separator: "，") + "\n先看「\(top.name)」" + (detail.map { "：\($0)" } ?? ""),
            mood: top.phase == .failed ? .apologizing : .celebrating,
            project: nil,
            sourceApp: top.sourceApp,
            now: now,
            isAlert: false,
            displaySeconds: config.alertBubbleDisplaySeconds
        )
        bubble.conversationId = top.id
        currentBubble = bubble
        lastUpdatedAt = now
        return snapshot(now: now)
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
            // 自己定了闹钟的，等到闹钟响过两分钟还没动静才算不对劲
            let limit = max(stop.backgroundIDs.isEmpty ? 0 : config.backgroundWaitLimitSeconds,
                            stop.wakeAt.map { $0.timeIntervalSince(stop.timestamp) + 120 } ?? 0)
            guard waited >= limit else { continue }
            session.deferredStop = nil
            session.reportedBackgroundIDs = stop.backgroundIDs
            // 刚好等满半小时，别被当成没动静的旧对话清掉
            session.lastUpdatedAt = now
            // 等待的这段不算进「这次跑了多久」
            session.workStartedAt = session.workStartedAt?.addingTimeInterval(waited)
            sessions[id] = session
            due.append(stop.releasedFromBackgroundWait(at: now))
        }
        return due
    }
}
