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
}
