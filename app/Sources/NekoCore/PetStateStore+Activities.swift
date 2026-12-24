import Foundation

/// 阶段 3 正交活动层、纯正向轻养成与内置番茄钟统一状态入口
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
            isSittingOnWindow = false
        }
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    @discardableResult
    public func setChasingToy(_ chasing: Bool, now: Date = Date()) -> PetSnapshot {
        isChasingToy = chasing
        if chasing {
            isSittingOnWindow = false
        }
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    /// 清理已过期的短时活动（petting / eating），若仍在窗沿则自然回落 sitting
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
        if let last = lastContinuousPetAt, now.timeIntervalSince(last) < 2.2 {
            transientActivity = .petting
            transientActivityExpiresAt = now.addingTimeInterval(1.6)
            return EventEffect(debounced: true, soundCue: nil, bubble: nil, snapshot: snapshot(now: now))
        }
        lastContinuousPetAt = now
        lastUpdatedAt = now
        transientActivity = .petting
        transientActivityExpiresAt = now.addingTimeInterval(1.8)

        let unlocked = careState.applyReward(coins: 5, intimacyGain: 6, now: now)
        let growth = careEngine.awardGrowthXP(3, config: config)
        var body = "呼噜呼噜～轻轻顺毛好舒服喵 ♥（+5 星尘币 · +6 亲密）"
        if let stage = growth.evolvedStage {
            body = stage.evolutionBubbleBody
        } else if let title = unlocked.first {
            body = "好舒服喵～解锁新称呼「\(title)」✦"
        }
        let bubble = BubbleMessage(
            title: growth.evolvedStage?.evolutionBubbleTitle ?? "顺毛轻抚 ♥",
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
            evolvedToStage: growth.evolvedStage,
            updatedGrowthXP: growth.updatedXP,
            updatedCareState: careState,
            snapshot: snapshot(now: now)
        )
    }

    /// 扑中逗猫棒或接住毛线球时的正向奖励
    @discardableResult
    public func rewardToyCatch(toyName: String, now: Date = Date()) -> EventEffect {
        lastUpdatedAt = now
        let unlocked = careState.applyReward(coins: 8, intimacyGain: 10, now: now)
        let growth = careEngine.awardGrowthXP(5, config: config)
        var body = "扑中\(toyName)啦！喵哈哈好开心～（+8 星尘币 · +10 亲密）"
        if let title = unlocked.first {
            body += "\n解锁新称呼「\(title)」✦"
        }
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
            evolvedToStage: growth.evolvedStage,
            updatedGrowthXP: growth.updatedXP,
            updatedCareState: careState,
            snapshot: snapshot(now: now)
        )
    }

    /// 投喂零食（纯正向消耗星尘币换亲密度与成长值；余额不足返回友好提示）
    @discardableResult
    public func feedSnack(_ snack: PetSnack, now: Date = Date()) -> (result: FeedSnackResult, effect: EventEffect) {
        if careState.stardustCoins < snack.coinCost {
            let body = "星尘币还差 \(snack.coinCost - careState.stardustCoins) 枚（当前 \(careState.stardustCoins) 枚），多完成任务或开番茄钟就能攒够喵～"
            let bubble = BubbleMessage(
                title: "星尘币不足 ✦",
                body: body,
                mood: .idle,
                project: nil,
                sourceApp: nil,
                createdAt: now,
                expiresAt: now.addingTimeInterval(4.0),
                isAlert: false
            )
            currentBubble = bubble
            lastUpdatedAt = now
            let effect = EventEffect(debounced: false, soundCue: nil, bubble: bubble, snapshot: snapshot(now: now))
            return (.insufficientCoins(required: snack.coinCost, current: careState.stardustCoins), effect)
        }

        careState.stardustCoins -= snack.coinCost
        careState.totalSnacksFed += 1
        let unlocked = careState.applyReward(coins: 0, intimacyGain: snack.intimacyGain, now: now)
        let growth = careEngine.awardGrowthXP(snack.growthXPGain, config: config)
        transientActivity = .eating
        transientActivityExpiresAt = now.addingTimeInterval(3.2)
        lastUpdatedAt = now

        var body = "\(snack.reactionLine)（+\(snack.intimacyGain) 亲密）"
        if let stage = growth.evolvedStage {
            body = "\(body)\n\(stage.evolutionBubbleBody)"
        } else if let first = unlocked.first {
            body = "\(body)\n解锁新称呼「\(first)」✦"
        }
        let bubble = BubbleMessage(
            title: "\(snack.emoji) \(snack.displayName)",
            body: body,
            mood: .celebrating,
            project: nil,
            sourceApp: nil,
            createdAt: now,
            expiresAt: now.addingTimeInterval(4.5),
            isAlert: false
        )
        currentBubble = bubble
        let effect = EventEffect(
            debounced: false,
            soundCue: .headpat,
            voicePhraseKey: .headpat1,
            voiceText: snack.reactionLine,
            bubble: bubble,
            evolvedToStage: growth.evolvedStage,
            updatedGrowthXP: growth.updatedXP,
            updatedCareState: careState,
            snapshot: snapshot(now: now)
        )
        return (.fed(snack: snack, newlyUnlockedTitles: unlocked, growthXPGain: snack.growthXPGain), effect)
    }

    @discardableResult
    public func selectCareTitle(_ title: String, now: Date = Date()) -> (snapshot: PetSnapshot, updatedCare: CareState?) {
        guard careState.unlockedTitles.contains(title), careState.selectedTitle != title else {
            return (snapshot(now: now), nil)
        }
        careState.selectedTitle = title
        careState.updatedAt = now
        lastUpdatedAt = now
        return (snapshot(now: now), careState)
    }

    /// 触发亲密度里程碑解锁的专属演出动作（未解锁时给出友好进度提示，绝不静默失效）
    @discardableResult
    public func performIntimacyAction(
        _ action: IntimacySpecialAction,
        now: Date = Date()
    ) -> (performed: Bool, effect: EventEffect) {
        _ = careState.evaluateMilestoneUnlocks()
        lastUpdatedAt = now

        guard careState.unlockedActions.contains(action.rawValue) else {
            let remaining = max(1, action.requiredIntimacy - careState.intimacy)
            let body = "「\(action.displayName)」需要亲密度达到 \(action.requiredIntimacy) 解锁（还差 \(remaining) 点），多摸头、投喂或跑番茄钟就能解锁喵～"
            let bubble = BubbleMessage(
                title: "尚未解锁 \(action.emoji)",
                body: body,
                mood: .idle,
                project: nil,
                sourceApp: nil,
                createdAt: now,
                expiresAt: now.addingTimeInterval(4.0),
                isAlert: false
            )
            currentBubble = bubble
            return (false, EventEffect(debounced: false, soundCue: nil, bubble: bubble, snapshot: snapshot(now: now)))
        }

        let bubble = BubbleMessage(
            title: action.bubbleTitle,
            body: action.bubbleBody,
            mood: .celebrating,
            project: nil,
            sourceApp: nil,
            createdAt: now,
            expiresAt: now.addingTimeInterval(max(3.6, action.durationSeconds + 0.8)),
            isAlert: false
        )
        currentBubble = bubble
        let effect = EventEffect(
            debounced: false,
            soundCue: .headpat,
            voicePhraseKey: .headpat2,
            voiceText: action.bubbleBody,
            bubble: bubble,
            snapshot: snapshot(now: now)
        )
        return (true, effect)
    }

    @discardableResult
    public func startPomodoro(
        focusMinutes: Int? = nil,
        breakMinutes: Int? = nil,
        taskTitle: String? = nil,
        now: Date = Date()
    ) -> EventEffect {
        let fMin = max(1, focusMinutes ?? config.pomodoroFocusMinutes)
        let bMin = max(1, breakMinutes ?? config.pomodoroBreakMinutes)
        pomodoroEngine.startFocus(
            focusSeconds: TimeInterval(fMin * 60),
            breakSeconds: TimeInterval(bMin * 60),
            taskTitle: taskTitle,
            now: now
        )
        lastUpdatedAt = now
        let cleanTask = pomodoroEngine.focusTaskTitle
        let body: String
        if let cleanTask {
            body = "正在攻克：「\(cleanTask)」\n开启 \(fMin) 分钟专注番茄钟，猫娘陪你拿下它喵 🍅"
        } else {
            body = "开启 \(fMin) 分钟专注番茄钟！猫娘会在旁边安静陪跑，结束后领星尘币奖励喵 🍅"
        }
        let bubble = makeBubble(title: "专注开始 🍅", body: body, mood: .thinking, project: nil, sourceApp: nil, now: now, isAlert: false)
        currentBubble = bubble
        return EventEffect(debounced: false, soundCue: .headpat, bubble: bubble, snapshot: snapshot(now: now))
    }

    /// 待办一键专注：空闲时启动番茄钟；若已在计时/暂停中仅切换关联待办标题，绝不静默销毁已有专注进度
    @discardableResult
    public func focusTodoTask(title: String, now: Date = Date()) -> EventEffect {
        let clean = TodoItem.normalizeTitle(title)
        guard !clean.isEmpty else {
            return EventEffect(debounced: false, soundCue: nil, bubble: nil, snapshot: snapshot(now: now))
        }
        if pomodoroEngine.phase == .idle {
            return startPomodoro(taskTitle: clean, now: now)
        }
        pomodoroEngine.setFocusTaskTitle(clean)
        lastUpdatedAt = now
        let body = "正在攻克：「\(clean)」（已保留当前番茄钟进度喵 🍅）"
        let bubble = makeBubble(title: "切换专注目标 🍅", body: body, mood: .thinking, project: nil, sourceApp: nil, now: now, isAlert: false)
        currentBubble = bubble
        return EventEffect(debounced: false, soundCue: .headpat, bubble: bubble, snapshot: snapshot(now: now))
    }

    /// 当专注中的待办被删除或完成时优雅清空关联标题，保留番茄钟倒计时不打断
    @discardableResult
    public func clearFocusTaskTitleIfMatching(_ title: String, now: Date = Date()) -> PetSnapshot {
        let clean = TodoItem.normalizeTitle(title)
        if pomodoroEngine.focusTaskTitle == clean {
            pomodoroEngine.setFocusTaskTitle(nil)
            lastUpdatedAt = now
        }
        return snapshot(now: now)
    }

    /// 勾选完成日常待办后的猫娘正向反馈（经济发奖受防刷锁与每日上限门控，绝不混用 AI totalTasksRewarded）
    @discardableResult
    public func rewardTodoCompletion(
        title: String,
        grantEconomyReward: Bool,
        hitDailyCap: Bool,
        now: Date = Date()
    ) -> EventEffect {
        let clean = TodoItem.normalizeTitle(title)
        if pomodoroEngine.focusTaskTitle == clean {
            pomodoroEngine.setFocusTaskTitle(nil)
        }
        lastUpdatedAt = now

        var evolvedStage: PetGrowthStage?
        var updatedXP: Int?
        var updatedCare: CareState?
        var body: String

        if grantEconomyReward {
            let unlocked = careState.applyReward(coins: 10, intimacyGain: 6, now: now)
            let growth = careEngine.awardGrowthXP(10, config: config)
            evolvedStage = growth.evolvedStage
            updatedXP = growth.updatedXP
            updatedCare = careState
            body = "搞定「\(clean)」啦！奖励 +10 星尘币 · +6 亲密 · +10 XP ✦"
            if let stage = growth.evolvedStage {
                body = "\(body)\n\(stage.evolutionBubbleBody)"
            } else if let firstTitle = unlocked.first {
                body = "\(body)\n解锁新称呼「\(firstTitle)」✦"
            }
        } else if hitDailyCap {
            body = "又搞定「\(clean)」啦！超厉害喵～（今日星尘币领奖已达上限，明天继续攒币 ✦）"
        } else {
            body = "「\(clean)」已标记完成！继续保持好节奏喵 ♪"
        }

        let bubble = makeBubble(
            title: "待办达成 ✓",
            body: body,
            mood: .celebrating,
            project: nil,
            sourceApp: nil,
            now: now,
            isAlert: false
        )
        currentBubble = bubble
        return EventEffect(
            debounced: false,
            soundCue: .headpat,
            voicePhraseKey: .stopOk,
            voiceText: body,
            bubble: bubble,
            evolvedToStage: evolvedStage,
            updatedGrowthXP: updatedXP,
            updatedCareState: updatedCare,
            snapshot: snapshot(now: now)
        )
    }

    /// 日常待办定时轻提醒：累加未读角标、写入 isAlert == true 进入 20 条最近提醒历史（严守不碰系统通知中心红线）
    @discardableResult
    public func deliverTodoReminder(
        title: String,
        body: String,
        now: Date = Date()
    ) -> EventEffect {
        systemUnreadAlerts += 1
        lastUpdatedAt = now
        let bubble = makeBubble(
            title: title,
            body: body,
            mood: .thinking,
            project: nil,
            sourceApp: nil,
            now: now,
            isAlert: true
        )
        currentBubble = bubble
        recordAlertIfNeeded(bubble)
        return EventEffect(
            debounced: false,
            soundCue: .attention,
            voicePhraseKey: .approvalWait,
            voiceText: body,
            bubble: bubble,
            snapshot: snapshot(now: now)
        )
    }

    /// 用星尘币或亲密度里程碑解锁 3D 换装配饰（纯正向消费闭环）
    @discardableResult
    public func unlockWardrobeAccessory(
        _ accessory: WardrobeAccessory,
        now: Date = Date()
    ) -> (result: UnlockAccessoryResult, effect: EventEffect) {
        if careState.isAccessoryUnlocked(accessory) {
            if !accessory.isFreeByDefault && !careState.unlockedAccessories.contains(accessory.id) {
                careState.unlockedAccessories.append(accessory.id)
                careState.updatedAt = now
            }
            let snap = snapshot(now: now)
            return (
                .alreadyUnlocked(accessory: accessory),
                EventEffect(debounced: false, soundCue: nil, bubble: nil, updatedCareState: careState, snapshot: snap)
            )
        }

        guard careState.spendCoins(accessory.coinCost, now: now) else {
            let short = accessory.coinCost - careState.stardustCoins
            let body = "解锁「\(accessory.displayName)」还差 \(short) 枚星尘币（当前 \(careState.stardustCoins) 枚），多完成待办或跑番茄钟就能攒够喵～"
            let bubble = makeBubble(title: "星尘币不足 ✦", body: body, mood: .idle, project: nil, sourceApp: nil, now: now, isAlert: false)
            currentBubble = bubble
            lastUpdatedAt = now
            return (
                .insufficientCoins(required: accessory.coinCost, current: careState.stardustCoins),
                EventEffect(debounced: false, soundCue: nil, bubble: bubble, snapshot: snapshot(now: now))
            )
        }

        careState.unlockedAccessories.append(accessory.id)
        lastUpdatedAt = now
        let body = "已兑换新配饰「\(accessory.emoji) \(accessory.displayName)」！快看看猫娘戴上好不好看喵 ♥"
        let bubble = makeBubble(title: "新装解锁 ✦", body: body, mood: .celebrating, project: nil, sourceApp: nil, now: now, isAlert: false)
        currentBubble = bubble
        return (
            .unlocked(accessory: accessory, paidCoins: accessory.coinCost),
            EventEffect(
                debounced: false,
                soundCue: .headpat,
                voicePhraseKey: .headpat1,
                voiceText: body,
                bubble: bubble,
                updatedCareState: careState,
                snapshot: snapshot(now: now)
            )
        )
    }

    @discardableResult
    public func startPomodoroCustomSeconds(focusSeconds: TimeInterval, breakSeconds: TimeInterval, now: Date = Date()) -> PetSnapshot {
        pomodoroEngine.startFocus(focusSeconds: focusSeconds, breakSeconds: breakSeconds, now: now)
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    @discardableResult
    public func pausePomodoro(now: Date = Date()) -> PetSnapshot {
        pomodoroEngine.pause(now: now)
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    @discardableResult
    public func resumePomodoro(now: Date = Date()) -> PetSnapshot {
        pomodoroEngine.resume(now: now)
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    @discardableResult
    public func stopPomodoro(now: Date = Date()) -> PetSnapshot {
        pomodoroEngine.stop()
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    @discardableResult
    public func evaluatePomodoroTick(now: Date = Date()) -> EventEffect? {
        let completedTask = pomodoroEngine.focusTaskTitle
        guard let event = pomodoroEngine.tick(now: now) else { return nil }
        lastUpdatedAt = now
        switch event {
        case .focusCompleted(let cycles):
            careState.totalFocusSessionsCompleted += 1
            let unlocked = careState.applyReward(coins: 25, intimacyGain: 20, now: now)
            let growth = careEngine.awardGrowthXP(20, config: config)
            let taskPrefix = completedTask.map { "「\($0)」" } ?? ""
            var body = "\(taskPrefix)第 \(cycles) 轮专注达成！奖励 +25 星尘币 · +20 亲密，喝口水休息一下喵 ☕"
            if let stage = growth.evolvedStage {
                body = "\(body)\n\(stage.evolutionBubbleBody)"
            } else if let title = unlocked.first {
                body = "\(body)\n解锁新称呼「\(title)」✦"
            }
            let bubble = makeBubble(
                title: "番茄专注完成 🍅",
                body: body,
                mood: .celebrating,
                project: nil,
                sourceApp: nil,
                now: now,
                isAlert: true
            )
            currentBubble = bubble
            recordAlertIfNeeded(bubble)
            return EventEffect(
                debounced: false,
                soundCue: .completion,
                voicePhraseKey: .stopOk,
                voiceText: body,
                bubble: bubble,
                evolvedToStage: growth.evolvedStage,
                updatedGrowthXP: growth.updatedXP,
                updatedCareState: careState,
                snapshot: snapshot(now: now)
            )
        case .breakCompleted:
            let body = "短休结束啦！准备好开启下一段专注了吗喵 ✦"
            let bubble = makeBubble(
                title: "休息结束 ✦",
                body: body,
                mood: .idle,
                project: nil,
                sourceApp: nil,
                now: now,
                isAlert: false
            )
            currentBubble = bubble
            return EventEffect(
                debounced: false,
                soundCue: .attention,
                bubble: bubble,
                snapshot: snapshot(now: now)
            )
        }
    }

    @discardableResult
    public func showCustomBubble(
        title: String,
        body: String,
        mood: PetMood = .celebrating,
        duration: TimeInterval? = nil,
        now: Date = Date()
    ) -> PetSnapshot {
        let stay = duration ?? config.bubbleDisplaySeconds
        currentBubble = BubbleMessage(
            title: title,
            body: body,
            mood: mood,
            project: nil,
            sourceApp: nil,
            createdAt: now,
            expiresAt: now.addingTimeInterval(stay),
            isAlert: false
        )
        lastUpdatedAt = now
        return snapshot(now: now)
    }
}
