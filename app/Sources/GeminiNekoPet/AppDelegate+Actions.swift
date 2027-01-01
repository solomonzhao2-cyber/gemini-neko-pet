import AppKit
import NekoCore

/// 轻聊、快捷键、全屏显隐与外观缩放等用户动作响应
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

    /// 放招牌动作时偶尔搭句话并轻声念出对应台词；隐藏中、正有气泡、有没看的提醒或刚说过时保持安静
    func speakSignatureLine(for pose: LitePose) {
        let now = Date()
        let snapshot = stateStore.snapshot(now: now)
        guard windowController?.isEffectivelyHidden != true,
              now.timeIntervalSince(lastSignatureLineAt) >= Self.signatureLineCooldown,
              snapshot.bubble == nil, !snapshot.hasUnreadAlert,
              let line = config.personaVoice.signatureLines(for: pose).randomElement() else { return }
        lastSignatureLineAt = now
        refreshUI(with: stateStore.showCustomBubble(title: line.title, body: line.body, mood: .idle, duration: 6))
        _ = voiceEngine.playSignatureVoice(for: pose)
    }

    /// 角色专属投喂/互动统一入口（气泡按钮与右键面板共用，避免状态分叉）
    func handleTriggerCharacterTreat() {
        let effect = stateStore.triggerCharacterTreat()
        guard !effect.debounced, !effect.blockedByUrgentAlert else { return }
        let playedDuration = effect.voiceRelativePath.flatMap { voiceEngine.playCharacterTreatVoice(relativePath: $0) }
        let tooFullDuration = (config.personaVoice == .neko)
            ? VoicePoseOverridePolicy.nekoTooFullClip.duration
            : VoicePoseOverridePolicy.whaleTooFullClip.duration
        let holdDuration = effect.isTooFull
            ? tooFullDuration
            : max(6.5, (playedDuration ?? 3.0) + 3.5)
        windowController?.triggerCharacterTreatFeedback(
            pose: effect.pose,
            duration: holdDuration,
            isTooFull: effect.isTooFull,
            isUpgraded: effect.isUpgraded
        )
        // triggerCharacterTreatFeedback 内 stopToy() 会同步复位 isChasingToy，取最新快照避免回写过期的「追玩具中」状态胶囊
        refreshUI(with: stateStore.snapshot(), headpatTriggered: !effect.isTooFull)
    }

    func handleBubbleAction(_ action: BubbleActionKind) {
        guard action.matches(persona: config.personaVoice) else { return }
        handleTriggerCharacterTreat()
    }

    func handleToggleToy(_ mode: PetToyMode) {
        windowController?.wakeFromUser()
        windowController?.toggleToy(mode)
        refreshUI(with: stateStore.snapshot())
    }

    func handleToggleSeat(_ kind: PetAerialSeatKind) {
        windowController?.wakeFromUser()
        windowController?.toggleSeat(kind)
        switch windowController?.activeAerialSeat ?? .none {
        case .none:
            refreshUI(with: stateStore.snapshot())
        case .crescentMoon:
            refreshUI(with: stateStore.showCustomBubble(
                title: "月亮小憩 🌙", body: "坐在月亮上眯一会儿，有消息会叫你。", mood: .idle, duration: 2.6
            ))
        case .starSwing:
            refreshUI(with: stateStore.showCustomBubble(
                title: "荡秋千 ✨", body: "轻轻荡着陪你，有消息会叫你。", mood: .idle, duration: 2.6
            ))
        }
    }

    func handleSitOnFrontWindow() {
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

    func handleToggleLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginStatus = LaunchAtLoginManager.setEnabled(enabled)
        refreshUI(with: stateStore.snapshot())
    }

    func handleToggleInteractionLocked() {
        mutateConfig { $0.interactionLocked.toggle() }
        guard config.interactionLocked else { return }
        let inRoom = windowController?.isCozyRoomActive == true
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
        let currentAvatar = assetLoader.portraitImage(for: config.personaVoice)
        if quickChatController == nil {
            quickChatController = QuickChatWindowController(
                config: config,
                memoryModel: chatMemory,
                avatarImage: currentAvatar,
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
            body: "我就安安静静待着，有消息再叫你。想换回来：右键我 → 更多 → 换个样子。",
            mood: .idle,
            duration: 6
        ))
    }

    /// 右键面板里换样子。2D 模式只待在桌面
    func handleSelectMode(_ mode: RenderMode) {
        windowController?.wakeFromUser()
        modeBeforeRoom = nil
        mutateConfig(reloadRenderer: true) {
            $0.renderMode = mode
            if mode != .vrm { $0.displayMode = .desktopFloat }
        }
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
        if config.renderMode != .vrm { modeBeforeRoom = config.renderMode }
        mutateConfig(reloadRenderer: config.renderMode != .vrm) {
            $0.displayMode = .cozyRoom
            $0.renderMode = .vrm
            $0.roomScene = scene
        }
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
                body: "\(display) 已被其他应用占用，请在设置中切换另一组快捷键喵～",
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
