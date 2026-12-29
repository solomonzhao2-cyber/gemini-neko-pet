import AppKit
import NekoCore
import SwiftUI

struct GameplaySettingsTab: View {
    let viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        SettingsSectionCard(title: "桌面展示形态与小房间") {
            NekoFormRow(
                title: "桌宠展示模式",
                subtitle: "「星辰小房间」自带暖光书桌、猫耳沙发与昼夜飘窗，零窗口穿帮；也可随时切回经典透明桌宠"
            ) {
                Picker("", selection: Binding(
                    get: { viewModel.config.displayMode },
                    set: { callbacks.onSelectDisplayMode($0) }
                )) {
                    ForEach(PetDisplayMode.allCases, id: \.self) { mode in
                        Text(mode.shortLabel).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 176)
            }
        }

        SettingsSectionCard(title: "桌面物理互动与小玩具") {
            let feel = viewModel.config.locomotionFeel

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
                title: "空闲时自己找事做",
                subtitle: "空闲时自动在原地伸懒腰、变出小沙发坐下/打盹、散步或跳窗间切换；AI 开始工作时立刻礼让归位"
            ) {
                Toggle("", isOn: Binding(
                    get: { feel.autonomyEnabled },
                    set: { enabled in
                        var next = viewModel.config.locomotionFeel
                        next.autonomyEnabled = enabled
                        callbacks.onUpdateLocomotionFeel(next)
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            NekoFormDivider()

            NekoFormRow(
                title: "口袋星月小沙发与自主小憩",
                subtitle: "允许空闲时原地“啵”一下弹出 3D 星月懒人沙发坐下晃腿或靠垫打盹，干活时瞬间收起"
            ) {
                Toggle("", isOn: Binding(
                    get: { feel.pocketFurnitureEnabled },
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
                NekoSubtleButton(
                    title: viewModel.activeToyMode == .laserPointer ? "收逗猫棒" : "逗猫棒",
                    systemImage: "wand.and.stars",
                    isProminent: viewModel.activeToyMode == .laserPointer
                ) {
                    callbacks.onToggleToy(.laserPointer)
                }
                NekoSubtleButton(
                    title: viewModel.activeToyMode == .yarnBall ? "收毛线球" : "毛线球",
                    systemImage: "tennisball.fill",
                    isProminent: viewModel.activeToyMode == .yarnBall
                ) {
                    callbacks.onToggleToy(.yarnBall)
                }
                Spacer()
                NekoSubtleButton(title: "重置位置", action: callbacks.onResetPosition)
            }
        }

        SettingsSectionCard(title: "桌宠显隐与全局老板键") {
            NekoFormRow(
                title: "桌面悬浮窗显隐",
                subtitle: visibilitySubtitle
            ) {
                NekoSubtleButton(
                    title: viewModel.isHiddenByUser ? "显示桌宠" : "隐藏桌宠",
                    systemImage: viewModel.isHiddenByUser ? "eye.fill" : "eye.slash.fill",
                    isProminent: viewModel.isHiddenByUser,
                    action: callbacks.onToggleHidePet
                )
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

        SettingsSectionCard(title: "纯正向轻养成（零惩罚、独立存档）") {
            NekoFormRow(
                title: viewModel.snapshot.care.summaryText,
                subtitle: "累计完任务 \(viewModel.snapshot.care.totalTasksRewarded) 次 · 专注 \(viewModel.snapshot.care.totalFocusSessionsCompleted) 轮 · 投喂 \(viewModel.snapshot.care.totalSnacksFed) 次"
            ) {
                Menu("称呼：\(viewModel.snapshot.care.selectedTitle)") {
                    ForEach(viewModel.snapshot.care.unlockedTitles, id: \.self) { t in
                        Button(t) { callbacks.onSelectCareTitle(t) }
                    }
                }
                .controlSize(.small)
            }

            NekoFormDivider()

            HStack(spacing: 8) {
                ForEach(PetSnack.allCases, id: \.rawValue) { snack in
                    let canAfford = viewModel.snapshot.care.stardustCoins >= snack.coinCost
                    Button {
                        callbacks.onFeedSnack(snack)
                    } label: {
                        VStack(spacing: 3) {
                            Text("\(snack.emoji) \(snack.displayName)")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(canAfford ? .primary : .secondary)
                            Text(canAfford ? "-\(snack.coinCost) 币 / +\(snack.intimacyGain) 亲密" : "余额不足（需 \(snack.coinCost) 币）")
                                .font(.system(size: 10))
                                .foregroundStyle(canAfford ? NekoTheme.starlightGold(for: colorScheme) : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(NekoTheme.subtleButtonFill(for: colorScheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(NekoTheme.subtleButtonBorder(for: colorScheme), lineWidth: 0.9)
                        )
                        .opacity(canAfford ? 1.0 : 0.65)
                    }
                    .buttonStyle(NekoPressButtonStyle())
                    .accessibilityLabel("投喂\(snack.displayName)，消耗 \(snack.coinCost) 星尘币")
                }
            }

            NekoFormDivider()

            VStack(alignment: .leading, spacing: 6) {
                Text("亲密解锁专属动作（支持 3D / Live2D / 2D 演出）")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    // Claude 娘和 GPT 娘不做转圈欢呼（不符合人设），按钮一起收起
                    ForEach(IntimacySpecialAction.allCases.filter { $0 != .spinCheer || viewModel.config.personaVoice == .neko }) { action in
                        let unlocked = viewModel.snapshot.care.unlockedActions.contains(action.rawValue)
                            || viewModel.snapshot.care.intimacy >= action.requiredIntimacy
                        Button {
                            callbacks.onPerformIntimacyAction(action)
                        } label: {
                            VStack(spacing: 2.5) {
                                Text("\(action.emoji) \(action.displayName)")
                                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                                    .foregroundStyle(unlocked ? .primary : .secondary)
                                Text(unlocked ? "点击演绎" : "🔒 \(action.requiredIntimacy) 亲密")
                                    .font(.system(size: 9.8))
                                    .foregroundStyle(unlocked ? NekoTheme.accent(for: colorScheme) : .secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(unlocked ? NekoTheme.accentSoftFill(for: colorScheme) : NekoTheme.subtleButtonFill(for: colorScheme))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(unlocked ? NekoTheme.accentBorder(for: colorScheme) : NekoTheme.subtleButtonBorder(for: colorScheme), lineWidth: 0.9)
                            )
                            .opacity(unlocked ? 1.0 : 0.72)
                        }
                        .buttonStyle(NekoPressButtonStyle())
                    }
                }
            }
        }

        SettingsAdvancedGroup(tab: .gameplay, hint: "走跑速度、起跳手感、活跃度", viewModel: viewModel) {
            SettingsSectionCard(title: "动作手感") {
                let feel = viewModel.config.locomotionFeel

                NekoFormRow(title: "散步速度", subtitle: "\(Int(feel.walkSpeed.rounded())) pt/s（默认 95）") {
                    Slider(
                        value: Binding(
                            get: { feel.walkSpeed },
                            set: { val in
                                var next = viewModel.config.locomotionFeel
                                next.walkSpeed = val
                                callbacks.onUpdateLocomotionFeel(next)
                            }
                        ),
                        in: 60...160,
                        step: 5
                    )
                    .frame(width: 170)
                }

                NekoFormDivider()

                NekoFormRow(title: "小跑追逐速度", subtitle: "\(Int(feel.jogSpeed.rounded())) pt/s（默认 220）") {
                    Slider(
                        value: Binding(
                            get: { feel.jogSpeed },
                            set: { val in
                                var next = viewModel.config.locomotionFeel
                                next.jogSpeed = val
                                callbacks.onUpdateLocomotionFeel(next)
                            }
                        ),
                        in: 150...320,
                        step: 10
                    )
                    .frame(width: 170)
                }

                NekoFormDivider()

                NekoFormRow(
                    title: "起跳蓄力前摇",
                    subtitle: String(format: "%.2fs（默认 0.16s，越大越有蹲蓄发力感）", feel.jumpAnticipationSeconds)
                ) {
                    Slider(
                        value: Binding(
                            get: { feel.jumpAnticipationSeconds },
                            set: { val in
                                var next = viewModel.config.locomotionFeel
                                next.jumpAnticipationSeconds = val
                                callbacks.onUpdateLocomotionFeel(next)
                            }
                        ),
                        in: 0.10...0.26,
                        step: 0.01
                    )
                    .frame(width: 170)
                }

                NekoFormDivider()

                NekoFormRow(title: "逗猫棒最大扑击高度", subtitle: "\(Int(feel.maxPounceHeight.rounded())) pt（超过此高度仅伏低紧盯不起飞）") {
                    Slider(
                        value: Binding(
                            get: { feel.maxPounceHeight },
                            set: { val in
                                var next = viewModel.config.locomotionFeel
                                next.maxPounceHeight = val
                                callbacks.onUpdateLocomotionFeel(next)
                            }
                        ),
                        in: 120...280,
                        step: 10
                    )
                    .frame(width: 170)
                }

                NekoFormDivider()

                NekoFormRow(
                    title: "自主行为活跃度",
                    subtitle: String(format: "%.1fx（默认 1.0x）", feel.autonomyFrequencyScale)
                ) {
                    HStack(spacing: 10) {
                        Slider(
                            value: Binding(
                                get: { feel.autonomyFrequencyScale },
                                set: { val in
                                    var next = viewModel.config.locomotionFeel
                                    next.autonomyFrequencyScale = val
                                    callbacks.onUpdateLocomotionFeel(next)
                                }
                            ),
                            in: 0.4...1.8,
                            step: 0.1
                        )
                        .frame(width: 125)
                        NekoSubtleButton(title: "恢复默认") {
                            callbacks.onUpdateLocomotionFeel(.default)
                        }
                    }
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
