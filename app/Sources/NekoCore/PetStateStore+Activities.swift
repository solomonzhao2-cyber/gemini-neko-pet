import Foundation

/// 本地物理互动与临时气泡统一状态入口
extension PetStateStore {
    @discardableResult
    public func setWindowSitting(_ sitting: Bool, now: Date = Date()) -> PetSnapshot {
        isSittingOnWindow = sitting
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    @discardableResult
    public func setDragged(_ dragged: Bool, now: Date = Date()) -> PetSnapshot {
        isDragged = dragged
        if dragged {
            previewOverride = nil
            isSittingOnWindow = false
        }
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    @discardableResult
    public func setChasingToy(_ chasing: Bool, now: Date = Date()) -> PetSnapshot {
        isChasingToy = chasing
        if chasing {
            previewOverride = nil
            isSittingOnWindow = false
        }
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    /// 清理已过期的短时活动（petting），若仍在窗沿则自然回落 sitting
    @discardableResult
    public func expireTransientActivityIfNeeded(now: Date = Date()) -> PetSnapshot {
        if let exp = transientActivityExpiresAt, exp <= now {
            transientActivity = nil
            transientActivityExpiresAt = nil
        }
        return snapshot(now: now)
    }

    /// 连续滑动轻抚摸头（不破坏 Hook 情绪聚合与窗沿坐姿底色；停手后自动回落）
    @discardableResult
    public func triggerContinuousPetting(now: Date = Date()) -> EventEffect {
        previewOverride = nil
        if let last = lastContinuousPetAt, now.timeIntervalSince(last) < 2.2 {
            transientActivity = .petting
            transientActivityExpiresAt = now.addingTimeInterval(1.6)
            return EventEffect(debounced: true, soundCue: nil, bubble: nil, snapshot: snapshot(now: now))
        }
        lastContinuousPetAt = now
        lastUpdatedAt = now
        transientActivity = .petting
        transientActivityExpiresAt = now.addingTimeInterval(1.8)

        let body = "呼噜呼噜～轻轻顺毛好舒服喵 ♥"
        let bubble = BubbleMessage(
            title: "顺毛轻抚 ♥",
            body: body,
            mood: .celebrating,
            project: nil,
            sourceApp: nil,
            createdAt: now,
            expiresAt: now.addingTimeInterval(3.2),
            isAlert: false
        )
        currentBubble = bubble
        return EventEffect(
            debounced: false,
            soundCue: .headpat,
            voicePhraseKey: .headpat1,
            voiceText: body,
            bubble: bubble,
            snapshot: snapshot(now: now)
        )
    }

    /// 扑中逗猫棒或接住毛线球时的互动反馈
    @discardableResult
    public func rewardToyCatch(toyName: String, now: Date = Date()) -> EventEffect {
        lastUpdatedAt = now
        let body = "扑中\(toyName)啦！喵哈哈好开心～"
        let bubble = BubbleMessage(
            title: "抓到啦 ✦",
            body: body,
            mood: .celebrating,
            project: nil,
            sourceApp: nil,
            createdAt: now,
            expiresAt: now.addingTimeInterval(3.6),
            isAlert: false
        )
        currentBubble = bubble
        return EventEffect(
            debounced: false,
            soundCue: .headpat,
            voicePhraseKey: .headpat2,
            voiceText: body,
            bubble: bubble,
            snapshot: snapshot(now: now)
        )
    }

    @discardableResult
    public func showCustomBubble(
        title: String,
        body: String,
        mood: PetMood = .celebrating,
        agent: AgentKind? = nil,
        conversationId: String? = nil,
        duration: TimeInterval? = nil,
        now: Date = Date()
    ) -> PetSnapshot {
        let stay = duration ?? config.bubbleDisplaySeconds
        var bubble = BubbleMessage(
            title: title,
            body: body,
            mood: mood,
            project: nil,
            sourceApp: nil,
            agent: agent,
            createdAt: now,
            expiresAt: now.addingTimeInterval(stay),
            isAlert: false
        )
        bubble.conversationId = conversationId
        currentBubble = bubble
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    /// 按气泡 ID 精确收起（防误关刚到达的新提醒气泡）
    public func dismissBubble(id: UUID, now: Date = Date()) -> PetSnapshot? {
        guard currentBubble?.id == id else { return nil }
        currentBubble = nil
        lastUpdatedAt = now
        return snapshot(now: now)
    }
}
