import AppKit
import NekoCore
import SwiftUI

/// 3D VRM 专属模块化换装卡片（跨版本骨骼挂件槽 + 星尘币解锁 + MToon 安全氛围换色 + 外置 .glb 配饰）
/// 严格遵循纯 CLT 无 SwiftUIMacros 规范：零 @State / @FocusState / @Entry，全部状态归口 @Bindable SettingsViewModel。
struct VRMWardrobeSettingsCard: View {
    @Bindable var viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    @Environment(\.colorScheme) private var colorScheme

    private var outfit: ModelWardrobeOutfit { viewModel.draftWardrobeOutfit }
    private var care: CareState { viewModel.snapshot.care }
    private var isVRMMode: Bool { viewModel.config.renderMode == .vrm }

    var body: some View {
        SettingsSectionCard(title: "3D 换装 · 骨骼配饰与氛围换色") {
            if !isVRMMode {
                HStack(spacing: 8) {
                    Image(systemName: "tshirt.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(NekoTheme.accent(for: colorScheme))
                    Text("模块化换装与氛围换色为 3D VRM 专属（2D/Live2D 保持原画质不套染色滤镜）")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    NekoSubtleButton(title: "切至 3D", systemImage: "cube.transparent") {
                        callbacks.onSelectRenderMode(.vrm)
                    }
                }
                .padding(.vertical, 2)
            }

            // 1. 顶部星尘币余额与模型重置栏
            HStack(spacing: 8) {
                Text("当前模型：\(viewModel.activeVRMModelDisplayName)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Text("✦ \(care.stardustCoins) 星尘币")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(NekoTheme.starlightGold(for: colorScheme))
                    .monospacedDigit()
                NekoSubtleButton(
                    title: "恢复默认",
                    isDisabled: outfit == .default
                ) {
                    callbacks.onResetWardrobeOutfit()
                }
            }

            NekoFormDivider()

            // 2. MToon 安全氛围换色（5 套，绝不染花眼白/皮肤）
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("3D 安全氛围配色")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("作用于发饰与服饰边光，绝不染花皮肤眼白")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    ForEach(WardrobeColorTheme.allCases) { theme in
                        let selected = outfit.colorTheme == theme
                        Button {
                            callbacks.onSelectWardrobeTheme(theme)
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(Self.color(fromHex: theme.swatchHex))
                                    .frame(width: 9, height: 9)
                                    .overlay(Circle().stroke(Color.primary.opacity(0.22), lineWidth: 0.6))
                                Text(theme.displayName)
                                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .primary : .secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6.5)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(selected ? NekoTheme.accentSoftFill(for: colorScheme) : NekoTheme.subtleButtonFill(for: colorScheme))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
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

            // 3. 4 个标准 VRM Humanoid 骨骼挂件槽
            VStack(alignment: .leading, spacing: 10) {
                ForEach(WardrobeSlot.allCases) { slot in
                    slotRow(slot)
                }
            }

            NekoFormDivider()

            // 4. 外置本地 .glb 自定义配饰目录（≤10MB · ≤20k 面安全门禁）
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("本地外置 .glb 配饰")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("放入 vrm/accessories/（≤10MB · ≤20k 面），已检测 \(viewModel.availableCustomAccessories.count) 个")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Menu(outfit.customGLB?.relativePath ?? "未挂载 .glb") {
                        Button("不挂载外置配饰") {
                            callbacks.onSelectCustomGLB(nil, .head)
                        }
                        if !viewModel.availableCustomAccessories.isEmpty {
                            Divider()
                            ForEach(viewModel.availableCustomAccessories, id: \.self) { rel in
                                Button(rel) {
                                    let slot = outfit.customGLB?.slot ?? .head
                                    callbacks.onSelectCustomGLB(rel, slot)
                                }
                            }
                        }
                    }
                    .controlSize(.small)

                    NekoSubtleButton(title: "目录…", action: callbacks.onOpenAccessoriesFolder)
                }

                if let custom = outfit.customGLB {
                    HStack(spacing: 8) {
                        Text("挂点骨骼")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        NekoSegmentedControl(
                            items: WardrobeSlot.allCases,
                            selection: custom.slot,
                            label: { $0.displayName },
                            onSelect: { newSlot in
                                callbacks.onSelectCustomGLB(custom.relativePath, newSlot)
                            }
                        )
                        Spacer()
                        NekoSubtleButton(title: "归零偏移") {
                            var next = custom
                            next.transform = .default
                            callbacks.onCommitCustomGLBTransform(next.transform)
                        }
                    }

                    glbSliderRow(
                        label: "上下 Y",
                        valueText: String(format: "%+.2f", custom.transform.offsetY),
                        value: Binding(
                            get: { viewModel.draftWardrobeOutfit.customGLB?.transform.offsetY ?? 0 },
                            set: { updateDraftGLB { $0.offsetY = $1 }($0) }
                        ),
                        range: -0.35...0.35
                    )
                    glbSliderRow(
                        label: "前后 Z",
                        valueText: String(format: "%+.2f", custom.transform.offsetZ),
                        value: Binding(
                            get: { viewModel.draftWardrobeOutfit.customGLB?.transform.offsetZ ?? 0 },
                            set: { updateDraftGLB { $0.offsetZ = $1 }($0) }
                        ),
                        range: -0.35...0.35
                    )
                    glbSliderRow(
                        label: "缩放",
                        valueText: String(format: "%.2fx", custom.transform.scale),
                        value: Binding(
                            get: { viewModel.draftWardrobeOutfit.customGLB?.transform.scale ?? 1.0 },
                            set: { updateDraftGLB { $0.scale = $1 }($0) }
                        ),
                        range: 0.20...2.50
                    )
                }
            }
        }
    }

    private func slotRow(_ slot: WardrobeSlot) -> some View {
        let items = WardrobeAccessory.items(in: slot)
        let equippedID = outfit.equippedID(for: slot)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: slot.systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(NekoTheme.accent(for: colorScheme))
                Text(slot.displayName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()
                if equippedID != nil {
                    Button("卸下") {
                        callbacks.onClearWardrobeSlot(slot)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 6)], spacing: 6) {
                ForEach(items) { acc in
                    let unlocked = care.isAccessoryUnlocked(acc)
                    let equipped = (equippedID == acc.id)
                    let canAfford = care.stardustCoins >= acc.coinCost

                    Button {
                        callbacks.onTapWardrobeAccessory(acc)
                    } label: {
                        HStack(spacing: 5) {
                            Text(acc.emoji)
                                .font(.system(size: 12))
                            Text(acc.displayName)
                                .font(.system(size: 11, weight: equipped ? .semibold : .medium))
                                .foregroundStyle(equipped ? Color.primary : (unlocked ? Color.primary.opacity(0.86) : Color.secondary))
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            if equipped {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(NekoTheme.accent(for: colorScheme))
                            } else if !unlocked {
                                Text("✦\(acc.coinCost)")
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(canAfford ? NekoTheme.starlightGold(for: colorScheme) : .secondary)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(equipped ? NekoTheme.accentSoftFill(for: colorScheme) : NekoTheme.subtleButtonFill(for: colorScheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(
                                    equipped ? NekoTheme.accentBorder(for: colorScheme) : NekoTheme.cardBorder(for: colorScheme),
                                    lineWidth: equipped ? 1.1 : 0.8
                                )
                        )
                    }
                    .buttonStyle(NekoPressButtonStyle(scale: 0.97))
                    .help(unlocked ? (equipped ? "点击卸下 \(acc.displayName)" : "点击佩戴 \(acc.displayName)") : "花费 \(acc.coinCost) 星尘币解锁并佩戴")
                }
            }
        }
    }

    private func updateDraftGLB(_ mutate: @escaping (inout CustomGLBTransform, Double) -> Void) -> (Double) -> Void {
        return { newValue in
            guard var custom = viewModel.draftWardrobeOutfit.customGLB else { return }
            mutate(&custom.transform, newValue)
            viewModel.draftWardrobeOutfit.customGLB = custom
            callbacks.onPreviewCustomGLBTransform(custom.transform)
        }
    }

    private func glbSliderRow(
        label: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .leading)
            Slider(
                value: value,
                in: range,
                onEditingChanged: { editing in
                    if !editing, let t = viewModel.draftWardrobeOutfit.customGLB?.transform {
                        callbacks.onCommitCustomGLBTransform(t)
                    }
                }
            )
            .controlSize(.small)
            Text(valueText)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
    }

    private static func color(fromHex hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let rgb = UInt64(cleaned, radix: 16) else {
            return Color(red: 0.55, green: 0.61, blue: 1.0)
        }
        return Color(
            red: Double((rgb >> 16) & 0xFF) / 255.0,
            green: Double((rgb >> 8) & 0xFF) / 255.0,
            blue: Double(rgb & 0xFF) / 255.0
        )
    }
}
