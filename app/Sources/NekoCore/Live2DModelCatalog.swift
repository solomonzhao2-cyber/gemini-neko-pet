import Foundation

/// 渲染模式选项（Live2D 已取消，老配置里的 "evolution"、"auto" 自动换成还在的模式）
public enum RenderMode: String, Codable, Sendable, Equatable, CaseIterable {
    /// 3D VRM 引擎（Three.js + @pixiv/three-vrm + VRMA 动捕，支持三阶成长与三档节能）
    case vrm
    /// 动画版：每个角色一套 Q 版循环小动画
    case sprite
    /// 简洁模式：平时静止的 Q 版图，只管提醒，最省电
    case lite

    public var displayName: String {
        switch self {
        case .vrm: return "形象模式：3D VRM 模型（Three.js）"
        case .sprite: return "形象模式：动画版（Q 版动画 · 省电）"
        case .lite: return "形象模式：简洁模式（只管提醒 · 最省电）"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if raw == "evolution" {
            // 向后兼容历史配置：已废弃的 2D 网格微动自动平滑迁移至 2D 精灵动画
            self = .sprite
            return
        }
        if raw == "auto" {
            // Live2D 已取消，用过它的人换到 3D
            self = .vrm
            return
        }
        guard let parsed = RenderMode(rawValue: raw) else {
            self = .sprite
            return
        }
        self = parsed
    }
}

/// 扫描到的本地 Live2D 模型描述符
public struct Live2DModelDescriptor: Sendable, Equatable, Identifiable {
    public enum CubismVersion: String, Sendable, Equatable {
        case cubism4 = "cubism4"
        case cubism2 = "cubism2"
    }

    /// 相对于 live2d/models/ 的模型配置文件路径（例如 "mao_pro/mao_pro.model3.json"）
    public let relativePath: String
    /// 展示名（目录名或文件前缀）
    public let displayName: String
    public let cubismVersion: CubismVersion

    public var id: String { relativePath }

    public init(relativePath: String, displayName: String, cubismVersion: CubismVersion) {
        self.relativePath = relativePath
        self.displayName = displayName
        self.cubismVersion = cubismVersion
    }
}

/// 本地 Live2D 运行时与模型目录扫描器（仅读写 Application Support，绝不污染 Git 仓库）
public struct Live2DModelCatalog: Sendable {
    public let rootURL: URL

    public init(rootURL: URL = Live2DModelCatalog.defaultRootURL) {
        self.rootURL = rootURL
    }

    public static var defaultRootURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GeminiNekoPet/live2d", isDirectory: true)
    }

    public var runtimeDirectoryURL: URL {
        rootURL.appendingPathComponent("runtime", isDirectory: true)
    }

    public var modelsDirectoryURL: URL {
        rootURL.appendingPathComponent("models", isDirectory: true)
    }

    public var hasCubism4Core: Bool {
        FileManager.default.fileExists(
            atPath: runtimeDirectoryURL.appendingPathComponent("live2dcubismcore.min.js").path
        )
    }

    public var hasCubism2Core: Bool {
        FileManager.default.fileExists(
            atPath: runtimeDirectoryURL.appendingPathComponent("live2d.min.js").path
        )
    }

    /// 确保本地目录结构与简要说明文件就绪，方便用户一键打开目录投放模型
    public func ensureDirectoriesExist() {
        let fm = FileManager.default
        try? fm.createDirectory(at: runtimeDirectoryURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: modelsDirectoryURL, withIntermediateDirectories: true)

        let readmeURL = rootURL.appendingPathComponent("README.txt")
        if !fm.fileExists(atPath: readmeURL.path) {
            let guide = """
            双子猫娘 - 本地 Live2D 模型目录说明
            ==========================================
            1. runtime/ 目录：
               - 加载 Cubism 3/4/5 (.model3.json) 模型需放入 live2dcubismcore.min.js
               - 加载 Cubism 2 (.model.json) 老模型需放入 live2d.min.js
            2. models/ 目录：
               - 将解压后的任意 Live2D 模型文件夹直接放入此目录，例如：
                 models/my_catgirl/my_catgirl.model3.json
            3. 放好后打开「偏好设置 -> 外观与模型 -> 外部 Live2D 运行时」点击「重载」即可立即生效！
            """
            try? Data(guide.utf8).write(to: readmeURL, options: .atomic)
        }
    }

    /// 递归扫描 models/ 目录下的全部合法 .model3.json 与 .model.json 模型
    public func scanModels() -> [Live2DModelDescriptor] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: modelsDirectoryURL.path),
              let enumerator = fm.enumerator(
                at: modelsDirectoryURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        let basePath = modelsDirectoryURL.standardizedFileURL.path
        var results: [Live2DModelDescriptor] = []

        for case let fileURL as URL in enumerator {
            let lowerName = fileURL.lastPathComponent.lowercased()
            let version: Live2DModelDescriptor.CubismVersion?
            if lowerName.hasSuffix(".model3.json") {
                version = .cubism4
            } else if lowerName.hasSuffix(".model.json") || lowerName == "model.json" {
                version = .cubism2
            } else {
                version = nil
            }

            guard let version else { continue }
            let fullPath = fileURL.standardizedFileURL.path
            guard fullPath.hasPrefix(basePath + "/") else { continue }
            let relative = String(fullPath.dropFirst(basePath.count + 1))

            let parentName = fileURL.deletingLastPathComponent().lastPathComponent
            let fileStem = fileURL.lastPathComponent
                .replacingOccurrences(of: ".model3.json", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: ".model.json", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: ".json", with: "", options: .caseInsensitive)
            let display = (parentName == "models" || parentName.isEmpty) ? fileStem : parentName

            results.append(Live2DModelDescriptor(
                relativePath: relative,
                displayName: display,
                cubismVersion: version
            ))
        }

        return results.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
    }

    /// 检查给定模型是否具备对应版本的本地 Core 运行时
    public func isRunnable(_ model: Live2DModelDescriptor) -> Bool {
        switch model.cubismVersion {
        case .cubism4: return hasCubism4Core
        case .cubism2: return hasCubism2Core
        }
    }

    /// 按用户偏好挑选当前可用的模型（若偏好模型不存在或缺少 Core，自动回退首个可运行模型）
    public func resolveActiveModel(preferredRelativePath: String?) -> Live2DModelDescriptor? {
        let all = scanModels()
        if let preferred = preferredRelativePath,
           let matched = all.first(where: { $0.relativePath == preferred }),
           isRunnable(matched) {
            return matched
        }
        return all.first(where: { isRunnable($0) })
    }
}
