import AppKit
import NekoCore
import Observation
import SwiftUI

/// 贴边收纳猫耳耳签只读观测模型（严禁使用 @State 宏，兼容纯 CLT 构建）
@MainActor
@Observable
final class RoomEdgeDockViewModel {
    var side: RoomEdgeDockSide = .right
    var mood: PetMood = .idle
    var unreadCount: Int = 0
    var isWorking: Bool = false
}

/// 贴边收纳极轻量猫耳耳签视图（28×76pt，仅在收纳态替代主窗，WebGL 真 0fps 零能耗）
struct RoomEdgeDockTabView: View {
    let viewModel: RoomEdgeDockViewModel
    let onExpand: () -> Void

    private var accentColor: Color {
        switch viewModel.mood {
        case .idle:
            return Color(red: 0.62, green: 0.56, blue: 1.0)
        case .thinking:
            return Color(red: 0.36, green: 0.76, blue: 1.0)
        case .coding:
            return Color(red: 0.25, green: 0.88, blue: 0.82)
        case .celebrating:
            return Color(red: 1.0, green: 0.76, blue: 0.30)
        case .apologizing:
            return Color(red: 0.98, green: 0.36, blue: 0.48)
        }
    }

    var body: some View {
        let isLeft = viewModel.side == .left
        Button(action: onExpand) {
            ZStack {
                UnevenRoundedRectangle(
                    topLeadingRadius: isLeft ? 0 : 14,
                    bottomLeadingRadius: isLeft ? 0 : 14,
                    bottomTrailingRadius: isLeft ? 14 : 0,
                    topTrailingRadius: isLeft ? 14 : 0,
                    style: .continuous
                )
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.14, green: 0.13, blue: 0.26).opacity(0.92),
                            Color(red: 0.22, green: 0.18, blue: 0.36).opacity(0.92)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: isLeft ? 0 : 14,
                        bottomLeadingRadius: isLeft ? 0 : 14,
                        bottomTrailingRadius: isLeft ? 14 : 0,
                        topTrailingRadius: isLeft ? 14 : 0,
                        style: .continuous
                    )
                    .strokeBorder(
                        viewModel.unreadCount > 0
                            ? Color(red: 1.0, green: 0.50, blue: 0.68).opacity(0.85)
                            : Color.white.opacity(0.24),
                        lineWidth: 1.0
                    )
                )

                VStack(spacing: 6) {
                    Image(systemName: "cat.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(red: 0.94, green: 0.88, blue: 1.0))

                    Circle()
                        .fill(accentColor)
                        .frame(width: 7, height: 7)
                        .shadow(color: accentColor.opacity(0.9), radius: 3)

                    if viewModel.unreadCount > 0 {
                        Text(viewModel.unreadCount > 9 ? "9+" : "\(viewModel.unreadCount)")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color(red: 0.96, green: 0.28, blue: 0.45)))
                    } else {
                        Image(systemName: isLeft ? "chevron.right" : "chevron.left")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white.opacity(0.62))
                    }
                }
                .padding(.vertical, 6)
            }
            .frame(width: 28, height: 76)
        }
        .buttonStyle(.plain)
        .help("点击展开猫娘星辰客厅")
        .accessibilityLabel("展开猫娘星辰客厅")
    }
}

/// 独立贴边耳签 Panel 控制器（由 PetWindowController 统一编排显隐，绝不绕过全屏/老板键状态机）
@MainActor
final class RoomEdgeDockController {
    static let tabSize = NSSize(width: 28, height: 76)

    private let panel: NonActivatingPanel
    private let viewModel = RoomEdgeDockViewModel()
    private var anchorYRatio: CGFloat = 0.26
    private var preferredScreenIndex: Int = 0
    private var isVisible = false
    var onRequestExpand: (() -> Void)?

    var side: RoomEdgeDockSide { viewModel.side }
    var currentFrame: NSRect { panel.frame }

    init() {
        self.panel = NonActivatingPanel(contentRect: NSRect(origin: .zero, size: Self.tabSize))
        self.panel.hasShadow = true
        self.panel.ignoresMouseEvents = false

        let hosting = NSHostingView(
            rootView: RoomEdgeDockTabView(viewModel: viewModel) { [weak self] in
                self?.onRequestExpand?()
            }
        )
        hosting.frame = NSRect(origin: .zero, size: Self.tabSize)
        hosting.autoresizingMask = [.width, .height]
        self.panel.contentView = hosting
    }

    func setAllowFullscreenOverlay(_ allow: Bool) {
        panel.setAllowFullscreenOverlay(allow)
    }

    func updateStatus(mood: PetMood, unreadCount: Int) {
        viewModel.mood = mood
        viewModel.unreadCount = unreadCount
        viewModel.isWorking = (mood == .thinking || mood == .coding)
    }

    func configureDock(side: RoomEdgeDockSide, anchorMidY: CGFloat, screen: NSScreen?) {
        viewModel.side = side
        let targetScreen = screen ?? NSScreen.screens.first
        if let targetScreen, let idx = NSScreen.screens.firstIndex(of: targetScreen) {
            preferredScreenIndex = idx
        } else {
            preferredScreenIndex = 0
        }
        if let visible = targetScreen?.visibleFrame, visible.height > 1 {
            let ratio = (anchorMidY - visible.minY) / visible.height
            anchorYRatio = max(0.08, min(0.92, ratio))
        }
        repositionOnAvailableScreen()
    }

    func setVisible(_ visible: Bool) {
        isVisible = visible
        if visible {
            repositionOnAvailableScreen()
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
    }

    /// 响应显示器拓扑变化（拔掉外接屏/分辨率变化），确保耳签永远停靠在有效屏幕边缘不丢宠
    func repositionOnAvailableScreen() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        let targetScreen: NSScreen
        if preferredScreenIndex >= 0 && preferredScreenIndex < screens.count {
            targetScreen = screens[preferredScreenIndex]
        } else {
            targetScreen = screens[0]
            preferredScreenIndex = 0
        }
        let visible = targetScreen.visibleFrame
        let x: CGFloat = (viewModel.side == .left)
            ? visible.minX
            : (visible.maxX - Self.tabSize.width)
        let rawY = visible.minY + visible.height * anchorYRatio - Self.tabSize.height * 0.5
        let clampedY = max(visible.minY + 12.0, min(rawY, visible.maxY - Self.tabSize.height - 12.0))
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: clampedY.rounded()))
    }

    /// 展开主窗时紧贴耳签同侧与纵坐标锚定弹出，杜绝飞去其他位置
    func expandedOrigin(for panelSize: NSSize, edgeMargin: CGFloat) -> NSPoint {
        let screens = NSScreen.screens
        let targetScreen: NSScreen? = (preferredScreenIndex >= 0 && preferredScreenIndex < screens.count)
            ? screens[preferredScreenIndex]
            : screens.first
        let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let x: CGFloat = (viewModel.side == .left)
            ? (visible.minX + edgeMargin)
            : max(visible.minX + edgeMargin, visible.maxX - panelSize.width - edgeMargin)
        let rawY = panel.frame.midY - panelSize.height * 0.5
        let clampedY = max(
            visible.minY + edgeMargin,
            min(rawY, max(visible.minY + edgeMargin, visible.maxY - panelSize.height - edgeMargin))
        )
        return NSPoint(x: x.rounded(), y: clampedY.rounded())
    }
}
