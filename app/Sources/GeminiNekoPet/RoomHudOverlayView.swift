import NekoCore
import SwiftUI

struct RoomHudCallbacks {
    let onCycleSizePreset: () -> Void
    let onToggleReadingDodge: () -> Void
    let onRestoreInteraction: () -> Void
    let onDockToEdge: () -> Void
    let onToggleCloseUp: () -> Void
    let onCycleCamera: () -> Void
    let onCycleWeather: () -> Void
    let onToggleLamp: () -> Void
    let onGoToDesk: () -> Void
    let onSitSofa: () -> Void
    let onNapSofa: () -> Void
    let onToggleRoomScene: () -> Void
    let onSwitchToFloat: () -> Void
}

/// 治愈小房间底部极简悬停控制条（置于 PetInteractiveOverlayView 之上防吞点击；三档画幅自适应防挤爆截断）
struct RoomHudOverlayView: View {
    let viewModel: PetViewModel
    let callbacks: RoomHudCallbacks

    private var room: RoomSnapshot? { viewModel.roomSnapshot }

    var body: some View {
        let shouldShow = viewModel.displayMode == .cozyRoom
            && viewModel.renderMode == .vrm
            && viewModel.isRoomHudVisible

        GeometryReader { geo in
            let w = geo.size.width
            let isCompact = w <= 300.0
            let isLarge = w >= 480.0

            Group {
                if shouldShow && (viewModel.roomReadingDodgeEnabled || viewModel.interactionLocked) {
                    // 避让或锁定开着时只给一个醒目的恢复按钮，免得像“隐藏了就回不来”
                    RoomHudPillButton(
                        icon: "arrow.uturn.backward",
                        label: "恢复正常显示",
                        highlighted: true,
                        help: "关闭看书避让和位置锁定，恢复正常点击",
                        action: callbacks.onRestoreInteraction
                    )
                    .padding(6)
                    .background(
                        Capsule().fill(Color(red: 0.08, green: 0.07, blue: 0.16).opacity(0.88))
                    )
                    .padding(.bottom, 8)
                    .environment(\.colorScheme, .dark)
                    .transition(.opacity)
                } else if shouldShow {
                    HStack(spacing: isCompact ? 6 : (isLarge ? 4 : 2)) {
                        // 1. 窗口防遮挡核心三键：画幅切换 / 阅读防遮挡 / 贴边收纳
                        if isLarge {
                            RoomHudPillButton(
                                icon: sizeIcon(for: viewModel.roomWindowSizePreset),
                                label: viewModel.roomWindowSizePreset.shortLabel,
                                highlighted: false,
                                help: "切换客厅画幅（当前：\(viewModel.roomWindowSizePreset.displayName)，点击切换 迷你角窗 / 标准 / 大窗）",
                                action: callbacks.onCycleSizePreset
                            )
                        } else {
                            RoomHudIconButton(
                                icon: sizeIcon(for: viewModel.roomWindowSizePreset),
                                highlighted: viewModel.roomWindowSizePreset == .compact,
                                help: "切换客厅画幅（当前：\(viewModel.roomWindowSizePreset.displayName)，点击切换 迷你角窗 / 标准 / 大窗）",
                                action: callbacks.onCycleSizePreset
                            )
                        }

                        RoomHudIconButton(
                            icon: "book",
                            highlighted: false,
                            help: "看书避让：开启后鼠标靠近时窗口变淡不挡字；移到窗口底边可恢复",
                            action: callbacks.onToggleReadingDodge
                        )

                        RoomHudIconButton(
                            icon: "sidebar.right",
                            highlighted: false,
                            help: "贴边收纳成猫耳小耳签（0fps 零挡屏，点击耳签随时展开）",
                            action: callbacks.onDockToEdge
                        )

                        RoomHudIconButton(
                            icon: viewModel.isRoomCloseUp ? "minus.magnifyingglass" : "plus.magnifyingglass",
                            highlighted: viewModel.isRoomCloseUp,
                            help: viewModel.isRoomCloseUp ? "镜头拉回正常距离" : "看脸：镜头推近到半身（滚轮也能慢慢推拉）",
                            action: callbacks.onToggleCloseUp
                        )

                        if !isCompact {
                            hudDivider

                            // 2. 氛围控制：机位 / 天气 / 台灯
                            if isLarge {
                                RoomHudPillButton(
                                    icon: "video.fill",
                                    label: room?.cameraPreset.displayName ?? "柔跟中景",
                                    highlighted: false,
                                    help: "切换客厅导演机位（柔跟中景 / 全景小窝 / 书桌近景 / 沙发近景）",
                                    action: callbacks.onCycleCamera
                                )
                                RoomHudPillButton(
                                    icon: weatherIcon(for: room?.resolvedWeather ?? .night),
                                    label: room?.weather.displayName ?? "自动时段",
                                    highlighted: false,
                                    help: "切换窗外天气与时段氛围（自动 / 晴空 / 晚霞 / 星夜 / 雨夜）",
                                    action: callbacks.onCycleWeather
                                )
                            } else {
                                RoomHudIconButton(
                                    icon: "video.fill",
                                    highlighted: false,
                                    help: "切换客厅导演机位（当前：\(room?.cameraPreset.displayName ?? "柔跟中景")）",
                                    action: callbacks.onCycleCamera
                                )
                                RoomHudIconButton(
                                    icon: weatherIcon(for: room?.resolvedWeather ?? .night),
                                    highlighted: false,
                                    help: "切换窗外天气氛围（当前：\(room?.weather.displayName ?? "自动时段")）",
                                    action: callbacks.onCycleWeather
                                )
                            }

                            RoomHudIconButton(
                                icon: (room?.lampOn ?? true) ? "lamp.desk.fill" : "lamp.desk",
                                highlighted: room?.lampOn ?? true,
                                help: (room?.lampOn ?? true) ? "关闭书桌与落地暖光灯" : "打开书桌与落地暖光灯",
                                action: callbacks.onToggleLamp
                            )

                            // 换房间写明文字，光靠图标用户找不到
                            RoomHudPillButton(
                                icon: (room?.roomScene == .bedroom)
                                    ? "sofa.fill"
                                    : ((room?.bedroomUnlocked ?? false) ? "bed.double.fill" : "lock.fill"),
                                label: (room?.roomScene == .bedroom) ? "去客厅" : "去卧室",
                                highlighted: true,
                                help: (room?.roomScene == .bedroom)
                                    ? "回到客厅"
                                    : ((room?.bedroomUnlocked ?? false)
                                        ? "前往专属卧室（已解锁）"
                                        : "专属卧室（好感度 Lv.3 · 100 点解锁，点击查看当前进度）"),
                                action: callbacks.onToggleRoomScene
                            )

                            hudDivider

                            // 3. 室内生活指令
                            RoomHudIconButton(
                                icon: "laptopcomputer",
                                highlighted: room?.activity == .deskCoding || room?.activity == .deskThinking,
                                help: "唤猫娘去书桌陪你写代码",
                                action: callbacks.onGoToDesk
                            )
                            RoomHudIconButton(
                                icon: "sofa.fill",
                                highlighted: room?.activity == .sofaSit,
                                help: "唤猫娘去布艺沙发坐下休息",
                                action: callbacks.onSitSofa
                            )
                            RoomHudIconButton(
                                icon: "moon.zzz.fill",
                                highlighted: room?.activity == .sofaNap,
                                help: "让猫娘靠在沙发上打个盹",
                                action: callbacks.onNapSofa
                            )
                            // 伸懒腰只放右键面板：底栏再多一个按钮，最右边的「回桌面」会被挤出窗口
                        }

                        if !isCompact {
                            Spacer(minLength: 2)
                        }

                        RoomHudIconButton(
                            icon: "rectangle.on.rectangle.slash",
                            highlighted: false,
                            help: "一键切回经典透明桌面桌宠模式",
                            action: callbacks.onSwitchToFloat
                        )
                    }
                    .padding(.horizontal, isCompact ? 10 : 8)
                    .padding(.vertical, 5)
                    .background(
                        ZStack {
                            NekoVisualEffectView(material: .hudWindow, blendingMode: .behindWindow, forcedDark: true)
                            Color(red: 0.08, green: 0.07, blue: 0.16).opacity(0.60)
                        }
                        .clipShape(Capsule())
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
                    )
                    .shadow(color: .black.opacity(0.32), radius: 8, y: 2)
                    .padding(.horizontal, isCompact ? 8 : 10)
                    .padding(.bottom, isCompact ? 6 : 8)
                    .environment(\.colorScheme, .dark)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .animation(.easeInOut(duration: 0.18), value: shouldShow)
        }
    }

    private var hudDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.16))
            .frame(width: 1, height: 14)
            .padding(.horizontal, 1)
    }

    private func sizeIcon(for preset: RoomWindowSizePreset) -> String {
        switch preset {
        case .compact: return "arrow.up.left.and.arrow.down.right"
        case .standard: return "rectangle.expand.vertical"
        case .large: return "arrow.down.right.and.arrow.up.left"
        }
    }

    private func weatherIcon(for weather: RoomWeatherMode) -> String {
        switch weather {
        case .day: return "sun.max.fill"
        case .sunset: return "sunset.fill"
        case .night, .auto: return "moon.stars.fill"
        case .rainyNight: return "cloud.rain.fill"
        }
    }
}

private struct RoomHudPillButton: View {
    let icon: String
    let label: String
    let highlighted: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(label)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(highlighted ? NekoTheme.overlayGold : .white.opacity(0.90))
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(highlighted ? Color(red: 0.56, green: 0.40, blue: 0.98).opacity(0.36) : Color.white.opacity(0.08))
            )
        }
        .buttonStyle(NekoPressButtonStyle())
        .help(help)
    }
}

private struct RoomHudIconButton: View {
    let icon: String
    let highlighted: Bool
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(highlighted ? NekoTheme.overlayGold : .white.opacity(0.86))
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(highlighted ? Color(red: 0.56, green: 0.40, blue: 0.98).opacity(0.38) : Color.white.opacity(0.07))
                )
        }
        .buttonStyle(NekoPressButtonStyle())
        .help(help)
    }
}
