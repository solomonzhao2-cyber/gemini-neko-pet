import AppKit
import NekoCore
import SwiftUI

/// 桌面 3D 灯光氛围设置卡（5 套氛围预设 + 跟随系统明暗 + 复位视角 / 恢复默认）
/// 严格遵循纯 CLT 无 SwiftUIMacros 规范：零 @State / @FocusState / @Entry，全部状态归口 @Bindable SettingsViewModel。
struct VRMStudioSettingsCard: View {
    @Bindable var viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    @Environment(\.colorScheme) private var colorScheme

    private var studio: VRMStudioConfig { viewModel.draftVRMStudio }

    var body: some View {
        SettingsSectionCard(title: "3D 灯光氛围") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("打光氛围预设")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    if studio.autoFollowSystemAppearance {
                        Text("跟随系统明暗中")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(NekoTheme.accentBright(for: colorScheme))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(NekoTheme.accentSoftFill(for: colorScheme)))
                    } else if studio.lightingPreset == .custom {
                        Text("自定义")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(NekoTheme.subtleButtonFill(for: colorScheme)))
                    }
                    Spacer()
                    if studio.hasCustomCamera {
                        NekoSubtleButton(title: "复位正面") {
                            let next = viewModel.draftVRMStudio.resettingCamera()
                            viewModel.draftVRMStudio = next
                            callbacks.onCommitVRMStudio(next)
                        }
                    }
                    NekoSubtleButton(
                        title: "恢复默认",
                        isDisabled: studio == .default
                    ) {
                        viewModel.draftVRMStudio = .default
                        callbacks.onCommitVRMStudio(.default)
                    }
                }

                HStack(spacing: 6) {
                    ForEach(VRMStudioLightingPreset.selectablePresets) { preset in
                        let selected = !studio.autoFollowSystemAppearance && studio.lightingPreset == preset
                        Button {
                            var next = studio.applyingPreset(preset)
                            next.autoFollowSystemAppearance = false
                            viewModel.draftVRMStudio = next
                            callbacks.onCommitVRMStudio(next)
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: preset.systemImage)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(selected ? NekoTheme.accentBright(for: colorScheme) : .secondary)
                                Text(preset.displayName)
                                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .primary : .secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                    .fill(selected ? NekoTheme.accentSoftFill(for: colorScheme) : NekoTheme.subtleButtonFill(for: colorScheme))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                    .stroke(
                                        selected ? NekoTheme.accentBorder(for: colorScheme) : NekoTheme.cardBorder(for: colorScheme),
                                        lineWidth: selected ? 1.1 : 0.8
                                    )
                            )
                        }
                        .buttonStyle(NekoPressButtonStyle(scale: 0.97))
                    }
                }
            }

            NekoFormDivider()

            NekoFormRow(
                title: "跟随系统明暗",
                subtitle: "自动随 macOS 浅色 / 深色外观切换柔和光影；桌面按住 ⌃ 拖动可转视角、⌃ 滚轮推拉"
            ) {
                Toggle("", isOn: Binding(
                    get: { viewModel.draftVRMStudio.autoFollowSystemAppearance },
                    set: { val in
                        var next = viewModel.draftVRMStudio
                        next.autoFollowSystemAppearance = val
                        viewModel.draftVRMStudio = next
                        callbacks.onCommitVRMStudio(next)
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
        }
    }
}
