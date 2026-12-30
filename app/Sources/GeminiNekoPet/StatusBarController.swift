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
        let onToggleToy: (PetToyMode) -> Void
        let onToggleAerialSeat: (PetAerialSeatKind) -> Void
        let onToggleWindowSitting: () -> Void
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
    private let summaryHeaderItem = NSMenuItem(title: "状态：待机中", action: nil, keyEquivalent: "")
    private let livingRoomMenuItem = NSMenuItem(title: "去客厅 🛋️", action: #selector(handleGoToPlace), keyEquivalent: "")
    private let bedroomMenuItem = NSMenuItem(title: "去卧室 🛏️", action: #selector(handleGoToPlace), keyEquivalent: "")
    private let desktopMenuItem = NSMenuItem(title: "回到桌面 ✨", action: #selector(handleGoToPlace), keyEquivalent: "")
    private let ackMenuItem = NSMenuItem(title: "清除未读角标", action: #selector(handleAcknowledge), keyEquivalent: "")
    private let conversationsRootItem = NSMenuItem(title: "AI 对话（暂无）", action: nil, keyEquivalent: "")
    private let conversationsSubmenu = NSMenu()
    private var conversationsCache: [ConversationSummary] = []
    private let recentAlertsRootItem = NSMenuItem(title: "最近提醒（暂无）", action: nil, keyEquivalent: "")
    private let recentAlertsSubmenu = NSMenu()
    private let visibilityMenuItem = NSMenuItem(title: "隐藏桌宠", action: #selector(handleToggleHidePet), keyEquivalent: "")
    private let muteMenuItem = NSMenuItem(title: "一键静音（角标常亮）", action: #selector(handleToggleMute), keyEquivalent: "")
    private let lockMenuItem = NSMenuItem(title: "锁定位置穿透（按住 ⌥ 临时操作）", action: #selector(handleToggleInteractionLocked), keyEquivalent: "")
    private let liteMenuItem = NSMenuItem(title: "简洁模式（只管提醒，最省电）", action: #selector(handleToggleLiteMode), keyEquivalent: "")
    private let playRootItem = NSMenuItem(title: "玩具、月亮和秋千", action: nil, keyEquivalent: "")
    private let playSubmenu = NSMenu()
    private var activeToyMode: PetToyMode = .none
    private var isSittingOnWindow: Bool = false
    private var activeAerialSeat: PetAerialSeatKind = .none
    /// 只有动画版和简洁模式能玩玩具、坐月亮
    private var canPlay = false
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
        canPlay: Bool,
        bossKeyEnabled: Bool,
        bossKeyShortcut: BossKeyShortcut,
        hotKeyStatus: HotKeyRegistrationStatus,
        ipcStartError: String? = nil,
        callName: String
    ) {
        headpatItem.title = "摸摸\(callName)头 ♥"
        chatItem.title = "和\(callName)聊一句…"
        self.activeToyMode = activeToyMode
        self.isSittingOnWindow = isSittingOnWindow
        self.activeAerialSeat = activeAerialSeat
        self.canPlay = canPlay
        let effectivelyHidden = isHiddenByUser || isHiddenByFullscreen
        configureButton(
            snapshot: snapshot,
            isHidden: effectivelyHidden,
            isMuted: isMuted,
            isLocked: isInteractionLocked,
            hotKeyStatus: hotKeyStatus,
            ipcStartError: ipcStartError
        )

        let unread = snapshot.hasUnreadAlert ? " · \(snapshot.unreadCount) 未读" : ""
        let hiddenTag = effectivelyHidden ? " · 已隐藏" : ""
        let muteTag = isMuted ? " · 静音" : ""
        let lockTag = isInteractionLocked ? " · 锁定" : ""
        let ipcTag = ipcStartError != nil ? " · ⚠ 收不到 AI 提醒" : ""
        summaryHeaderItem.title = "\(snapshot.mood.displayName)\(unread)\(hiddenTag)\(muteTag)\(lockTag)\(ipcTag) · \(renderStatus)"
        livingRoomMenuItem.state = (isCozyRoomActive && roomScene == .livingRoom) ? .on : .off
        bedroomMenuItem.state = (isCozyRoomActive && roomScene == .bedroom) ? .on : .off
        desktopMenuItem.state = isCozyRoomActive ? .off : .on
        ackMenuItem.isEnabled = snapshot.hasUnreadAlert || snapshot.bubble != nil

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
        playRootItem.isHidden = !canPlay && !isSittingOnWindow

        rebuildConversationsSubmenu(snapshot.conversations)
        rebuildRecentAlertsSubmenuIfNeeded(snapshot.recentAlerts)
        rebuildQuickPlaySubmenu()
    }

    private func configureButton(
        snapshot: PetSnapshot?,
        isHidden: Bool = false,
        isMuted: Bool = false,
        isLocked: Bool = false,
        hotKeyStatus: HotKeyRegistrationStatus = .disabled,
        ipcStartError: String? = nil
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
        if ipcStartError != nil { tipParts.append("本地提醒监听异常") }
        button.toolTip = tipParts.joined(separator: " · ") + "（右键她打开快捷面板）"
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

        // 3. 玩具、月亮和秋千子菜单（只在 2D 模式出现）
        playRootItem.submenu = playSubmenu
        menu.addItem(playRootItem)

        // 4. 按需轻聊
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
            let emptyItem = NSMenuItem(title: "暂无历史提醒（完成/报错/审批/久坐会记在这里）", action: nil, keyEquivalent: "")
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
        if canPlay {
            addPlayItem(activeToyMode == .laserPointer ? "收起逗猫棒" : "逗猫棒", #selector(handleToyLaser), isOn: activeToyMode == .laserPointer)
            addPlayItem(activeToyMode == .yarnBall ? "收起毛线球" : "毛线球", #selector(handleToyYarn), isOn: activeToyMode == .yarnBall)
            addPlayItem(activeAerialSeat == .crescentMoon ? "从月亮上下来" : "坐月亮", #selector(handleToggleAerialMoon), isOn: activeAerialSeat == .crescentMoon)
            addPlayItem(activeAerialSeat == .starSwing ? "从秋千上下来" : "荡秋千", #selector(handleToggleAerialSwing), isOn: activeAerialSeat == .starSwing)
        }
        if isSittingOnWindow {
            addPlayItem("从窗口顶边跳回桌面", #selector(handleToggleWindowSitting), isOn: true)
        }
    }

    private func addPlayItem(_ title: String, _ action: Selector, isOn: Bool) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = isOn ? .on : .off
        playSubmenu.addItem(item)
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
    @objc private func handleToyLaser() { callbacks.onToggleToy(.laserPointer) }
    @objc private func handleToyYarn() { callbacks.onToggleToy(.yarnBall) }
    @objc private func handleToggleAerialMoon() { callbacks.onToggleAerialSeat(.crescentMoon) }
    @objc private func handleToggleAerialSwing() { callbacks.onToggleAerialSeat(.starSwing) }
    @objc private func handleToggleWindowSitting() { callbacks.onToggleWindowSitting() }
    @objc private func handleOpenQuickChat() { callbacks.onOpenQuickChat() }
    @objc private func handleToggleHidePet() { callbacks.onToggleHidePet() }
    @objc private func handleToggleMute() { callbacks.onToggleMute() }
    @objc private func handleToggleInteractionLocked() { callbacks.onToggleInteractionLocked() }
    @objc private func handleToggleLiteMode() { callbacks.onToggleLiteMode() }
    @objc private func handleOpenSettings() { callbacks.onOpenSettings() }
    @objc private func handleResetPosition() { callbacks.onResetPosition() }
    @objc private func handleQuit() { callbacks.onQuit() }
}
