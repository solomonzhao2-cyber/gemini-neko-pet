import AppKit
import NekoCore

/// P3 扩展玩法动作响应：3D 影棚（自由旋转灯/镜头）、轻量日常待办 HUD、模块化换装
extension AppDelegate {
    // MARK: - 3D 影棚与系统明暗跟随

    /// 监听 macOS 系统深浅外观切换（不读取已锁 .darkAqua 的浮窗，直接观察 NSApp.effectiveAppearance）
    func setupAppearanceObserver() {
        appearanceObservation?.invalidate()
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in
                let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                self?.windowController?.setSystemAppearance(isDark: isDark)
            }
        }
    }

    /// 3D 影棚 50ms 节流实时预览（拖动光球/滑块时零写盘，松手后由 handleCommitVRMStudio 统一落盘）
    func handlePreviewVRMStudio(_ studio: VRMStudioConfig) {
        pendingStudioPreviewValue = studio
        let now = Date().timeIntervalSinceReferenceDate
        let elapsed = now - lastStudioPreviewAt
        if elapsed >= 0.050 {
            pendingStudioThrottleItem?.cancel()
            pendingStudioThrottleItem = nil
            lastStudioPreviewAt = now
            windowController?.applyLiveVRMStudio(studio)
            return
        }
        guard pendingStudioThrottleItem == nil else { return }
        let delay = max(0.01, 0.050 - elapsed)
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingStudioThrottleItem = nil
            guard let latest = self.pendingStudioPreviewValue else { return }
            self.lastStudioPreviewAt = Date().timeIntervalSinceReferenceDate
            self.windowController?.applyLiveVRMStudio(latest)
        }
        pendingStudioThrottleItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func handleCommitVRMStudio(_ studio: VRMStudioConfig) {
        pendingStudioThrottleItem?.cancel()
        pendingStudioThrottleItem = nil
        pendingStudioPreviewValue = studio
        lastStudioPreviewAt = Date().timeIntervalSinceReferenceDate
        settingsWindowController?.syncLiveStudioDraft(studio)
        mutateConfig { $0.vrmStudio = studio }
    }

    func handleToggleStudioObserveMode(_ enabled: Bool) {
        settingsWindowController?.viewModel.studioObserveMode = enabled
        windowController?.isStudioObserveMode = enabled
    }

    // MARK: - 轻量日常待办 HUD 与番茄钟/提醒联动

    func handleOpenTodo() {
        quickActionController?.hide()
        let snap = stateStore.snapshot()
        let avatar = assetLoader.image(for: snap.growth.effectiveStage, mood: .idle)
        if todoController == nil {
            todoController = TodoWindowController(
                todoState: todoState,
                snapshot: snap,
                avatarImage: avatar,
                callbacks: TodoHUDCallbacks(
                    onAdd: { [weak self] title, category, isPriority, remindAt in
                        self?.handleAddTodo(title: title, category: category, isPriority: isPriority, remindAt: remindAt)
                    },
                    onToggleCompleted: { [weak self] id in
                        self?.handleToggleTodoCompleted(id: id)
                    },
                    onTogglePriority: { [weak self] id in
                        self?.handleToggleTodoPriority(id: id)
                    },
                    onUpdateReminder: { [weak self] id, remindAt in
                        self?.handleUpdateTodoReminder(id: id, remindAt: remindAt)
                    },
                    onDelete: { [weak self] id in
                        self?.handleDeleteTodo(id: id)
                    },
                    onFocusTodo: { [weak self] item in
                        self?.handleFocusTodo(item: item)
                    }
                )
            )
        }
        todoController?.update(
            todoState: todoState,
            snapshot: snap,
            avatarImage: avatar,
            avatarStage: snap.growth.effectiveStage
        )
        let frame = windowController?.currentPetFrame ?? NSRect(x: 800, y: 120, width: 260, height: 300)
        todoController?.showNear(petFrame: frame, avatarImage: avatar, avatarStage: snap.growth.effectiveStage)
    }

    func handleAddTodo(title: String, category: TodoCategory, isPriority: Bool, remindAt: Date?) {
        guard todoState.addItem(title: title, category: category, isPriority: isPriority, remindAt: remindAt) != nil else {
            return
        }
        todoStore.save(todoState)
        refreshUI(with: stateStore.snapshot())
    }

    func handleToggleTodoCompleted(id: UUID) {
        guard let outcome = todoState.toggleCompleted(id: id) else { return }
        todoStore.save(todoState)
        if outcome.becameCompleted {
            let effect = stateStore.rewardTodoCompletion(
                title: outcome.item.title,
                grantEconomyReward: outcome.shouldGrantEconomyReward,
                hitDailyCap: outcome.hitDailyRewardCap
            )
            applyEffect(effect, headpatTriggered: true)
        } else {
            refreshUI(with: stateStore.snapshot())
        }
    }

    func handleToggleTodoPriority(id: UUID) {
        guard todoState.togglePriority(id: id) != nil else { return }
        todoStore.save(todoState)
        refreshUI(with: stateStore.snapshot())
    }

    func handleUpdateTodoReminder(id: UUID, remindAt: Date?) {
        guard todoState.updateReminder(id: id, remindAt: remindAt) != nil else { return }
        todoStore.save(todoState)
        refreshUI(with: stateStore.snapshot())
    }

    func handleDeleteTodo(id: UUID) {
        guard let removed = todoState.deleteItem(id: id) else { return }
        todoStore.save(todoState)
        let snap = stateStore.clearFocusTaskTitleIfMatching(removed.title)
        refreshUI(with: snap)
    }

    func handleFocusTodo(item: TodoItem) {
        windowController?.wakeFromUser()
        let effect = stateStore.focusTodoTask(title: item.title)
        applyEffect(effect)
    }

    /// 复用 1Hz runPeriodicChecks() 巡检待办轻提醒，零新增常驻定时器
    func evaluateTodoReminders() {
        let trigger = todoState.evaluateDueReminders()
        switch trigger {
        case .none:
            return
        case .single(let item):
            todoStore.save(todoState)
            let effect = stateStore.deliverTodoReminder(
                title: "待办轻提醒 🔔",
                body: "到点啦：「\(item.title)」，要现在顺手搞定吗喵？"
            )
            appendPeriodicAuditLog(source: "todo_single", effect: effect)
            applyEffect(effect)
        case .mergedSummary(let items):
            todoStore.save(todoState)
            let preview = items.prefix(2).map { "「\($0.title)」" }.joined(separator: "、")
            let suffix = items.count > 2 ? " 等 \(items.count) 项" : ""
            let effect = stateStore.deliverTodoReminder(
                title: "待办提醒汇总 🔔",
                body: "\(preview)\(suffix) 到点啦，不着急按节奏慢慢来喵～"
            )
            appendPeriodicAuditLog(source: "todo_summary", effect: effect)
            applyEffect(effect)
        }
    }

    // MARK: - 3D VRM 模块化换装与星尘币解锁

    func activeWardrobeModelID() -> String? {
        windowController?.currentActiveVRMModelID ?? config.selectedVRMModel
    }

    func syncCurrentVRMWardrobe() {
        let modelID = activeWardrobeModelID()
        let json = wardrobeState.toBridgeJSONString(for: modelID)
        windowController?.applyVRMWardrobeJSON(json)
    }

    func handleTapWardrobeAccessory(_ accessory: WardrobeAccessory) {
        let snap = stateStore.snapshot()
        if !snap.care.isAccessoryUnlocked(accessory) {
            let (result, effect) = stateStore.unlockWardrobeAccessory(accessory)
            applyEffect(effect, headpatTriggered: true)
            if case .insufficientCoins = result {
                return
            }
        }
        let modelID = activeWardrobeModelID()
        var outfit = wardrobeState.outfit(for: modelID)
        outfit.toggleAccessory(accessory)
        wardrobeState.setOutfit(outfit, for: modelID)
        wardrobeStore.save(wardrobeState)
        syncCurrentVRMWardrobe()
        refreshUI(with: stateStore.snapshot())
    }

    func handleClearWardrobeSlot(_ slot: WardrobeSlot) {
        let modelID = activeWardrobeModelID()
        var outfit = wardrobeState.outfit(for: modelID)
        outfit.clearSlot(slot)
        wardrobeState.setOutfit(outfit, for: modelID)
        wardrobeStore.save(wardrobeState)
        syncCurrentVRMWardrobe()
        refreshUI(with: stateStore.snapshot())
    }

    func handleSelectWardrobeTheme(_ theme: WardrobeColorTheme) {
        let modelID = activeWardrobeModelID()
        var outfit = wardrobeState.outfit(for: modelID)
        outfit.colorTheme = theme
        wardrobeState.setOutfit(outfit, for: modelID)
        wardrobeStore.save(wardrobeState)
        syncCurrentVRMWardrobe()
        refreshUI(with: stateStore.snapshot())
    }

    func handleResetWardrobeOutfit() {
        let modelID = activeWardrobeModelID()
        wardrobeState.resetOutfit(for: modelID)
        wardrobeStore.save(wardrobeState)
        syncCurrentVRMWardrobe()
        refreshUI(with: stateStore.snapshot())
    }

    func handleSelectCustomGLB(relativePath: String?, slot: WardrobeSlot) {
        let modelID = activeWardrobeModelID()
        var outfit = wardrobeState.outfit(for: modelID)
        if let rel = relativePath, !rel.isEmpty {
            let prevTransform = (outfit.customGLB?.relativePath == rel) ? (outfit.customGLB?.transform ?? .default) : .default
            outfit.customGLB = CustomGLBAttachment(relativePath: rel, slot: slot, transform: prevTransform)
        } else {
            outfit.customGLB = nil
        }
        wardrobeState.setOutfit(outfit, for: modelID)
        wardrobeStore.save(wardrobeState)
        syncCurrentVRMWardrobe()
        refreshUI(with: stateStore.snapshot())
    }

    func handlePreviewCustomGLBTransform(_ transform: CustomGLBTransform) {
        let modelID = activeWardrobeModelID()
        var tempState = wardrobeState
        var outfit = tempState.outfit(for: modelID)
        guard var custom = outfit.customGLB else { return }
        custom.transform = transform
        outfit.customGLB = custom
        tempState.setOutfit(outfit, for: modelID)
        windowController?.applyVRMWardrobeJSON(tempState.toBridgeJSONString(for: modelID))
    }

    func handleCommitCustomGLBTransform(_ transform: CustomGLBTransform) {
        let modelID = activeWardrobeModelID()
        var outfit = wardrobeState.outfit(for: modelID)
        guard var custom = outfit.customGLB else { return }
        custom.transform = transform
        outfit.customGLB = custom
        wardrobeState.setOutfit(outfit, for: modelID)
        wardrobeStore.save(wardrobeState)
        syncCurrentVRMWardrobe()
        refreshUI(with: stateStore.snapshot())
    }
}
