import Foundation

/// 桌宠核心状态管理器（核心状态唯一修改入口）
/// 约束：按 conversationId 隔离维护子状态，展示层按 apologizing > celebrating > coding > thinking > idle 聚合；
/// 防抖仅作用于 PreInvocation / PreToolUse，真实完成的 Stop（fullyIdle != false）永不去重、永不节流；
/// 中间工具试错（PostToolUse error）、后台挂起等待（Stop fullyIdle == false）与主动取消（USER_CANCELED）绝不误报打扰用户。
public final class PetStateStore {
    public static let maxAlertHistoryCount: Int = 20

    /// 设置页无害试播类型（只短暂覆写展示态与试播气泡，绝不改真实会话、未读或久坐计时）
    public enum PreviewKind: Sendable, Equatable {
        case mood(PetMood)
        case waiting
        case sleepy
        case sedentary
    }

    struct PreviewOverride: Equatable {
        let mood: PetMood
        let needsYou: Bool
        let sleepy: Bool
        var bubble: BubbleMessage?
        let expiresAt: Date
    }

    /// 大肥鱼与双子猫娘单顿连吃上限（满 3 份后进入吃撑拒绝）与消化冷却时长（15 分钟后自动消化可重开一顿）
    public static let whaleMealBowlLimit: Int = 3
    public static let nekoMealFishLimit: Int = 3
    public static let whaleDigestionInterval: TimeInterval = 15 * 60

    struct CharacterTreatProgress: Equatable {
        var dailyCount: Int = 0
        var streak: Int = 0
        /// 本顿（消化窗口内）已吃碗数
        var mealCount: Int = 0
        /// 吃撑后被继续投喂的拒绝次数（用于轮换撒娇求饶台词）
        var fullRefuseCount: Int = 0
        /// 最近一次真正吃进饭的时刻（用于 15 分钟消化倒计时；吃撑拒绝绝不刷延该时刻）
        var lastMealAt: Date?
        /// 最近一次触发投喂/拒绝的时刻（仅用于 1.2s 误触防抖）
        var lastTreatAt: Date?
    }

    /// 角色专属投喂/互动返回结果
    public struct CharacterTreatEffect: Sendable, Equatable {
        public let debounced: Bool
        /// 当前存在审批等待或尚未衰减的新报错时为 true（不加碗数、不播干饭语音、不覆盖告警气泡）
        public let blockedByUrgentAlert: Bool
        /// 大肥鱼 / 双子猫娘单顿吃满上限进入吃撑拒绝态（不加份数、改播揉圆肚摆手动画与求饶气泡）
        public let isTooFull: Bool
        public let pose: LitePose
        public let voiceRelativePath: String?
        public let dailyCount: Int
        public let isUpgraded: Bool
        public let bubble: BubbleMessage?
        public let snapshot: PetSnapshot

        public init(
            debounced: Bool,
            blockedByUrgentAlert: Bool,
            isTooFull: Bool = false,
            pose: LitePose,
            voiceRelativePath: String?,
            dailyCount: Int,
            isUpgraded: Bool,
            bubble: BubbleMessage?,
            snapshot: PetSnapshot
        ) {
            self.debounced = debounced
            self.blockedByUrgentAlert = blockedByUrgentAlert
            self.isTooFull = isTooFull
            self.pose = pose
            self.voiceRelativePath = voiceRelativePath
            self.dailyCount = dailyCount
            self.isUpgraded = isUpgraded
            self.bubble = bubble
            self.snapshot = snapshot
        }
    }

    public private(set) var config: AppConfig
    var sessions: [String: ConversationSessionState] = [:]
    var subagentConversationIds: Set<String> = []
    var subagentInsertionOrder: [String] = []
    var currentBubble: BubbleMessage?
    var previewOverride: PreviewOverride?
    var alertHistory: [AlertHistoryItem] = []
    var careEngine: GrowthCareEngine
    var treatProgressByPersona: [PersonaVoice: CharacterTreatProgress] = [:]
    var isDragged: Bool = false
    var isSittingOnWindow: Bool = false
    var isChasingToy: Bool = false
    var transientActivity: PetActivity?
    var transientActivityExpiresAt: Date?
    var lastContinuousPetAt: Date?
    var lastSourceApp: String?
    var lastUpdatedAt: Date

    public init(config: AppConfig = .default, now: Date = Date()) {
        self.config = config
        self.careEngine = GrowthCareEngine(now: now)
        self.lastUpdatedAt = now
    }

    public func updateConfig(_ newConfig: AppConfig, now: Date = Date()) {
        let personaChanged = newConfig.personaVoice != config.personaVoice
        self.config = newConfig
        guard personaChanged else { return }

        // 切角色时清掉旧试播、先剥离挂起气泡中不属于新角色的按钮，再清理非告警气泡并按需唤起待办告警
        previewOverride = nil
        for id in sessions.keys {
            if let action = sessions[id]?.heldBubble?.action, !action.matches(persona: newConfig.personaVoice) {
                sessions[id]?.heldBubble?.action = nil
                sessions[id]?.heldBubble?.isFollowUpAction = false
            }
        }
        if let bubble = currentBubble {
            if !bubble.isAlert {
                currentBubble = nil
                raiseHeldBubble(now: now)
            } else if let action = bubble.action, !action.matches(persona: newConfig.personaVoice) {
                var cleaned = bubble
                cleaned.action = nil
                cleaned.isFollowUpAction = false
                currentBubble = cleaned
            }
        }
        lastUpdatedAt = now
    }

    /// 与 PetSnapshot.hasUrgentInterruption 严格 1:1 等价的内部紧急状态判定
    func hasUrgentInterruption(now: Date) -> Bool {
        if let preview = previewOverride, preview.expiresAt > now,
           preview.needsYou || preview.mood == .apologizing {
            return true
        }
        if sessions.values.contains(where: { $0.mood == .apologizing }) {
            return true
        }
        return sessions.values.contains {
            $0.conversationId != "preview" && $0.unreadAlerts > 0 && $0.alertPhase == .needsYou
        }
    }

    public func sessionState(for conversationId: String) -> ConversationSessionState? {
        sessions[conversationId]
    }

    /// 导出供按需轻聊可选使用的只读状态摘要（仅用于本机回环端点，不包含敏感文件或源码内容）
    public func quickChatContextSnapshot(now: Date = Date()) -> QuickChatContextSnapshot {
        let snap = snapshot(now: now)
        let latestSession = sessions.values.max(by: { $0.lastUpdatedAt < $1.lastUpdatedAt })
        return QuickChatContextSnapshot(
            mood: snap.mood,
            activity: snap.activity,
            activeSessionCount: snap.activeSessionCount,
            unreadCount: snap.unreadCount,
            latestProject: latestSession?.project ?? snap.bubble?.project,
            latestToolName: latestSession?.toolName,
            latestStatusMessage: latestSession?.statusMessage,
            latestBubbleTitle: snap.bubble?.title,
            latestBubbleBody: snap.bubble?.body
        )
    }

    private var totalUnreadCount: Int {
        sessions.values.reduce(0) { $0 + $1.unreadAlerts }
    }

    private func resolvedActivity(now: Date) -> PetActivity {
        if isDragged {
            return .dragged
        }
        if let transient = transientActivity,
           let expiresAt = transientActivityExpiresAt,
           expiresAt > now {
            return transient
        }
        if isChasingToy {
            return .chasing
        }
        if isSittingOnWindow {
            return .sitting
        }
        return .none
    }

    public func snapshot(now: Date = Date()) -> PetSnapshot {
        let activePreview: PreviewOverride? = {
            guard let preview = previewOverride, preview.expiresAt > now else { return nil }
            return preview
        }()

        let activeBubble: BubbleMessage?
        if let preview = activePreview {
            if let bubble = preview.bubble, bubble.expiresAt > now {
                activeBubble = bubble
            } else {
                activeBubble = nil
            }
        } else if let bubble = currentBubble, bubble.expiresAt > now {
            activeBubble = bubble
        } else {
            activeBubble = nil
        }

        let aggregatedMood = activePreview?.mood ?? (sessions.values.map(\.mood).max() ?? .idle)
        let activeCount = sessions.values.filter { $0.mood != .idle }.count
        let activity = resolvedActivity(now: now)
        let unread = totalUnreadCount
        let effectivePose = PetActivityMatrix.resolve(
            mood: aggregatedMood,
            activity: activity,
            hasUnreadAlert: unread > 0
        )
        let persona = config.personaVoice
        return PetSnapshot(
            mood: aggregatedMood,
            activity: activity,
            effectivePose: effectivePose,
            activeSessionCount: activeCount,
            bubble: activeBubble?.voiced(by: persona),
            unreadCount: unread,
            headpatCount: careEngine.headpatCount,
            lastSourceApp: lastSourceApp,
            recentAlerts: alertHistory.map { $0.voiced(by: persona) },
            unreadAgents: AgentKind.allCases.filter { kind in sessions.values.contains { $0.agent == kind && $0.unreadAlerts > 0 } },
            unreadAlertIDs: Set(sessions.values.filter { $0.unreadAlerts > 0 }.compactMap(\.alertBubbleID)),
            conversations: conversationSummaries(now: now),
            previewNeedsYou: activePreview?.needsYou ?? false,
            previewSleepy: activePreview?.sleepy ?? false,
            hasActiveSessionError: sessions.values.contains { $0.mood == .apologizing },
            lastUpdatedAt: lastUpdatedAt
        )
    }

    /// 无害试播：短暂覆写展示态与非告警气泡，不写 sessions / 未读 / 提醒历史 / 久坐计时
    @discardableResult
    public func preview(_ kind: PreviewKind, now: Date = Date()) -> EventEffect {
        let baseDuration = max(config.bubbleDisplaySeconds, 6.0)
        let mood: PetMood
        let needsYou: Bool
        var sleepy = false
        let duration: TimeInterval
        let bubble: BubbleMessage?
        let soundCue: SoundCue?
        let voicePhraseKey: VoicePhraseKey?
        let voiceText: String?

        switch kind {
        case .mood(.idle):
            mood = .idle
            needsYou = false
            duration = baseDuration
            bubble = nil
            soundCue = nil
            voicePhraseKey = nil
            voiceText = nil
        case .mood(.thinking):
            mood = .thinking
            needsYou = false
            duration = baseDuration
            let body = "正在努力思考最优方案中喵…"
            bubble = makeBubble(title: "思考中", body: body, mood: .thinking, project: nil, sourceApp: nil, now: now, isAlert: false, displaySeconds: duration)
            soundCue = nil
            voicePhraseKey = nil
            voiceText = nil
        case .mood(.coding):
            mood = .coding
            needsYou = false
            duration = baseDuration
            let body = "全速敲代码执行工具中 ✦"
            bubble = makeBubble(title: "干活中", body: body, mood: .coding, project: nil, sourceApp: nil, now: now, isAlert: false, displaySeconds: duration)
            soundCue = nil
            voicePhraseKey = nil
            voiceText = nil
        case .mood(.celebrating):
            mood = .celebrating
            needsYou = false
            duration = baseDuration
            let body = "任务完成啦！主人快来看看喵 ★"
            bubble = makeBubble(title: "任务完成", body: body, mood: .celebrating, project: nil, sourceApp: nil, now: now, isAlert: false, displaySeconds: duration)
            soundCue = .completion
            voicePhraseKey = .stopOk
            voiceText = body
        case .mood(.apologizing):
            mood = .apologizing
            needsYou = false
            duration = baseDuration
            let body = "呜呜出错啦，需要主人确认一下喵…"
            bubble = makeBubble(title: "需要关注", body: body, mood: .apologizing, project: nil, sourceApp: nil, now: now, isAlert: false, displaySeconds: duration)
            soundCue = .apology
            voicePhraseKey = .stopError
            voiceText = body
        case .waiting:
            mood = .thinking
            needsYou = true
            duration = baseDuration
            let body = "有件事等你拿主意，主人快来看看喵～"
            bubble = makeBubble(title: "等你确认", body: body, mood: .thinking, project: nil, sourceApp: nil, now: now, isAlert: false, displaySeconds: duration)
            soundCue = .attention
            voicePhraseKey = .approvalWait
            voiceText = body
        case .sleepy:
            mood = .idle
            needsYou = false
            sleepy = true
            duration = 12.0
            bubble = nil
            soundCue = nil
            voicePhraseKey = nil
            voiceText = nil
        case .sedentary:
            mood = .celebrating
            needsYou = false
            duration = baseDuration
            let body = "主人已经坐很久啦，快站起来喝口水、伸个懒腰活动一下喵～"
            bubble = makeBubble(title: "久坐提醒 ☕", body: body, mood: .celebrating, project: nil, sourceApp: nil, now: now, isAlert: false, displaySeconds: duration)
            soundCue = .attention
            voicePhraseKey = .sedentary
            voiceText = body
        }

        previewOverride = PreviewOverride(
            mood: mood,
            needsYou: needsYou,
            sleepy: sleepy,
            bubble: bubble,
            expiresAt: now.addingTimeInterval(duration)
        )
        return EventEffect(
            debounced: false,
            soundCue: soundCue,
            voicePhraseKey: voicePhraseKey,
            voiceText: voiceText,
            bubble: bubble?.voiced(by: config.personaVoice),
            snapshot: snapshot(now: now)
        )
    }

    @discardableResult
    public func expirePreviewIfNeeded(now: Date = Date()) -> PetSnapshot? {
        guard let preview = previewOverride, preview.expiresAt <= now else { return nil }
        previewOverride = nil
        return snapshot(now: now)
    }

    @discardableResult
    public func handle(_ event: PetEvent, now: Date? = nil) -> EventEffect {
        let timestamp = now ?? event.timestamp
        pruneStaleSessions(now: timestamp)

        if event.kind == .ping || event.kind == .wake {
            return EventEffect(
                debounced: false,
                soundCue: nil,
                bubble: nil,
                snapshot: snapshot(now: timestamp)
            )
        }

        // WHY-NOT: Antigravity 子智能体拥有独立 conversationId 且会触发完整生命周期与 Stop(fullyIdle:true)。
        // 必须全生命周期静默并立即清理可能残留的 sessions/pendingTools，绝不能只在 Stop return 导致僵尸会话卡在 coding 或触发卡审批误报；
        // 同时禁止将缺省哨兵 ID "default" 记入全局黑名单，防止污染无 ID 调试/正常事件。
        let canCacheSubagentId = !event.conversationId.isEmpty && event.conversationId != "default"
        if event.isSubagent && canCacheSubagentId && !subagentConversationIds.contains(event.conversationId) {
            if subagentConversationIds.count >= 256 {
                let evictCount = subagentInsertionOrder.count / 2
                if evictCount > 0 {
                    for evicted in subagentInsertionOrder.prefix(evictCount) {
                        subagentConversationIds.remove(evicted)
                    }
                    subagentInsertionOrder.removeFirst(evictCount)
                }
            }
            subagentConversationIds.insert(event.conversationId)
            subagentInsertionOrder.append(event.conversationId)
        }
        if event.isSubagent || (canCacheSubagentId && subagentConversationIds.contains(event.conversationId)) {
            sessions.removeValue(forKey: event.conversationId)
            lastUpdatedAt = timestamp
            return EventEffect(
                debounced: false,
                soundCue: nil,
                bubble: nil,
                snapshot: snapshot(now: timestamp)
            )
        }

        // WHY-NOT: 跨工具嵌套或无头 CLI 属于“单次调用静默”，绝不可写入 subagentConversationIds 永久黑名单，
        // 也不可删除同 conversationId 既有的交互会话，否则 --conversation/--resume 续调后切回桌面端会永久失声，
        // 且 NEKO_SILENT=0 逃生阀也无法即时生效。
        if event.silenceReason != nil {
            return EventEffect(
                debounced: false,
                soundCue: nil,
                bubble: nil,
                snapshot: snapshot(now: timestamp)
            )
        }

        // WHY-NOT: 防抖仅限 PreInvocation/PreToolUse；Stop 与 Notification 绝不能节流或去重，避免吞掉任务完成提醒。
        if event.kind == .preInvocation || event.kind == .preToolUse {
            if let existing = sessions[event.conversationId],
               let lastDebounced = existing.lastDebouncedEventAt,
               timestamp.timeIntervalSince(lastDebounced) < config.debounceIntervalSeconds,
               existing.lastEventKind == event.kind,
               existing.lastDebouncedToolCallId == event.toolCallId {
                return EventEffect(
                    debounced: true,
                    soundCue: nil,
                    bubble: nil,
                    snapshot: snapshot(now: timestamp)
                )
            }
        }

        // 真实事件到达时结束设置页试播，避免试播盖住刚到的真实 AI 状态
        previewOverride = nil

        var soundCue: SoundCue?
        var voicePhraseKey: VoicePhraseKey?
        var voiceText: String?
        var newBubble: BubbleMessage?
        var session = sessions[event.conversationId] ?? ConversationSessionState(
            conversationId: event.conversationId,
            mood: .idle,
            lastEventKind: event.kind,
            lastUpdatedAt: timestamp
        )

        if let project = event.project {
            session.project = project
        }
        if let title = event.title {
            session.title = title
        }
        if let sourceApp = event.sourceApp {
            session.sourceApp = sourceApp
            lastSourceApp = sourceApp
        }
        if let agent = event.agent {
            session.agent = agent
        }
        if let toolName = event.toolName {
            session.toolName = toolName
        }

        if !event.isInnerAgent {
            session.deferredStop = nil
        }
        switch event.kind {
        case .preInvocation:
            let hadSessionUnread = session.unreadAlerts > 0
            // WHY-NOT: celebrating/apologizing 可能已按 TTL 自动回落为 .idle 但仍保留 unreadAlerts；
            // 新回合 PreInvocation 必须按 unreadAlerts > 0 直接回收旧未读，杜绝未读残留堆积。
            if session.unreadAlerts > 0 {
                session.unreadAlerts = 0
            }
            // 超时回落后又直接来新回合，说明上一轮是被中断的（没收到 Stop），重新计时；等后台任务的除外
            if session.workStartedAt == nil || (session.mood == .idle && !session.awaitingBackground) {
                session.workStartedAt = timestamp
            }
            session.awaitingBackground = false
            session.mood = .thinking
            session.moodGeneration &+= 1
            session.lastDebouncedEventAt = timestamp
            session.lastDebouncedToolCallId = nil
            ApprovalTracker.endMainLoopTools(in: &session)
            session.alertIsApproval = false
            session.statusMessage = event.message ?? "正在思考中…"
            retractAlertBubble(of: session)
            // Stop Guard 拦截续跑或新回合开始回收旧未读后，若已无其他未读则顺手清除残留告警/完成气泡
            if hadSessionUnread && event.message == nil {
                sessions[event.conversationId] = session
                if totalUnreadCount == 0, currentBubble?.isAlert == true {
                    currentBubble = nil
                }
            }
            if let message = event.message {
                newBubble = makeBubble(
                    title: "思考中",
                    body: message,
                    mood: .thinking,
                    project: session.displayName,
                    sourceApp: session.sourceApp,
                    agent: session.agent,
                    now: timestamp,
                    isAlert: false
                )
            }

        case .preToolUse:
            if session.workStartedAt == nil {
                session.workStartedAt = timestamp
            }
            ApprovalTracker.dropFinishedCodexTools(in: &session, event: event, timestamp: timestamp)
            ApprovalTracker.dropAnsweredApprovals(in: &session, event: event, timestamp: timestamp)
            withdrawAlertIfResumed(&session, by: event)
            session.mood = .coding
            session.moodGeneration &+= 1
            session.lastDebouncedEventAt = timestamp
            session.lastDebouncedToolCallId = event.toolCallId
            ApprovalTracker.registerPendingTool(in: &session, event: event, timestamp: timestamp, config: config)

            let toolLabel = event.toolName.map { "执行 \($0)" } ?? "处理任务中…"
            session.statusMessage = event.message ?? toolLabel
            if let message = event.message {
                newBubble = makeBubble(
                    title: "干活中",
                    body: message,
                    mood: .coding,
                    project: session.displayName,
                    sourceApp: session.sourceApp,
                    agent: session.agent,
                    now: timestamp,
                    isAlert: false
                )
            }

        case .postToolUse:
            ApprovalTracker.resolvePendingTool(in: &session, toolCallId: event.toolCallId, toolName: event.toolName)
            withdrawAlertIfResumed(&session, by: event)
            // WHY-NOT: PostToolUse 携带 error 是 Agent 自主试错/修错的正常中间过程，绝不可在此弹窗报警或累加未读，
            // 否则会出现“频繁报执行出错、切回来一看 Agent 早就自己修好”的严重误报；仅在 Stop(ERROR) 时才向用户告警。
            session.mood = session.hasPendingTools ? .coding : .thinking
            session.moodGeneration &+= 1
            session.statusMessage = session.hasPendingTools ? "仍有工具执行中…" : "继续思考中…"

        case .stop:
            // 子智能体结束：主循环早就收尾的，别把「完成了」又变回「干活中」；还在干的，也别动它正等审批的工具
            if event.isSubagentStop {
                if session.workStartedAt != nil {
                    session.mood = .coding
                    session.moodGeneration &+= 1
                }
                break
            }
            ApprovalTracker.endMainLoopTools(in: &session)
            if session.alertIsApproval {
                session.alertIsApproval = false
                session.unreadAlerts = 0
            }
            session.lastDebouncedEventAt = nil
            session.lastDebouncedToolCallId = nil

            let canceled = isCanceledStatus(event.status, reason: event.terminationReason)
            let failed = !canceled && isErrorStatus(event.status)

            let digest = failed || !config.replyDigestEnabled ? nil : event.reply.flatMap(ReplyDigest.init)
            // 后台还在跑，但话里在问你：现在就得叫你，不能等后台跑完
            let asksUser = digest?.asksUser == true && !canceled

            // WHY-NOT: Antigravity 在后台任务/子智能体仍在运行、主循环暂时挂起等唤醒时会发送 Stop(fullyIdle: false)，
            // 此时任务并未完成且 Antigravity 自身不会响铃；必须静默保持干活态，严禁弹完成气泡或累加未读。
            if event.fullyIdle == false && !failed && !canceled && !asksUser {
                session.awaitingBackground = true
                session.mood = .coding
                session.moodGeneration &+= 1
                session.statusMessage = "后台任务运行中…"
                break
            }

            // Claude Code 开着后台命令就停下：跑完会自己醒来接着干，到时候才算完成；期间一有动静就作废
            let isNewBackground = event.wakeAt != nil || !event.backgroundIDs.isSubset(of: session.reportedBackgroundIDs)
            if event.hasBackgroundCommand && isNewBackground && !failed && !canceled && !asksUser {
                session.deferredStop = event
                session.awaitingBackground = true
                session.mood = .coding
                session.moodGeneration &+= 1
                session.statusMessage = "等后台命令结果…"
                break
            }

            let workedSeconds = session.workStartedAt.map { max(0.0, timestamp.timeIntervalSince($0)) } ?? 0.0
            session.workStartedAt = nil
            session.awaitingBackground = false
            if canceled {
                session.mood = .idle
                session.moodGeneration &+= 1
                session.unreadAlerts = 0
                session.statusMessage = nil
                break
            }

            let targetMood: PetMood = failed ? .apologizing : (event.isBackgroundOverdue ? .thinking : .celebrating)
            session.mood = targetMood
            session.moodGeneration &+= 1
            // 被 Stop Guard 拦下续跑后再次停下，仍是同一件事，不重复累加未读
            if event.continuationActive != true || session.unreadAlerts == 0 {
                session.unreadAlerts += 1
            }
            let needsUser = asksUser || event.isBackgroundOverdue
            session.alertPhase = failed ? .failed : (needsUser ? .needsYou : .done)
            soundCue = failed ? .apology : (needsUser ? .attention : .completion)

            let title = event.isBackgroundOverdue ? "后台还在跑" : asksUser ? "等你拿主意"
                : session.agent == nil ? (failed ? "任务异常" : "任务完成") : (failed ? "出错了" : "完成了")
            let defaultBody = failed ? "任务执行中断或报错了，主人快来看看喵～" : "任务完成啦，主人快来看喵！"
            var body = event.message ?? digest?.line ?? defaultBody
            let isLongTask = workedSeconds >= PetRoomDirector.longTaskCelebrationThreshold
            if isLongTask && !needsUser {
                body = "\(body)\n这次跑了 \(Self.durationText(workedSeconds))"
            }
            // 回复内容只显示不朗读，免得在外面被念出来
            voicePhraseKey = failed ? .stopError : (needsUser ? .approvalWait : .stopOk)
            voiceText = asksUser ? "有件事要你拿主意，主人快来看看喵～" : (digest == nil ? body : defaultBody)
            session.statusMessage = body
            newBubble = makeBubble(
                title: title,
                body: body,
                mood: targetMood,
                project: session.displayName,
                sourceApp: session.sourceApp,
                agent: session.agent,
                now: timestamp,
                isAlert: true,
                // 还有别的对话在等你时，普通完成冒个泡就让位
                displaySeconds: needsUser || (isLongTask && (failed || !hasHeldBubble(except: event.conversationId, now: timestamp)))
                    ? config.longTaskAlertDisplaySeconds : nil
            )

        case .notification:
            // 权限窗弹出时已经叫过你了，几秒后跟来的同一条通知不再重复叫
            if event.notificationType == "permission_prompt", ApprovalTracker.absorbsPermissionNotice(in: &session) {
                break
            }
            session.alertIsApproval = false
            let failed = isErrorStatus(event.status)
            let targetMood: PetMood = failed ? .apologizing : max(session.mood, .thinking)
            session.mood = targetMood
            session.unreadAlerts += 1
            session.alertPhase = failed ? .failed : .needsYou
            soundCue = failed ? .apology : .attention
            let body = event.message ?? "有一条新提醒，需要你确认一下喵～"
            voicePhraseKey = failed ? .stopError : .approvalWait
            voiceText = body
            session.statusMessage = body
            newBubble = makeBubble(
                title: failed ? "异常提醒" : (session.agent == nil ? "新提醒" : "在等你"),
                body: body,
                mood: targetMood,
                project: session.displayName,
                sourceApp: session.sourceApp,
                agent: session.agent,
                now: timestamp,
                isAlert: true,
                displaySeconds: failed ? nil : config.longTaskAlertDisplaySeconds
            )

        case .idle:
            session.pendingTools.removeAll()
            session.mood = .idle
            session.moodGeneration &+= 1
            session.workStartedAt = nil
            session.awaitingBackground = false
            session.unreadAlerts = 0
            session.lastDebouncedEventAt = nil
            session.lastDebouncedToolCallId = nil
            session.statusMessage = nil

        case .ping, .wake:
            break
        }

        session.lastEventKind = event.kind
        session.lastUpdatedAt = timestamp
        sessions[event.conversationId] = session
        lastUpdatedAt = timestamp

        newBubble?.conversationId = event.conversationId
        if let newBubble {
            currentBubble = newBubble
            recordAlertIfNeeded(newBubble)
            if newBubble.isAlert {
                sessions[event.conversationId]?.alertBubbleID = newBubble.id
                sessions[event.conversationId]?.alertedAt = timestamp
                sessions[event.conversationId]?.heldBubble = session.alertPhase == .needsYou ? newBubble : nil
            }
        }

        return EventEffect(
            debounced: false,
            soundCue: soundCue,
            voicePhraseKey: voicePhraseKey,
            voiceText: voiceText,
            bubble: newBubble,
            snapshot: snapshot(now: timestamp)
        )
    }

    /// 分级卡审批巡检：仅针对可能弹窗审批的挂起工具，按快速 15s / 慢速 60s 温和提醒一次（同秒多会话全量入历史）
    @discardableResult
    public func evaluatePendingApprovals(now: Date = Date()) -> EventEffect? {
        let triggeredBubbles = ApprovalTracker.evaluateTimeouts(
            sessions: &sessions,
            config: config,
            now: now,
            makeBubble: { self.makeBubble(title: $0, body: $1, mood: $2, project: $3, sourceApp: $4, agent: $5, now: $6, isAlert: $7, displaySeconds: $8) }
        )
        guard let latestBubble = triggeredBubbles.last else {
            return nil
        }

        lastUpdatedAt = now
        for bubble in triggeredBubbles {
            recordAlertIfNeeded(bubble)
        }
        currentBubble = latestBubble
        return EventEffect(
            debounced: false,
            soundCue: .attention,
            voicePhraseKey: .approvalWait,
            voiceText: latestBubble.body,
            bubble: latestBubble,
            snapshot: snapshot(now: now)
        )
    }

    /// 久坐提醒巡检
    @discardableResult
    public func evaluateSedentaryReminder(now: Date = Date()) -> EventEffect? {
        guard careEngine.isSedentaryDue(config: config, now: now) else { return nil }
        return triggerSedentaryReminderNow(now: now)
    }

    /// 立即触发久坐提醒（轻提示：播报提示音与语音、展示临时气泡后自动消散，不加未读红点/右上角角标、不入提醒历史）
    @discardableResult
    public func triggerSedentaryReminderNow(now: Date = Date()) -> EventEffect {
        careEngine.resetSedentaryTimer(now: now)
        lastUpdatedAt = now
        let body = "主人已经坐很久啦，快站起来喝口水、伸个懒腰活动一下喵～"
        let bubble = makeBubble(
            title: "久坐提醒 ☕",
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
            soundCue: .attention,
            voicePhraseKey: .sedentary,
            voiceText: body,
            bubble: bubble,
            snapshot: snapshot(now: now)
        )
    }

    public func resetSedentaryTimer(now: Date = Date()) {
        careEngine.resetSedentaryTimer(now: now)
    }

    @discardableResult
    public func handleHeadpat(now: Date = Date()) -> EventEffect {
        handlePoke(region: "head", now: now)
    }

    @discardableResult
    public func handlePoke(region: String, now: Date = Date()) -> EventEffect {
        previewOverride = nil
        guard let outcome = careEngine.handlePoke(region: region, config: config, now: now) else {
            return EventEffect(
                debounced: true,
                soundCue: nil,
                bubble: nil,
                snapshot: snapshot(now: now)
            )
        }
        lastUpdatedAt = now
        let bubble = BubbleMessage(
            title: outcome.title,
            body: outcome.reply,
            mood: .celebrating,
            project: nil,
            createdAt: now,
            expiresAt: now.addingTimeInterval(outcome.bubbleDuration),
            isAlert: false
        )
        currentBubble = bubble
        return EventEffect(
            debounced: false,
            soundCue: outcome.soundCue,
            voicePhraseKey: outcome.voiceKey,
            voiceText: outcome.reply,
            bubble: bubble,
            snapshot: snapshot(now: now)
        )
    }

    @discardableResult
    public func acknowledgeAlerts(now: Date = Date()) -> PetSnapshot {
        previewOverride = nil
        currentBubble = nil
        for (id, var session) in sessions {
            session.unreadAlerts = 0
            if session.mood == .celebrating || (session.mood == .apologizing && !session.hasPendingTools) {
                session.mood = .idle
                session.lastUpdatedAt = now
            } else if session.mood == .apologizing && session.hasPendingTools {
                session.mood = .coding
                session.lastUpdatedAt = now
            }
            sessions[id] = session
        }
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    @discardableResult
    public func dismissBubble(now: Date = Date()) -> PetSnapshot {
        currentBubble = nil
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    @discardableResult
    public func expireBubbleIfNeeded(now: Date = Date()) -> PetSnapshot {
        if let preview = previewOverride, preview.expiresAt <= now {
            previewOverride = nil
        }
        if let bubble = currentBubble, bubble.expiresAt <= now {
            currentBubble = nil
            raiseHeldBubble(now: now)
        }
        return snapshot(now: now)
    }

    /// 清空最近 20 条关键提醒环形历史
    @discardableResult
    public func clearAlertHistory(now: Date = Date()) -> PetSnapshot {
        alertHistory.removeAll()
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    /// 按历史条目 ID 重新展示提醒气泡（不重新累加未读计数）
    @discardableResult
    public func recallAlert(id: UUID, now: Date = Date()) -> (item: AlertHistoryItem?, snapshot: PetSnapshot) {
        guard let item = alertHistory.first(where: { $0.id == id }) else {
            return (nil, snapshot(now: now))
        }
        currentBubble = BubbleMessage(
            title: item.title,
            body: item.body,
            mood: item.mood,
            project: item.project,
            sourceApp: item.sourceApp,
            agent: item.agent,
            createdAt: now,
            expiresAt: now.addingTimeInterval(config.alertBubbleDisplaySeconds),
            isAlert: false
        )
        currentBubble?.conversationId = item.conversationId
        lastUpdatedAt = now
        return (item, snapshot(now: now))
    }

    /// 关键提醒环形缓存写入（仅收口 isAlert == true 的提醒，最新在前，上限 20 条）
    func recordAlertIfNeeded(_ bubble: BubbleMessage) {
        guard bubble.isAlert else { return }
        alertHistory.insert(AlertHistoryItem(from: bubble), at: 0)
        if alertHistory.count > Self.maxAlertHistoryCount {
            alertHistory.removeLast(alertHistory.count - Self.maxAlertHistoryCount)
        }
    }

    /// 查询指定会话本轮已持续工作的时长（供小房间在 Stop 到达前读取以做分级庆祝）
    public func activeWorkDuration(for conversationId: String, now: Date = Date()) -> TimeInterval {
        guard let started = sessions[conversationId]?.workStartedAt else { return 0.0 }
        return max(0.0, now.timeIntervalSince(started))
    }

    /// 定时衰减与工作心跳超时巡检（CAS 防竞态）：
    /// 1) celebrating 满 10s / apologizing 满 25s 自动将 mood 回落为 .idle，同时严格保留 unreadAlerts 与提醒历史；
    /// 2) thinking / coding 超过 110s 未收到任何新 Hook（如 Ctrl-C / IDE 崩溃丢 Stop）自动降为 .idle 防止永久罚坐。
    @discardableResult
    public func evaluateMoodDecay(
        now: Date = Date(),
        celebratingTTL: TimeInterval = 10.0,
        apologizingTTL: TimeInterval = 25.0,
        workHeartbeatTimeout: TimeInterval = 110.0
    ) -> PetSnapshot? {
        var anyMutated = false
        for (id, existing) in sessions {
            let elapsed = now.timeIntervalSince(existing.lastUpdatedAt)
            let genSnapshot = existing.moodGeneration
            var next = existing
            var itemMutated = false
            switch existing.mood {
            case .celebrating where elapsed >= celebratingTTL:
                guard next.mood == .celebrating && next.moodGeneration == genSnapshot else { continue }
                next.mood = .idle
                next.moodGeneration &+= 1
                itemMutated = true
            case .apologizing where elapsed >= apologizingTTL:
                guard next.mood == .apologizing && next.moodGeneration == genSnapshot else { continue }
                next.mood = .idle
                next.moodGeneration &+= 1
                itemMutated = true
            case .thinking, .coding:
                if elapsed >= workHeartbeatTimeout {
                    guard (next.mood == .thinking || next.mood == .coding) && next.moodGeneration == genSnapshot else { continue }
                    next.mood = .idle
                    next.pendingTools.removeAll()
                    // WHY-NOT: 这里不能清 workStartedAt；单个工具跑超过 110 秒很常见，清掉后大任务完成时会被当成短任务，提醒一闪就没
                    next.statusMessage = nil
                    next.moodGeneration &+= 1
                    itemMutated = true
                }
            default:
                continue
            }
            if itemMutated {
                sessions[id] = next
                anyMutated = true
            }
        }
        guard anyMutated else { return nil }
        lastUpdatedAt = now
        return snapshot(now: now)
    }

    private func pruneStaleSessions(now: Date) {
        let cutoff = now.addingTimeInterval(-config.sessionStaleSeconds)
        sessions = sessions.filter { _, state in
            state.mood == .celebrating || state.mood == .apologizing || state.unreadAlerts > 0 || state.deferredStop != nil || state.lastUpdatedAt >= cutoff
        }
    }

    public static func durationText(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60.0)
        return minutes < 60 ? "\(max(1, minutes)) 分钟" : "\(minutes / 60) 小时 \(minutes % 60) 分钟"
    }

    private func isErrorStatus(_ status: String?) -> Bool {
        guard let status = status?.lowercased() else { return false }
        let errorKeywords = ["error", "fail", "failed", "abort", "timeout", "apolog"]
        return errorKeywords.contains { status.contains($0) }
    }

    private func isCanceledStatus(_ status: String?, reason: String?) -> Bool {
        let s = status?.lowercased() ?? ""
        let r = reason?.lowercased() ?? ""
        return s.contains("cancel") || r.contains("cancel")
    }

    func makeBubble(
        title: String,
        body: String,
        mood: PetMood,
        project: String?,
        sourceApp: String?,
        agent: AgentKind? = nil,
        now: Date,
        isAlert: Bool,
        displaySeconds: TimeInterval? = nil
    ) -> BubbleMessage {
        let duration = displaySeconds ?? (isAlert ? config.alertBubbleDisplaySeconds : config.bubbleDisplaySeconds)
        return BubbleMessage(
            title: title,
            body: body,
            mood: mood,
            project: project,
            sourceApp: sourceApp,
            agent: agent,
            createdAt: now,
            expiresAt: now.addingTimeInterval(duration),
            isAlert: isAlert
        )
    }
}
