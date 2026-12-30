import AppKit
import NekoCore
import NekoIPC

/// 定时巡检、本地 IPC 事件派发、审计日志与桌面交互反馈
extension AppDelegate {
    private static let auditDateFormatter = ISO8601DateFormatter()

    func startPeriodicTimer() {
        periodicCheckTimer?.invalidate()
        let interval = max(0.5, config.approvalCheckIntervalSeconds)
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.runPeriodicChecks()
            }
        }
        timer.tolerance = 0.2
        periodicCheckTimer = timer
    }

    func runPeriodicChecks() {
        if let previewExpiredSnap = stateStore.expirePreviewIfNeeded() {
            refreshUI(with: previewExpiredSnap)
        }
        if let decayedSnap = stateStore.evaluateMoodDecay() {
            refreshUI(with: decayedSnap)
        }
        let beforeActivity = stateStore.snapshot().activity
        let afterActivitySnap = stateStore.expireTransientActivityIfNeeded()
        if afterActivitySnap.activity != beforeActivity {
            refreshUI(with: afterActivitySnap)
        }
        for stop in stateStore.takeDueDeferredStops() {
            handleIncomingEvent(stop)
        }
        // 要赶在「看过即消」之前算，否则一回来碰下鼠标就全消了
        let lastInput = IDEFocusSwitcher.lastUserInputDate()
        if Date().timeIntervalSince(lastInput) >= config.awaySeconds {
            awaySince = awaySince ?? lastInput
        } else if let since = awaySince {
            awaySince = nil
            readConversationRecords()
            if let summary = stateStore.welcomeBack(awaySince: since) {
                appendAuditLine("\(Self.auditDateFormatter.string(from: Date())) kind=welcome_back unread=\(summary.unreadCount)\n")
                refreshUI(with: summary)
            }
        }
        let current = stateStore.snapshot()
        // 有未读时做 2.5s 轻节流避免每秒扫三层目录，同时保持同步契约不丢新对话标题与深链
        let readInterval = current.hasUnreadAlert ? 2.5 : config.conversationTitleRefreshSeconds
        let titlesDue = Date().timeIntervalSince(conversationRecordsReadAt) >= readInterval
        if titlesDue && (current.hasUnreadAlert || !current.conversations.isEmpty),
           let renamed = stateStore.updateConversationTitles(readConversationRecords().compactMapValues(\.title)) {
            refreshUI(with: renamed)
        }
        if current.hasUnreadAlert,
           let seen = stateStore.acknowledgeSeenAlerts(
               lastInputAt: lastInput,
               views: conversationRecords.compactMapValues(\.view),
               isFrontmost: { IDEFocusSwitcher.isSourceApplicationFrontmost(sourceApp: $0) }
           ) {
            appendAuditLine("\(Self.auditDateFormatter.string(from: Date())) kind=alert_seen unread=\(seen.unreadCount)\n")
            refreshUI(with: seen)
        }
        checkGuidedLocatorDismissal(currentSnapshot: current)
        if let approvalEffect = stateStore.evaluatePendingApprovals() {
            appendPeriodicAuditLog(source: "approval_timeout", effect: approvalEffect)
            applyEffect(approvalEffect)
        }
        if let sedentaryEffect = stateStore.evaluateSedentaryReminder() {
            appendPeriodicAuditLog(source: "sedentary", effect: sedentaryEffect)
            applyEffect(sedentaryEffect)
        }
    }

    @discardableResult
    func readConversationRecords() -> [String: ConversationRecord] {
        conversationRecords = conversationRecordReader.records()
        conversationRecordsReadAt = Date()
        return conversationRecords
    }

    func startIPCServer() {
        let server = UnixSocketServer(
            socketPath: NekoIPCDefaults.socketPath,
            dispatchQueue: .main,
            onEvent: { [weak self] event in
                Task { @MainActor in
                    self?.handleIncomingEvent(event)
                }
            },
            onReject: { [weak self] code in
                Task { @MainActor in
                    guard let self else { return }
                    let unread = self.stateStore.snapshot().unreadCount
                    self.appendAuditLine("\(Self.auditDateFormatter.string(from: Date())) kind=parse_error reason=\(code) unread=\(unread)\n")
                }
            }
        )
        do {
            try server.start()
            self.socketServer = server
            self.ipcStartError = nil
            fputs("[GeminiNekoPet] IPC 监听已就绪: \(server.socketPath)\n", stderr)
        } catch {
            let reason = String(describing: error)
            self.ipcStartError = reason
            fputs("[GeminiNekoPet] 启动 Unix Socket 服务失败: \(reason)\n", stderr)
            refreshUI(with: stateStore.snapshot())
        }
    }

    func handleIncomingEvent(_ event: PetEvent, bypassAudioGate: Bool = false) {
        if event.kind == .wake {
            handleWakeFromSecondaryLaunch()
            return
        }
        if let agent = event.agent {
            let current = agentEventStats[agent]?.count ?? 0
            agentEventStats[agent] = (count: current + 1, lastAt: event.timestamp)
        }

        let workDurationBeforeEvent = (event.kind == .stop)
            ? stateStore.activeWorkDuration(for: event.conversationId, now: event.timestamp)
            : 0.0
        var event = event
        if event.agent != nil, event.kind == .stop || event.kind == .notification {
            // 马上要弹气泡，先拿到最新标题；拿不到就沿用 Hook 带来的或项目名
            event.title = readConversationRecords()[event.conversationId]?.title ?? event.title
        }
        let effect = stateStore.handle(event)
        if effect.debounced {
            appendEventAuditLog(event: event, effect: effect, gate: "debounced")
            return
        }

        // 小房间模式下：将任务完成/报错作为一次性事件消费（按任务时长分级庆祝，不被 10s 回落截断）
        if !event.isSubagent && event.kind == .stop && event.fullyIdle != false {
            if effect.soundCue == .completion || effect.soundCue == .attention {
                windowController?.notifyRoomTaskCompleted(durationSeconds: workDurationBeforeEvent)
            } else if effect.soundCue == .apology {
                windowController?.notifyRoomTaskFailed()
            }
        }

        // 同会话收到任何非防抖的新事件（含新回合、工具结束、报错/取消/后台 Stop、idle、或后置判为子智能体）时，
        // 统一先取消该会话旧的延迟完成音，杜绝在报错/取消/续跑后 1.2s 播报过期的“任务完成”。
        let cancelReason = event.isSubagent ? "subagent_detected" : "superseded_by_\(event.kind.rawValue)"
        cancelPendingCompletionSound(for: event.conversationId, reason: cancelReason)

        if event.isSubagent {
            appendEventAuditLog(event: event, effect: effect, gate: "subagent_silenced")
            applyEffect(effect, suppressAudio: true)
            return
        }

        // 仅对外部真实 Stop 的普通完成音（.completion）做短活静音、前台静默与短延迟取消门控；
        // 报错（.apology）、后台超时与反问（.attention）一律即时响铃，不被延迟校验或前台静音吞掉。
        if event.kind == .stop {
            let isFrontmost = IDEFocusSwitcher.isSourceApplicationFrontmost(sourceApp: event.sourceApp)
            let decision = AudioGatePolicy.decideStopAudio(
                cue: effect.soundCue,
                bypassAudioGate: bypassAudioGate,
                config: config,
                workDurationSeconds: workDurationBeforeEvent,
                isSourceFrontmost: isFrontmost
            )
            appendEventAuditLog(event: event, effect: effect, gate: decision.auditLabel)
            switch decision {
            case .playImmediate:
                applyEffect(effect)
            case .silent, .muted, .quickMuted, .frontmostMuted:
                applyEffect(effect, suppressAudio: true)
            case .deferred(let delay):
                applyEffect(effect, suppressAudio: true)
                scheduleDeferredCompletionSound(
                    conversationId: event.conversationId,
                    sourceApp: event.sourceApp,
                    effect: effect,
                    delay: delay
                )
            }
            return
        }

        let gateLabel: String = {
            guard let cue = effect.soundCue else { return "silent" }
            return config.shouldPlaySound(for: cue) ? "ok" : "sound_muted"
        }()
        appendEventAuditLog(event: event, effect: effect, gate: gateLabel)
        applyEffect(effect)
    }

    func scheduleDeferredCompletionSound(
        conversationId: String,
        sourceApp: String?,
        effect: EventEffect,
        delay: TimeInterval
    ) {
        pendingCompletionSoundItems[conversationId]?.item.cancel()
        let cue = effect.soundCue ?? .completion
        let phraseKey = effect.voicePhraseKey
        let voiceText = effect.voiceText
        let convPrefix = String(conversationId.prefix(8))
        let token = UUID()
        // WHY-NOT: 必须用值类型 UUID 令牌比对，严禁在闭包内捕获 workItem 自身导致永久循环引用泄漏。
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard let active = self.pendingCompletionSoundItems[conversationId], active.token == token else {
                return
            }
            self.pendingCompletionSoundItems.removeValue(forKey: conversationId)

            let ts = Self.auditDateFormatter.string(from: Date())
            let isFrontmost = IDEFocusSwitcher.isSourceApplicationFrontmost(sourceApp: sourceApp)
            let decision = AudioGatePolicy.evaluateDeferredCompletion(
                sessionMood: self.stateStore.sessionState(for: conversationId)?.mood,
                cue: cue,
                config: self.config,
                isSourceFrontmost: isFrontmost
            )
            switch decision {
            case .staleSkipped:
                self.appendAuditLine("\(ts) kind=audio_gate conv=\(convPrefix) gate=deferred_stale_skipped\n")
            case .soundMuted:
                self.appendAuditLine("\(ts) kind=audio_gate conv=\(convPrefix) gate=deferred_sound_muted\n")
            case .frontmostMuted:
                self.appendAuditLine("\(ts) kind=audio_gate conv=\(convPrefix) gate=deferred_frontmost_muted\n")
            case .play:
                self.appendAuditLine("\(ts) kind=audio_gate conv=\(convPrefix) gate=deferred_played cue=\(cue.rawValue)\n")
                self.voiceEngine.playEffect(cue: cue, phraseKey: phraseKey, text: voiceText)
            }
        }
        pendingCompletionSoundItems[conversationId] = (token: token, item: workItem)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    func cancelPendingCompletionSound(for conversationId: String, reason: String) {
        guard let entry = pendingCompletionSoundItems.removeValue(forKey: conversationId) else {
            return
        }
        entry.item.cancel()
        let convPrefix = String(conversationId.prefix(8))
        let line = "\(Self.auditDateFormatter.string(from: Date())) kind=audio_gate conv=\(convPrefix) gate=deferred_cancelled reason=\(reason)\n"
        appendAuditLine(line)
    }

    func cancelAllPendingCompletionSounds(reason: String) {
        guard !pendingCompletionSoundItems.isEmpty else { return }
        for entry in pendingCompletionSoundItems.values {
            entry.item.cancel()
        }
        let count = pendingCompletionSoundItems.count
        pendingCompletionSoundItems.removeAll()
        let line = "\(Self.auditDateFormatter.string(from: Date())) kind=audio_gate conv=- gate=deferred_cancelled_all count=\(count) reason=\(reason)\n"
        appendAuditLine(line)
    }

    func handleWakeFromSecondaryLaunch() {
        let wasHiddenByUser = windowController?.isHiddenByUser ?? false
        windowController?.wakeFromUser()
        if windowController?.isEffectivelyHidden == false {
            let snap = stateStore.showCustomBubble(
                title: wasHiddenByUser ? "我回来啦 ♪" : "我在这里喵 ✦",
                body: wasHiddenByUser ? "已从隐藏态唤醒，继续陪你写代码喵～" : "桌宠已经在运行中啦，右键我可以打开快捷面板喵！",
                mood: .idle,
                duration: 2.8
            )
            refreshUI(with: snap)
        } else {
            refreshUI(with: stateStore.snapshot())
        }
    }

    /// 脱敏事件元数据审计日志（仅记事件类型、门控与触发状态，不记正文/代码，超过 200KB 自动截断）
    func appendEventAuditLog(event: PetEvent, effect: EventEffect, gate: String) {
        let convPrefix = String(event.conversationId.prefix(8))
        let agentStr = event.agent?.rawValue ?? "none"
        let idleStr = event.fullyIdle.map { $0 ? "true" : "false" } ?? "nil"
        let reasonStr = event.terminationReason ?? "-"
        let toolStr = event.toolName ?? "-"
        let cueStr = effect.soundCue?.rawValue ?? "none"
        let line = "\(Self.auditDateFormatter.string(from: Date())) kind=\(event.isApprovalRequest ? "permission_request" : event.kind.rawValue) agent=\(agentStr) type=\(event.notificationType ?? "-") bg=\(event.hasBackgroundCommand) conv=\(convPrefix) subagent=\(event.isSubagent) fullyIdle=\(idleStr) reason=\(reasonStr) tool=\(toolStr) debounced=\(effect.debounced) cue=\(cueStr) gate=\(gate) unread=\(effect.snapshot.unreadCount)\n"
        appendAuditLine(line)
    }

    /// 定时巡检类发声审计日志（消除 1Hz 定时提醒在 events.log 中的盲区）
    func appendPeriodicAuditLog(source: String, effect: EventEffect) {
        let cueStr = effect.soundCue?.rawValue ?? "none"
        let gateStr: String = {
            guard let cue = effect.soundCue else { return "silent" }
            return config.shouldPlaySound(for: cue) ? "ok" : "sound_muted"
        }()
        let line = "\(Self.auditDateFormatter.string(from: Date())) kind=periodic source=\(source) cue=\(cueStr) gate=\(gateStr) unread=\(effect.snapshot.unreadCount)\n"
        appendAuditLine(line)
    }

    func appendAuditLine(_ line: String) {
        let logURL = configStore.fileURL.deletingLastPathComponent().appendingPathComponent("events.log")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
           let size = attrs[.size] as? UInt64, size > 200_000 {
            // 留一份旧的，出了漏报误报才有得查
            let oldURL = logURL.appendingPathExtension("old")
            try? FileManager.default.removeItem(at: oldURL)
            try? FileManager.default.moveItem(at: logURL, to: oldURL)
            try? Data(line.utf8).write(to: logURL, options: .atomic)
            return
        }

        if FileManager.default.fileExists(atPath: logURL.path),
           let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: logURL, options: .atomic)
        }
    }

    func applyEffect(_ effect: EventEffect, headpatTriggered: Bool = false, suppressAudio: Bool = false) {
        refreshUI(
            with: effect.snapshot,
            headpatTriggered: headpatTriggered
        )
        if !suppressAudio, let cue = effect.soundCue {
            voiceEngine.playEffect(
                cue: cue,
                phraseKey: effect.voicePhraseKey,
                text: effect.voiceText
            )
        }
    }

    /// 原生立绘或有未读时的点击路由：优先消未读，无未读按垂直部位触发 head/face/body/tail 差异互动
    func handlePetTap(nx: Double, nyTopDown: Double, isDoubleClick: Bool) {
        let current = stateStore.snapshot()
        if current.hasUnreadAlert {
            acknowledgeAlerts()
            return
        }
        if isDoubleClick || nyTopDown < 0.34 {
            triggerPoke(region: "head")
        } else if nyTopDown < 0.48 {
            triggerPoke(region: "face")
        } else if nx > 0.68 && nyTopDown > 0.56 {
            triggerPoke(region: "tail")
        } else {
            triggerPoke(region: "body")
        }
    }

    func triggerPoke(region: String) {
        let effect = stateStore.handlePoke(region: region)
        guard !effect.debounced else {
            // 即使在点戳冷却内，也要同步清掉可能激活中的 previewSleepy 状态
            refreshUI(with: effect.snapshot)
            return
        }
        windowController?.triggerNativePoke(region: region)
        applyEffect(effect, headpatTriggered: true)
    }

    func previewSleepy() {
        playPreview(.sleepy)
        windowController?.previewSleepy()
    }

    func previewSedentary() {
        playPreview(.sedentary)
    }

    func previewWaiting() {
        playPreview(.waiting)
    }

    func previewMood(_ mood: PetMood) {
        playPreview(.mood(mood))
    }

    /// 设置页无害试播：只切换展示态并播对应提示音/语音，不走真实事件管线、不记日志、不改动养成或未读
    private func playPreview(_ kind: PetStateStore.PreviewKind) {
        let effect = stateStore.preview(kind)
        refreshUI(with: effect.snapshot)
        if let cue = effect.soundCue {
            voiceEngine.playEffect(
                cue: cue,
                phraseKey: effect.voicePhraseKey,
                text: effect.voiceText
            )
        }
    }

    func acknowledgeAlerts() {
        cancelAllPendingCompletionSounds(reason: "acknowledged")
        let snapshot = stateStore.acknowledgeAlerts()
        refreshUI(with: snapshot)
    }

    func handleBubbleTap() {
        let snap = stateStore.snapshot()
        // 点到定位引导气泡本身：直接收起，不重复抢切窗
        if let bubble = snap.bubble, let target = guidedLocatorTarget, bubble.id == target.bubbleId {
            guidedLocatorTarget = nil
            if let dismissed = stateStore.dismissBubble(id: bubble.id) {
                refreshUI(with: dismissed)
            }
            return
        }

        let tappedBubble = snap.bubble
        let targetSource = tappedBubble?.sourceApp ?? (snap.hasUnreadAlert ? snap.lastSourceApp : nil)
        var switchOutcome: (usedDirectLink: Bool, records: [String: ConversationRecord]) = (false, [:])
        if let sourceApp = targetSource {
            switchOutcome = switchToConversation(tappedBubble?.conversationId, agent: tappedBubble?.agent, sourceApp: sourceApp)
        }
        if let owner = stateStore.acknowledgeCurrentBubble() {
            cancelPendingCompletionSound(for: owner, reason: "acknowledged")
        }
        var updated = stateStore.snapshot()
        if !switchOutcome.usedDirectLink,
           let convId = tappedBubble?.conversationId,
           updated.bubble == nil {
            updated = showConversationLocatorIfHelpful(
                conversationId: convId,
                agent: tappedBubble?.agent,
                fallbackTitle: tappedBubble?.project,
                records: switchOutcome.records,
                currentSnapshot: updated
            )
        }
        refreshUI(with: updated)
    }

    /// 点了一条历史提醒：重新弹出完整内容，并切回那个软件
    func openRecentAlert(_ item: AlertHistoryItem) {
        guidedLocatorTarget = nil
        refreshUI(with: stateStore.recallAlert(id: item.id).snapshot)
        if let source = item.sourceApp {
            _ = switchToConversation(item.conversationId, agent: item.agent, sourceApp: source)
        }
    }

    /// 切回来源软件；它支持的话直接打开那个对话
    @discardableResult
    private func switchToConversation(
        _ id: String?,
        agent: AgentKind?,
        sourceApp: String
    ) -> (usedDirectLink: Bool, records: [String: ConversationRecord]) {
        let records = id != nil ? readConversationRecords() : [:]
        let record = id.flatMap { records[$0] }
        let url = id.flatMap { agent?.conversationURL(id: $0) ?? record?.openURL }
        IDEFocusSwitcher.switchToApplication(sourceApp: sourceApp, conversationURL: url) { [weak self] result in
            self?.appendAuditLine("\(Self.auditDateFormatter.string(from: Date())) kind=switch_app link=\(url != nil) result=\(result)\n")
        }
        return (url != nil, records)
    }

    /// 点了对话列表里的一行：切回那个软件，并只把这一个标为看过
    func openConversation(_ conversation: ConversationSummary) {
        var switchOutcome: (usedDirectLink: Bool, records: [String: ConversationRecord]) = (false, [:])
        if let sourceApp = conversation.sourceApp {
            switchOutcome = switchToConversation(conversation.id, agent: conversation.agent, sourceApp: sourceApp)
        }
        cancelPendingCompletionSound(for: conversation.id, reason: "acknowledged")
        var updated = stateStore.acknowledgeConversation(conversation.id)
        if !switchOutcome.usedDirectLink, updated.bubble == nil {
            updated = showConversationLocatorIfHelpful(
                conversationId: conversation.id,
                agent: conversation.agent,
                fallbackTitle: conversation.name,
                records: switchOutcome.records,
                currentSnapshot: updated
            )
        }
        refreshUI(with: updated)
    }

    /// 当来源软件暂不支持直达指定对话（如 Antigravity）且目标并非唯一停留对话时，
    /// 在桌宠头顶短暂保留 10 秒静音定位提示，帮用户 1 秒对号左侧对话列表；点中使查看时间变新即自动收起。
    private func showConversationLocatorIfHelpful(
        conversationId: String,
        agent: AgentKind?,
        fallbackTitle: String?,
        records: [String: ConversationRecord],
        currentSnapshot: PetSnapshot
    ) -> PetSnapshot {
        let views = records.compactMapValues(\.view)
        guard ConversationLocatorPolicy.shouldShowLocator(targetId: conversationId, views: views) else {
            guidedLocatorTarget = nil
            return currentSnapshot
        }
        let record = records[conversationId]
        let rawTitle = (record?.title ?? fallbackTitle)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !rawTitle.isEmpty else {
            guidedLocatorTarget = nil
            return currentSnapshot
        }
        let next = stateStore.showCustomBubble(
            title: "请到左侧点开",
            body: "「\(rawTitle)」",
            mood: .idle,
            agent: agent,
            conversationId: conversationId,
            duration: 10.0
        )
        if let bubbleId = next.bubble?.id {
            guidedLocatorTarget = (
                bubbleId: bubbleId,
                conversationId: conversationId,
                baselineViewedAt: record?.view?.viewedAt
            )
        }
        return next
    }

    /// 定位引导气泡挂着时每 1 秒核对一次：只有检测到用户把目标对话的查看时间推进到比弹出时更新，才立即自动收起
    private func checkGuidedLocatorDismissal(currentSnapshot: PetSnapshot) {
        guard let target = guidedLocatorTarget else { return }
        guard currentSnapshot.bubble?.id == target.bubbleId else {
            guidedLocatorTarget = nil
            return
        }
        let views = readConversationRecords().compactMapValues(\.view)
        if ConversationLocatorPolicy.hasUserOpenedTarget(
            targetId: target.conversationId,
            baselineViewedAt: target.baselineViewedAt,
            views: views
        ) {
            guidedLocatorTarget = nil
            if let dismissed = stateStore.dismissBubble(id: target.bubbleId) {
                refreshUI(with: dismissed)
            }
        }
    }

    func handleContinuousPetting() {
        let effect = stateStore.triggerContinuousPetting()
        if config.shown.renderMode == .sprite {
            windowController?.triggerNativePoke(region: "head")
        }
        if !effect.debounced {
            applyEffect(effect, headpatTriggered: true)
        } else {
            refreshUI(with: effect.snapshot, headpatTriggered: true)
        }
    }


    func expireBubbleIfNeeded() {
        let snapshot = stateStore.expireBubbleIfNeeded()
        refreshUI(with: snapshot)
    }
}
