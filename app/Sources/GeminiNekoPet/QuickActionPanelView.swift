import NekoCore
import SwiftUI

/// 右键面板内容：第一层放每天用的，其余放「更多」。
/// 约定：从「更多」里开启的东西（坐具、玩具、番茄钟），第一层必须能直接收起，不让用户再翻进去找。
struct QuickActionPanelView: View {
    let viewModel: QuickActionViewModel
    let callbacks: QuickActionCallbacks
    let onTurnPage: (QuickActionPage) -> Void

    private var canAffordDriedFish: Bool {
        viewModel.snapshot.care.stardustCoins >= PetSnack.driedFish.coinCost
    }

    private var isResting: Bool {
        viewModel.activeAerialSeat != .none || viewModel.isLoungingOnSofa || viewModel.isNappingOnSofa
    }

    private var pomodoroTitle: String {
        switch viewModel.snapshot.pomodoro.phase {
        case .idle: return "番茄钟"
        case .paused: return "继续番茄"
        case .focusing, .shortBreak: return "暂停番茄"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch viewModel.page {
            case .main: mainPage
            case .more: morePage
            case .alerts: alertsPage
            }
        }
        .padding(13)
        .frame(width: 288)
        .background(
            ZStack {
                NekoVisualEffectView(material: .hudWindow, blendingMode: .behindWindow, forcedDark: true)
                LinearGradient(
                    colors: [NekoTheme.overlayPopoverTop, NekoTheme.overlayPopoverBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [NekoTheme.overlayTopHighlight, NekoTheme.overlayBorder],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.0
                )
        )
        .shadow(color: .black.opacity(0.40), radius: 14, y: 6)
        .padding(8)
        .environment(\.colorScheme, .dark)
    }

    // MARK: 第一层

    @ViewBuilder private var mainPage: some View {
        HStack(spacing: 4) {
            Image(systemName: "heart.fill")
                .font(.system(size: 9.5))
                .foregroundStyle(Color(red: 0.96, green: 0.56, blue: 0.78))
            Text("Lv.\(viewModel.snapshot.care.intimacyLevel) \(viewModel.snapshot.care.selectedTitle)")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.88))
                .lineLimit(1)
        }
        .padding(.horizontal, 2)

        if !viewModel.snapshot.conversations.isEmpty {
            ConversationListView(
                conversations: viewModel.snapshot.conversations,
                hoveredID: viewModel.hoveredTileID,
                onHoverChanged: updateHover,
                onOpen: callbacks.onOpenConversation,
                onAcknowledgeAll: callbacks.onAcknowledgeAll
            )
        }

        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            tile("chat", "bubble.left.and.bubble.right.fill", "聊一句", "随便说说", action: callbacks.onOpenQuickChat)
            if viewModel.animatesChibi {
                tile("visit_room", "sofa.fill", "去客厅", "看 3D 的她") { callbacks.onGoToPlace(.livingRoom) }
            } else if isLite {
                tile("lite", "cube.transparent", "退出简洁", "变回会动的她", action: callbacks.onToggleLiteMode)
            } else {
                playTiles
            }
        }

        if viewModel.snapshot.pomodoro.isActive {
            pill("pomo", "timer", "\(pomodoroTitle) · \(viewModel.snapshot.pomodoro.badgeText ?? "")",
                 highlighted: true, help: "结束番茄钟在菜单栏小猫里", action: callbacks.onTogglePomodoro)
        }

        divider

        // 她在哪：客厅 / 卧室 / 桌面，点哪个就去哪个，当前位置高亮
        let inRoom = (viewModel.displayMode == .cozyRoom && viewModel.renderMode == .vrm)
        let bedroomUnlocked = PetRoomDirector.isBedroomUnlocked(intimacy: viewModel.snapshot.care.intimacy)
        HStack(spacing: 6) {
            pill("place_living", "sofa.fill", "客厅", highlighted: inRoom && viewModel.roomScene == .livingRoom,
                 help: "带她去客厅") { callbacks.onGoToPlace(.livingRoom) }
            pill("place_bedroom", bedroomUnlocked ? "bed.double.fill" : "lock.fill", "卧室",
                 highlighted: inRoom && viewModel.roomScene == .bedroom,
                 help: bedroomUnlocked ? "带她去卧室" : "好感度满 \(PetRoomDirector.bedroomUnlockIntimacy) 点解锁") { callbacks.onGoToPlace(.bedroom) }
            pill("place_desktop", "macwindow", "桌面", highlighted: !inRoom,
                 help: "回到桌面，变回透明桌宠") { callbacks.onGoToPlace(nil) }
        }

        HStack(spacing: 6) {
            pill("more", "square.grid.2x2.fill", "更多", help: "玩具零食、换姿势、番茄钟和待办") { onTurnPage(.more) }
            pill("alerts", "bell.fill", "提醒记录", highlighted: viewModel.snapshot.hasUnreadAlert,
                 help: "看最近的提醒") { onTurnPage(.alerts) }
            pill("settings", "gearshape.fill", "设置", help: "打开偏好设置", action: callbacks.onOpenSettings)
        }
    }

    /// Q 版动画也按简洁模式收起玩具和换姿势
    private var isLite: Bool { viewModel.renderMode == .lite }
    private var isLiteChosen: Bool { isLite && !viewModel.animatesChibi }

    @ViewBuilder private var playTiles: some View {
        if viewModel.activeToyMode == .none {
            tile("toy", "wand.and.stars", "逗猫棒", "追光互动", action: callbacks.onToggleLaserToy)
        } else {
            tile("toy", "wand.and.stars", "收起玩具", "正在玩", highlighted: true,
                 action: viewModel.activeToyMode == .yarnBall ? callbacks.onToggleYarnToy : callbacks.onToggleLaserToy)
        }
        tile("rest", isResting ? "figure.stand" : "sofa.fill", isResting ? "起来" : "休息一下",
             isResting ? "正在休息" : "坐沙发上歇会儿", highlighted: isResting, action: toggleRest)
        if viewModel.renderMode == .vrm {
            tile("close_up", viewModel.isCloseUp ? "minus.magnifyingglass" : "plus.magnifyingglass",
                 viewModel.isCloseUp ? "看全身" : "看脸", viewModel.isCloseUp ? "镜头拉回去" : "凑近看表情",
                 highlighted: viewModel.isCloseUp, action: callbacks.onToggleCloseUp)
        } else {
            tile("stretch_main", "sparkles", "伸懒腰", "活动一下", action: callbacks.onTriggerStretch)
        }
    }

    // MARK: 第二层「更多」

    @ViewBuilder private var morePage: some View {
        HStack {
            backButton
            Spacer()
            Text("✦ \(viewModel.snapshot.care.stardustCoins) 星尘币")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(NekoTheme.overlayGold)
        }
        .padding(.horizontal, 2)

        if isLite {
            section("零食") { feedPill }
        } else {
            playSections
        }

        section("小工具") {
            pill("pomo", viewModel.snapshot.pomodoro.phase == .paused ? "play.fill" : (viewModel.snapshot.pomodoro.isActive ? "pause.fill" : "timer"),
                 pomodoroTitle, highlighted: viewModel.snapshot.pomodoro.isActive,
                 help: viewModel.snapshot.pomodoro.badgeText ?? "专注 \(viewModel.pomodoroFocusMinutes) 分钟",
                 action: callbacks.onTogglePomodoro)
            pill("todo", "checklist", viewModel.pendingTodoCount > 0 ? "待办 \(viewModel.pendingTodoCount)" : "待办",
                 help: "打开今日待办清单", action: callbacks.onOpenTodo)
            pill("lite_more", "leaf.fill", isLiteChosen ? "退出简洁" : "简洁模式", highlighted: isLiteChosen,
                 help: isLiteChosen ? "变回会动的她" : "只留一张小图管提醒，最省电", action: callbacks.onToggleLiteMode)
        }
    }

    private var feedPill: some View {
        pill("feed", "fish.fill", "小鱼干", help: canAffordDriedFish ? "花 10 星尘币喂一条" : "星尘币不足",
             action: callbacks.onFeedDefaultSnack)
            .opacity(canAffordDriedFish ? 1.0 : 0.5)
    }

    @ViewBuilder private var playSections: some View {
        section("玩具和零食") {
            pill("laser", "wand.and.stars", viewModel.activeToyMode == .laserPointer ? "收起" : "逗猫棒",
                 highlighted: viewModel.activeToyMode == .laserPointer, help: "追光互动", action: callbacks.onToggleLaserToy)
            pill("yarn", "tennisball.fill", viewModel.activeToyMode == .yarnBall ? "收起" : "毛线球",
                 highlighted: viewModel.activeToyMode == .yarnBall, help: "弹跳抛接", action: callbacks.onToggleYarnToy)
            feedPill
        }

        section("换个姿势") {
            pill("sofa_sit", "sofa.fill", viewModel.isLoungingOnSofa ? "起来" : "沙发",
                 highlighted: viewModel.isLoungingOnSofa && !viewModel.isNappingOnSofa, help: "坐在小沙发上晃腿",
                 action: callbacks.onToggleSofaSit)
            pill("sofa_nap", "moon.zzz.fill", viewModel.isNappingOnSofa ? "叫醒" : "打盹",
                 highlighted: viewModel.isNappingOnSofa, help: "窝在沙发里打盹", action: callbacks.onToggleSofaNap)
            pill("stretch", "sparkles", "懒腰", help: "伸个大懒腰", action: callbacks.onTriggerStretch)
            seatPill(.crescentMoon, "moon.stars.fill", "弦月", "坐在发光的月亮上")
            seatPill(.starSwing, "sparkle", "秋千", "坐在星月秋千上轻荡")
        }
    }

    // MARK: 提醒记录

    @ViewBuilder private var alertsPage: some View {
        HStack {
            backButton
            Spacer()
            Text("提醒记录")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.75))
        }
        .padding(.horizontal, 2)

        AlertListView(
            alerts: viewModel.snapshot.recentAlerts,
            freshIDs: viewModel.freshAlertIDs,
            hoveredID: viewModel.hoveredTileID,
            onHoverChanged: updateHover,
            onOpen: callbacks.onOpenAlert
        )
    }

    // MARK: 组件

    private var backButton: some View {
        Button { onTurnPage(.main) } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.system(size: 10.5, weight: .bold))
                Text("返回").font(.system(size: 12, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(.white.opacity(0.92))
            .padding(.vertical, 3)
            .padding(.trailing, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(NekoPressButtonStyle())
    }

    private func toggleRest() {
        if viewModel.activeAerialSeat != .none {
            callbacks.onToggleAerialSeat(viewModel.activeAerialSeat)
        } else if viewModel.isNappingOnSofa && !viewModel.isLoungingOnSofa {
            callbacks.onToggleSofaNap()
        } else {
            callbacks.onToggleSofaSit()
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.09))
            .frame(height: 1)
            .padding(.top, 1)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.60))
                .padding(.horizontal, 2)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6, content: content)
        }
    }

    private func seatPill(_ kind: PetAerialSeatKind, _ icon: String, _ title: String, _ help: String) -> some View {
        let active = viewModel.activeAerialSeat == kind
        return pill("aerial_\(title)", icon, active ? "下来" : title, highlighted: active, help: help) {
            callbacks.onToggleAerialSeat(kind)
        }
    }

    private func tile(
        _ id: String, _ icon: String, _ title: String, _ subtitle: String, highlighted: Bool = false, action: @escaping () -> Void
    ) -> some View {
        QuickActionTile(
            id: id, systemImage: icon, title: title, subtitle: subtitle, highlighted: highlighted,
            hoveredID: viewModel.hoveredTileID, onHoverChanged: { updateHover(id, $0) }, action: action
        )
    }

    private func pill(
        _ id: String, _ icon: String, _ title: String, highlighted: Bool = false, help: String, action: @escaping () -> Void
    ) -> some View {
        QuickActionFooterPill(
            id: id, systemImage: icon, title: title, highlighted: highlighted, helpText: help,
            hoveredID: viewModel.hoveredTileID, onHoverChanged: { updateHover(id, $0) }, action: action
        )
    }

    private func updateHover(_ id: String, _ isHovering: Bool) {
        if isHovering {
            viewModel.hoveredTileID = id
        } else if viewModel.hoveredTileID == id {
            viewModel.hoveredTileID = nil
        }
    }
}

private struct QuickActionTile: View {
    let id: String
    let systemImage: String
    let title: String
    let subtitle: String
    let highlighted: Bool
    var dimmed: Bool = false
    let hoveredID: String?
    let onHoverChanged: (Bool) -> Void
    let action: () -> Void

    private var isHovered: Bool { hoveredID == id }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(
                        dimmed
                            ? Color.white.opacity(0.38)
                            : (highlighted
                                ? NekoTheme.overlayGold
                                : Color(red: 0.86, green: 0.83, blue: 1.0).opacity(isHovered ? 1.0 : 0.85))
                    )
                    .frame(width: 20, alignment: .center)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(dimmed ? .white.opacity(0.55) : .white)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 9.8))
                        .foregroundStyle(dimmed ? Color.orange.opacity(0.78) : .white.opacity(highlighted ? 0.82 : 0.60))
                        .lineLimit(1)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(tileBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(
                        highlighted
                            ? NekoTheme.overlayBorderStrong
                            : (isHovered ? Color.white.opacity(0.22) : NekoTheme.overlayTileBorder),
                        lineWidth: 0.9
                    )
            )
            .opacity(dimmed ? 0.72 : 1.0)
        }
        .buttonStyle(NekoPressButtonStyle())
        .onHover(perform: onHoverChanged)
        .accessibilityLabel("\(title)，\(subtitle)")
    }

    private var tileBackground: AnyShapeStyle {
        if highlighted {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [
                        Color(red: 0.54, green: 0.36, blue: 0.96).opacity(0.36),
                        Color(red: 0.92, green: 0.30, blue: 0.62).opacity(0.20)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
        return AnyShapeStyle(isHovered ? NekoTheme.overlayTileHoverFill : NekoTheme.overlayTileFill)
    }
}

private struct QuickActionFooterPill: View {
    let id: String
    let systemImage: String
    let title: String
    var highlighted: Bool = false
    var helpText: String = ""
    let hoveredID: String?
    let onHoverChanged: (Bool) -> Void
    let action: () -> Void

    private var isHovered: Bool { hoveredID == id }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(highlighted ? NekoTheme.overlayGold : Color(red: 0.86, green: 0.83, blue: 1.0).opacity(0.88))
                Text(title)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(highlighted
                        ? Color(red: 0.54, green: 0.36, blue: 0.96).opacity(0.32)
                        : (isHovered ? NekoTheme.overlayTileHoverFill : NekoTheme.overlayTileFill))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(highlighted ? NekoTheme.overlayBorderStrong : (isHovered ? Color.white.opacity(0.20) : NekoTheme.overlayTileBorder), lineWidth: 0.8)
            )
        }
        .buttonStyle(NekoPressButtonStyle())
        .onHover(perform: onHoverChanged)
        .help(helpText)
        .accessibilityLabel(title)
    }
}
