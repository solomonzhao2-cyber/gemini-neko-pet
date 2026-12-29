import AppKit
import NekoCore

/// 瘦身后的顶部菜单栏控制器（仅保留 8 项高频直达操作，全部详细配置迁移至 5 分栏原生偏好设置窗口）
@MainActor
final class StatusBarController: NSObject {
    struct Callbacks {
        let onHeadpat: () -> Void
        /// 去客厅 / 卧室；nil 表示回到桌面
        let onGoToPlace: (RoomSceneKind?) -> Void
        let onAcknowledge: () -> Void
        let onOpenConversation: (ConversationSummary) -> Void
        let onSelectRecentAlert: (AlertHistoryItem) -> Void
        let onClearAlertHistory: () -> Void
        let onPrimaryPomodoroAction: () -> Void
        let onStopPomodoro: () -> Void
        let onToggleToy: (PetToyMode) -> Void
        let onToggleAerialSeat: (PetAerialSeatKind) -> Void
        let onToggleWindowSitting: () -> Void
        let onOpenTodo: () -> Void
        let onOpenQuickChat: () -> Void
        let onToggleHidePet: () -> Void
        let onToggleMute: () -> Void
        let onToggleInteractionLocked: () -> Void
        let onToggleLiteMode: () -> Void
        let onOpenSettings: () -> Void
        let onResetPosition: () -> Void
        let onQuit: () -> Void
    }

    private let statusItem: NSStatusItem
    private let callbacks: Callbacks

    private let headpatItem = NSMenuItem(title: "摸摸猫娘头 ♥", action: nil, keyEquivalent: "")
    private let chatItem = NSMenuItem(title: "和猫娘聊一句…", action: nil, keyEquivalent: "")
    private let summaryHeaderItem = NSMenuItem(title: "状态：待机中 · ✦ 30 币", action: nil, keyEquivalent: "")
    private let livingRoomMenuItem = NSMenuItem(title: "去客厅 🛋️", action: #selector(handleGoToPlace), keyEquivalent: "")
    private let bedroomMenuItem = NSMenuItem(title: "去卧室 🛏️", action: #selector(handleGoToPlace), keyEquivalent: "")
    private let desktopMenuItem = NSMenuItem(title: "回到桌面 ✨", action: #selector(handleGoToPlace), keyEquivalent: "")
    private let ackMenuItem = NSMenuItem(title: "清除未读角标", action: #selector(handleAcknowledge), keyEquivalent: "")
    private let conversationsRootItem = NSMenuItem(title: "AI 对话（暂无）", action: nil, keyEquivalent: "")
    private let conversationsSubmenu = NSMenu()
    private var conversationsCache: [ConversationSummary] = []
    private let recentAlertsRootItem = NSMenuItem(title: "最近提醒（暂无）", action: nil, keyEquivalent: "")
    private let recentAlertsSubmenu = NSMenu()
    private let pomodoroItem = NSMenuItem(title: "开启 25 分钟番茄钟 🍅", action: #selector(handlePrimaryPomodoro), keyEquivalent: "")
    private let stopPomodoroItem = NSMenuItem(title: "结束并重置番茄钟", action: #selector(handleStopPomodoro), keyEquivalent: "")
    private let todoMenuItem = NSMenuItem(title: "今日待办…", action: #selector(handleOpenTodo), keyEquivalent: "")
    private let visibilityMenuItem = NSMenuItem(title: "隐藏桌宠", action: #selector(handleToggleHidePet), keyEquivalent: "")
    private let muteMenuItem = NSMenuItem(title: "一键静音（角标常亮）", action: #selector(handleToggleMute), keyEquivalent: "")
    private let lockMenuItem = NSMenuItem(title: "锁定位置穿透（按住 ⌥ 临时操作）", action: #selector(handleToggleInteractionLocked), keyEquivalent: "")
    private let liteMenuItem = NSMenuItem(title: "简洁模式（只管提醒，最省电）", action: #selector(handleToggleLiteMode), keyEquivalent: "")
    private let playRootItem = NSMenuItem(title: "桌面玩具与幻化坐具", action: nil, keyEquivalent: "")
    private let playSubmenu = NSMenu()
    private var activeToyMode: PetToyMode = .none
    private var isSittingOnWindow: Bool = false
    private var activeAerialSeat: PetAerialSeatKind = .none
    private var recentAlertsCache: [AlertHistoryItem] = []
    private var lastRenderedAlertIDs: [UUID]?
    private static let alertTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    init(callbacks: Callbacks) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.callbacks = callbacks
        super.init()
        configureMenu()
        configureButton(snapshot: nil)
    }

    func update(
        snapshot: PetSnapshot,
        renderStatus: String,
        isCozyRoomActive: Bool,
        roomScene: RoomSceneKind,
        activeToyMode: PetToyMode,
        isSittingOnWindow: Bool,
        activeAerialSeat: PetAerialSeatKind = .none,
        isHiddenByUser: Bool,
        isHiddenByFullscreen: Bool,
        isMuted: Bool,
        isInteractionLocked: Bool,
        isLiteMode: Bool,
        hidesDesktopPlay: Bool,
        pomodoroFocusMinutes: Int,
        pendingTodoCount: Int,
        bossKeyEnabled: Bool,
        bossKeyShortcut: BossKeyShortcut,
        hotKeyStatus: HotKeyRegistrationStatus,
        callName: String
    ) {
        headpatItem.title = "摸摸\(callName)头 ♥"
        chatItem.title = "和\(callName)聊一句…"
        self.activeToyMode = activeToyMode
        self.isSittingOnWindow = isSittingOnWindow
        self.activeAerialSeat = activeAerialSeat
        let effectivelyHidden = isHiddenByUser || isHiddenByFullscreen
        configureButton(
            snapshot: snapshot,
            isHidden: effectivelyHidden,
            isMuted: isMuted,
            isLocked: isInteractionLocked,
            hotKeyStatus: hotKeyStatus
        )

        let unread = snapshot.hasUnreadAlert ? " · \(snapshot.unreadCount) 未读" : ""
        let hiddenTag = effectivelyHidden ? " · 已隐藏" : ""
        let muteTag = isMuted ? " · 静音" : ""
        let lockTag = isInteractionLocked ? " · 锁定" : ""
        summaryHeaderItem.title = "\(snapshot.mood.displayName)\(unread)\(hiddenTag)\(muteTag)\(lockTag) · ✦\(snapshot.care.stardustCoins)币 · \(renderStatus)"
        livingRoomMenuItem.state = (isCozyRoomActive && roomScene == .livingRoom) ? .on : .off
        bedroomMenuItem.state = (isCozyRoomActive && roomScene == .bedroom) ? .on : .off
        desktopMenuItem.state = isCozyRoomActive ? .off : .on
        ackMenuItem.isEnabled = snapshot.hasUnreadAlert || snapshot.bubble != nil

        if let pomoBadge = snapshot.pomodoro.badgeText {
            if snapshot.pomodoro.phase == .paused {
                pomodoroItem.title = "继续番茄钟（\(pomoBadge)）"
            } else {
                pomodoroItem.title = "暂停番茄钟（\(pomoBadge)）"
            }
            stopPomodoroItem.isHidden = false
        } else {
            pomodoroItem.title = "开启 \(pomodoroFocusMinutes) 分钟专注番茄钟 🍅"
            stopPomodoroItem.isHidden = true
        }
        todoMenuItem.title = pendingTodoCount > 0 ? "今日待办（\(pendingTodoCount) 项进行中）…" : "今日待办…"

        let baseVisibilityTitle: String
        if isHiddenByUser {
            baseVisibilityTitle = "显示桌宠"
        } else if isHiddenByFullscreen {
            baseVisibilityTitle = "隐藏桌宠（全屏自动隐藏中）"
        } else {
            baseVisibilityTitle = "隐藏桌宠"
        }
        visibilityMenuItem.title = hotKeyStatus.isConflict ? "\(baseVisibilityTitle)（老板键冲突）" : baseVisibilityTitle
        if bossKeyEnabled && !hotKeyStatus.isConflict {
            visibilityMenuItem.keyEquivalent = bossKeyShortcut.menuKeyEquivalent
            visibilityMenuItem.keyEquivalentModifierMask = GlobalHotKeyManager.nsModifierFlags(for: bossKeyShortcut.carbonModifiers)
        } else {
            visibilityMenuItem.keyEquivalent = ""
            visibilityMenuItem.keyEquivalentModifierMask = []
        }

        muteMenuItem.title = isMuted ? "恢复声音（当前已静音）" : "一键静音（角标常亮）"
        muteMenuItem.state = isMuted ? .on : .off

        lockMenuItem.title = isInteractionLocked ? "解除位置穿透锁定" : "锁定位置穿透（按住 ⌥ 临时操作）"
        lockMenuItem.state = isInteractionLocked ? .on : .off

        liteMenuItem.state = isLiteMode ? .on : .off
        playRootItem.isHidden = hidesDesktopPlay

        rebuildConversationsSubmenu(snapshot.conversations)
        rebuildRecentAlertsSubmenuIfNeeded(snapshot.recentAlerts)
        rebuildQuickPlaySubmenu()
    }

    private func configureButton(
        snapshot: PetSnapshot?,
        isHidden: Bool = false,
        isMuted: Bool = false,
        isLocked: Bool = false,
        hotKeyStatus: HotKeyRegistrationStatus = .disabled
    ) {
        guard let button = statusItem.button else { return }
        let symbolName: String
        if snapshot?.hasUnreadAlert == true {
            symbolName = "cat.circle.fill"
        } else if isHidden {
            symbolName = "cat"
        } else {
            symbolName = "cat.fill"
        }
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "双子猫娘") {
            image.isTemplate = true
            button.image = image
        }
        button.title = (snapshot?.hasUnreadAlert == true) ? " ●" : ""
        var tipParts = ["双子猫娘"]
        if isHidden { tipParts.append("已隐藏") }
        if isMuted { tipParts.append("已静音") }
        if isLocked { tipParts.append("已锁定穿透") }
        if hotKeyStatus.isConflict { tipParts.append("老板键冲突") }
        button.toolTip = tipParts.joined(separator: " · ") + "（右键她打开快捷互动环）"
    }

    private func configureMenu() {
        let menu = NSMenu()

        // 顶部单行紧凑摘要
        summaryHeaderItem.isEnabled = false
        menu.addItem(summaryHeaderItem)
        menu.addItem(.separator())

        // 1. 摸摸猫娘头 & 她在哪：客厅 / 卧室 / 桌面
        headpatItem.action = #selector(handleHeadpat)
        headpatItem.target = self
        menu.addItem(headpatItem)

        for item in [livingRoomMenuItem, bedroomMenuItem, desktopMenuItem] {
            item.target = self
            menu.addItem(item)
        }

        // 2. 清除未读角标 & 最近提醒历史（最多 20 条）
        ackMenuItem.target = self
        menu.addItem(ackMenuItem)

        conversationsRootItem.submenu = conversationsSubmenu
        menu.addItem(conversationsRootItem)

        recentAlertsRootItem.submenu = recentAlertsSubmenu
        menu.addItem(recentAlertsRootItem)

        // 3. 番茄钟一键开关（计时中默认暂停/恢复防误点清零，另附显式结束项）
        pomodoroItem.target = self
        menu.addItem(pomodoroItem)

        stopPomodoroItem.target = self
        stopPomodoroItem.isHidden = true
        menu.addItem(stopPomodoroItem)

        // 4. 快捷玩具与空中幻化坐具子菜单
        playRootItem.submenu = playSubmenu
        menu.addItem(playRootItem)

        // 5. 今日待办与按需轻聊
        todoMenuItem.target = self
        menu.addItem(todoMenuItem)

        chatItem.action = #selector(handleOpenQuickChat)
        chatItem.target = self
        menu.addItem(chatItem)

        menu.addItem(.separator())

        // 6. 一键显隐与一键静音
        visibilityMenuItem.target = self
        menu.addItem(visibilityMenuItem)

        muteMenuItem.target = self
        menu.addItem(muteMenuItem)

        lockMenuItem.target = self
        menu.addItem(lockMenuItem)

        liteMenuItem.target = self
        menu.addItem(liteMenuItem)

        menu.addItem(.separator())

        // 7. 5 分栏原生偏好设置
        let settingsItem = NSMenuItem(title: "偏好设置…", action: #selector(handleOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        // 7. 重置位置
        let resetPos = NSMenuItem(title: "重置桌宠位置到右下角", action: #selector(handleResetPosition), keyEquivalent: "")
        resetPos.target = self
        menu.addItem(resetPos)

        menu.addItem(.separator())

        // 8. 退出
        let quitItem = NSMenuItem(title: "退出 双子猫娘", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        rebuildRecentAlertsSubmenuIfNeeded([])
        rebuildQuickPlaySubmenu()
    }

    private func rebuildConversationsSubmenu(_ conversations: [ConversationSummary]) {
        conversationsCache = conversations
        let unseen = conversations.filter(\.phase.isAlert).count
        let counts = [unseen > 0 ? "\(unseen) 个没看" : nil,
                      conversations.count > unseen ? "\(conversations.count - unseen) 个在跑" : nil].compactMap { $0 }
        conversationsRootItem.title = counts.isEmpty ? "AI 对话（暂无）" : "AI 对话（\(counts.joined(separator: "，"))）"
        conversationsRootItem.isEnabled = !conversations.isEmpty
        conversationsSubmenu.removeAllItems()
        for (index, item) in conversations.enumerated() {
            let name = item.name.count > 24 ? String(item.name.prefix(24)) + "…" : item.name
            let menuItem = NSMenuItem(
                title: "\(item.agent?.menuSymbol ?? "⚪️") \(name) · \(item.phase.label) · \(item.timeText())",
                action: #selector(handleOpenConversation(_:)),
                keyEquivalent: ""
            )
            menuItem.target = self
            menuItem.tag = index
            menuItem.toolTip = "\(item.agent?.displayName ?? "其他来源")：\(item.name)"
            conversationsSubmenu.addItem(menuItem)
        }
    }

    private func rebuildRecentAlertsSubmenuIfNeeded(_ alerts: [AlertHistoryItem]) {
        let ids = alerts.map(\.id)
        if lastRenderedAlertIDs == ids { return }
        lastRenderedAlertIDs = ids
        recentAlertsCache = alerts

        recentAlertsRootItem.title = alerts.isEmpty ? "最近提醒（暂无）" : "最近提醒（\(alerts.count)）"
        recentAlertsSubmenu.removeAllItems()

        if alerts.isEmpty {
            let emptyItem = NSMenuItem(title: "暂无历史提醒（完成/报错/审批/番茄会记在这里）", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            recentAlertsSubmenu.addItem(emptyItem)
            return
        }

        for (index, alert) in alerts.enumerated() {
            let timeText = Self.alertTimeFormatter.string(from: alert.createdAt)
            let symbol: String
            switch alert.mood {
            case .apologizing: symbol = "⚠"
            case .celebrating: symbol = "✓"
            default: symbol = "🔔"
            }
            let compactBody = alert.body
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let clippedBody = compactBody.count > 28 ? String(compactBody.prefix(28)) + "…" : compactBody
            let projectTag = alert.project.map { " [\($0)]" } ?? ""
            let source = alert.agent.map { "\($0.menuSymbol) \($0.displayName) " } ?? "\(symbol) "
            let title = "\(timeText) \(source)\(alert.title)\(projectTag) · \(clippedBody)"

            let item = NSMenuItem(title: title, action: #selector(handleSelectRecentAlert(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            var tipLines = ["\(alert.agent.map { "\($0.displayName) " } ?? "")\(alert.title)（\(timeText)）", alert.body]
            if let source = alert.sourceApp, !source.isEmpty {
                tipLines.append("点击回看并切回：\(IDEFocusSwitcher.displayName(for: source))")
            } else {
                tipLines.append("点击在桌宠旁重新展示此提醒")
            }
            item.toolTip = tipLines.joined(separator: "\n")
            recentAlertsSubmenu.addItem(item)
        }

        recentAlertsSubmenu.addItem(.separator())
        let clearItem = NSMenuItem(title: "清空提醒历史", action: #selector(handleClearAlertHistory), keyEquivalent: "")
        clearItem.target = self
        recentAlertsSubmenu.addItem(clearItem)
    }

    private func rebuildQuickPlaySubmenu() {
        playSubmenu.removeAllItems()

        let laser = NSMenuItem(
            title: activeToyMode == .laserPointer ? "收起星光逗猫棒 ✦" : "召唤星光逗猫棒 ✦",
            action: #selector(handleToyLaser),
            keyEquivalent: ""
        )
        laser.target = self
        laser.state = (activeToyMode == .laserPointer) ? .on : .off
        playSubmenu.addItem(laser)

        let yarn = NSMenuItem(
            title: activeToyMode == .yarnBall ? "收起弹跳毛线球 🧶" : "抛出弹跳毛线球 🧶",
            action: #selector(handleToyYarn),
            keyEquivalent: ""
        )
        yarn.target = self
        yarn.state = (activeToyMode == .yarnBall) ? .on : .off
        playSubmenu.addItem(yarn)

        let moon = NSMenuItem(
            title: activeAerialSeat == .crescentMoon ? "收起悬浮弦月 🌙" : "幻化悬浮弦月坐下 🌙",
            action: #selector(handleToggleAerialMoon),
            keyEquivalent: ""
        )
        moon.target = self
        moon.state = (activeAerialSeat == .crescentMoon) ? .on : .off
        playSubmenu.addItem(moon)

        let swing = NSMenuItem(
            title: activeAerialSeat == .starSwing ? "收起星月秋千 ✨" : "幻化星月秋千坐下 ✨",
            action: #selector(handleToggleAerialSwing),
            keyEquivalent: ""
        )
        swing.target = self
        swing.state = (activeAerialSeat == .starSwing) ? .on : .off
        playSubmenu.addItem(swing)

        if isSittingOnWindow {
            playSubmenu.addItem(.separator())
            let sit = NSMenuItem(
                title: "从窗口顶边跳回桌面",
                action: #selector(handleToggleWindowSitting),
                keyEquivalent: ""
            )
            sit.target = self
            sit.state = .on
            playSubmenu.addItem(sit)
        }
    }

    @objc private func handleHeadpat() { callbacks.onHeadpat() }
    @objc private func handleGoToPlace(_ sender: NSMenuItem) {
        switch sender {
        case livingRoomMenuItem: callbacks.onGoToPlace(.livingRoom)
        case bedroomMenuItem: callbacks.onGoToPlace(.bedroom)
        default: callbacks.onGoToPlace(nil)
        }
    }
    @objc private func handleAcknowledge() { callbacks.onAcknowledge() }
    @objc private func handleOpenConversation(_ sender: NSMenuItem) {
        guard conversationsCache.indices.contains(sender.tag) else { return }
        callbacks.onOpenConversation(conversationsCache[sender.tag])
    }
    @objc private func handleSelectRecentAlert(_ sender: NSMenuItem) {
        let idx = sender.tag
        guard idx >= 0, idx < recentAlertsCache.count else { return }
        callbacks.onSelectRecentAlert(recentAlertsCache[idx])
    }
    @objc private func handleClearAlertHistory() { callbacks.onClearAlertHistory() }
    @objc private func handlePrimaryPomodoro() { callbacks.onPrimaryPomodoroAction() }
    @objc private func handleStopPomodoro() { callbacks.onStopPomodoro() }
    @objc private func handleToyLaser() { callbacks.onToggleToy(.laserPointer) }
    @objc private func handleToyYarn() { callbacks.onToggleToy(.yarnBall) }
    @objc private func handleToggleAerialMoon() { callbacks.onToggleAerialSeat(.crescentMoon) }
    @objc private func handleToggleAerialSwing() { callbacks.onToggleAerialSeat(.starSwing) }
    @objc private func handleToggleWindowSitting() { callbacks.onToggleWindowSitting() }
    @objc private func handleOpenTodo() { callbacks.onOpenTodo() }
    @objc private func handleOpenQuickChat() { callbacks.onOpenQuickChat() }
    @objc private func handleToggleHidePet() { callbacks.onToggleHidePet() }
    @objc private func handleToggleMute() { callbacks.onToggleMute() }
    @objc private func handleToggleInteractionLocked() { callbacks.onToggleInteractionLocked() }
    @objc private func handleToggleLiteMode() { callbacks.onToggleLiteMode() }
    @objc private func handleOpenSettings() { callbacks.onOpenSettings() }
    @objc private func handleResetPosition() { callbacks.onResetPosition() }
    @objc private func handleQuit() { callbacks.onQuit() }
}
