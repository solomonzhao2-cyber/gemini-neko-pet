import AppKit
import NekoCore

/// 养成、番茄钟、轻聊、快捷键、全屏显隐与外观缩放等用户动作响应
extension AppDelegate {
    func handleWindowSittingChanged(sitting: Bool, ownerName: String?) {
        let snap = stateStore.setWindowSitting(sitting)
        if sitting, let ownerName {
            let withBubble = stateStore.showCustomBubble(
                title: "窗沿小憩 ♪",
                body: "跳到「\(ownerName)」顶边坐好啦，晃晃小腿陪你写代码喵～",
                mood: .idle,
                duration: 2.8
            )
            refreshUI(with: withBubble)
        } else {
            refreshUI(with: snap)
        }
    }

    /// 逗猫棒、毛线球、坐具、跳窗都靠移动桌宠窗口实现，在小房间里会把整间房拖走。
    /// 所以先让她走出房间回到桌面，等窗口缩回桌宠大小再开始；本来就在桌面则立即执行
    func runOnDesktop(_ action: @escaping @MainActor () -> Void) {
        // 简洁模式不玩这些
        guard config.renderMode != .lite else { return }
        guard !config.animatesChibi else { explainChibiOnDesktop(); return }
        guard windowController?.isCozyRoomActive == true else {
            action()
            return
        }
        // 动画版、简洁模式里没有这些动作，出来以后得留在 3D
        modeBeforeRoom = nil
        goToPlace(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, self.windowController?.isCozyRoomActive == false else { return }
            action()
        }
    }

    /// 放招牌动作时偶尔搭句话；正有气泡、有没看的提醒或刚说过时不出声
    func speakSignatureLine(for pose: LitePose) {
        let now = Date()
        let snapshot = stateStore.snapshot(now: now)
        guard now.timeIntervalSince(lastSignatureLineAt) >= Self.signatureLineCooldown,
              snapshot.bubble == nil, !snapshot.hasUnreadAlert,
              let line = config.personaVoice.signatureLines(for: pose).randomElement() else { return }
        lastSignatureLineAt = now
        refreshUI(with: stateStore.showCustomBubble(title: line.title, body: line.body, mood: .idle, duration: 6))
    }

    /// 动画版没有对应动作，点了要告诉人为什么没反应
    func explainChibiOnDesktop() {
        refreshUI(with: stateStore.showCustomBubble(
            title: "动画版的我做不了这个",
            body: "想看我走动、坐下、玩玩具，去设置里把模式换成「3D」就行。",
            mood: .idle,
            duration: 6
        ))
    }

    func handleToggleToy(_ mode: PetToyMode) {
        guard mode != .none else {
            windowController?.stopToy()
            return
        }
        runOnDesktop { [weak self] in self?.windowController?.toggleToy(mode) }
    }

    func handleToggleAerialSeat(_ kind: PetAerialSeatKind) {
        guard kind != .none else {
            performToggleAerialSeat(kind)
            return
        }
        runOnDesktop { [weak self] in self?.performToggleAerialSeat(kind) }
    }

    private func performToggleAerialSeat(_ kind: PetAerialSeatKind) {
        windowController?.wakeFromUser()
        let result = windowController?.toggleAerialSeat(kind) ?? .busy
        switch result {
        case .activated(.crescentMoon), .flyingTo(.crescentMoon):
            let snap = stateStore.showCustomBubble(
                title: "星穹弦月 🌙",
                body: result == .flyingTo(.crescentMoon)
                    ? "这就御风飞上去幻化发光弦月喵～"
                    : "幻化出柔和发光弦月坐好啦，轻晃小腿陪你工作喵～",
                mood: .idle,
                duration: 2.6
            )
            refreshUI(with: snap)
        case .activated(.starSwing), .flyingTo(.starSwing):
            let snap = stateStore.showCustomBubble(
                title: "星月秋千 ✨",
                body: result == .flyingTo(.starSwing)
                    ? "这就御风飞上去展开星月秋千喵～"
                    : "星芒短秋千展开啦，轻轻荡着看你写代码喵～",
                mood: .idle,
                duration: 2.6
            )
            refreshUI(with: snap)
        case .unavailableInCozyRoom:
            let snap = stateStore.showCustomBubble(
                title: "仅透明桌宠模式可用",
                body: "先切回经典透明桌宠模式，就能在屏幕任意空中幻化弦月或秋千啦喵～",
                mood: .idle,
                duration: 3.0
            )
            refreshUI(with: snap)
        case .requiresVRM:
            let snap = stateStore.showCustomBubble(
                title: "需要 3D VRM 模式",
                body: "悬浮弦月与星月秋千为 3D 幻化坐具，切到 3D VRM 模式即可使用喵～",
                mood: .idle,
                duration: 3.0
            )
            refreshUI(with: snap)
        case .dismissed, .busy, .activated(.none), .flyingTo(.none):
            refreshUI(with: stateStore.snapshot())
        }
    }

    func handleSitOnFrontWindow() {
        runOnDesktop { [weak self] in self?.performSitOnFrontWindow() }
    }

    private func performSitOnFrontWindow() {
        if windowController?.sitOnFrontmostWindow() == nil {
            let snap = stateStore.showCustomBubble(
                title: "找不到可坐窗沿",
                body: "当前没有可落脚的非全屏应用窗口，把窗口留出一点顶部空间就能坐上去喵～",
                mood: .idle,
                duration: 3.5
            )
            refreshUI(with: snap)
        }
    }

    func handleFeedSnack(_ snack: PetSnack) {
        let (_, effect) = stateStore.feedSnack(snack)
        applyEffect(effect, headpatTriggered: true)
    }

    func handleSelectCareTitle(_ title: String) {
        let (snap, updatedCare) = stateStore.selectCareTitle(title)
        if let updatedCare {
            careStateStore.save(updatedCare)
        }
        refreshUI(with: snap)
    }

    func handlePerformIntimacyAction(_ action: IntimacySpecialAction) {
        guard !config.animatesChibi else { explainChibiOnDesktop(); return }
        windowController?.wakeFromUser()
        let (performed, effect) = stateStore.performIntimacyAction(action)
        if performed {
            windowController?.performSpecialAction(action)
        }
        applyEffect(effect, headpatTriggered: performed)
    }

    func handleToggleLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginStatus = LaunchAtLoginManager.setEnabled(enabled)
        refreshUI(with: stateStore.snapshot())
    }

    func handleStartPomodoro(minutes: Int) {
        let effect = stateStore.startPomodoro(focusMinutes: minutes)
        applyEffect(effect)
    }

    func handleTogglePausePomodoro() {
        let current = stateStore.snapshot().pomodoro.phase
        let snap = (current == .paused) ? stateStore.resumePomodoro() : stateStore.pausePomodoro()
        refreshUI(with: snap)
    }

    func handleStopPomodoro() {
        let snap = stateStore.stopPomodoro()
        refreshUI(with: snap)
    }

    func setupTypingMonitor() {
        typingPulseMonitor.onTypingPulse = { [weak self] in
            self?.windowController?.triggerTypingPulse()
        }
        if config.bongoCatTypingEnabled {
            _ = typingPulseMonitor.startIfAuthorized()
        }
    }

    func handleToggleBongoCatTyping() {
        if config.bongoCatTypingEnabled {
            typingPulseMonitor.stop()
            mutateConfig { $0.bongoCatTypingEnabled = false }
            return
        }
        if typingPulseMonitor.startIfAuthorized() {
            mutateConfig { $0.bongoCatTypingEnabled = true }
            let snap = stateStore.showCustomBubble(
                title: "同步敲键已开启 ⌨️",
                body: "仅感知敲击节拍绝不读取字符，一起跟着节奏敲代码喵！",
                mood: .coding,
                duration: 3.8
            )
            refreshUI(with: snap)
        } else {
            TypingPulseMonitor.openAccessibilitySettings()
            let snap = stateStore.showCustomBubble(
                title: "需要辅助功能权限",
                body: "已打开系统设置，勾选「双子猫娘」后再次点击即可开启匿名节拍敲键（建议先运行 setup_dev_cert.sh 固定签名）。",
                mood: .idle,
                duration: 6.5
            )
            refreshUI(with: snap)
        }
    }

    func handleToggleInteractionLocked() {
        mutateConfig { $0.interactionLocked.toggle() }
        guard config.interactionLocked else { return }
        let inRoom = config.displayMode == .cozyRoom && config.renderMode == .vrm
        refreshUI(with: stateStore.showCustomBubble(
            title: "已锁定，鼠标会穿过我",
            body: inRoom
                ? "想解除：鼠标移到房间最底边，点「恢复正常显示」。"
                : "想解除：点菜单栏的小猫图标，选「解除位置穿透锁定」。",
            mood: .idle,
            duration: 8
        ))
    }

    func handleOpenQuickChat() {
        let currentAvatar = assetLoader.image(
            for: stateStore.snapshot().growth.effectiveStage,
            mood: .idle
        )
        if quickChatController == nil {
            quickChatController = QuickChatWindowController(
                config: config,
                memoryModel: chatMemory,
                avatarImage: currentAvatar,
                petTitleProvider: { [weak self] in
                    self?.stateStore.snapshot().care.selectedTitle ?? "星光小猫"
                },
                contextProvider: { [weak self] in
                    self?.stateStore.quickChatContextSnapshot()
                },
                onOpenSettings: { [weak self] provider in
                    self?.openSettingsWindow(tab: .companion)
                    if let provider {
                        self?.settingsWindowController?.viewModel.selectQuickChatProvider(provider)
                    }
                },
                onEmotion: { [weak self] emotion in
                    self?.windowController?.playChatEmotion(emotion, duration: 6.0)
                },
                onReplyReceived: { [weak self] reply, emotion in
                    guard let self else { return }
                    self.windowController?.playChatEmotion(emotion, duration: 6.0)
                    let snap = self.stateStore.showCustomBubble(
                        title: "猫娘轻聊 ✦",
                        body: reply,
                        mood: .idle,
                        duration: 7.5
                    )
                    self.refreshUI(with: snap, headpatTriggered: self.config.shown.renderMode != .vrm)
                    self.voiceEngine.playEffect(cue: .headpat, phraseKey: nil, text: reply)
                }
            )
        }
        quickChatController?.updateConfig(config, avatarImage: currentAvatar)
        let frame = windowController?.currentPetFrame ?? NSRect(x: 800, y: 120, width: 260, height: 300)
        quickChatController?.showNear(petFrame: frame, avatarImage: currentAvatar)
    }

    /// 菜单栏与右键面板主番茄钟操作：空闲启动，运行/暂停直达暂停与恢复（绝不误点销毁进度）
    func handlePrimaryPomodoroAction() {
        if stateStore.snapshot().pomodoro.isActive {
            handleTogglePausePomodoro()
        } else {
            handleStartPomodoro(minutes: config.pomodoroFocusMinutes)
        }
    }

    func handleToggleWindowSittingAction() {
        if windowController?.isSittingOnWindow == true {
            windowController?.detachFromWindow()
        } else {
            handleSitOnFrontWindow()
        }
    }

    func handleToggleSofaSitAction() {
        windowController?.wakeFromUser()
        if windowController?.isLoungingOnSofa == true {
            windowController?.standUpFromLounge()
        } else {
            windowController?.triggerLoungeSit()
        }
        refreshUI(with: stateStore.snapshot())
    }

    func handleToggleSofaNapAction() {
        windowController?.wakeFromUser()
        if windowController?.isNappingOnSofa == true {
            _ = windowController?.wakeFromLoungeNapIfNeeded()
        } else {
            windowController?.triggerLoungeNap()
        }
        refreshUI(with: stateStore.snapshot())
    }

    func handleTriggerStretchAction() {
        windowController?.wakeFromUser()
        windowController?.triggerStretch()
        refreshUI(with: stateStore.snapshot())
    }

    func handleCycleRenderMode() {
        let next: RenderMode
        switch config.renderMode {
        case .vrm: next = config.personaVoice == .lady ? .lite : .sprite
        case .sprite, .lite: next = .vrm
        }
        modeBeforeRoom = nil
        mutateConfig(reloadRenderer: true) { $0.renderMode = next }
    }

    /// 简洁模式开关；关掉时有 3D 模型就回 3D，没有就回会走动的 2D
    func handleToggleLiteMode() {
        windowController?.wakeFromUser()
        let entering = config.renderMode != .lite
        modeBeforeRoom = nil
        let next: RenderMode = entering ? .lite : (vrmCatalog.scanModels().isEmpty ? .sprite : .vrm)
        mutateConfig(reloadRenderer: true) { $0.renderMode = next }
        guard entering else { return }
        refreshUI(with: stateStore.showCustomBubble(
            title: "简洁模式开啦",
            body: "我就安安静静待着，有消息再叫你。想换回来：右键我，点「退出简洁」。",
            mood: .idle,
            duration: 6
        ))
    }

    /// 去客厅 / 卧室；传 nil 表示回到桌面（透明桌宠）
    func goToPlace(_ scene: RoomSceneKind?) {
        windowController?.wakeFromUser()
        guard let scene else {
            let mode = modeBeforeRoom
            modeBeforeRoom = nil
            mutateConfig(reloadRenderer: mode != nil) {
                $0.displayMode = .desktopFloat
                if let mode { $0.renderMode = mode }
            }
            return
        }
        if scene == .bedroom && !ensureBedroomUnlockedOrExplain() { return }
        if config.renderMode != .vrm { modeBeforeRoom = config.renderMode }
        mutateConfig(reloadRenderer: config.renderMode != .vrm) {
            $0.displayMode = .cozyRoom
            $0.renderMode = .vrm
            $0.roomScene = scene
        }
    }

    /// 卧室没解锁时冒泡说明还差多少好感度，并返回 false
    func ensureBedroomUnlockedOrExplain() -> Bool {
        let care = stateStore.snapshot().care
        let threshold = PetRoomDirector.bedroomUnlockIntimacy
        windowController?.syncBedroomUnlock(intimacy: care.intimacy)
        guard care.intimacy < threshold else { return true }
        let remain = threshold - care.intimacy
        let snap = stateStore.showCustomBubble(
            title: "卧室门还锁着喵 🔒",
            body: "亲密 Lv.3 解锁专属卧室（当前 Lv.\(care.intimacyLevel) · \(care.intimacy)/\(threshold)，还差 \(remain) 点好感度）！多摸头、聊聊天或一起敲代码就能开门啦～",
            mood: .idle,
            duration: 5.0
        )
        refreshUI(with: snap)
        return false
    }

    func toggleQuickActionOverlay() {
        refreshUI(with: stateStore.snapshot())
        let frame = windowController?.currentPetFrame ?? NSRect(x: 900, y: 120, width: 260, height: 300)
        quickActionController?.toggle(near: frame)
    }

    func openSettingsWindow(tab: SettingsTab? = nil) {
        quickActionController?.hide()
        refreshSettingsCatalogs()
        settingsWindowController?.show(tab: tab)
    }


    func setupGlobalHotKey() {
        globalHotKeyManager.onHotKeyPressed = { [weak self] in
            self?.handleToggleUserVisibility()
        }
        applyBossKeyRegistration(notifyOnConflict: false)
    }

    func setupFullscreenMonitor() {
        let monitor = FullscreenMonitor(
            petFrameProvider: { [weak self] in
                self?.windowController?.currentPetFrame ?? .zero
            },
            onFullscreenStateChanged: { [weak self] isFullscreen in
                self?.windowController?.setHiddenByFullscreen(isFullscreen)
            }
        )
        self.fullscreenMonitor = monitor
        monitor.setEnabled(config.autoHideInFullscreen)
    }

    func handleToggleUserVisibility() {
        windowController?.toggleHiddenByUser()
        refreshUI(with: stateStore.snapshot())
    }

    func handleToggleQuickMute() {
        if config.soundMode == .muted {
            let restored = (lastNonMutedSoundMode == .muted) ? .all : lastNonMutedSoundMode
            mutateConfig { $0.soundMode = restored }
        } else {
            lastNonMutedSoundMode = config.soundMode
            voiceEngine.stopSpeaking()
            mutateConfig { $0.soundMode = .muted }
        }
    }

    func handleToggleBossKey() {
        mutateConfig { $0.bossKeyEnabled.toggle() }
        applyBossKeyRegistration(notifyOnConflict: true)
    }

    func handleSelectBossKeyShortcut(_ shortcut: BossKeyShortcut) {
        mutateConfig {
            $0.bossKeyEnabled = true
            $0.bossKeyShortcut = shortcut
        }
        applyBossKeyRegistration(notifyOnConflict: true)
    }

    func applyBossKeyRegistration(notifyOnConflict: Bool) {
        hotKeyStatus = globalHotKeyManager.register(
            enabled: config.bossKeyEnabled,
            shortcut: config.bossKeyShortcut
        )
        if notifyOnConflict, case let .conflict(display, _) = hotKeyStatus,
           windowController?.isEffectivelyHidden == false {
            let snap = stateStore.showCustomBubble(
                title: "老板键冲突 ⚠",
                body: "\(display) 已被其他应用占用，请在偏好设置中切换另一组快捷键喵～",
                mood: .apologizing,
                duration: 4.5
            )
            refreshUI(with: snap)
        } else {
            refreshUI(with: stateStore.snapshot())
        }
    }

    /// 自由缩放 80ms 节流实时预览（避免拖动期间频繁写盘或高频重建 WebGL 画布）
    func handlePreviewPetScale(_ rawScale: Double) {
        let clamped = PetPositionGeometry.clampScale(rawScale)
        pendingScalePreviewValue = clamped
        let now = Date().timeIntervalSinceReferenceDate
        let elapsed = now - lastScalePreviewAt
        if elapsed >= 0.080 {
            pendingScaleThrottleItem?.cancel()
            pendingScaleThrottleItem = nil
            lastScalePreviewAt = now
            windowController?.applyLiveScale(clamped)
            return
        }
        guard pendingScaleThrottleItem == nil else { return }
        let delay = max(0.01, 0.080 - elapsed)
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingScaleThrottleItem = nil
            guard let latest = self.pendingScalePreviewValue else { return }
            self.lastScalePreviewAt = Date().timeIntervalSinceReferenceDate
            self.windowController?.applyLiveScale(latest)
        }
        pendingScaleThrottleItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func handleCommitPetScale(_ rawScale: Double) {
        pendingScaleThrottleItem?.cancel()
        pendingScaleThrottleItem = nil
        let clamped = PetPositionGeometry.clampScale(rawScale)
        pendingScalePreviewValue = clamped
        lastScalePreviewAt = Date().timeIntervalSinceReferenceDate
        mutateConfig { $0.petScale = clamped }
    }

    func handlePreviewPetOpacity(_ rawOpacity: Double) {
        windowController?.applyLiveOpacity(rawOpacity)
    }

    func handleCommitPetOpacity(_ rawOpacity: Double) {
        let clamped = PetPositionGeometry.clampOpacity(rawOpacity)
        mutateConfig { $0.petOpacity = clamped }
    }
}
