import NekoCore
import SwiftUI

/// 可选角色；还没做出来的只露黑色人影和「敬请期待」，不写名字
/// WHY-NOT: 人影只用作者允许再创作的原画涂黑，别用各家公司的标志或网上同人图；也别用图形拼，用户嫌丑。
enum PetCharacter: String, CaseIterable, Identifiable {
    case gemini
    case claude
    case gpt
    case upcoming

    var id: String { rawValue }

    /// 卡片上摆出来的角色。「敬请期待」先收起：现在的人影就是 GPT 娘，换成下一位的再放回来
    static let shown = allCases.filter { $0 != .upcoming }

    var title: String {
        switch self {
        case .gemini: return "Gemini 娘"
        case .claude: return "Claude 娘"
        case .gpt: return "GPT 娘"
        case .upcoming: return "敬请期待"
        }
    }

    /// 对应的模型文件名；nil 表示还没做出来
    var modelFilename: String? {
        switch self {
        case .gemini: return VRMModelCatalog.defaultModelFilename
        case .claude: return PersonaVoice.ladyModelFilename
        case .gpt: return PersonaVoice.dragonModelFilename
        case .upcoming: return nil
        }
    }

    /// 这个角色有没有这种模式；没有的在设置里灰掉
    func supports(_ mode: RenderMode) -> Bool {
        switch self {
        case .gemini, .claude, .gpt: return true
        case .upcoming: return false
        }
    }

    /// 桌面上现在是谁
    static func current(in config: AppConfig) -> PetCharacter {
        switch config.personaVoice {
        case .neko: return .gemini
        case .lady: return .claude
        case .dragon: return .gpt
        }
    }

    @MainActor private static var portraitCache: [PetCharacter: NSImage] = [:]

    /// 卡片上的人物图
    @MainActor var portrait: NSImage? {
        if let cached = Self.portraitCache[self] { return cached }
        let image: NSImage?
        switch self {
        case .gemini: image = PetAssetLoader.loadStageImage(folder: "gemini", stem: "idle")
        case .claude: image = PetAssetLoader.loadStageImage(folder: "claude", stem: "idle")
        case .gpt: image = PetAssetLoader.loadStageImage(folder: "gpt", stem: "idle")
        case .upcoming: image = PetAssetLoader.loadStageImage(folder: "coming", stem: "silhouette")
        }
        Self.portraitCache[self] = image
        return image
    }
}

/// 「选角色」卡片
struct CharacterSettingsCard: View {
    let viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    var body: some View {
        SettingsSectionCard(title: "选角色") {
            HStack(spacing: 8) {
                ForEach(PetCharacter.shown) { character in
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
        // 简洁模式和动画版用的是自带的图，不需要 3D 模型
        let mode = viewModel.config.renderMode
        if mode != .vrm && character.supports(mode) { return filename }
        return viewModel.availableVRMModels.first { $0.relativePath == filename }?.relativePath
    }

    private func isSelected(_ path: String?) -> Bool {
        guard let path else { return false }
        if viewModel.config.renderMode != .vrm {
            return path == PetCharacter.current(in: viewModel.config).modelFilename
        }
        return viewModel.config.renderMode == .vrm && viewModel.config.selectedVRMModel == path
    }

    private func note(for character: PetCharacter, path: String?) -> String {
        if character.modelFilename == nil { return "" }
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
                CharacterPortrait(character: character, isReady: isReady)
                    .frame(height: 104)
                Text(character.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isReady ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(note.isEmpty ? " " : note)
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
        .help(character.title)
        .accessibilityLabel(note.isEmpty ? character.title : "\(character.title)，\(note)")
    }
}

/// 做好的角色用 Q 版立绘，没做好的用原画压暗的人影
private struct CharacterPortrait: View {
    let character: PetCharacter
    let isReady: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let image = character.portrait {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                // 深色界面里再压暗一点，免得融进底色
                .brightness(!isReady && colorScheme == .dark ? -0.08 : 0)
        } else {
            Image(systemName: "person.fill")
                .font(.system(size: 40))
                .foregroundStyle(Color.secondary)
        }
    }
}
