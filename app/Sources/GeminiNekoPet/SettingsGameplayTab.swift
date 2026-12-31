import AppKit
import NekoCore
import SwiftUI

struct GameplaySettingsTab: View {
    let viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    @Environment(\.colorScheme) private var colorScheme

    private var effectiveVRM: Bool { viewModel.config.renderMode == .vrm && !viewModel.isVRMFailedFallback }
    private var isDesktop3D: Bool { viewModel.config.displayMode == .desktopFloat && effectiveVRM }

    private var displayModeSubtitle: String {
        if effectiveVRM {
            return "「星辰小房间」自带暖光书桌、沙发与昼夜飘窗，零窗口穿帮；也可随时切回经典透明桌宠"
        }
        if viewModel.isVRMFailedFallback {
            return "仅 3D 模式下可用；当前缺少 3D 模型已自动退回 2D，放好模型切回 3D 后会自动恢复你选的形态"
        }
        return "仅 3D 模式下可用；当前为 2D 形态，切回 3D 后会自动恢复你选的形态"
    }

    var body: some View {
        SettingsSectionCard(title: "桌面展示形态与小房间") {
            NekoFormRow(
                title: "桌宠展示模式",
                subtitle: displayModeSubtitle
            ) {
                Picker("", selection: Binding(
                    get: { effectiveVRM ? viewModel.config.displayMode : .desktopFloat },
                    set: { callbacks.onSelectDisplayMode($0) }
                )) {
                    ForEach(PetDisplayMode.allCases, id: \.self) { mode in
                        Text(mode.shortLabel).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 176)
                .disabled(!effectiveVRM)
                .opacity(effectiveVRM ? 1.0 : 0.55)
            }

            if effectiveVRM {
                NekoFormDivider()

                NekoFormRow(
                    title: "空闲时自己找事做",
                    subtitle: "空闲时自动在房间里走动歇息，或在桌面伸懒腰、散步、坐窗沿；AI 开始工作时立刻礼让归位"
                ) {
                    Toggle("", isOn: Binding(
                        get: { viewModel.config.locomotionFeel.autonomyEnabled },
                        set: { enabled in
                            var next = viewModel.config.locomotionFeel
                            next.autonomyEnabled = enabled
                            callbacks.onUpdateLocomotionFeel(next)
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
        }

        if isDesktop3D {
            SettingsSectionCard(title: "3D 桌面走动与坐窗沿") {
                NekoFormRow(title: "自动桌面巡逻散步", subtitle: "空闲时沿桌面底部轻缓散步，不影响点击穿透") {
                    Toggle("", isOn: Binding(
                        get: { viewModel.config.wanderEnabled },
                        set: { _ in callbacks.onToggleWander() }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                NekoFormDivider()

                NekoFormRow(title: "拖拽吸附活跃窗口顶边坐下", subtitle: "切 Space 自动冻结防摔，多屏坐标自动换算") {
                    Toggle("", isOn: Binding(
                        get: { viewModel.config.windowSittingEnabled },
                        set: { _ in callbacks.onToggleWindowSitting() }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                NekoFormDivider()

                NekoFormRow(title: "贴近屏幕边缘半身探头偷看") {
                    Toggle("", isOn: Binding(
                        get: { viewModel.config.edgePeekingEnabled },
                        set: { _ in callbacks.onToggleEdgePeeking() }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                NekoFormDivider()

                NekoFormRow(
                    title: "口袋星月小沙发与自主小憩",
                    subtitle: "允许空闲时原地弹出 3D 星月懒人沙发坐下晃腿或靠垫打盹，干活时瞬间收起"
                ) {
                    Toggle("", isOn: Binding(
                        get: { viewModel.config.locomotionFeel.pocketFurnitureEnabled },
                        set: { enabled in
                            var next = viewModel.config.locomotionFeel
                            next.pocketFurnitureEnabled = enabled
                            callbacks.onUpdateLocomotionFeel(next)
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                NekoFormDivider()

                HStack(spacing: 8) {
                    NekoSubtleButton(
                        title: viewModel.isSittingOnWindow ? "跳回桌面" : "坐窗口顶边",
                        systemImage: "macwindow",
                        isProminent: viewModel.isSittingOnWindow
                    ) {
                        if viewModel.isSittingOnWindow {
                            callbacks.onDetachFromWindow()
                        } else {
                            callbacks.onSitOnFrontWindow()
                        }
                    }
                    Spacer()
                }
            }
        }

        SettingsSectionCard(title: "桌宠显隐与全局老板键") {
            NekoFormRow(
                title: "桌面悬浮窗显隐",
                subtitle: visibilitySubtitle
            ) {
                HStack(spacing: 8) {
                    NekoSubtleButton(title: "重置位置", action: callbacks.onResetPosition)
                    NekoSubtleButton(
                        title: viewModel.isHiddenByUser ? "显示桌宠" : "隐藏桌宠",
                        systemImage: viewModel.isHiddenByUser ? "eye.fill" : "eye.slash.fill",
                        isProminent: viewModel.isHiddenByUser,
                        action: callbacks.onToggleHidePet
                    )
                }
            }

            NekoFormDivider()

            NekoFormRow(
                title: "全屏应用自动隐藏",
                subtitle: "看视频 / 游戏 / 投屏时自动避让（原生全屏 0ms 隐藏，伪全屏 2s 防抖检测）"
            ) {
                Toggle("", isOn: Binding(
                    get: { viewModel.config.autoHideInFullscreen },
                    set: { _ in callbacks.onToggleAutoHideFullscreen() }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            NekoFormDivider()

            NekoFormRow(
                title: "启用全局老板键（无需辅助功能权限）",
                subtitle: viewModel.hotKeyStatus.statusText
            ) {
                Toggle("", isOn: Binding(
                    get: { viewModel.config.bossKeyEnabled },
                    set: { _ in callbacks.onToggleBossKey() }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            if viewModel.hotKeyStatus.isConflict {
                Text("⚠ 当前老板键与系统或其他应用冲突，请在下方切换无冲突组合（含无 ⌘ 组合）。")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
            }

            if viewModel.config.bossKeyEnabled {
                NekoFormDivider()

                NekoFormRow(
                    title: "老板键组合",
                    subtitle: "默认 ⌃⌥⌘H（避开 IDE 全局替换），也支持 ⌃⌥H / ⌥⇧H 等无 ⌘ 组合"
                ) {
                    Menu(viewModel.config.bossKeyShortcut.displayString) {
                        ForEach(BossKeyShortcut.presets, id: \.self) { preset in
                            Button {
                                callbacks.onSelectBossKeyShortcut(preset)
                            } label: {
                                Text(preset == viewModel.config.bossKeyShortcut ? "✓ \(preset.displayString)" : preset.displayString)
                            }
                        }
                    }
                    .controlSize(.small)
                }
            }

            NekoFormDivider()

            NekoFormRow(
                title: "开机自动启动（macOS 登录项）",
                subtitle: viewModel.launchAtLoginStatus.subtitle
            ) {
                HStack(spacing: 8) {
                    if viewModel.launchAtLoginStatus.needsSystemApproval {
                        NekoSubtleButton(title: "去登录项批准…", action: callbacks.onOpenLoginItemsSettings)
                    }
                    Toggle("", isOn: Binding(
                        get: { viewModel.launchAtLoginStatus.isEnabled },
                        set: { callbacks.onToggleLaunchAtLogin($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(!viewModel.launchAtLoginStatus.canToggle)
                }
            }
        }
    }

    private var visibilitySubtitle: String {
        if viewModel.isHiddenByUser {
            return "当前已手动隐藏（已暂停追踪、漫游与 WebGL 渲染，菜单栏未读角标照常提示）"
        }
        if viewModel.isHiddenByFullscreen {
            return "检测到全屏应用，已自动暂时隐藏"
        }
        return "当前显示中；隐藏时会自动停帧省电并拦截气泡弹出"
    }
}
