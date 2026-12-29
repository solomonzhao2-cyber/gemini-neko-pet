import AppKit
import NekoCore
import SwiftUI

struct AppearanceSettingsTab: View {
    let viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        CharacterSettingsCard(viewModel: viewModel, callbacks: callbacks)

        SettingsSectionCard(title: "\(character.title)的模式") {
            HStack(spacing: 10) {
                modeCard(.vrm, "cube.transparent", "3D", "会走动 · 能进房间", missing: "缺模型文件")
                modeCard(.sprite, "sparkles", "动画版", "Q 版动画 · 省电", missing: "还没做")
                modeCard(.lite, "leaf.fill", "简洁模式", "只管提醒 · 最省电", missing: "还没做")
            }
        }

        AppearanceDisplayControlsCard(viewModel: viewModel, callbacks: callbacks)

        SettingsSectionCard(title: "成长与 3D 表现") {
            NekoFormRow(title: "成长形态", subtitle: viewModel.snapshot.growth.summaryText) {
                NekoSegmentedControl(
                    items: PetGrowthSelection.allCases,
                    selection: viewModel.config.growthSelection,
                    label: growthShortLabel,
                    onSelect: callbacks.onSelectGrowthSelection
                )
            }

            NekoFormDivider()

            NekoFormRow(title: "3D 画质与功耗档位", subtitle: "省电 1.0x (512px·15/8fps) · 均衡 1.5x (60/30fps) · 高清 2.0x 原图 (60/30fps)") {
                NekoSegmentedControl(
                    items: VRMQualityMode.allCases,
                    selection: viewModel.config.vrmQualityMode,
                    label: qualityShortLabel,
                    onSelect: callbacks.onSelectVRMQualityMode
                )
            }

            NekoFormDivider()

            HStack(spacing: 8) {
                Menu("3D 模型（\(viewModel.availableVRMModels.count)）") {
                    ForEach(viewModel.availableVRMModels, id: \.relativePath) { m in
                        Button(m.displayName) { callbacks.onSelectVRMModel(m.relativePath) }
                    }
                }
                .controlSize(.small)

                if !viewModel.availableVRMAnimations.isEmpty {
                    Menu("动捕（\(viewModel.availableVRMAnimations.count)）") {
                        ForEach(viewModel.availableVRMAnimations, id: \.self) { file in
                            Button(file) { callbacks.onPlayVRMAAnimation(file) }
                        }
                    }
                    .controlSize(.small)
                }

                Spacer()
                NekoSubtleButton(title: "进化特效", systemImage: "sparkles", action: callbacks.onTriggerEvolutionFX)
                NekoSubtleButton(title: "重置", isDisabled: viewModel.snapshot.growth.xp == 0, action: callbacks.onResetGrowthXP)
                NekoSubtleButton(title: "目录…", action: callbacks.onOpenVRMFolder)
            }
        }

        SettingsAdvancedGroup(tab: .appearance, hint: "打光与镜头、Q 版大头", viewModel: viewModel) {
            VRMStudioSettingsCard(viewModel: viewModel, callbacks: callbacks)

            SettingsSectionCard(title: "实验") {
                NekoFormRow(title: "Q 版头骨放大实验") {
                    Toggle("", isOn: Binding(
                        get: { viewModel.config.vrmChibiHeadScaleEnabled },
                        set: { _ in callbacks.onToggleVRMChibiHead() }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
        }
    }

    private var character: PetCharacter { .current(in: viewModel.config) }

    private func isAvailable(_ mode: RenderMode) -> Bool {
        guard character.supports(mode) else { return false }
        guard mode == .vrm else { return true }
        // 没指定模型时用默认的，有任意一个就行
        guard let path = viewModel.config.selectedVRMModel else { return !viewModel.availableVRMModels.isEmpty }
        return viewModel.availableVRMModels.contains { $0.relativePath == path }
    }

    private func modeCard(_ mode: RenderMode, _ systemImage: String, _ title: String, _ subtitle: String, missing: String) -> some View {
        let available = isAvailable(mode)
        let selected = viewModel.config.renderMode == mode
        return EngineOptionCard(
            systemImage: systemImage,
            title: title,
            subtitle: available ? subtitle : missing,
            isSelected: selected
        ) {
            if !selected { callbacks.onSelectRenderMode(mode) }
        }
        .disabled(!available)
        .opacity(available ? 1 : 0.4)
    }

    private func growthShortLabel(_ sel: PetGrowthSelection) -> String {
        switch sel {
        case .auto: return "自动"
        case .kitten: return "Q 版"
        case .maiden: return "元气"
        case .mature: return "星辰"
        }
    }

    private func qualityShortLabel(_ q: VRMQualityMode) -> String {
        switch q {
        case .eco: return "省电"
        case .balanced: return "均衡"
        case .high: return "高清"
        }
    }
}

private struct EngineOptionCard: View {
    let systemImage: String
    let title: String
    let subtitle: String
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Image(systemName: systemImage)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(isSelected ? NekoTheme.accentBright(for: colorScheme) : Color.secondary)
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(NekoTheme.accent(for: colorScheme))
                    }
                }
                Text(title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? NekoTheme.accentSoftFill(for: colorScheme) : NekoTheme.subtleButtonFill(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(
                        isSelected ? NekoTheme.accentBorder(for: colorScheme) : NekoTheme.cardBorder(for: colorScheme),
                        lineWidth: isSelected ? 1.2 : 0.9
                    )
            )
        }
        .buttonStyle(NekoPressButtonStyle())
        .accessibilityLabel("\(title)，\(subtitle)")
    }
}

struct AppearanceDisplayControlsCard: View {
    @Bindable var viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    var body: some View {
        SettingsSectionCard(title: "窗口尺寸、防遮挡与穿透锁定") {
            if viewModel.config.displayMode == .cozyRoom && viewModel.config.renderMode == .vrm {
                NekoFormRow(
                    title: "客厅画幅档位",
                    subtitle: "迷你角窗（260×170 看小说不挡字）/ 标准（400×250）/ 赏景大窗（540×338）"
                ) {
                    Picker("", selection: Binding(
                        get: { viewModel.config.roomWindowSizePreset },
                        set: { callbacks.onSelectRoomWindowSizePreset($0) }
                    )) {
                        ForEach(RoomWindowSizePreset.allCases, id: \.self) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 218)
                }

                NekoFormDivider()

                NekoFormRow(
                    title: "阅读防遮挡模式",
                    subtitle: "鼠标移入小房间自动变淡不挡字；移到窗口底边会出现「恢复正常显示」，按住 ⌥ Option 可临时操作"
                ) {
                    Toggle("", isOn: Binding(
                        get: { viewModel.config.roomReadingDodgeEnabled },
                        set: { _ in callbacks.onToggleRoomReadingDodge() }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                NekoFormDivider()
            }

            NekoFormRow(
                title: "模型自由缩放（透明模式）",
                subtitle: viewModel.config.displayMode == .cozyRoom
                    ? "仅经典透明桌宠模式生效；小房间模式请使用上方三档画幅"
                    : "70%～135%，联动坐姿与气泡，松手保存"
            ) {
                HStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { viewModel.draftPetScale },
                            set: { newValue in
                                viewModel.draftPetScale = newValue
                                callbacks.onPreviewPetScale(newValue)
                            }
                        ),
                        in: PetPositionGeometry.minScale...PetPositionGeometry.maxScale,
                        onEditingChanged: { editing in
                            if !editing {
                                callbacks.onCommitPetScale(viewModel.draftPetScale)
                            }
                        }
                    )
                    .frame(width: 118)
                    Text("\(Int((viewModel.draftPetScale * 100).rounded()))%")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                    NekoSubtleButton(
                        title: "100%",
                        isDisabled: abs(viewModel.draftPetScale - 1.0) < 0.005
                    ) {
                        viewModel.draftPetScale = 1.0
                        callbacks.onCommitPetScale(1.0)
                    }
                }
            }

            NekoFormDivider()

            NekoFormRow(
                title: "窗口透明度",
                subtitle: "仅调桌宠本体，提醒气泡与未读角标始终保持清晰可读"
            ) {
                HStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { viewModel.draftPetOpacity },
                            set: { newValue in
                                viewModel.draftPetOpacity = newValue
                                callbacks.onPreviewPetOpacity(newValue)
                            }
                        ),
                        in: PetPositionGeometry.minOpacity...PetPositionGeometry.maxOpacity,
                        onEditingChanged: { editing in
                            if !editing {
                                callbacks.onCommitPetOpacity(viewModel.draftPetOpacity)
                            }
                        }
                    )
                    .frame(width: 145)
                    Text("\(Int((viewModel.draftPetOpacity * 100).rounded()))%")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
            }

            NekoFormDivider()

            NekoFormRow(
                title: "锁定位置与点击穿透",
                subtitle: "开启后鼠标会穿过她，防止误拖；按住 ⌥ Option 可临时操作。在房间里移到窗口底边可恢复"
            ) {
                Toggle("", isOn: Binding(
                    get: { viewModel.config.interactionLocked },
                    set: { _ in callbacks.onToggleInteractionLocked() }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
        }
    }
}
