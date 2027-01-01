import NekoCore
import SwiftUI

/// 右键面板内容：第一层放每天用的，其余放「更多」。
/// 约定：从「更多」里开启的东西（坐具、玩具），第一层必须能直接收起，不让用户再翻进去找。
struct QuickActionPanelView: View {
    let viewModel: QuickActionViewModel
    let callbacks: QuickActionCallbacks
    let onTurnPage: (QuickActionPage) -> Void

    private var isResting: Bool {
        viewModel.isLoungingOnSofa || viewModel.isNappingOnSofa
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
            if is2D {
                toyTile
                seatTile(.crescentMoon, "moon.stars.fill", "坐月亮", "眯一会儿")
                seatTile(.starSwing, "sparkle", "荡秋千", "轻轻晃")
            } else {
                if effectiveVRM {
                    tile("close_up", viewModel.isCloseUp ? "minus.magnifyingglass" : "plus.magnifyingglass",
                         viewModel.isCloseUp ? "看全身" : "看脸", viewModel.isCloseUp ? "镜头拉回去" : "凑近看表情",
                         highlighted: viewModel.isCloseUp, action: callbacks.onToggleCloseUp)
                }
                if inRoom {
                    tile("rest", isResting ? "figure.stand" : "sofa.fill", isResting ? "起来" : "休息一下",
                         isResting ? "正在休息" : "坐下歇会儿", highlighted: isResting, action: toggleRest)
                }
                tile("to_chibi", "sparkles", "换动画版", "能玩玩具") { callbacks.onSelectMode(.sprite) }
                if !inRoom {
                    tile("to_lite", "leaf.fill", "简洁模式", "安静又省电") { callbacks.onSelectMode(.lite) }
                }
            }
        }

        let treat = viewModel.personaVoice.treatDescriptor
        let treatBlocked = viewModel.snapshot.hasUrgentInterruption
        let supportsTreatCountHighlight = viewModel.personaVoice == .whale || viewModel.personaVoice == .neko
        // 猫娘仅 2D 动画版有抱大鱼干剧场（简洁模式静态图无鱼干），大肥鱼简洁模式静态图自带顶锅
        let treatShows2DSubtitle = (viewModel.personaVoice == .neko) ? viewModel.animatesChibi : !effectiveVRM
        tile(
            "character_treat",
            treat.systemImage,
            treat.title,
            treatBlocked
                ? "先处理待办提醒"
                : treat.subtitle(
                    is2D: treatShows2DSubtitle,
                    dailyCount: viewModel.dailyTreatCount,
                    persona: viewModel.personaVoice
                ),
            highlighted: !treatBlocked && supportsTreatCountHighlight && viewModel.dailyTreatCount > 0,
            isDisabled: treatBlocked,
            action: callbacks.onTriggerCharacterTreat
        )

        divider

        // 她在哪：客厅 / 卧室 / 桌面，点哪个就去哪个，当前位置高亮
        HStack(spacing: 6) {
            pill("place_living", "sofa.fill", "客厅", highlighted: inRoom && viewModel.roomScene == .livingRoom,
                 help: "带她去客厅") { callbacks.onGoToPlace(.livingRoom) }
            pill("place_bedroom", "bed.double.fill", "卧室",
                 highlighted: inRoom && viewModel.roomScene == .bedroom,
                 help: "带她去卧室") { callbacks.onGoToPlace(.bedroom) }
            pill("place_desktop", "macwindow", "桌面", highlighted: !inRoom,
                 help: "回到桌面，变回透明桌宠") { callbacks.onGoToPlace(nil) }
        }

        HStack(spacing: 6) {
            if is2D {
                pill("more", "square.grid.2x2.fill", "更多", help: "玩具和换样子") { onTurnPage(.more) }
            } else if inRoom {
                pill("to_lite_pill", "leaf.fill", "简洁模式", help: "切到平面简洁模式，最省电") { callbacks.onSelectMode(.lite) }
            }
            pill("alerts", "bell.fill", "提醒记录", highlighted: viewModel.snapshot.hasUnreadAlert,
                 help: "看最近的提醒") { onTurnPage(.alerts) }
            pill("settings", "gearshape.fill", "设置", help: "打开设置", action: callbacks.onOpenSettings)
        }
    }

    /// 动画版和简洁模式：能玩玩具、坐月亮；3D 只当摆件
    private var is2D: Bool { viewModel.renderMode == .lite }
    private var effectiveVRM: Bool { viewModel.renderMode == .vrm && !viewModel.isVRMFailedFallback }
    private var inRoom: Bool { viewModel.displayMode == .cozyRoom && effectiveVRM }

    @ViewBuilder private var toyTile: some View {
        if viewModel.activeToyMode == .none {
            tile("toy", "wand.and.stars", "逗猫棒", "跟着鼠标跑", action: callbacks.onToggleLaserToy)
        } else {
            tile("toy", "wand.and.stars", "收起玩具", "正在玩", highlighted: true,
                 action: viewModel.activeToyMode == .yarnBall ? callbacks.onToggleYarnToy : callbacks.onToggleLaserToy)
        }
    }

    // MARK: 第二层「更多」

    @ViewBuilder private var morePage: some View {
        HStack {
            backButton
            Spacer()
        }
        .padding(.horizontal, 2)

        section("小玩具") {
            pill("laser", "wand.and.stars", viewModel.activeToyMode == .laserPointer ? "收起" : "逗猫棒",
                 highlighted: viewModel.activeToyMode == .laserPointer, help: "跟着鼠标跑", action: callbacks.onToggleLaserToy)
            pill("yarn", "tennisball.fill", viewModel.activeToyMode == .yarnBall ? "收起" : "毛线球",
                 highlighted: viewModel.activeToyMode == .yarnBall, help: "可以抓起来扔", action: callbacks.onToggleYarnToy)
        }

        section("换个样子") {
            modePill(.sprite, "sparkles", "动画版", selected: viewModel.animatesChibi)
            modePill(.lite, "leaf.fill", "简洁", selected: !viewModel.animatesChibi)
            modePill(.vrm, "cube.transparent", "3D", selected: false)
        }
    }

    private func modePill(_ mode: RenderMode, _ icon: String, _ title: String, selected: Bool) -> some View {
        pill("mode_\(mode.rawValue)", icon, title, highlighted: selected, help: "换成\(title)") {
            if !selected { callbacks.onSelectMode(mode) }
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
        if viewModel.isNappingOnSofa && !viewModel.isLoungingOnSofa {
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

    private func seatTile(_ kind: PetAerialSeatKind, _ icon: String, _ title: String, _ subtitle: String) -> some View {
        let active = viewModel.activeAerialSeat == kind
        return tile("seat_\(kind.rawValue)", icon, active ? "下来" : title, active ? "正在坐着" : subtitle, highlighted: active) {
            callbacks.onToggleAerialSeat(kind)
        }
    }

    private func tile(
        _ id: String, _ icon: String, _ title: String, _ subtitle: String, highlighted: Bool = false, isDisabled: Bool = false, action: @escaping () -> Void
    ) -> some View {
        QuickActionTile(
            id: id, systemImage: icon, title: title, subtitle: subtitle, highlighted: highlighted, isDisabled: isDisabled,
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
    var isDisabled: Bool = false
    let hoveredID: String?
    let onHoverChanged: (Bool) -> Void
    let action: () -> Void

    private var effectiveHighlighted: Bool { !isDisabled && highlighted }
    private var isHovered: Bool { !isDisabled && hoveredID == id }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(
                        effectiveHighlighted
                            ? NekoTheme.overlayGold
                            : Color(red: 0.86, green: 0.83, blue: 1.0).opacity(isHovered ? 1.0 : 0.85)
                    )
                    .frame(width: 20, alignment: .center)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 9.8))
                        .foregroundStyle(.white.opacity(effectiveHighlighted ? 0.82 : 0.60))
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
                        effectiveHighlighted
                            ? NekoTheme.overlayBorderStrong
                            : (isHovered ? Color.white.opacity(0.22) : NekoTheme.overlayTileBorder),
                        lineWidth: 0.9
                    )
            )
        }
        .buttonStyle(NekoPressButtonStyle())
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.55 : 1.0)
        .onHover { hovering in
            onHoverChanged(!isDisabled && hovering)
        }
        .accessibilityLabel("\(title)，\(subtitle)")
    }

    private var tileBackground: AnyShapeStyle {
        if effectiveHighlighted {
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
