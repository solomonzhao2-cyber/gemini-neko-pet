import NekoCore
import SwiftUI

/// 可选角色；还没做出来的只露灰色剪影和「敬请期待」
/// WHY-NOT: 剪影是自己画的通用造型，别换成各家公司的标志或网上同人图，那些有商标 / 版权。
enum PetCharacter: String, CaseIterable, Identifiable {
    case gemini
    case chatgpt
    case deepseek
    case grok
    case claude

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gemini: return "Gemini 娘"
        case .chatgpt: return "ChatGPT 娘"
        case .deepseek: return "DeepSeek 娘"
        case .grok: return "Grok 娘"
        case .claude: return "Claude 娘"
        }
    }

    /// 对应的模型文件名；nil 表示还没做出来
    var modelFilename: String? {
        self == .gemini ? "gemini_tripo.vrm" : nil
    }
}

/// 「选角色」卡片
struct CharacterSettingsCard: View {
    let viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    var body: some View {
        SettingsSectionCard(title: "选角色") {
            HStack(spacing: 8) {
                ForEach(PetCharacter.allCases) { character in
                    let path = modelPath(of: character)
                    CharacterTile(
                        character: character,
                        note: note(for: character, path: path),
                        isSelected: isSelected(path)
                    ) {
                        // 已经在用就别重新加载一遍模型
                        if isSelected(path) { return }
                        if let path {
                            callbacks.onSelectVRMModel(path)
                        } else {
                            callbacks.onOpenVRMFolder()
                        }
                    }
                }
            }
        }
    }

    private func modelPath(of character: PetCharacter) -> String? {
        guard let filename = character.modelFilename else { return nil }
        return viewModel.availableVRMModels.first { $0.relativePath == filename }?.relativePath
    }

    private func isSelected(_ path: String?) -> Bool {
        guard let path else { return false }
        return viewModel.config.renderMode == .vrm && viewModel.config.selectedVRMModel == path
    }

    private func note(for character: PetCharacter, path: String?) -> String {
        if character.modelFilename == nil { return "敬请期待" }
        if path == nil { return "缺模型文件" }
        return isSelected(path) ? "使用中" : "点击使用"
    }
}

private struct CharacterTile: View {
    let character: PetCharacter
    let note: String
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var isReady: Bool { character.modelFilename != nil }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                CharacterSilhouette(character: character, isReady: isReady)
                    .frame(width: 66, height: 66)
                Text(character.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isReady ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(note)
                    .font(.system(size: 10))
                    .foregroundStyle(isSelected ? NekoTheme.accentBright(for: colorScheme) : Color.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? NekoTheme.accentSoftFill(for: colorScheme) : NekoTheme.subtleButtonFill(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isSelected ? NekoTheme.accentBorder(for: colorScheme) : NekoTheme.cardBorder(for: colorScheme), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(NekoPressButtonStyle(scale: 0.98))
        .disabled(!isReady)
        .help(isReady ? character.title : "\(character.title)还没做好，敬请期待")
        .accessibilityLabel("\(character.title)，\(note)")
    }
}

/// 100×100 坐标里画的半身剪影：靠发型和头饰区分是谁
private struct CharacterSilhouette: View {
    let character: PetCharacter
    let isReady: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        let hair = isReady ? Color(red: 0.47, green: 0.45, blue: 0.95) : Color(white: isDark ? 0.40 : 0.62)
        let skin = isReady ? Color(red: 1.0, green: 0.88, blue: 0.84) : Color(white: isDark ? 0.52 : 0.74)
        let cloth = isReady ? Color(red: 0.30, green: 0.34, blue: 0.72) : Color(white: isDark ? 0.33 : 0.55)
        let accent = isReady ? Color(red: 0.62, green: 0.86, blue: 1.0) : Color(white: isDark ? 0.70 : 0.42)

        Canvas { context, size in
            context.scaleBy(x: size.width / 100, y: size.height / 100)
            func fill(_ color: Color, _ build: (inout Path) -> Void) {
                var path = Path()
                build(&path)
                context.fill(path, with: .color(color))
            }
            func polygon(_ color: Color, _ points: [(CGFloat, CGFloat)]) {
                fill(color) { $0.addLines(points.map { CGPoint(x: $0.0, y: $0.1) }); $0.closeSubpath() }
            }
            func ellipse(_ color: Color, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
                fill(color) { $0.addEllipse(in: CGRect(x: x, y: y, width: w, height: h)) }
            }
            func box(_ color: Color, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) {
                fill(color) { $0.addRoundedRect(in: CGRect(x: x, y: y, width: w, height: h), cornerSize: CGSize(width: r, height: r)) }
            }

            // 后发
            switch character {
            case .gemini: box(hair, 22, 26, 56, 70, 24)
            case .chatgpt: box(hair, 23, 24, 54, 46, 20)
            case .deepseek: box(hair, 24, 24, 52, 74, 18)
            case .grok:
                box(hair, 25, 24, 50, 40, 20)
                polygon(hair, [(66, 26), (92, 34), (88, 78), (76, 60)])
            case .claude:
                box(hair, 24, 26, 52, 40, 20)
                ellipse(hair, 14, 50, 20, 34)
                ellipse(hair, 66, 50, 20, 34)
            }

            // 身体与脸
            box(cloth, 24, 76, 52, 34, 18)
            box(skin, 44, 64, 12, 16, 4)
            ellipse(skin, 31, 32, 38, 40)

            // 刘海
            fill(hair) {
                $0.move(to: CGPoint(x: 28, y: 52))
                $0.addQuadCurve(to: CGPoint(x: 50, y: 20), control: CGPoint(x: 26, y: 20))
                $0.addQuadCurve(to: CGPoint(x: 72, y: 52), control: CGPoint(x: 74, y: 20))
                $0.addLine(to: CGPoint(x: 62, y: 42))
                $0.addLine(to: CGPoint(x: 55, y: 48))
                $0.addLine(to: CGPoint(x: 48, y: 41))
                $0.addLine(to: CGPoint(x: 39, y: 48))
                $0.closeSubpath()
            }

            // 头饰
            switch character {
            case .gemini:
                polygon(hair, [(25, 36), (24, 8), (46, 24)])
                polygon(hair, [(75, 36), (76, 8), (54, 24)])
                fill(accent) {
                    $0.move(to: CGPoint(x: 66, y: 26))
                    $0.addQuadCurve(to: CGPoint(x: 75, y: 35), control: CGPoint(x: 67, y: 34))
                    $0.addQuadCurve(to: CGPoint(x: 66, y: 44), control: CGPoint(x: 67, y: 36))
                    $0.addQuadCurve(to: CGPoint(x: 57, y: 35), control: CGPoint(x: 65, y: 36))
                    $0.addQuadCurve(to: CGPoint(x: 66, y: 26), control: CGPoint(x: 65, y: 34))
                }
            case .chatgpt:
                // 聊天气泡发夹
                box(accent, 58, 14, 28, 19, 7)
                polygon(accent, [(63, 30), (72, 32), (62, 40)])
                for x in [65.0, 71.0, 77.0] { ellipse(cloth, x - 1.8, 21.5, 3.6, 3.6) }
            case .deepseek:
                // 头顶的鲸鱼尾巴
                fill(accent) {
                    $0.move(to: CGPoint(x: 47, y: 24))
                    $0.addQuadCurve(to: CGPoint(x: 24, y: 6), control: CGPoint(x: 44, y: 12))
                    $0.addQuadCurve(to: CGPoint(x: 50, y: 9), control: CGPoint(x: 40, y: 1))
                    $0.addQuadCurve(to: CGPoint(x: 76, y: 6), control: CGPoint(x: 60, y: 1))
                    $0.addQuadCurve(to: CGPoint(x: 53, y: 24), control: CGPoint(x: 56, y: 12))
                    $0.closeSubpath()
                }
            case .grok:
                // 斜着的星环
                var ring = context
                ring.translateBy(x: 50, y: 24)
                ring.rotate(by: .degrees(-16))
                ring.stroke(Path(ellipseIn: CGRect(x: -36, y: -8, width: 72, height: 16)), with: .color(accent), lineWidth: 3.6)
            case .claude:
                // 贝雷帽与圆框眼镜
                ellipse(accent, 22, 10, 52, 22)
                box(accent, 45, 5, 5, 9, 2.5)
                for x in [36.0, 52.0] {
                    context.stroke(Path(ellipseIn: CGRect(x: x, y: 49, width: 12, height: 12)), with: .color(cloth), lineWidth: 2.2)
                }
            }
        }
    }
}
