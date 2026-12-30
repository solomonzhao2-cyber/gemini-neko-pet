import Foundation
import Testing
@testable import NekoCore

@Suite("一键接入 AI 工具")
struct AgentConnectorTests {
    /// 临时用户目录 + 仓库里真正随包发布的接入脚本
    private func makeSandbox() throws -> (home: URL, kit: URL, connector: AgentConnector) {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("neko-agent-\(UUID().uuidString)")
        let kit = home.appendingPathComponent("Library/Application Support/GeminiNekoPet/connect")
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        try fm.createDirectory(at: kit.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        try fm.copyItem(at: repo.appendingPathComponent("plugin"), to: kit.appendingPathComponent("plugin"))
        for name in ["install_claude_hook.sh", "install_codex_hook.sh"] {
            try fm.copyItem(at: repo.appendingPathComponent("scripts/\(name)"), to: kit.appendingPathComponent("scripts/\(name)"))
        }
        return (home, kit, AgentConnector(home: home, kit: kit))
    }

    @Test("改设置文件的几家：没装时不动；接入保留别人的设置；脚本丢了能认出来；取消后还原", arguments: [
        (AgentKind.claudeCode, ".claude", "settings.json"), (.codex, ".codex", "hooks.json"),
        (.workBuddy, ".workbuddy", "settings.json"), (.codeBuddy, ".codebuddy", "settings.json"),
        (.qoder, ".qoder", "settings.json"), (.qoder, ".qoder-cn", "settings.json")
    ])
    func hookTools(agent: AgentKind, directory: String, file: String) throws {
        let fm = FileManager.default
        let (home, kit, connector) = try makeSandbox()
        defer { try? fm.removeItem(at: home) }

        #expect(connector.status(of: agent) == .toolMissing)
        guard case .failed = connector.connect(agent) else { Issue.record("没装工具时应当失败"); return }
        #expect(!fm.fileExists(atPath: home.appendingPathComponent(directory).path))

        let settings = home.appendingPathComponent("\(directory)/\(file)")
        try fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = #"{"keep":"我的","hooks":{"Stop":[{"hooks":[{"type":"command","command":"/usr/bin/true"}]}]}}"#
        try Data(original.utf8).write(to: settings)
        #expect(connector.status(of: agent) == .disconnected)

        #expect(connector.connect(agent) == .done)
        #expect(connector.status(of: agent) == .connected)
        let text = try String(contentsOf: settings, encoding: .utf8)
        #expect(text.contains("我的") && text.contains("/usr/bin/true"))

        let script = kit.appendingPathComponent("plugin/hooks/dispatch.sh")
        let parked = kit.appendingPathComponent("parked.sh")
        try fm.moveItem(at: script, to: parked)
        #expect(connector.status(of: agent) == .broken)
        try fm.moveItem(at: parked, to: script)

        #expect(connector.disconnect(agent) == .done)
        #expect(connector.status(of: agent) == .disconnected)
        let restored = try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? NSDictionary
        #expect(restored == (try JSONSerialization.jsonObject(with: Data(original.utf8)) as? NSDictionary))
    }

    @Test("设置文件写坏时不覆盖，并给出看得懂的原因")
    func refusesBrokenSettings() throws {
        let (home, _, connector) = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: home) }
        let settings = home.appendingPathComponent(".claude/settings.json")
        try FileManager.default.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{坏的".utf8).write(to: settings)
        guard case .failed(let reason) = connector.connect(.claudeCode) else { Issue.record("坏文件应当拒绝"); return }
        #expect(reason.hasPrefix("目标文件不是合法 JSON"))
        #expect(try String(contentsOf: settings, encoding: .utf8) == "{坏的")
    }

    @Test("设置文件是软链接时改真实文件、链接还在；链接失效时不动")
    func keepsSymlinkedSettings() throws {
        let fm = FileManager.default
        let (home, _, connector) = try makeSandbox()
        defer { try? fm.removeItem(at: home) }
        let link = home.appendingPathComponent(".claude/settings.json")
        let real = home.appendingPathComponent("dotfiles/claude.json")
        for dir in [link, real] { try fm.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true) }
        try fm.createSymbolicLink(at: link, withDestinationURL: real)

        guard case .failed(let reason) = connector.connect(.claudeCode) else { Issue.record("失效的链接应当拒绝"); return }
        #expect(reason.contains("失效的软链接"))
        #expect(!fm.fileExists(atPath: real.path))

        try Data(#"{"keep":1}"#.utf8).write(to: real)
        #expect(connector.connect(.claudeCode) == .done)
        #expect(connector.status(of: .claudeCode) == .connected)
        #expect(try fm.destinationOfSymbolicLink(atPath: link.path) == real.path)
        #expect(try String(contentsOf: real, encoding: .utf8).contains("dispatch.sh"))
        // 少了弹权限的即时信号，就是旧版接入，再点一次就补上
        var root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: real)) as? [String: Any])
        var hooks = try #require(root["hooks"] as? [String: Any])
        #expect(hooks.removeValue(forKey: "PermissionRequest") != nil)
        root["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: root).write(to: real)
        #expect(connector.status(of: .claudeCode) == .outdated)
        #expect(connector.connect(.claudeCode) == .done)
        #expect(connector.status(of: .claudeCode) == .connected)
        #expect(connector.disconnect(.claudeCode) == .done)
        #expect(try fm.destinationOfSymbolicLink(atPath: link.path) == real.path)
        let after = try JSONSerialization.jsonObject(with: Data(contentsOf: real)) as? NSDictionary
        #expect(after == ["keep": 1])
    }

    @Test("Trae：补上 version，matcher 不写通配；取消后别人的配置还在")
    func traeFormat() throws {
        let (home, _, connector) = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: home) }
        let settings = home.appendingPathComponent(".trae-cn/hooks.json")
        try FileManager.default.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        #expect(connector.connect(.trae) == .done)
        #expect(connector.status(of: .trae) == .connected)
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any])
        #expect(root["version"] as? Int == 1)
        let hooks = try #require(root["hooks"] as? [String: [[String: Any]]])
        #expect(Set(hooks.keys) == ["UserPromptSubmit", "PreToolUse", "PostToolUse", "Notification", "Stop"])
        #expect(!hooks.values.joined().contains { $0["matcher"] as? String == "*" })
        #expect(connector.disconnect(.trae) == .done)
        #expect(connector.status(of: .trae) == .disconnected)
    }

    @Test("Qoder 国际版和国内版都装了：一起接，缺一个就不算接上")
    func qoderBothEditions() throws {
        let fm = FileManager.default
        let (home, _, connector) = try makeSandbox()
        defer { try? fm.removeItem(at: home) }
        try fm.createDirectory(at: home.appendingPathComponent(".qoder"), withIntermediateDirectories: true)
        #expect(connector.connect(.qoder) == .done)
        try fm.createDirectory(at: home.appendingPathComponent(".qoder-cn"), withIntermediateDirectories: true)
        #expect(connector.status(of: .qoder) == .disconnected)
        #expect(connector.connect(.qoder) == .done)
        #expect(connector.status(of: .qoder) == .connected)
        #expect(connector.disconnect(.qoder) == .done)
        #expect(connector.status(of: .qoder) == .disconnected)
    }

    @Test("Antigravity：只有 Gemini CLI 不算装了；失效链接能重接；取消只删链接；不认识的同名文件夹不碰")
    func antigravityPlugin() throws {
        let fm = FileManager.default
        let (home, kit, connector) = try makeSandbox()
        defer { try? fm.removeItem(at: home) }
        try fm.createDirectory(at: home.appendingPathComponent(".gemini"), withIntermediateDirectories: true)
        #expect(connector.status(of: .antigravity) == .toolMissing)
        try fm.createDirectory(at: home.appendingPathComponent(".gemini/antigravity"), withIntermediateDirectories: true)
        #expect(connector.status(of: .antigravity) == .disconnected)

        #expect(connector.connect(.antigravity) == .done)
        #expect(connector.status(of: .antigravity) == .connected)
        #expect(connector.disconnect(.antigravity) == .done)
        #expect(fm.isExecutableFile(atPath: kit.appendingPathComponent("plugin/hooks/dispatch.sh").path))

        let plugin = home.appendingPathComponent(".gemini/config/plugins/gemini-neko-pet")
        try fm.createSymbolicLink(at: plugin, withDestinationURL: home.appendingPathComponent("没了"))
        #expect(connector.status(of: .antigravity) == .broken)
        #expect(connector.connect(.antigravity) == .done)
        #expect(connector.status(of: .antigravity) == .connected)

        // 早期说明让人用 cp 复制的真实文件夹，也能取消
        try fm.removeItem(at: plugin)
        try fm.copyItem(at: kit.appendingPathComponent("plugin"), to: plugin)
        #expect(connector.disconnect(.antigravity) == .done)
        #expect(connector.status(of: .antigravity) == .disconnected)

        try fm.createDirectory(at: plugin, withIntermediateDirectories: true)
        try Data("别人的".utf8).write(to: plugin.appendingPathComponent("a.txt"))
        guard case .failed = connector.disconnect(.antigravity) else { Issue.record("不认识的文件夹不该删"); return }
        #expect(fm.fileExists(atPath: plugin.appendingPathComponent("a.txt").path))
    }

    @Test("Antigravity：插件开关被关掉时不谎报已接上，点一下只打开自己那一项并留备份")
    func antigravityPluginSwitchedOff() throws {
        let fm = FileManager.default
        let (home, _, connector) = try makeSandbox()
        defer { try? fm.removeItem(at: home) }
        try fm.createDirectory(at: home.appendingPathComponent(".gemini/antigravity"), withIntermediateDirectories: true)
        #expect(connector.connect(.antigravity) == .done)

        let folder = home.appendingPathComponent(".gemini/config")
        let config = folder.appendingPathComponent("config.json")
        func write(_ text: String) throws {
            try Data(text.utf8).write(to: config)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: config.path)
        }
        func backups() throws -> [String] { try fm.contentsOfDirectory(atPath: folder.path).filter { $0.contains(".bak.neko.") } }

        // 没提到我们，或者写着开：都算接上，也不去动文件
        try write(#"{"plugins":{"别家":{"enabled":false}}}"#)
        #expect(connector.status(of: .antigravity) == .connected)
        #expect(connector.connect(.antigravity) == .done)
        #expect(try backups().isEmpty)

        let off = """
        {
          "plugins": {
            "gmail": { "enabled": false },
            "gemini-neko-pet": {
              "enabled": false
            },
            "z": { "enabled": false }
          },
          "url": "a/b"
        }
        """
        try write(off)
        #expect(connector.status(of: .antigravity) == .disabled)
        #expect(connector.connect(.antigravity) == .done)
        #expect(connector.status(of: .antigravity) == .connected)
        let expected = off.replacingOccurrences(of: "\"gemini-neko-pet\": {\n      \"enabled\": false", with: "\"gemini-neko-pet\": {\n      \"enabled\": true")
        #expect(expected != off)
        #expect(try String(contentsOf: config, encoding: .utf8) == expected)
        #expect(try fm.attributesOfItem(atPath: config.path)[.posixPermissions] as? Int == 0o600)
        let saved = try #require(try backups().first)
        #expect(try String(contentsOf: folder.appendingPathComponent(saved), encoding: .utf8) == off)

        // 取消过再接，开关还关着也要一并打开
        #expect(connector.disconnect(.antigravity) == .done)
        try write(off)
        #expect(connector.connect(.antigravity) == .done)
        #expect(connector.status(of: .antigravity) == .connected)
    }

    @Test("Swift 工具表与 install_claude_hook.sh 的工具名和设置路径保持一致")
    func swiftTargetsMatchInstallScript() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let scriptText = try String(contentsOf: repo.appendingPathComponent("scripts/install_claude_hook.sh"), encoding: .utf8)
        var inCase = false
        var scriptTargets: [String: String] = [:]
        for raw in scriptText.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line == #"case "$TOOL" in"# { inCase = true; continue }
            if inCase && line == "esac" { break }
            guard inCase, !line.hasPrefix("*"),
                  let toolEnd = line.firstIndex(of: ")"),
                  let pathRange = line.range(of: #"DEFAULT_SETTINGS=""#),
                  let quoteEnd = line[pathRange.upperBound...].firstIndex(of: "\"") else { continue }
            let tool = String(line[..<toolEnd]).trimmingCharacters(in: .whitespaces)
            let normalized = String(line[pathRange.upperBound..<quoteEnd])
                .replacingOccurrences(of: "${CODEX_HOME:-$HOME/", with: "")
                .replacingOccurrences(of: "}/", with: "/")
                .replacingOccurrences(of: "$HOME/", with: "")
            scriptTargets[tool] = normalized
        }
        let swiftList = AgentKind.allCases.flatMap { AgentConnector.hookTargets(of: $0) }
        let swiftTargets = Dictionary(uniqueKeysWithValues: swiftList.map { ($0.tool, $0.path) })
        #expect(!scriptTargets.isEmpty)
        #expect(swiftList.count == swiftTargets.count)
        #expect(swiftTargets == scriptTargets)
    }
}
