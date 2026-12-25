import AppKit
import NekoCore
import SwiftUI

/// 原生 macOS 毛玻璃背景（NSVisualEffectView 封装）
/// - 桌面悬浮层（气泡、状态胶囊、右键快捷面板、按需轻聊）传入 `forcedDark: true`，锁定 `.darkAqua` 统一暗色磨砂避免浅色系统割裂；
/// - 常规系统设置窗口（偏好设置侧栏）传入 `forcedDark: false`，自然跟随系统亮/暗外观。
struct NekoVisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .active
    var forcedDark: Bool = false
    var isEmphasized: Bool = true

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        apply(to: nsView)
    }

    private func apply(to view: NSVisualEffectView) {
        // WHY-NOT: 高频 SwiftUI 动画重绘会触发 updateNSView；逐项比对后再赋值，避免每帧重设 appearance 引发全树外观重算与额外功耗。
        if view.material != material { view.material = material }
        if view.blendingMode != blendingMode { view.blendingMode = blendingMode }
        if view.state != state { view.state = state }
        if view.isEmphasized != isEmphasized { view.isEmphasized = isEmphasized }

        let targetAppearanceName: NSAppearance.Name? = forcedDark ? .darkAqua : nil
        if view.appearance?.name != targetAppearanceName {
            view.appearance = targetAppearanceName.flatMap { NSAppearance(named: $0) }
        }
    }
}

/// 方案 C（融合风：桌面原生磨砂 × 面板轻星辉）双模式语义设计 Token
/// WHY-NOT: 纯 CLT（MacOSX27.2 SDK）未附带 SwiftUIMacros，本文件所有组件严禁使用 @State / @FocusState / @Entry。
enum NekoTheme {
    // MARK: - 桌面常驻浮层（锁定暗色通透磨砂，仅以极细薰衣草高光微边呼应猫娘发色）

    static let overlayGlassTop = Color(red: 0.12, green: 0.13, blue: 0.18).opacity(0.56)
    static let overlayGlassBottom = Color(red: 0.09, green: 0.10, blue: 0.15).opacity(0.66)
    static let overlayPopoverTop = Color(red: 0.12, green: 0.12, blue: 0.19).opacity(0.64)
    static let overlayPopoverBottom = Color(red: 0.08, green: 0.09, blue: 0.15).opacity(0.74)
    static let overlayBorder = Color(red: 0.80, green: 0.76, blue: 1.0).opacity(0.24)
    static let overlayBorderStrong = Color(red: 0.82, green: 0.75, blue: 1.0).opacity(0.54)
    static let overlayTopHighlight = Color.white.opacity(0.14)
    static let overlayTileFill = Color.white.opacity(0.075)
    static let overlayTileHoverFill = Color.white.opacity(0.13)
    static let overlayTileBorder = Color.white.opacity(0.10)
    static let overlayGold = Color(red: 0.99, green: 0.90, blue: 0.54)

    // MARK: - 常规窗口双模式语义色（严格保证浅色与深色模式对比度）

    static func accent(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.58, green: 0.44, blue: 0.98)
            : Color(red: 0.43, green: 0.27, blue: 0.86)
    }

    static func accentBright(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.80, green: 0.73, blue: 1.0)
            : Color(red: 0.48, green: 0.30, blue: 0.90)
    }

    static func accentSoftFill(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.54, green: 0.36, blue: 0.96).opacity(0.24)
            : Color(red: 0.43, green: 0.27, blue: 0.86).opacity(0.13)
    }

    static func accentBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.77, green: 0.71, blue: 0.99).opacity(0.48)
            : Color(red: 0.43, green: 0.27, blue: 0.86).opacity(0.42)
    }

    static func starlightGold(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.99, green: 0.90, blue: 0.54)
            : Color(red: 0.71, green: 0.40, blue: 0.04)
    }

    static func goldChipFill(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.98, green: 0.75, blue: 0.14).opacity(0.16)
            : Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.14)
    }

    static func goldChipBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.99, green: 0.90, blue: 0.54).opacity(0.28)
            : Color(red: 0.78, green: 0.46, blue: 0.04).opacity(0.32)
    }

    static func cardFill(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.055)
            : Color(nsColor: .controlBackgroundColor)
    }

    static func cardBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.095)
            : Color.black.opacity(0.09)
    }

    static func rowDivider(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.075)
            : Color.black.opacity(0.075)
    }

    static func subtleButtonFill(for scheme: ColorScheme, pressed: Bool = false) -> Color {
        if scheme == .dark {
            return Color.white.opacity(pressed ? 0.16 : 0.09)
        }
        return Color.black.opacity(pressed ? 0.11 : 0.055)
    }

    static func subtleButtonBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.13)
            : Color.black.opacity(0.12)
    }

    static func segmentedTrackFill(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.black.opacity(0.28)
            : Color.black.opacity(0.065)
    }

    /// AI 工具的固定识别色：与菜单栏色点（`AgentKind.menuSymbol`）一致
    static func agentColor(for agent: AgentKind) -> Color {
        switch agent {
        case .claudeCode: return Color(red: 0.93, green: 0.49, blue: 0.27)
        case .antigravity: return Color(red: 0.22, green: 0.53, blue: 0.98)
        case .codex: return Color(red: 0.58, green: 0.36, blue: 0.95)
        case .workBuddy: return Color(red: 0.10, green: 0.64, blue: 0.40)
        case .trae: return Color(red: 0.89, green: 0.26, blue: 0.30)
        case .codeBuddy: return Color(red: 0.78, green: 0.58, blue: 0.08)
        case .qoder: return Color(red: 0.57, green: 0.39, blue: 0.27)
        }
    }

    static func conversationColor(for phase: ConversationPhase) -> Color {
        switch phase {
        case .needsYou: return overlayGold
        case .failed: return Color(red: 1.0, green: 0.50, blue: 0.50)
        case .done: return Color(red: 0.42, green: 0.90, blue: 0.62)
        case .working: return Color(red: 0.55, green: 0.80, blue: 1.0)
        case .background, .quiet: return .white.opacity(0.50)
        }
    }

    static func moodColor(for mood: PetMood) -> Color {
        switch mood {
        case .idle: return Color(red: 0.58, green: 0.54, blue: 1.0)
        case .thinking: return Color(red: 0.36, green: 0.74, blue: 1.0)
        case .coding: return Color(red: 0.24, green: 0.85, blue: 0.76)
        case .celebrating: return Color(red: 0.22, green: 0.84, blue: 0.56)
        case .apologizing: return Color(red: 0.98, green: 0.36, blue: 0.46)
        }
    }

    /// 真实亲密度当前等级内进度（0.0...1.0，每 50 点升 1 级，与 CareState.intimacyLevel 一致）
    static func intimacyLevelProgress(for care: CareState) -> Double {
        let withinLevel = care.intimacy % 50
        return max(0.04, min(1.0, Double(withinLevel) / 50.0))
    }

    static func intimacyProgressText(for care: CareState) -> String {
        let withinLevel = care.intimacy % 50
        return "亲密度 \(withinLevel) / 50 · 纯正向零惩罚"
    }

    // MARK: - 按 (renderMode, effectiveStage) 静态视觉校准表（零运行时跨进程开销）

    /// 未读角标偏移校准（相对窗口中心）
    /// 小房间里角标固定在右上角
    static func roomBadgeOffset(width: CGFloat, height: CGFloat) -> CGPoint {
        CGPoint(x: width * 0.5 - 30.0, y: -height * 0.5 + 22.0)
    }

    static func unreadBadgeOffset(
        renderMode: RenderMode,
        stage: PetGrowthStage,
        width: CGFloat,
        height: CGFloat
    ) -> CGPoint {
        switch (renderMode, stage) {
        case (.vrm, .kitten):
            return CGPoint(x: width * 0.27, y: -height * 0.30)
        case (.vrm, .maiden):
            return CGPoint(x: width * 0.28, y: -height * 0.34)
        case (.vrm, .mature):
            return CGPoint(x: width * 0.26, y: -height * 0.38)
        case (.auto, _):
            return CGPoint(x: width * 0.30, y: -height * 0.35)
        case (.sprite, .kitten):
            return CGPoint(x: width * 0.28, y: -height * 0.31)
        case (.sprite, .maiden):
            return CGPoint(x: width * 0.29, y: -height * 0.34)
        case (.sprite, .mature):
            return CGPoint(x: width * 0.27, y: -height * 0.37)
        }
    }

    /// 底部状态胶囊垂直偏移校准
    static func statusPillOffsetY(
        renderMode: RenderMode,
        stage: PetGrowthStage,
        height: CGFloat
    ) -> CGFloat {
        switch (renderMode, stage) {
        case (.vrm, .mature):
            return height * 0.455
        case (.vrm, .kitten):
            return height * 0.432
        default:
            return height * 0.445
        }
    }

    /// 头像徽章按三阶身高比例校准脸部裁切（避免 Q 版偏低或星辰形态切头饰）
    static func avatarCropConfig(for stage: PetGrowthStage) -> (scale: CGFloat, yOffsetRatio: CGFloat) {
        switch stage {
        case .kitten:
            return (scale: 1.46, yOffsetRatio: 0.04)
        case .maiden:
            return (scale: 1.62, yOffsetRatio: 0.06)
        case .mature:
            return (scale: 1.78, yOffsetRatio: 0.05)
        }
    }
}

/// 零 @State 的按压微反馈按钮样式（兼容非激活 NSPanel 与常规窗口，遵循系统 Reduce Motion）
struct NekoPressButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect((!reduceMotion && configuration.isPressed) ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.84 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// 猫娘头像徽章（按三阶形态精准聚焦全身立绘顶部脸部；无图时优雅回退 SF Symbol，绝不空白）
struct NekoAvatarBadge: View {
    let image: NSImage?
    var stage: PetGrowthStage = .kitten
    var size: CGFloat = 34
    var cornerRadius: CGFloat = 10

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let crop = NekoTheme.avatarCropConfig(for: stage)
        ZStack {
            LinearGradient(
                colors: [
                    NekoTheme.accent(for: colorScheme).opacity(0.32),
                    Color(red: 0.94, green: 0.45, blue: 0.72).opacity(0.20)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .scaleEffect(crop.scale, anchor: .top)
                    .offset(y: size * crop.yOffsetRatio)
                    .frame(width: size, height: size, alignment: .top)
            } else {
                Image(systemName: "cat.fill")
                    .font(.system(size: size * 0.48, weight: .semibold))
                    .foregroundStyle(NekoTheme.accentBright(for: colorScheme))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(NekoTheme.accentBorder(for: colorScheme), lineWidth: 1)
        )
        .accessibilityLabel("双子猫娘头像")
    }
}

/// 原生外观融合风分段控制器（非聚焦不退灰，双模式高对比）
struct NekoSegmentedControl<Item: Hashable>: View {
    let items: [Item]
    let selection: Item
    let label: (Item) -> String
    let onSelect: (Item) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                let active = item == selection
                Button {
                    onSelect(item)
                } label: {
                    Text(label(item))
                        .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? Color.white : Color.primary.opacity(0.78))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(active ? NekoTheme.accent(for: colorScheme) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(active ? NekoTheme.accentBorder(for: colorScheme) : Color.clear, lineWidth: 0.8)
                        )
                }
                .buttonStyle(NekoPressButtonStyle(scale: 0.98))
            }
        }
        .padding(2.5)
        .background(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(NekoTheme.segmentedTrackFill(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .stroke(NekoTheme.cardBorder(for: colorScheme), lineWidth: 0.8)
        )
    }
}

/// 统一视觉风格的次要操作按钮（替代杂乱 .controlSize(.small) 系统按钮）
struct NekoSubtleButton: View {
    let title: String
    var systemImage: String? = nil
    var isProminent: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: isProminent ? .semibold : .medium))
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(isProminent ? Color.white : Color.primary.opacity(isDisabled ? 0.42 : 0.90))
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(
                        isProminent
                            ? NekoTheme.accent(for: colorScheme)
                            : NekoTheme.subtleButtonFill(for: colorScheme)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .stroke(
                        isProminent
                            ? NekoTheme.accentBorder(for: colorScheme)
                            : NekoTheme.subtleButtonBorder(for: colorScheme),
                        lineWidth: 0.9
                    )
            )
        }
        .buttonStyle(NekoPressButtonStyle())
        .disabled(isDisabled)
        .accessibilityLabel(title)
    }
}

/// Apple System Settings 风格分组小标题 + 圆角表单卡片
struct SettingsSectionCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12.5, style: .continuous)
                    .fill(NekoTheme.cardFill(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12.5, style: .continuous)
                    .stroke(NekoTheme.cardBorder(for: colorScheme), lineWidth: 1)
            )
        }
    }
}

/// 每个设置分栏底部的「高级设置」折叠区：默认收起，点开才显示不常用的项
struct SettingsAdvancedGroup<Content: View>: View {
    let tab: SettingsTab
    let hint: String
    let viewModel: SettingsViewModel
    @ViewBuilder let content: () -> Content

    var body: some View {
        let isExpanded = viewModel.expandedAdvancedTabs.contains(tab)
        Button {
            viewModel.expandedAdvancedTabs.formSymmetricDifference([tab])
        } label: {
            HStack(spacing: 7) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10.5, weight: .bold))
                    .frame(width: 12)
                Text("高级设置")
                    .font(.system(size: 12.5, weight: .semibold))
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(NekoPressButtonStyle(scale: 0.99))
        .accessibilityLabel(isExpanded ? "收起高级设置" : "展开高级设置，\(hint)")

        if isExpanded {
            content()
        }
    }
}

/// 表单卡片内的发丝分割线
struct NekoFormDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(NekoTheme.rowDivider(for: colorScheme))
            .frame(height: 1)
    }
}

/// 表单卡片标准左右对齐行（左侧标题与副标题，右侧控件）
struct NekoFormRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 2)
    }
}
