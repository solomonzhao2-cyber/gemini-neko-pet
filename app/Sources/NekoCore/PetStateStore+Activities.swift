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
        duration: TimeInterval? = nil,
        action: BubbleActionKind? = nil,
        isFollowUpAction: Bool = false,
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
            isAlert: false,
            action: action,
            isFollowUpAction: isFollowUpAction
        )
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    /// 精确按气泡 UUID 挂载轻互动按钮并按需延保，杜绝延迟播音期间气泡已切换或紧急审批/报错期间误挂死按钮
    @discardableResult
    public func attachBubbleAction(
        _ action: BubbleActionKind,
        toBubbleID id: UUID,
        minRemainingDuration: TimeInterval = 6.0,
        now: Date = Date()
    ) -> PetSnapshot? {
        guard !hasUrgentInterruption(now: now) else { return nil }
        let targetExpiry = now.addingTimeInterval(max(1.0, minRemainingDuration))
        if var preview = previewOverride, preview.expiresAt > now,
           var bubble = preview.bubble, bubble.id == id, bubble.expiresAt > now, bubble.mood != .apologizing {
            bubble.action = action
            bubble.expiresAt = max(bubble.expiresAt, targetExpiry)
            preview.bubble = bubble
            previewOverride = PreviewOverride(
                mood: preview.mood,
                needsYou: preview.needsYou,
                sleepy: preview.sleepy,
                bubble: bubble,
                expiresAt: max(preview.expiresAt, targetExpiry)
            )
            lastUpdatedAt = now
            return snapshot(now: now)
        }
        guard var bubble = currentBubble, bubble.id == id, bubble.expiresAt > now, bubble.mood != .apologizing else {
            return nil
        }
        bubble.action = action
        bubble.expiresAt = max(bubble.expiresAt, targetExpiry)
        currentBubble = bubble
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    /// 查询指定角色今日投喂次数（跨自然日自动归零，不污染其他角色）
    public func dailyTreatCount(
        for persona: PersonaVoice,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        guard let progress = treatProgressByPersona[persona],
              let lastAt = progress.lastTreatAt,
              calendar.isDate(lastAt, inSameDayAs: now) else {
            return 0
        }
        return progress.dailyCount
    }

    /// 触发当前角色专属投喂/轻互动（大肥鱼 120s 内连喂升级顶锅干饭、猫娘 120s 内连喂升级抱大鱼干，单顿上限 3 份；审批/新报错期间安全拦截）
    @discardableResult
    public func triggerCharacterTreat(
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> CharacterTreatEffect {
        let persona = config.personaVoice
        var progress = treatProgressByPersona[persona] ?? CharacterTreatProgress()
        let fallbackPose: LitePose = (persona == .whale && progress.streak >= 2) ? .special2 : Self.defaultTreatPose(for: persona)
        let fallbackUpgraded = (persona == .whale || persona == .neko) && progress.streak >= 2
        if hasUrgentInterruption(now: now) {
            return CharacterTreatEffect(
                debounced: false,
                blockedByUrgentAlert: true,
                pose: fallbackPose,
                voiceRelativePath: nil,
                dailyCount: dailyTreatCount(for: persona, now: now, calendar: calendar),
                isUpgraded: fallbackUpgraded,
                bubble: nil,
                snapshot: snapshot(now: now)
            )
        }
        if let lastAt = progress.lastTreatAt, now.timeIntervalSince(lastAt) < 1.2 {
            return CharacterTreatEffect(
                debounced: true,
                blockedByUrgentAlert: false,
                pose: fallbackPose,
                voiceRelativePath: nil,
                dailyCount: dailyTreatCount(for: persona, now: now, calendar: calendar),
                isUpgraded: fallbackUpgraded,
                bubble: nil,
                snapshot: snapshot(now: now)
            )
        }

        // 主动投喂清掉设置页试播覆写，避免新干饭/鱼干/吃撑气泡被试播吞掉
        previewOverride = nil

        if let lastMeal = progress.lastMealAt ?? progress.lastTreatAt {
            if !calendar.isDate(lastMeal, inSameDayAs: now) {
                progress.dailyCount = 0
                progress.streak = 0
                progress.mealCount = 0
                progress.fullRefuseCount = 0
            } else {
                if now.timeIntervalSince(lastMeal) >= Self.whaleDigestionInterval {
                    progress.mealCount = 0
                    progress.fullRefuseCount = 0
                    progress.streak = 0
                } else if now.timeIntervalSince(lastMeal) > 120.0 {
                    progress.streak = 0
                }
            }
        }

        // 大肥鱼 / 双子猫娘单顿上限（3 份）：吃撑后摸圆肚子摆手撒娇拒绝，不加份数、不刷新消化倒计时
        let mealLimit: Int? = {
            switch persona {
            case .whale: return Self.whaleMealBowlLimit
            case .neko: return Self.nekoMealFishLimit
            case .lady, .dragon: return nil
            }
        }()
        if let limit = mealLimit, progress.mealCount >= limit {
            let refuseIndex = progress.fullRefuseCount
            progress.fullRefuseCount += 1
            progress.lastTreatAt = now
            treatProgressByPersona[persona] = progress

            let lines: [(title: String, body: String)]
            if persona == .whale {
                lines = [
                    ("吃撑啦 🫧", "嗝——刚才已经连炫 \(progress.mealCount) 碗大米饭啦，肚皮圆滚滚真的吃不下啦！让我消化一会儿嘛～"),
                    ("真的装不下啦 🫧", "别、别再盛啦～再吃一粒米大尾巴都要翘不起来了，歇会儿再战！"),
                    ("揉揉圆肚皮 🫧", "呜呜好撑…让我先消化十几分钟，等肚子空了立刻继续干饭！")
                ]
            } else {
                lines = [
                    ("吃撑啦喵 🫧", "嗝——刚才已经连啃 \(progress.mealCount) 根小鱼干啦，肚皮圆滚滚真的塞不下啦！让我揉揉肚子消化一会儿嘛喵～"),
                    ("真的吃不下啦 🫧", "别、别再塞小鱼干啦喵～再吃一口尾巴都要翘不动了，歇会儿再炫！"),
                    ("揉揉圆肚皮 🫧", "呜喵好撑…让我先消化十几分钟，等肚子空了立刻继续啃小鱼干！")
                ]
            }
            let chosen = lines[refuseIndex % lines.count]
            let bubble = BubbleMessage(
                title: chosen.title,
                body: chosen.body,
                mood: .idle,
                project: nil,
                sourceApp: nil,
                createdAt: now,
                expiresAt: now.addingTimeInterval(5.5),
                isAlert: false,
                action: nil,
                isFollowUpAction: false
            )
            currentBubble = bubble
            lastUpdatedAt = now
            return CharacterTreatEffect(
                debounced: false,
                blockedByUrgentAlert: false,
                isTooFull: true,
                pose: .idle,
                voiceRelativePath: nil,
                dailyCount: progress.dailyCount,
                isUpgraded: false,
                bubble: bubble,
                snapshot: snapshot(now: now)
            )
        }

        progress.dailyCount += 1
        progress.streak += 1
        progress.mealCount += 1
        progress.fullRefuseCount = 0
        progress.lastMealAt = now
        progress.lastTreatAt = now
        treatProgressByPersona[persona] = progress

        let count = progress.dailyCount
        let isUpgraded = (persona == .whale || persona == .neko) && progress.streak >= 2
        let renderMode = config.renderMode
        let pose: LitePose
        let title: String
        let body: String
        let action: BubbleActionKind?
        let voicePath: String?
        switch persona {
        case .whale:
            let atMealLimit = progress.mealCount >= Self.whaleMealBowlLimit
            if isUpgraded {
                pose = .special2
                switch renderMode {
                case .sprite:
                    title = "顶锅炫饭 🍚×\(count)"
                    body = atMealLimit
                        ? "铛铛——顶锅炫完这第 \(count) 碗就彻底吃饱啦，干活能量直接拉满！"
                        : "铛铛——木饭铲再盛满满一碗直接顶锅开干！今天已经炫了 \(count) 碗大米饭，干活超稳！"
                case .lite:
                    title = "顶锅炫饭 🍚×\(count)"
                    body = atMealLimit
                        ? "铛铛——顶锅炫完这第 \(count) 碗就吃饱啦！切动画版可看完整吃播～"
                        : "铛铛——今天已经顶锅炫了 \(count) 碗大米饭！切动画版可看完整吃播～"
                case .vrm:
                    title = "连炫干饭 🍚×\(count)"
                    body = atMealLimit
                        ? "这第 \(count) 碗热米饭也吃得超满足，干活能量拉满！（切动画版可看专属干饭彩蛋）"
                        : "今天已经连炫 \(count) 碗大米饭，干活超稳！（切动画版可看专属干饭彩蛋）"
                }
            } else {
                pose = .special
                title = "干饭时间 🍚"
                switch renderMode {
                case .sprite:
                    body = "第 \(count) 碗热腾腾的大米饭盛好啦！四口干完又有力气陪你敲代码啦～"
                case .lite:
                    body = "第 \(count) 碗热腾腾的大米饭盛好啦！吃饱又有力气陪你敲代码啦～"
                case .vrm:
                    body = "第 \(count) 碗热腾腾的大米饭收到啦！吃饱又有力气陪你敲代码啦～"
                }
            }
            action = .feedRice
            // 3D 模式无头顶锅道具，连喂语音统一播不提顶锅的 special.mp3 防止音画穿帮
            let voicePose: LitePose = (renderMode == .vrm) ? .special : pose
            voicePath = VoiceClipRotator.signatureRelativePath(for: persona, pose: voicePose)
        case .lady:
            pose = .special2
            title = "红茶时间 ☕"
            body = "红茶温度刚好。你也歇一口气，再接着写吧。"
            action = nil
            voicePath = VoiceClipRotator.signatureRelativePath(for: persona, pose: pose)
        case .neko:
            // 猫娘小鱼干走独立 fish_*.mov 剧场，不借用 .special（玩尾巴）亦不误播玩尾巴语音
            pose = .celebrating
            let atMealLimit = progress.mealCount >= Self.nekoMealFishLimit
            if renderMode == .sprite {
                if isUpgraded {
                    title = "抱大鱼干 🐟×\(count)"
                    body = atMealLimit
                        ? "哇——金闪闪的大鱼干！啃完这第 \(count) 根就彻底满足啦，干活能量直接拉满喵！"
                        : "哇——连喂解锁金闪闪超大鱼干！今天已经炫了 \(count) 根，干活状态直接起飞喵！"
                } else {
                    title = "小鱼干时间 🐟"
                    body = "第 \(count) 根香喷喷的烤小鱼干接住啦！咔嚓四口啃完，又有力气陪主人敲代码喵～"
                }
            } else {
                if isUpgraded {
                    title = "连炫小鱼干 🐟×\(count)"
                    body = atMealLimit
                        ? "这第 \(count) 根烤鱼干太香啦，能量直接拉满喵！（切动画版可看专属鱼干动画）"
                        : "今天已经连炫 \(count) 根小鱼干，干活状态起飞喵！（切动画版可看专属鱼干动画）"
                } else {
                    title = "小鱼干时间 🐟"
                    body = "第 \(count) 根香喷喷的烤小鱼干收到啦！吃饱又有力气陪主人敲代码喵～"
                }
            }
            action = .feedFish
            voicePath = nil
        case .dragon:
            pose = .special3
            title = "龙珠微光 ✦"
            body = "你看，龙珠在慢慢发光，今天应该会很顺利吧。"
            action = nil
            voicePath = VoiceClipRotator.signatureRelativePath(for: persona, pose: pose)
        }

        let bubble = BubbleMessage(
            title: title,
            body: body,
            mood: .celebrating,
            project: nil,
            sourceApp: nil,
            createdAt: now,
            expiresAt: now.addingTimeInterval(6.5),
            isAlert: false,
            action: action,
            isFollowUpAction: action != nil
        )
        currentBubble = bubble
        lastUpdatedAt = now
        return CharacterTreatEffect(
            debounced: false,
            blockedByUrgentAlert: false,
            isTooFull: false,
            pose: pose,
            voiceRelativePath: voicePath,
            dailyCount: count,
            isUpgraded: isUpgraded,
            bubble: bubble,
            snapshot: snapshot(now: now)
        )
    }

    private static func defaultTreatPose(for persona: PersonaVoice) -> LitePose {
        switch persona {
        case .whale: return .special
        case .lady: return .special2
        case .neko: return .celebrating
        case .dragon: return .special3
        }
    }
}
