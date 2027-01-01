import CryptoKit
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

/// 本地 3D VRM 模型目录扫描器（优先读用户目录，缺失直读 App 内置 vrm_bundle，绝不把大体积模型写入 Git 仓库）
public struct VRMModelCatalog: Sendable {
    public let rootURL: URL
    public let bundledRootURL: URL?

    public init(
        rootURL: URL = VRMModelCatalog.defaultRootURL,
        bundledRootURL: URL? = nil
    ) {
        self.rootURL = rootURL
        self.bundledRootURL = bundledRootURL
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

    public func ensureDirectoriesExist() {
        let fm = FileManager.default
        try? fm.createDirectory(at: modelsDirectoryURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: animationsDirectoryURL, withIntermediateDirectories: true)

        let readmeURL = rootURL.appendingPathComponent("README.txt")
        let header = "双子猫娘 - 本地 3D VRM 模型与动作目录说明"
        let shouldWriteReadme: Bool
        if !fm.fileExists(atPath: readmeURL.path) {
            shouldWriteReadme = true
        } else if let existing = try? String(contentsOf: readmeURL, encoding: .utf8),
                  existing.hasPrefix(header) {
            shouldWriteReadme = true
        } else {
            shouldWriteReadme = false
        }
        if shouldWriteReadme {
            let guide = """
            \(header)
            ==================================================
            内置 3D 模型与动作随「双子猫娘」安装包直接读取（本目录留空属正常，不会重复占用磁盘）。
            如需替换或放入自定义模型与动作：
            1. models/ 目录：放置自定义 .vrm 模型（同名文件优先覆盖内置模型）。
            2. animations/ 目录：放置自定义 .vrma 动作（同名文件优先覆盖内置动作）。
            3. 切换角色与外观模式请在应用内打开「设置 -> 外观与模型」。
            """
            if (try? String(contentsOf: readmeURL, encoding: .utf8)) != guide {
                try? Data(guide.utf8).write(to: readmeURL, options: .atomic)
            }
        }
    }

    /// 以前安装包自带过、后来改进了的文件（SHA-256）；升级时只替换和它们一模一样的
    public static let supersededBundledHashes: Set<String> = [
        "0e86cb933938e21cd8a5f4dc824c6f16c84b66661bca2d841e78c28cdf4e0e7a" // v0.1.0～v0.1.2 的 gemini_tripo.vrm
    ]

    /// 把发布版安装包自带的模型和动作放进本地目录；已有同名文件不动，除非它就是旧安装包放的
    public func installBundledAssets(from bundleRoot: URL, superseded: Set<String> = supersededBundledHashes) {
        let fm = FileManager.default
        for (folder, target) in [("models", modelsDirectoryURL), ("animations", animationsDirectoryURL)] {
            let source = bundleRoot.appendingPathComponent(folder, isDirectory: true)
            guard let names = try? fm.contentsOfDirectory(atPath: source.path) else { continue }
            for name in names where !name.hasPrefix(".") {
                let destination = target.appendingPathComponent(name)
                let exists = fm.fileExists(atPath: destination.path)
                if exists && !Self.isSuperseded(destination, by: source.appendingPathComponent(name), hashes: superseded) { continue }
                // 先拷成临时名再改名，中途退出不会留下半个模型
                let partial = target.appendingPathComponent(".\(name).partial")
                try? fm.removeItem(at: partial)
                do {
                    try fm.copyItem(at: source.appendingPathComponent(name), to: partial)
                    if exists {
                        _ = try fm.replaceItemAt(destination, withItemAt: partial)
                    } else {
                        try fm.moveItem(at: partial, to: destination)
                    }
                } catch {
                    fputs("[VRMModelCatalog] 放置自带文件 \(name) 失败: \(error.localizedDescription)\n", stderr)
                }
            }
        }
    }

    /// 大小一样就当已是新版，不用每次启动都算一遍
    private static func isSuperseded(_ installed: URL, by bundled: URL, hashes: Set<String>) -> Bool {
        let size = { (url: URL) in (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize }
        guard size(installed) != size(bundled),
              let data = try? Data(contentsOf: installed, options: .mappedIfSafe) else { return false }
        return hashes.contains(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }

    /// 仅当安装包内存在同名新版文件时，移除用户目录中命中旧版哈希的遗留安装包副本（让其自动回退直读包内新版，绝不误删自定义模型或自编译用户唯一模型）
    public func removeSupersededUserCopies(superseded: Set<String> = supersededBundledHashes) {
        guard let bundledRootURL else { return }
        let fm = FileManager.default
        for (folder, userDir) in [("models", modelsDirectoryURL), ("animations", animationsDirectoryURL)] {
            let bundledDir = bundledRootURL.appendingPathComponent(folder, isDirectory: true)
            guard let bundledNames = try? fm.contentsOfDirectory(atPath: bundledDir.path) else { continue }
            for name in bundledNames where !name.hasPrefix(".") {
                let userFile = userDir.appendingPathComponent(name)
                let bundledFile = bundledDir.appendingPathComponent(name)
                guard fm.fileExists(atPath: userFile.path),
                      fm.fileExists(atPath: bundledFile.path),
                      Self.isSuperseded(userFile, by: bundledFile, hashes: superseded) else { continue }
                try? fm.removeItem(at: userFile)
            }
        }
    }

    /// 扫描用户目录与安装包内置 animations/ 下所有 .vrma 动捕动作文件（用户目录优先并去重）
    public func scanAnimations() -> [String] {
        var names = Set<String>()
        let roots: [URL] = [animationsDirectoryURL] + (bundledRootURL.map { [$0.appendingPathComponent("animations", isDirectory: true)] } ?? [])
        let fm = FileManager.default
        for dir in roots {
            guard fm.fileExists(atPath: dir.path),
                  let items = try? fm.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                  ) else {
                continue
            }
            for item in items where item.pathExtension.lowercased() == "vrma" {
                names.insert(item.lastPathComponent)
            }
        }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public func scanModels() -> [VRMModelDescriptor] {
        var byPath: [String: VRMModelDescriptor] = [:]
        // 先扫描内置目录，再扫描用户目录覆盖同名项，避免短路且保证用户自定义模型优先
        let roots: [URL] = (bundledRootURL.map { [$0.appendingPathComponent("models", isDirectory: true)] } ?? []) + [modelsDirectoryURL]
        let fm = FileManager.default
        for dir in roots {
            guard fm.fileExists(atPath: dir.path),
                  let enumerator = fm.enumerator(
                    at: dir,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                  ) else {
                continue
            }
            let basePath = dir.standardizedFileURL.path
            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension.lowercased() == "vrm",
                      !Self.retiredFilenames.contains(fileURL.lastPathComponent.lowercased()) else { continue }
                let fullPath = fileURL.standardizedFileURL.path
                guard fullPath.hasPrefix(basePath + "/") else { continue }
                let relative = String(fullPath.dropFirst(basePath.count + 1))
                let display = fileURL.deletingPathExtension().lastPathComponent
                byPath[relative] = VRMModelDescriptor(relativePath: relative, displayName: display)
            }
        }
        return byPath.values.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
    }

    /// 默认角色 Gemini 娘的模型
    public static let defaultModelFilename = "gemini_tripo.vrm"
    /// Gemini 娘的和服皮肤，口吻和日常一样
    public static let kimonoModelFilename = "gemini_kimono.vrm"
    /// 内置 4 角色标准模型文件名（单一真值源，供启动校验与脱敏诊断复用）
    public static let builtInCharacterModelFilenames: Set<String> = [
        defaultModelFilename,
        PersonaVoice.ladyModelFilename,
        PersonaVoice.dragonModelFilename,
        PersonaVoice.whaleModelFilename,
    ]

    /// 判定启动时是否需要将当前选中的角色模型重置回默认 Gemini 娘
    public static func shouldResetSelectedVRMModel(
        selected: String?,
        availableModels: [String],
        renderMode: RenderMode,
        isFirstLaunch: Bool
    ) -> Bool {
        if isFirstLaunch { return true }
        guard let selected, !selected.isEmpty else { return true }
        if renderMode == .vrm {
            return !availableModels.contains(selected)
        }
        // 非 3D 模式（动画版 / 简洁模式）使用内置 2D 素材，保留 4 个内置标准角色不因缺局部 .vrm 误回退；
        // 停用老模型（如 claude_tripo.vrm）或已删除自定义模型则安全重置
        if builtInCharacterModelFilenames.contains(selected) {
            return false
        }
        return !availableModels.contains(selected)
    }

    // WHY-NOT: 最早试做的粉头发猫娘（尾巴翅膀是拼上去的），用户嫌诡异，不许再出现；文件不删，只是不认。
    private static let retiredFilenames: Set<String> = [
        "gemini_loli.vrm", "gemini_maiden.vrm", "gemini_mature.vrm", "geminineko.vrm", "vrm1_sample.vrm"
    ]

    /// 选中的模型还在就用它，没选或文件没了用 Gemini 娘，再没有就用第一个
    public func resolveActiveModel(preferredRelativePath: String?) -> VRMModelDescriptor? {
        let all = scanModels()
        if let preferred = preferredRelativePath,
           let matched = all.first(where: { $0.relativePath == preferred }) {
            return matched
        }
        return all.first { $0.relativePath == Self.defaultModelFilename } ?? all.first
    }
}
