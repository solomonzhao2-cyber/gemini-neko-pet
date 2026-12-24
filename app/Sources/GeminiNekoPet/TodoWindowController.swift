import AppKit
import NekoCore
import Observation
import SwiftUI

@MainActor
@Observable
final class TodoHUDViewModel {
    var todoState: TodoState
    var selectedFilter: TodoCategory? = nil
    var draftTitle: String = ""
    var draftCategory: TodoCategory = .today
    var draftPriority: Bool = false
    /// 快捷提醒偏移分钟（0 表示不提醒，15 / 30 / 60 / 120 表示 N 分钟后）
    var draftReminderMinutes: Int = 0
    var showCompletedSection: Bool = false
    var stardustCoins: Int
    var pomodoro: PomodoroSnapshot
    var avatarImage: NSImage?
    var avatarStage: PetGrowthStage
    var hoveredRowID: UUID?

    init(
        todoState: TodoState,
        snapshot: PetSnapshot,
        avatarImage: NSImage? = nil
    ) {
        self.todoState = todoState
        self.stardustCoins = snapshot.care.stardustCoins
        self.pomodoro = snapshot.pomodoro
        self.avatarImage = avatarImage
        self.avatarStage = snapshot.growth.effectiveStage
    }
}

struct TodoHUDCallbacks {
    let onAdd: (String, TodoCategory, Bool, Date?) -> Void
    let onToggleCompleted: (UUID) -> Void
    let onTogglePriority: (UUID) -> Void
    let onUpdateReminder: (UUID, Date?) -> Void
    let onDelete: (UUID) -> Void
    let onFocusTodo: (TodoItem) -> Void
}

/// 轻量日常待办暗色磨砂 HUD 浮窗控制器（与 QuickChat 同构的可激活 NSPanel，支持键盘输入，关闭即零开销）
@MainActor
final class TodoWindowController: NSObject, NSWindowDelegate {
    private static let defaultWidth: CGFloat = 408
    private static let defaultHeight: CGFloat = 508

    let viewModel: TodoHUDViewModel
    private let callbacks: TodoHUDCallbacks
    private var panel: NSPanel?

    var currentPanel: NSPanel? { panel }

    init(
        todoState: TodoState,
        snapshot: PetSnapshot,
        avatarImage: NSImage? = nil,
        callbacks: TodoHUDCallbacks
    ) {
        self.viewModel = TodoHUDViewModel(
            todoState: todoState,
            snapshot: snapshot,
            avatarImage: avatarImage
        )
        self.callbacks = callbacks
        super.init()
    }

    func update(
        todoState: TodoState,
        snapshot: PetSnapshot,
        avatarImage: NSImage? = nil,
        avatarStage: PetGrowthStage? = nil
    ) {
        if viewModel.todoState != todoState {
            viewModel.todoState = todoState
        }
        if viewModel.stardustCoins != snapshot.care.stardustCoins {
            viewModel.stardustCoins = snapshot.care.stardustCoins
        }
        if viewModel.pomodoro != snapshot.pomodoro {
            viewModel.pomodoro = snapshot.pomodoro
        }
        if let avatarImage {
            viewModel.avatarImage = avatarImage
        }
        if let avatarStage, viewModel.avatarStage != avatarStage {
            viewModel.avatarStage = avatarStage
        }
    }

    func showNear(
        petFrame: NSRect,
        avatarImage: NSImage? = nil,
        avatarStage: PetGrowthStage? = nil
    ) {
        if let avatarImage { viewModel.avatarImage = avatarImage }
        if let avatarStage { viewModel.avatarStage = avatarStage }

        if let existing = panel {
            reposition(existing, near: petFrame)
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let size = NSSize(width: Self.defaultWidth, height: Self.defaultHeight)
        // WHY-NOT: 待办窗需要键盘输入待办标题，严禁使用 NonActivatingPanel（canBecomeKey == false 无法打字）；
        // 统一锁定 .darkAqua 暗色磨砂 HUD 并关闭 isMovableByWindowBackground 避免输入选字被误判为拖窗。
        let newPanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.appearance = NSAppearance(named: .darkAqua)
        newPanel.minSize = NSSize(width: 364, height: 390)
        newPanel.maxSize = NSSize(width: 580, height: 700)
        newPanel.title = "今日待办 · 猫娘陪跑"
        newPanel.titleVisibility = .hidden
        newPanel.titlebarAppearsTransparent = true
        newPanel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        newPanel.standardWindowButton(.zoomButton)?.isHidden = true
        newPanel.isMovableByWindowBackground = false
        newPanel.level = .floating
        newPanel.isFloatingPanel = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.delegate = self

        let view = TodoHUDView(viewModel: viewModel, callbacks: callbacks)
        newPanel.contentView = NSHostingView(rootView: view)
        reposition(newPanel, near: petFrame)
        self.panel = newPanel
        NSApp.activate(ignoringOtherApps: true)
        newPanel.makeKeyAndOrderFront(nil)
    }

    func close() {
        viewModel.hoveredRowID = nil
        panel?.orderOut(nil)
    }

    func windowWillClose(_ notification: Notification) {
        viewModel.hoveredRowID = nil
    }

    private func reposition(_ target: NSPanel, near petFrame: NSRect) {
        let size = target.frame.size
        var x = petFrame.minX - size.width - 14.0
        var y = petFrame.midY - size.height * 0.5
        if let visible = (NSScreen.screens.first(where: { $0.frame.intersects(petFrame) }) ?? NSScreen.main)?.visibleFrame {
            if x < visible.minX + 12.0 {
                x = min(visible.maxX - size.width - 12.0, petFrame.maxX + 14.0)
            }
            y = max(visible.minY + 12.0, min(y, visible.maxY - size.height - 12.0))
        }
        target.setFrameOrigin(NSPoint(x: x, y: y))
    }
}
