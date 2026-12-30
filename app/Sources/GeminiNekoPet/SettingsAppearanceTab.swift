import AppKit
import NekoCore
import SwiftUI

struct AppearanceSettingsTab: View {
    let viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        CharacterSettingsCard(viewModel: viewModel, callbacks: callbacks)

        SettingsSectionCard(title: "\(character.title) 的模式") {
            HStack(spacing: 10) {
                modeCard(.vrm, "cube.transparent", "3D", "桌面摆件 · 能进房间", missing: "缺模型文件")
                modeCard(.sprite, "sparkles", "动画版", "会动 · 能玩玩具", missing: "还没做")
                modeCard(.lite, "leaf.fill", "简洁模式", "只管提醒 · 最省电", missing: "还没做")
            }
        }

        SkinSettingsCard(viewModel: viewModel, callbacks: callbacks)

        AppearanceDisplayControlsCard(viewModel: viewModel, callbacks: callbacks)

        if viewModel.config.renderMode == .vrm {
            SettingsSectionCard(title: "3D 画质与资源目录") {
                if effectiveVRM {
                    NekoFormRow(title: "3D 画质与功耗档位", subtitle: "省电 1.0x (512px·15/8fps) · 均衡 1.5x (60/30fps) · 高清 2.0x 原图 (60/30fps)") {
                        NekoSegmentedControl(
                            items: VRMQualityMode.allCases,
                            selection: viewModel.config.vrmQualityMode,
                            label: qualityShortLabel,
                            onSelect: callbacks.onSelectVRMQualityMode
                        )
                    }

                    NekoFormDivider()
                }

                NekoFormRow(title: "本地 3D 资源目录", subtitle: "内置 3D 模型随软件直接读取；可放自定义覆盖模型（留空属正常）") {
                    NekoSubtleButton(title: "打开目录…", action: callbacks.onOpenVRMFolder)
                }
            }
        }

        if isDesktop3D {
            VRMStudioSettingsCard(viewModel: viewModel, callbacks: callbacks)
        }
    }

    private var character: PetCharacter { .current(in: viewModel.config) }
    private var effectiveVRM: Bool { viewModel.config.renderMode == .vrm && !viewModel.isVRMFailedFallback }
    private var isDesktop3D: Bool { viewModel.config.displayMode == .desktopFloat && effectiveVRM }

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
        let isCozyRoom = viewModel.config.displayMode == .cozyRoom && viewModel.config.renderMode == .vrm && !viewModel.isVRMFailedFallback
        SettingsSectionCard(title: "窗口尺寸、防遮挡与穿透锁定") {
            if isCozyRoom {
                NekoFormRow(
                    title: "房间画幅档位",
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
            } else {
                NekoFormRow(
                    title: "桌宠自由缩放",
                    subtitle: "70%～135%，联动坐姿与气泡，松手保存"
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
