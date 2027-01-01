import NekoAssets
import NekoCore
import SwiftUI

/// 可选角色；还没做出来的只露黑色人影和「敬请期待」，不写名字
/// WHY-NOT: 人影只用作者允许再创作的原画涂黑，别用各家公司的标志或网上同人图；也别用图形拼，用户嫌丑。
enum PetCharacter: String, CaseIterable, Identifiable {
    case gemini
    case claude
    case gpt
    case deepseek
    case upcoming

    var id: String { rawValue }

    /// 卡片上摆出来的角色。「敬请期待」先收起：现在的人影就是 GPT 娘，换成下一位的再放回来
    static let shown = allCases.filter { $0 != .upcoming }

    var title: String {
        switch self {
        case .gemini: return "Gemini"
        case .claude: return "Claude"
        case .gpt: return "GPT"
        case .deepseek: return "大肥鱼"
        case .upcoming: return "敬请期待"
        }
    }

    var tooltipTitle: String {
        switch self {
        case .deepseek: return "大肥鱼（DeepSeek 鲸娘）"
        default: return title
        }
    }

    /// 对应的模型文件名；nil 表示还没做出来
    var modelFilename: String? {
        switch self {
        case .gemini: return VRMModelCatalog.defaultModelFilename
        case .claude: return PersonaVoice.ladyModelFilename
        case .gpt: return PersonaVoice.dragonModelFilename
        case .deepseek: return PersonaVoice.whaleModelFilename
        case .upcoming: return nil
        }
    }

    /// 这个角色有没有这种模式；没有的在设置里灰掉
    func supports(_ mode: RenderMode) -> Bool {
        switch self {
        case .gemini, .claude, .gpt, .deepseek: return true
        case .upcoming: return false
        }
    }

    /// 桌面上现在是谁
    static func current(in config: AppConfig) -> PetCharacter {
        switch config.personaVoice {
        case .neko: return .gemini
        case .lady: return .claude
        case .dragon: return .gpt
        case .whale: return .deepseek
        }
    }

    /// 能换的皮肤，第一套就是平时的样子
    var skins: [PetSkin] {
        switch self {
        case .gemini:
            return [
                PetSkin(title: "日常", modelFilename: VRMModelCatalog.defaultModelFilename, imageStem: "gemini_daily"),
                PetSkin(title: "和服", modelFilename: VRMModelCatalog.kimonoModelFilename, imageStem: "gemini_kimono")
            ]
        case .claude: return [PetSkin(title: "日常", modelFilename: PersonaVoice.ladyModelFilename, imageStem: "claude_daily")]
        case .gpt: return [PetSkin(title: "日常", modelFilename: PersonaVoice.dragonModelFilename, imageStem: "gpt_daily")]
        case .deepseek: return [PetSkin(title: "日常", modelFilename: PersonaVoice.whaleModelFilename, imageStem: "deepseek_daily")]
        case .upcoming: return []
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
        case .deepseek: image = PetAssetLoader.loadStageImage(folder: "deepseek", stem: "idle")
        case .upcoming: image = PetAssetLoader.loadStageImage(folder: "coming", stem: "silhouette")
        }
        Self.portraitCache[self] = image
        return image
    }
}

/// 一套皮肤：同一个角色换一个 3D 模型。除了日常那套，动画版和简洁模式都没有图
struct PetSkin: Identifiable {
    let title: String
    let modelFilename: String
    let imageStem: String

    var id: String { modelFilename }

    @MainActor private static var imageCache: [String: NSImage] = [:]

    @MainActor var image: NSImage? {
        if let cached = Self.imageCache[imageStem] { return cached }
        let image = PetAssetLoader.loadStageImage(folder: "skins", stem: imageStem)
        Self.imageCache[imageStem] = image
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
                    PortraitTile(
                        title: character.title,
                        helpText: character.tooltipTitle,
                        image: character.portrait,
                        note: note(for: character, path: path),
                        isSelected: isSelected(character, path: path),
                        isReady: character.modelFilename != nil
                    ) {
                        // 已经在用就别重新加载一遍模型
                        if isSelected(character, path: path) { return }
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

    private func isSelected(_ character: PetCharacter, path: String?) -> Bool {
        guard path != nil else { return false }
        if viewModel.config.renderMode != .vrm { return character == .current(in: viewModel.config) }
        // 换了皮肤也还是她
        return character.skins.contains { $0.modelFilename == viewModel.config.selectedVRMModel }
    }

    private func note(for character: PetCharacter, path: String?) -> String {
        if character.modelFilename == nil { return "" }
        if path == nil { return "缺模型文件" }
        let active = isSelected(character, path: path)
        if character == .deepseek {
            return active ? "DeepSeek · 使用中" : "DeepSeek"
        }
        return active ? "使用中" : "点击使用"
    }
}

/// 「选皮肤」卡片：跟着当前角色走，没有第二套的放一张灰的
struct SkinSettingsCard: View {
    let viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    private var character: PetCharacter { .current(in: viewModel.config) }
    private var is3D: Bool { viewModel.config.renderMode == .vrm }
    /// 没有模型文件的皮肤不摆出来：公开版不带和服
    private var skins: [PetSkin] { character.skins.filter { isDaily($0) || isReady($0) } }

    /// 只有 1 套日常皮肤且未切到其他皮肤时隐藏空壳卡片，避免白占 160pt 空间显示灰框；有第 2 套皮肤时自动出现
    private var shouldShowCard: Bool {
        if skins.count >= 2 { return true }
        guard is3D, let selected = viewModel.config.selectedVRMModel,
              let daily = character.skins.first else { return false }
        return selected != daily.modelFilename && skins.contains { $0.modelFilename == selected }
    }

    var body: some View {
        if shouldShowCard {
            SettingsSectionCard(title: "选皮肤") {
                HStack(spacing: 8) {
                    ForEach(skins) { skin in
                        let ready = isReady(skin)
                        PortraitTile(
                            title: skin.title,
                            image: skin.image,
                            note: note(for: skin),
                            isSelected: ready && isWorn(skin),
                            isReady: ready
                        ) {
                            if viewModel.config.selectedVRMModel == skin.modelFilename && isWorn(skin) { return }
                            callbacks.onSelectVRMModel(skin.modelFilename)
                        }
                    }
                    if skins.count < 2 {
                        PortraitTile(title: "暂无其他皮肤", image: nil, systemImage: "tshirt", note: "", isSelected: false, isReady: false) {}
                    }
                }
            }
        }
    }

    private func isDaily(_ skin: PetSkin) -> Bool { skin.id == character.skins.first?.id }

    private func isReady(_ skin: PetSkin) -> Bool {
        if !is3D && isDaily(skin) { return true }
        return viewModel.availableVRMModels.contains { $0.relativePath == skin.modelFilename }
    }

    /// 动画版和简洁模式只有日常的图，画面上穿的就是日常
    private func isWorn(_ skin: PetSkin) -> Bool {
        is3D ? viewModel.config.selectedVRMModel == skin.modelFilename : isDaily(skin)
    }

    private func note(for skin: PetSkin) -> String {
        if !isReady(skin) { return "缺模型文件" }
        if isWorn(skin) { return "使用中" }
        return is3D ? "点击使用" : "点击换到 3D"
    }
}

private struct PortraitTile: View {
    let title: String
    var helpText: String? = nil
    let image: NSImage?
    var systemImage = "person.fill"
    let note: String
    let isSelected: Bool
    let isReady: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                portrait
                    .frame(height: 94)
                    .opacity(isReady ? 1 : 0.4)
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isReady ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(note.isEmpty ? " " : note)
                    .font(.system(size: 10))
                    .foregroundStyle(isSelected ? NekoTheme.accentBright(for: colorScheme) : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 4)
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
        .help(helpText ?? title)
        .accessibilityLabel(note.isEmpty ? (helpText ?? title) : "\(helpText ?? title)，\(note)")
    }

    @ViewBuilder private var portrait: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
        } else {
            Image(systemName: systemImage)
                .font(.system(size: 40))
                .foregroundStyle(Color.secondary)
        }
    }
}
