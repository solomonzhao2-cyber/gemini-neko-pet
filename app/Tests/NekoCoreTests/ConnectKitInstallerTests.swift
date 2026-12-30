import Foundation
import Testing
@testable import NekoCore

@Suite("接入脚本放置")
struct ConnectKitInstallerTests {
    @Test("脚本可执行、不带隔离标记；新版会换上，没有来源时不动")
    func installsCleanCopies() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("neko-connect-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("src"), target = root.appendingPathComponent("dst")
        let script = source.appendingPathComponent("plugin/hooks/dispatch.sh")
        try fm.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("v1".utf8).write(to: script)
        let mark = "0083;0;Safari;"
        #expect(setxattr(script.path, "com.apple.quarantine", mark, mark.utf8.count, 0, 0) == 0)

        ConnectKitInstaller.install(from: root.appendingPathComponent("none"), to: target)
        #expect(!fm.fileExists(atPath: target.path))

        ConnectKitInstaller.install(from: source, to: target)
        let placed = target.appendingPathComponent("plugin/hooks/dispatch.sh")
        #expect(fm.isExecutableFile(atPath: placed.path))
        #expect(getxattr(placed.path, "com.apple.quarantine", nil, 0, 0, 0) == -1)

        try Data("v2".utf8).write(to: script)
        let staleSessionStart = target.appendingPathComponent("plugin/hooks/session_start.sh")
        try Data("legacy".utf8).write(to: staleSessionStart)
        #expect(fm.fileExists(atPath: staleSessionStart.path))

        ConnectKitInstaller.install(from: source, to: target)
        #expect(try String(contentsOf: placed, encoding: .utf8) == "v2")
        #expect(fm.isExecutableFile(atPath: placed.path))
        #expect(!fm.fileExists(atPath: staleSessionStart.path))
    }
}
