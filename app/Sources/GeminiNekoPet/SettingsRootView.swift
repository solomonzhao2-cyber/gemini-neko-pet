import AppKit
import NekoCore
import SwiftUI

struct SettingsRootView: View {
    @Bindable var viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 0) {
            // 左侧 5 分栏原生 .sidebar 毛玻璃导航
            VStack(alignment: .leading, spacing: 4) {
                // 顶部预留给系统红黄绿交通灯（侧栏背景穿透至顶边）
                HStack(spacing: 10) {
                    NekoAvatarBadge(
                        image: viewModel.avatarImage,
                        stage: viewModel.snapshot.growth.effectiveStage,
                        size: 36,
                        cornerRadius: 10
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("双子猫娘")
                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)
                        Text("\(viewModel.snapshot.care.selectedTitle) · Lv.\(viewModel.snapshot.care.intimacyLevel)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 40)
                .padding(.bottom, 12)

                ForEach(SettingsTab.allCases) { tab in
                    let active = viewModel.selectedTab == tab
                    Button {
                        viewModel.selectedTab = tab
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 13, weight: active ? .semibold : .regular))
                                .frame(width: 18)
                                .foregroundStyle(
                                    active
                                        ? NekoTheme.accentBright(for: colorScheme)
                                        : NekoTheme.accent(for: colorScheme).opacity(0.82)
                                )
                            Text(tab.title)
                                .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? Color.primary : Color.primary.opacity(0.78))
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7.5)
                        .background(
                            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                .fill(active ? NekoTheme.accentSoftFill(for: colorScheme) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                .stroke(active ? NekoTheme.accentBorder(for: colorScheme) : Color.clear, lineWidth: 0.9)
                        )
                    }
                    .buttonStyle(NekoPressButtonStyle(scale: 0.985))
                    .accessibilityLabel("切换到\(tab.title)设置分栏")
                }

                Spacer()

                // 底部轻养成状态与真实亲密度进度条
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("✦ \(viewModel.snapshot.care.stardustCoins) 星尘币")
                            .font(.system(size: 11.5, weight: .bold, design: .rounded))
                            .foregroundStyle(NekoTheme.starlightGold(for: colorScheme))
                            .monospacedDigit()
                        Spacer()
                        Text(viewModel.snapshot.growth.effectiveStage.shortLabel)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.09))
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            NekoTheme.accent(for: colorScheme),
                                            Color(red: 0.78, green: 0.52, blue: 0.98),
                                            NekoTheme.starlightGold(for: colorScheme)
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(6, geo.size.width * NekoTheme.intimacyLevelProgress(for: viewModel.snapshot.care)))
                        }
                    }
                    .frame(height: 5)

                    Text(NekoTheme.intimacyProgressText(for: viewModel.snapshot.care))
                        .font(.system(size: 9.8))
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                        .fill(NekoTheme.cardFill(for: colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                        .stroke(NekoTheme.goldChipBorder(for: colorScheme), lineWidth: 0.9)
                )
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 14)
            .frame(width: 196)
            .background(
                NekoVisualEffectView(
                    material: .sidebar,
                    blendingMode: .behindWindow,
                    state: .followsWindowActiveState,
                    forcedDark: false,
                    isEmphasized: false
                )
            )
            .ignoresSafeArea(.container, edges: .top)

            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(width: 1)
                .ignoresSafeArea(.container, edges: .top)

            // 右侧分栏内容区（显式铺 windowBackgroundColor 避免透出亮底）
            VStack(spacing: 0) {
                HStack(alignment: .center) {
                    Text(viewModel.selectedTab.title)
                        .font(.system(size: 17.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                    Spacer()
                    HStack(spacing: 6) {
                        let isFallbackStatus = viewModel.renderStatus.contains("回退")
                            || viewModel.renderStatus.contains("未放")
                            || viewModel.renderStatus.contains("失败")
                        let dotColor = isFallbackStatus
                            ? Color(red: 0.98, green: 0.68, blue: 0.22)
                            : Color(red: 0.19, green: 0.82, blue: 0.35)
                        Circle()
                            .fill(dotColor)
                            .frame(width: 7, height: 7)
                            .shadow(color: dotColor.opacity(0.6), radius: 3)
                        Text(viewModel.renderStatus)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.85))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(NekoTheme.accentSoftFill(for: colorScheme)))
                    .overlay(Capsule().strokeBorder(NekoTheme.accentBorder(for: colorScheme), lineWidth: 0.8))
                    .accessibilityLabel("当前渲染状态：\(viewModel.renderStatus)")
                }
                .padding(.horizontal, 22)
                .padding(.top, 26)
                .padding(.bottom, 12)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch viewModel.selectedTab {
                        case .appearance:
                            AppearanceSettingsTab(viewModel: viewModel, callbacks: callbacks)
                        case .gameplay:
                            GameplaySettingsTab(viewModel: viewModel, callbacks: callbacks)
                        case .audio:
                            AudioSettingsTab(viewModel: viewModel, callbacks: callbacks)
                        case .companion:
                            CompanionSettingsTab(viewModel: viewModel, callbacks: callbacks)
                        case .diagnostics:
                            DiagnosticsSettingsTab(viewModel: viewModel, callbacks: callbacks)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 4)
                    .padding(.bottom, 22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Color(nsColor: .windowBackgroundColor))
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .ignoresSafeArea(.container, edges: .top)
        }
        .frame(minWidth: 680, maxWidth: .infinity, minHeight: 500, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea(.container, edges: .top)
    }
}
