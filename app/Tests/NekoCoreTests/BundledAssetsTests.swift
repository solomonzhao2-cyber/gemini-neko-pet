import Foundation
import Testing
@testable import NekoCore

@Suite("发布版自带模型与动作")
struct BundledAssetsTests {
    @Test("首次放好文件；已有同名文件不覆盖；没有自带目录时什么也不做")
    func installsWithoutOverwriting() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("neko-bundle-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        let bundle = base.appendingPathComponent("vrm_bundle")
        for folder in ["models", "animations"] {
            try fm.createDirectory(at: bundle.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try Data("new".utf8).write(to: bundle.appendingPathComponent("models/a.vrm"))
        try Data("walk".utf8).write(to: bundle.appendingPathComponent("animations/w.vrma"))

        let catalog = VRMModelCatalog(rootURL: base.appendingPathComponent("vrm"))
        catalog.ensureDirectoriesExist()
        catalog.installBundledAssets(from: base.appendingPathComponent("missing"))
        #expect(catalog.scanModels().isEmpty)

        catalog.installBundledAssets(from: bundle)
        #expect(catalog.scanModels().map(\.relativePath) == ["a.vrm"])
        #expect(catalog.scanAnimations() == ["w.vrma"])

        let mine = catalog.modelsDirectoryURL.appendingPathComponent("a.vrm")
        try Data("mine".utf8).write(to: mine)
        catalog.installBundledAssets(from: bundle)
        #expect(try String(contentsOf: mine, encoding: .utf8) == "mine")
        #expect(try fm.contentsOfDirectory(atPath: catalog.modelsDirectoryURL.path) == ["a.vrm"])
    }

    @Test("升级时换掉旧安装包放的模型，用户自己的不动")
    func replacesOnlySupersededFiles() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("neko-bundle-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        let bundle = base.appendingPathComponent("vrm_bundle")
        try fm.createDirectory(at: bundle.appendingPathComponent("models"), withIntermediateDirectories: true)
        let catalog = VRMModelCatalog(rootURL: base.appendingPathComponent("vrm"))
        catalog.ensureDirectoriesExist()
        for name in ["old.vrm", "mine.vrm"] {
            try Data("new version".utf8).write(to: bundle.appendingPathComponent("models/\(name)"))
        }
        let old = catalog.modelsDirectoryURL.appendingPathComponent("old.vrm")
        let mine = catalog.modelsDirectoryURL.appendingPathComponent("mine.vrm")
        try Data("abc".utf8).write(to: old)
        try Data("mine".utf8).write(to: mine)

        // "abc" 的 SHA-256
        catalog.installBundledAssets(from: bundle, superseded: ["ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"])
        #expect(try String(contentsOf: old, encoding: .utf8) == "new version")
        #expect(try String(contentsOf: mine, encoding: .utf8) == "mine")
        #expect(try fm.contentsOfDirectory(atPath: catalog.modelsDirectoryURL.path).sorted() == ["mine.vrm", "old.vrm"])
    }

    @Test("直读包内 vrm_bundle：用户目录为空时不短路且免复制；同名去重；仅在包内有新版时移除遗留旧副本")
    func directReadBundledAssetsAndSafeSupersededCleanup() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("neko-direct-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        let bundle = base.appendingPathComponent("vrm_bundle")
        let userRoot = base.appendingPathComponent("vrm")
        for folder in ["models", "animations"] {
            try fm.createDirectory(at: bundle.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try Data("new-bundled".utf8).write(to: bundle.appendingPathComponent("models/gemini_tripo.vrm"))
        try Data("claude".utf8).write(to: bundle.appendingPathComponent("models/claude_lady.vrm"))
        try Data("walk".utf8).write(to: bundle.appendingPathComponent("animations/Walk_Loop.vrma"))

        // 1) 用户目录尚未创建时也能直读包内资源，且不在用户目录留下副本
        let directCatalog = VRMModelCatalog(rootURL: userRoot, bundledRootURL: bundle)
        #expect(directCatalog.scanModels().map(\.relativePath) == ["claude_lady.vrm", "gemini_tripo.vrm"])
        #expect(directCatalog.scanAnimations() == ["Walk_Loop.vrma"])
        #expect(!fm.fileExists(atPath: userRoot.path))

        // 2) 用户目录有同名自定义覆盖与额外模型时，合并去重不翻倍
        directCatalog.ensureDirectoriesExist()
        let userGemini = directCatalog.modelsDirectoryURL.appendingPathComponent("gemini_tripo.vrm")
        let userExtra = directCatalog.modelsDirectoryURL.appendingPathComponent("custom.vrm")
        try Data("abc".utf8).write(to: userGemini) // 模拟旧安装包副本（SHA-256 命中）
        try Data("abc".utf8).write(to: userExtra)  // 模拟包内不存在的自定义文件
        #expect(directCatalog.scanModels().map(\.relativePath) == ["claude_lady.vrm", "custom.vrm", "gemini_tripo.vrm"])

        // 3) 无 bundledRootURL 的自编译环境绝不误删用户唯一模型
        let selfBuiltCatalog = VRMModelCatalog(rootURL: userRoot, bundledRootURL: nil)
        selfBuiltCatalog.removeSupersededUserCopies(superseded: ["ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"])
        #expect(fm.fileExists(atPath: userGemini.path))

        // 4) 有 bundledRootURL 时只移除包内存在新版替代的旧副本，包内无替代的 custom.vrm 完好保留
        directCatalog.removeSupersededUserCopies(superseded: ["ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"])
        #expect(!fm.fileExists(atPath: userGemini.path))
        #expect(fm.fileExists(atPath: userExtra.path))
        #expect(directCatalog.scanModels().map(\.relativePath) == ["claude_lady.vrm", "custom.vrm", "gemini_tripo.vrm"])
    }
}
