import AppKit
import NekoCore
import Observation
import SwiftUI

/// 右键面板的三页
enum QuickActionPage {
    case main, more, alerts
}

@MainActor
@Observable
final class QuickActionViewModel {
    var snapshot: PetSnapshot
    var renderMode: RenderMode
    var animatesChibi: Bool = false
    var displayMode: PetDisplayMode = .cozyRoom
    var roomScene: RoomSceneKind = .livingRoom
    var renderStatus: String = "Q 版动画"
    var activeToyMode: PetToyMode = .none
    var activeAerialSeat: PetAerialSeatKind = .none
    var isLoungingOnSofa: Bool = false
    var isNappingOnSofa: Bool = false
    var pomodoroFocusMinutes: Int = 25
    var pendingTodoCount: Int = 0
    var isCloseUp: Bool = false
    /// WHY-NOT: 纯 CLT 无 SwiftUIMacros，悬停高亮 ID 归口 @Observable，并在 hide() 时清空防止下次打开残留。
    var hoveredTileID: String?
    /// 从右键打开时总是回到第一层
    var page: QuickActionPage = .main
    /// 打开提醒记录那一刻还没看的几条；打开后角标就消了，靠它继续标亮
    var freshAlertIDs: Set<UUID> = []

    init(snapshot: PetSnapshot, renderMode: RenderMode) {
        self.snapshot = snapshot
        self.renderMode = renderMode
    }
}

struct QuickActionCallbacks {
    let onOpenConversation: (ConversationSummary) -> Void
    let onAcknowledgeAll: () -> Void
    let onOpenAlert: (AlertHistoryItem) -> Void
    let onFeedDefaultSnack: () -> Void
    let onToggleLaserToy: () -> Void
    let onToggleYarnToy: () -> Void
    let onToggleAerialSeat: (PetAerialSeatKind) -> Void
    let onToggleSofaSit: () -> Void
    let onToggleSofaNap: () -> Void
    let onTriggerStretch: () -> Void
    let onTogglePomodoro: () -> Void
    let onOpenQuickChat: () -> Void
    let onOpenTodo: () -> Void
    let onToggleCloseUp: () -> Void
    /// 去客厅 / 卧室；nil 表示回到桌面
    let onGoToPlace: (RoomSceneKind?) -> Void
    let onCycleRenderMode: () -> Void
    let onToggleLiteMode: () -> Void
    let onOpenSettings: () -> Void
}

/// 角色旁右键磨砂快捷互动面板（原生暗色毛玻璃；内容见 QuickActionPanelView，分「常用」与「更多」两层）
/// 平时彻底隐藏且无事件监听器，零后台开销；打开时自动防出屏定位，点击面板外或点选按钮后自动收起。
@MainActor
final class QuickActionOverlayController {
    private let viewModel: QuickActionViewModel
    private let callbacks: QuickActionCallbacks
    private var panel: NonActivatingPanel?
    private var outsideClickGlobalMonitor: Any?
    private var outsideClickLocalMonitor: Any?

    /// 初始大小，实际高度按内容自适应
    private static let basePanelSize = NSSize(width: 304, height: 352)

    init(snapshot: PetSnapshot, renderMode: RenderMode, callbacks: QuickActionCallbacks) {
        self.viewModel = QuickActionViewModel(snapshot: snapshot, renderMode: renderMode)
        self.callbacks = callbacks
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    var currentPanel: NSPanel? { panel }

    func update(
        snapshot: PetSnapshot,
        renderMode: RenderMode,
        animatesChibi: Bool,
        displayMode: PetDisplayMode,
        roomScene: RoomSceneKind,
        renderStatus: String,
        activeToyMode: PetToyMode,
        activeAerialSeat: PetAerialSeatKind,
        isLoungingOnSofa: Bool,
        isNappingOnSofa: Bool,
        pomodoroFocusMinutes: Int,
        pendingTodoCount: Int,
        isCloseUp: Bool
    ) {
        let listChanged = viewModel.snapshot.conversations.map(\.id) != snapshot.conversations.map(\.id)
            || viewModel.snapshot.unreadCount != snapshot.unreadCount
            || viewModel.snapshot.recentAlerts.count != snapshot.recentAlerts.count
        viewModel.snapshot = snapshot
        viewModel.renderMode = renderMode
        viewModel.animatesChibi = animatesChibi
        viewModel.displayMode = displayMode
        viewModel.roomScene = roomScene
        viewModel.renderStatus = renderStatus
        viewModel.activeToyMode = activeToyMode
        viewModel.activeAerialSeat = activeAerialSeat
        viewModel.isLoungingOnSofa = isLoungingOnSofa
        viewModel.isNappingOnSofa = isNappingOnSofa
        viewModel.pomodoroFocusMinutes = pomodoroFocusMinutes
        viewModel.pendingTodoCount = pendingTodoCount
        viewModel.isCloseUp = isCloseUp
        if listChanged, let panel, panel.isVisible {
            resizeKeepingTop(panel)
        }
    }

    func turnPage(_ page: QuickActionPage) {
        viewModel.hoveredTileID = nil
        viewModel.page = page
        if page == .alerts { markAlertsSeen() }
        if let panel { resizeKeepingTop(panel) }
    }

    private func markAlertsSeen() {
        viewModel.freshAlertIDs = viewModel.snapshot.unreadAlertIDs
        if viewModel.snapshot.hasUnreadAlert { callbacks.onAcknowledgeAll() }
    }

    /// 开着时内容长短变了：顶边不动往下伸缩，碰到屏幕底边才上移
    private func resizeKeepingTop(_ target: NSPanel) {
        let top = target.frame.maxY
        resizeToFit(target)
        let floor = target.screen.map { $0.visibleFrame.minY + 10.0 } ?? -.infinity
        target.setFrameOrigin(NSPoint(x: target.frame.minX, y: max(floor, top - target.frame.height)))
    }

    func toggle(near petFrame: NSRect) {
        if isVisible {
            hide()
        } else {
            show(near: petFrame)
        }
    }

    func show(near petFrame: NSRect, page: QuickActionPage = .main) {
        viewModel.hoveredTileID = nil
        viewModel.page = page
        if page == .alerts { markAlertsSeen() }
        let targetPanel: NonActivatingPanel
        if let existing = panel {
            targetPanel = existing
        } else {
            let p = NonActivatingPanel(contentRect: NSRect(origin: .zero, size: Self.basePanelSize))
            p.level = .statusBar
            p.acceptsMouseMovedEvents = true
            let wrappedCallbacks = QuickActionCallbacks(
                onOpenConversation: { [weak self] item in self?.hide(); self?.callbacks.onOpenConversation(item) },
                onAcknowledgeAll: { [weak self] in self?.callbacks.onAcknowledgeAll() },
                onOpenAlert: { [weak self] item in self?.hide(); self?.callbacks.onOpenAlert(item) },
                onFeedDefaultSnack: { [weak self] in self?.hide(); self?.callbacks.onFeedDefaultSnack() },
                onToggleLaserToy: { [weak self] in self?.hide(); self?.callbacks.onToggleLaserToy() },
                onToggleYarnToy: { [weak self] in self?.hide(); self?.callbacks.onToggleYarnToy() },
                onToggleAerialSeat: { [weak self] kind in self?.hide(); self?.callbacks.onToggleAerialSeat(kind) },
                onToggleSofaSit: { [weak self] in self?.hide(); self?.callbacks.onToggleSofaSit() },
                onToggleSofaNap: { [weak self] in self?.hide(); self?.callbacks.onToggleSofaNap() },
                onTriggerStretch: { [weak self] in self?.hide(); self?.callbacks.onTriggerStretch() },
                onTogglePomodoro: { [weak self] in self?.hide(); self?.callbacks.onTogglePomodoro() },
                onOpenQuickChat: { [weak self] in self?.hide(); self?.callbacks.onOpenQuickChat() },
                onOpenTodo: { [weak self] in self?.hide(); self?.callbacks.onOpenTodo() },
                onToggleCloseUp: { [weak self] in self?.hide(); self?.callbacks.onToggleCloseUp() },
                onGoToPlace: { [weak self] scene in self?.hide(); self?.callbacks.onGoToPlace(scene) },
                onCycleRenderMode: { [weak self] in self?.hide(); self?.callbacks.onCycleRenderMode() },
                onToggleLiteMode: { [weak self] in self?.hide(); self?.callbacks.onToggleLiteMode() },
                onOpenSettings: { [weak self] in self?.hide(); self?.callbacks.onOpenSettings() }
            )
            let hosting = NSHostingView(rootView: QuickActionPanelView(
                viewModel: viewModel,
                callbacks: wrappedCallbacks,
                onTurnPage: { [weak self] page in self?.turnPage(page) }
            ))
            hosting.frame = NSRect(origin: .zero, size: Self.basePanelSize)
            p.contentView = hosting
            self.panel = p
            targetPanel = p
        }

        resizeToFit(targetPanel)
        reposition(targetPanel, near: petFrame)
        targetPanel.orderFrontRegardless()
        installOutsideClickMonitors()
    }

    func hide() {
        viewModel.hoveredTileID = nil
        removeOutsideClickMonitors()
        panel?.orderOut(nil)
    }

    private func resizeToFit(_ target: NSPanel) {
        let fitting = target.contentView?.fittingSize.height ?? 0
        target.setContentSize(NSSize(width: Self.basePanelSize.width, height: fitting > 0 ? fitting : Self.basePanelSize.height))
    }

    private func reposition(_ target: NSPanel, near petFrame: NSRect) {
        let size = target.frame.size
        var x = petFrame.minX - size.width - 10.0
        var y = petFrame.midY - size.height * 0.45

        if let visible = (NSScreen.screens.first(where: { $0.frame.intersects(petFrame) }) ?? NSScreen.main)?.visibleFrame {
            if x < visible.minX + 10.0 {
                x = min(visible.maxX - size.width - 10.0, petFrame.maxX + 10.0)
            }
            y = max(visible.minY + 10.0, min(y, visible.maxY - size.height - 10.0))
        }
        target.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func installOutsideClickMonitors() {
        removeOutsideClickMonitors()
        outsideClickGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.hide()
            }
        }
        outsideClickLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 { // Escape 关闭右键面板，不抢主应用焦点
                    self.hide()
                    return nil
                }
                return event
            }
            if event.window !== panel {
                self.hide()
            }
            return event
        }
    }

    private func removeOutsideClickMonitors() {
        if let g = outsideClickGlobalMonitor {
            NSEvent.removeMonitor(g)
            outsideClickGlobalMonitor = nil
        }
        if let l = outsideClickLocalMonitor {
            NSEvent.removeMonitor(l)
            outsideClickLocalMonitor = nil
        }
    }
}
