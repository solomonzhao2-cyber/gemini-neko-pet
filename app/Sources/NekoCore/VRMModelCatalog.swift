import Foundation

/// 扫描到的本地 3D VRM 模型描述符
public struct VRMModelDescriptor: Sendable, Equatable, Identifiable {
    /// 相对于 vrm/models/ 的模型文件路径（例如 "VRM1_Sample.vrm" 或 "maiden/neko.vrm"）
    public let relativePath: String
    /// 展示名（文件名去掉 .vrm）
    public let displayName: String

    public var id: String { relativePath }

    public init(relativePath: String, displayName: String) {
        self.relativePath = relativePath
        self.displayName = displayName
    }
}

/// 本地 3D VRM 模型目录扫描器（仅读写 Application Support，绝不把大体积模型写入 Git 仓库）
public struct VRMModelCatalog: Sendable {
    public let rootURL: URL

    public init(rootURL: URL = VRMModelCatalog.defaultRootURL) {
        self.rootURL = rootURL
    }

    public static var defaultRootURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GeminiNekoPet/vrm", isDirectory: true)
    }

    public var modelsDirectoryURL: URL {
        rootURL.appendingPathComponent("models", isDirectory: true)
    }

    public var animationsDirectoryURL: URL {
        rootURL.appendingPathComponent("animations", isDirectory: true)
    }

    public var accessoriesDirectoryURL: URL {
        rootURL.appendingPathComponent("accessories", isDirectory: true)
    }

    /// 外置 .glb 配饰单文件体积硬上限（10 MB），防止超大模型拖垮 WebKit 显存
    public static let maxCustomAccessoryBytes: Int = 10 * 1024 * 1024

    public func ensureDirectoriesExist() {
        let fm = FileManager.default
        try? fm.createDirectory(at: modelsDirectoryURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: animationsDirectoryURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: accessoriesDirectoryURL, withIntermediateDirectories: true)

        let readmeURL = rootURL.appendingPathComponent("README.txt")
        if !fm.fileExists(atPath: readmeURL.path) {
            let guide = """
            双子猫娘 - 本地 3D VRM 模型与动作目录说明
            ==================================================
            1. models/ 目录：
               - 直接把 VRoid Studio / VRoid Hub 导出的任意 .vrm（支持 VRM 0.x 与 VRM 1.0）文件放入 models/ 目录即可。
            2. animations/ 目录：
               - 存放标准 .vrma（VRM Animation）动捕动作文件，如 idle_loop.vrma / Walk_Loop.vrma / Stretch_Yawn.vrma 等。
               - 也可拖入任意自定义 .vrma 动作，在菜单栏一键试播。
            3. 放好后打开「偏好设置 -> 外观与模型 -> 3D VRM」选择模型或重开应用即可生效。
            """
            try? Data(guide.utf8).write(to: readmeURL, options: .atomic)
        }
    }

    /// 把发布版安装包自带的模型和动作放进本地目录；已有同名文件一律不动
    public func installBundledAssets(from bundleRoot: URL) {
        let fm = FileManager.default
        for (folder, target) in [("models", modelsDirectoryURL), ("animations", animationsDirectoryURL)] {
            let source = bundleRoot.appendingPathComponent(folder, isDirectory: true)
            guard let names = try? fm.contentsOfDirectory(atPath: source.path) else { continue }
            for name in names where !name.hasPrefix(".") {
                let destination = target.appendingPathComponent(name)
                guard !fm.fileExists(atPath: destination.path) else { continue }
                // 先拷成临时名再改名，中途退出不会留下半个模型
                let partial = target.appendingPathComponent(".\(name).partial")
                try? fm.removeItem(at: partial)
                do {
                    try fm.copyItem(at: source.appendingPathComponent(name), to: partial)
                    try fm.moveItem(at: partial, to: destination)
                } catch {
                    fputs("[VRMModelCatalog] 放置自带文件 \(name) 失败: \(error.localizedDescription)\n", stderr)
                }
            }
        }
    }

    /// 扫描本地 animations/ 目录下所有 .vrma 动捕动作文件（返回相对路径列表）
    public func scanAnimations() -> [String] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: animationsDirectoryURL.path),
              let items = try? fm.contentsOfDirectory(
                at: animationsDirectoryURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }
        return items
            .filter { $0.pathExtension.lowercased() == "vrma" }
            .map { $0.lastPathComponent }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// 扫描本地 vrm/accessories/ 下轻量 .glb 外置配饰（过滤超 10MB 巨型文件与逃逸符号链接）
    public func scanCustomAccessories() -> [String] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: accessoriesDirectoryURL.path),
              let enumerator = fm.enumerator(
                at: accessoriesDirectoryURL,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }
        let resolvedBase = accessoriesDirectoryURL.resolvingSymlinksInPath().standardizedFileURL.path
        let basePrefix = resolvedBase.hasSuffix("/") ? resolvedBase : (resolvedBase + "/")
        var results: [String] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == "glb" else { continue }
            let resolvedFile = fileURL.resolvingSymlinksInPath().standardizedFileURL
            guard resolvedFile.path.hasPrefix(basePrefix) else { continue }
            if let values = try? resolvedFile.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize, size > Self.maxCustomAccessoryBytes {
                continue
            }
            let relative = String(resolvedFile.path.dropFirst(basePrefix.count))
            if !relative.isEmpty {
                results.append(relative)
            }
        }
        return results.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public func scanModels() -> [VRMModelDescriptor] {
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
        var results: [VRMModelDescriptor] = []

        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == "vrm" else { continue }
            let fullPath = fileURL.standardizedFileURL.path
            guard fullPath.hasPrefix(basePath + "/") else { continue }
            let relative = String(fullPath.dropFirst(basePath.count + 1))
            let display = fileURL.deletingPathExtension().lastPathComponent
            results.append(VRMModelDescriptor(relativePath: relative, displayName: display))
        }

        return results.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
    }

    public func resolveActiveModel(preferredRelativePath: String?) -> VRMModelDescriptor? {
        let all = scanModels()
        if let preferred = preferredRelativePath,
           let matched = all.first(where: { $0.relativePath == preferred }) {
            return matched
        }
        return all.first
    }

    /// 约定好的 Gemini 三阶成长 VRM 文件名映射
    public static func growthStageFilename(for stage: PetGrowthStage) -> String {
        switch stage {
        case .kitten: return "gemini_loli.vrm"
        case .maiden: return "gemini_maiden.vrm"
        case .mature: return "gemini_mature.vrm"
        }
    }

    /// 判断路径是否为内置 Gemini 三阶成长系列模型（切换成长形态时应自动联动替换）
    public static func isGrowthStageModel(relativePath: String) -> Bool {
        let base = URL(fileURLWithPath: relativePath).lastPathComponent.lowercased()
        return PetGrowthStage.allCases.contains { growthStageFilename(for: $0) == base }
    }

    /// 按当前成长形态解析应加载的 3D VRM 模型：
    /// - 若 preferredRelativePath 非空且文件存在，尊重用户显式点选的固定模型；
    /// - 若 preferredRelativePath 为 nil（自动跟随三阶成长）或所选文件已不存在，按当前 stage 优先匹配 gemini_{loli,maiden,mature}.vrm，缺失时优雅降级。
    public func resolveModel(for stage: PetGrowthStage, preferredRelativePath: String?) -> VRMModelDescriptor? {
        let all = scanModels()
        guard !all.isEmpty else { return nil }

        if let preferred = preferredRelativePath,
           let matched = all.first(where: { $0.relativePath == preferred }) {
            return matched
        }

        let targetFilename = Self.growthStageFilename(for: stage)
        if let stageMatched = all.first(where: {
            URL(fileURLWithPath: $0.relativePath).lastPathComponent.lowercased() == targetFilename
        }) {
            return stageMatched
        }

        // 缺失对应阶段时优先回退至任一 Gemini 基准模型（首选 maiden），再回退首个可用模型
        let fallbackOrder = ["gemini_maiden.vrm", "gemini_loli.vrm", "gemini_mature.vrm"]
        for name in fallbackOrder {
            if let hit = all.first(where: {
                URL(fileURLWithPath: $0.relativePath).lastPathComponent.lowercased() == name
            }) {
                return hit
            }
        }
        return all.first
    }
}
