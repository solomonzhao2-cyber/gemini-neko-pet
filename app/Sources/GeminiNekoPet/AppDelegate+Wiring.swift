import AppKit
import NekoCore

/// 子控制器装配工厂（保持与原启动序列完全一致的 lazy 依赖与 [weak self] 捕获语义）
extension AppDelegate {
    func makePetWindowController(viewModel: PetViewModel) -> PetWindowController {
        let windowController = PetWindowController(
            config: config,
            viewModel: viewModel,
            assetLoader: assetLoader,
            vrmCatalog: vrmCatalog,
            voiceMouthProvider: { [weak self] in
                self?.voiceEngine.currentMouthOpenLevel() ?? 0.0
            },
            onTapPet: { [weak self] nx, nyTopDown, isDoubleClick in
                self?.quickActionController?.hide()
                self?.handlePetTap(nx: nx, nyTopDown: nyTopDown, isDoubleClick: isDoubleClick)
            },
            onRightClickPet: { [weak self] in
                self?.toggleQuickActionOverlay()
            },
            onPokeRegion: { [weak self] region in
                self?.triggerPoke(region: region)
            },
            onContinuousPetting: { [weak self] in
                self?.handleContinuousPetting()
            },
            onWindowSittingChanged: { [weak self] sitting, owner in
                self?.handleWindowSittingChanged(sitting: sitting, ownerName: owner)
            },
            onDragStateChanged: { [weak self] dragged in
                guard let self else { return }
                let snap = self.stateStore.setDragged(dragged)
                self.refreshUI(with: snap)
            },
            onToyModeChanged: { [weak self] mode in
                guard let self else { return }
                let snap = self.stateStore.setChasingToy(mode != .none)
                self.refreshUI(with: snap)
            },
            onToyCaught: { [weak self] toyName in
                guard let self else { return }
                let effect = self.stateStore.rewardToyCatch(toyName: toyName)
                self.applyEffect(effect, headpatTriggered: true)
            },
            onTapBubble: { [weak self] in self?.handleBubbleTap() },
            onBubbleExpired: { [weak self] in self?.expireBubbleIfNeeded() },
            onRenderStatusChanged: { [weak self] status in
                guard let self else { return }
                self.renderStatusText = status
                self.refreshUI(with: self.stateStore.snapshot())
            }
        )
        windowController.onEffectiveVisibilityChanged = { [weak self] hidden in
            guard let self else { return }
            if hidden {
                self.quickActionController?.hide()
            }
            self.refreshUI(with: self.stateStore.snapshot())
        }
        windowController.onOrbitPreviewStudio = { [weak self] studio in
            self?.settingsWindowController?.syncLiveStudioDraft(studio)
        }
        windowController.onOrbitCommitStudio = { [weak self] studio in
            self?.handleCommitVRMStudio(studio)
        }
        windowController.onActiveVRMModelChanged = { [weak self] _ in
            if let snap = self?.stateStore.snapshot() {
                self?.refreshUI(with: snap)
            }
        }
        windowController.onRoomPreferencesChanged = { [weak self] weather, camera, lampOn in
            self?.mutateConfig {
                $0.roomWeatherMode = weather
                $0.roomCameraPreset = camera
                $0.roomLampOn = lampOn
            }
        }
        windowController.onRoomWindowSizePresetChanged = { [weak self] preset in
            self?.mutateConfig { $0.roomWindowSizePreset = preset }
        }
        windowController.onRoomReadingDodgeChanged = { [weak self] enabled in
            self?.mutateConfig { $0.roomReadingDodgeEnabled = enabled }
        }
        windowController.onRestoreRoomInteraction = { [weak self] in
            self?.mutateConfig {
                $0.roomReadingDodgeEnabled = false
                $0.interactionLocked = false
            }
        }
        windowController.onRequestDisplayModeChange = { [weak self] mode in
            self?.mutateConfig { $0.displayMode = mode }
        }
        windowController.onUnreadBadgeClicked = { [weak self] in
            guard let self, let frame = self.windowController?.currentPetFrame else { return }
            self.quickActionController?.show(near: frame, page: .alerts)
        }
        windowController.onRoomSceneChanged = { [weak self] scene in
            self?.mutateConfig { $0.roomScene = scene }
        }
        windowController.onRoomBedroomMirrorClicked = { [weak self] in
            guard let self else { return }
            let body = "照照猫耳梳妆镜，今天的双马尾和发卡也很蓬松可爱喵 ✨"
            let snap = self.stateStore.showCustomBubble(
                title: "梳妆镜小臭美 ✨",
                body: body,
                mood: .celebrating,
                duration: 4.5
            )
            self.refreshUI(with: snap)
            self.voiceEngine.playEffect(cue: .headpat, phraseKey: nil, text: body)
        }
        windowController.onRoomBedNapClicked = { [weak self] in
            guard let self else { return }
            let hour = Calendar.current.component(.hour, from: Date())
            let greeting = PetRoomDirector.bedtimeGreeting(forHour: hour)
            let snap = self.stateStore.showCustomBubble(
                title: greeting.title,
                body: greeting.body,
                mood: .idle,
                duration: 5.0
            )
            self.refreshUI(with: snap)
            self.voiceEngine.playEffect(cue: .headpat, phraseKey: nil, text: greeting.body)
        }
        windowController.onRoomBedroomDoorClicked = { [weak self] in
            guard let self else { return }
            if let switched = self.windowController?.toggleRoomScene() {
                let title = switched == .bedroom ? "欢迎来我的卧室 ✨" : "回到温馨客厅啦 🛋️"
                let body = switched == .bedroom
                    ? "这是我打游戏和睡觉的地方喵～想歇会儿就陪我坐坐吧！"
                    : "客厅的书桌和窗景随时待命，随时可以再推门回卧室哦！"
                let snap = self.stateStore.showCustomBubble(
                    title: title,
                    body: body,
                    mood: .celebrating,
                    duration: 4.2
                )
                self.refreshUI(with: snap)
            }
        }
        return windowController
    }

    func makeStatusBarController() -> StatusBarController {
        let statusBarController = StatusBarController(
            callbacks: .init(
                onHeadpat: { [weak self] in
                    self?.windowController?.wakeFromUser()
                    self?.triggerPoke(region: "head")
                },
                onGoToPlace: { [weak self] scene in self?.goToPlace(scene) },
                onAcknowledge: { [weak self] in self?.acknowledgeAlerts() },
                onOpenConversation: { [weak self] item in self?.openConversation(item) },
                onSelectRecentAlert: { [weak self] item in self?.openRecentAlert(item) },
                onClearAlertHistory: { [weak self] in
                    guard let self else { return }
                    let snap = self.stateStore.clearAlertHistory()
                    self.refreshUI(with: snap)
                },
                onToggleToy: { [weak self] mode in
                    if mode != .none {
                        self?.windowController?.wakeFromUser()
                    }
                    self?.handleToggleToy(mode)
                },
                onToggleAerialSeat: { [weak self] kind in
                    self?.handleToggleSeat(kind)
                },
                onToggleWindowSitting: { [weak self] in
                    self?.windowController?.wakeFromUser()
                    self?.handleToggleWindowSittingAction()
                },
                onOpenQuickChat: { [weak self] in self?.handleOpenQuickChat() },
                onToggleHidePet: { [weak self] in self?.handleToggleUserVisibility() },
                onToggleMute: { [weak self] in self?.handleToggleQuickMute() },
                onToggleInteractionLocked: { [weak self] in self?.handleToggleInteractionLocked() },
                onToggleLiteMode: { [weak self] in self?.handleToggleLiteMode() },
                onOpenSettings: { [weak self] in self?.openSettingsWindow() },
                onResetPosition: { [weak self] in
                    guard let self else { return }
                    self.windowController?.wakeFromUser()
                    self.windowController?.resetPositionToBottomRight()
                    self.refreshUI(with: self.stateStore.snapshot())
                },
                onQuit: { NSApp.terminate(nil) }
            )
        )
        return statusBarController
    }

    func makeSettingsWindowController(initialSnapshot: PetSnapshot) -> SettingsWindowController {
        let settingsCallbacks = SettingsCallbacks(
            onSelectRenderMode: { [weak self] mode in
                self?.modeBeforeRoom = nil
                self?.mutateConfig(reloadRenderer: true) { $0.renderMode = mode }
            },
            onSelectVRMModel: { [weak self] relativePath in
                self?.modeBeforeRoom = nil
                self?.mutateConfig(reloadRenderer: true) {
                    // 换角色时留在原来的模式；新角色没有这个模式才回 3D
                    let character = PetCharacter.allCases.first { $0.modelFilename == relativePath }
                    if character?.supports($0.renderMode) != true { $0.renderMode = .vrm }
                    $0.selectedVRMModel = relativePath
                }
            },
            onSelectVRMQualityMode: { [weak self] mode in
                self?.mutateConfig { $0.vrmQualityMode = mode }
            },
            onOpenVRMFolder: { [weak self] in
                guard let self else { return }
                self.vrmCatalog.ensureDirectoriesExist()
                NSWorkspace.shared.open(self.vrmCatalog.rootURL)
            },
            onPreviewPetScale: { [weak self] scale in self?.handlePreviewPetScale(scale) },
            onCommitPetScale: { [weak self] scale in self?.handleCommitPetScale(scale) },
            onPreviewPetOpacity: { [weak self] opacity in self?.handlePreviewPetOpacity(opacity) },
            onCommitPetOpacity: { [weak self] opacity in self?.handleCommitPetOpacity(opacity) },
            onToggleInteractionLocked: { [weak self] in self?.handleToggleInteractionLocked() },
            onSelectRoomWindowSizePreset: { [weak self] preset in
                self?.mutateConfig { $0.roomWindowSizePreset = preset }
            },
            onToggleRoomReadingDodge: { [weak self] in
                self?.mutateConfig { $0.roomReadingDodgeEnabled.toggle() }
            },
            onCommitVRMStudio: { [weak self] studio in self?.handleCommitVRMStudio(studio) },
            onSitOnFrontWindow: { [weak self] in self?.handleSitOnFrontWindow() },
            onDetachFromWindow: { [weak self] in self?.windowController?.detachFromWindow() },
            onToggleWander: { [weak self] in self?.mutateConfig { $0.wanderEnabled.toggle() } },
            onSelectDisplayMode: { [weak self] mode in
                guard let self else { return }
                self.goToPlace(mode == .cozyRoom ? self.config.roomScene : nil)
            },
            onToggleWindowSitting: { [weak self] in self?.mutateConfig { $0.windowSittingEnabled.toggle() } },
            onToggleEdgePeeking: { [weak self] in self?.mutateConfig { $0.edgePeekingEnabled.toggle() } },
            onUpdateLocomotionFeel: { [weak self] feel in self?.mutateConfig { $0.locomotionFeel = feel } },
            onResetPosition: { [weak self] in
                self?.windowController?.wakeFromUser()
                self?.windowController?.resetPositionToBottomRight()
            },
            onToggleHidePet: { [weak self] in self?.handleToggleUserVisibility() },
            onToggleAutoHideFullscreen: { [weak self] in self?.mutateConfig { $0.autoHideInFullscreen.toggle() } },
            onToggleBossKey: { [weak self] in self?.handleToggleBossKey() },
            onSelectBossKeyShortcut: { [weak self] shortcut in self?.handleSelectBossKeyShortcut(shortcut) },
            onToggleLaunchAtLogin: { [weak self] enabled in self?.handleToggleLaunchAtLogin(enabled) },
            onOpenLoginItemsSettings: { LaunchAtLoginManager.openSystemLoginItemsSettings() },
            onSelectSoundMode: { [weak self] mode in self?.mutateConfig { $0.soundMode = mode } },
            onUpdateSoundVolume: { [weak self] vol in self?.mutateConfig { $0.soundVolume = max(0.05, min(1.0, vol)) } },
            onToggleVoice: { [weak self] in self?.mutateConfig { $0.voiceEnabled.toggle() } },
            onToggleOfflineFallbackSound: { [weak self] in self?.mutateConfig { $0.offlineFallbackSoundEnabled.toggle() } },
            onToggleMuteWhenSourceAppActive: { [weak self] in self?.mutateConfig { $0.muteWhenSourceAppActive.toggle() } },
            onPreviewMood: { [weak self] mood in self?.previewMood(mood) },
            onPreviewWaiting: { [weak self] in self?.previewWaiting() },
            onPreviewSleepy: { [weak self] in self?.previewSleepy() },
            onTestSedentary: { [weak self] in self?.previewSedentary() },
            onToggleApprovalReminder: { [weak self] in self?.mutateConfig { $0.approvalReminderEnabled.toggle() } },
            onToggleReplyDigest: { [weak self] in self?.mutateConfig { $0.replyDigestEnabled.toggle() } },
            onToggleSedentary: { [weak self] in
                self?.mutateConfig { $0.sedentaryReminderEnabled.toggle() }
                self?.stateStore.resetSedentaryTimer()
            },
            onSaveQuickChatSettings: { [weak self] baseURL, modelName, apiKey in
                guard let self else {
                    return .failure(NSError(domain: "QuickChat", code: -1, userInfo: [NSLocalizedDescriptionKey: "窗口状态已失效"]))
                }
                let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                let trimmedModel = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
                do {
                    let medium = try SecretStore.saveAPIKey(
                        apiKey,
                        for: trimmedBase,
                        replacing: self.config.quickChatBaseURL
                    )
                    self.mutateConfig {
                        $0.quickChatEnabled = true
                        $0.quickChatBaseURL = trimmedBase
                        $0.quickChatModel = trimmedModel
                    }
                    return .success(medium)
                } catch {
                    return .failure(error)
                }
            },
            onToggleQuickChatLocalContext: { [weak self] in
                self?.mutateConfig { $0.quickChatInjectLocalContext.toggle() }
            },
            onToggleQuickChatMemory: { [weak self] in
                self?.mutateConfig { $0.quickChatMemoryEnabled.toggle() }
            },
            onOpenQuickChat: { [weak self] in self?.handleOpenQuickChat() },
            onAcknowledge: { [weak self] in self?.acknowledgeAlerts() },
            onOpenAppSupportFolder: { [weak self] in
                guard let self else { return }
                let dir = self.configStore.fileURL.deletingLastPathComponent()
                NSWorkspace.shared.open(dir)
            }
        )
        return SettingsWindowController(
            snapshot: initialSnapshot,
            config: config,
            chatMemory: chatMemory,
            avatarImage: assetLoader.portraitImage(for: config.personaVoice),
            callbacks: settingsCallbacks
        )
    }

    func makeQuickActionController(initialSnapshot: PetSnapshot) -> QuickActionOverlayController {
        return QuickActionOverlayController(
            snapshot: initialSnapshot,
            renderMode: config.shown.renderMode,
            callbacks: .init(
                onOpenConversation: { [weak self] item in self?.openConversation(item) },
                onAcknowledgeAll: { [weak self] in self?.acknowledgeAlerts() },
                onOpenAlert: { [weak self] item in self?.openRecentAlert(item) },
                onToggleLaserToy: { [weak self] in self?.handleToggleToy(.laserPointer) },
                onToggleYarnToy: { [weak self] in self?.handleToggleToy(.yarnBall) },
                onToggleAerialSeat: { [weak self] kind in self?.handleToggleSeat(kind) },
                onToggleSofaSit: { [weak self] in self?.handleToggleSofaSitAction() },
                onToggleSofaNap: { [weak self] in self?.handleToggleSofaNapAction() },
                onOpenQuickChat: { [weak self] in self?.handleOpenQuickChat() },
                onToggleCloseUp: { [weak self] in self?.windowController?.toggleCloseUp() },
                onGoToPlace: { [weak self] scene in self?.goToPlace(scene) },
                onSelectMode: { [weak self] mode in self?.handleSelectMode(mode) },
                onOpenSettings: { [weak self] in self?.openSettingsWindow() }
            )
        )
    }
}
