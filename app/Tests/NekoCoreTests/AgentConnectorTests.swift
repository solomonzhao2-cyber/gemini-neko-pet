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

    @Test("只读配置文件 444 与只读目录 555 拒绝强改且不留垃圾备份，0600 敏感文件权限保留，含 $ 与单引号路径不误报 broken")
    func readOnlyProtectionPermissionsAndSpecialPathEscaping() throws {
        let fm = FileManager.default
        let (home, _, connector) = try makeSandbox()
        defer {
            // 清理前先恢复目录/文件权限，确保临时目录能删干净
            let roDir = home.appendingPathComponent(".codex")
            let roFile = home.appendingPathComponent(".claude/settings.json")
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: roDir.path)
            try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: roFile.path)
            try? fm.removeItem(at: home)
        }

        // 1) 444 只读文件拒绝修改且不生成备份
        let claudeDir = home.appendingPathComponent(".claude")
        let claudeSettings = claudeDir.appendingPathComponent("settings.json")
        try fm.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        try Data(#"{"keep":"readonly"}"#.utf8).write(to: claudeSettings)
        try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: claudeSettings.path)
        guard case .failed(let roReason) = connector.connect(.claudeCode) else {
            Issue.record("只读配置文件必须拒绝强改")
            return
        }
        #expect(roReason.contains("只读"))
        #expect(try String(contentsOf: claudeSettings, encoding: .utf8) == #"{"keep":"readonly"}"#)
        let claudeFiles = try fm.contentsOfDirectory(atPath: claudeDir.path)
        #expect(!claudeFiles.contains { $0.contains(".bak.") })

        // 2) 0600 敏感文件正常接入后仍严格保持 0600 权限且斜杠不转义
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: claudeSettings.path)
        #expect(connector.connect(.claudeCode) == .done)
        #expect(try fm.attributesOfItem(atPath: claudeSettings.path)[.posixPermissions] as? Int == 0o600)
        let savedText = try String(contentsOf: claudeSettings, encoding: .utf8)
        #expect(!savedText.contains("\\/"))

        // 3) 555 只读目录返回中文权限错误（无 Python Traceback）
        let codexDir = home.appendingPathComponent(".codex")
        try fm.createDirectory(at: codexDir, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: codexDir.path)
        guard case .failed(let dirReason) = connector.connect(.codex) else {
            Issue.record("只读目录应当失败")
            return
        }
        #expect(dirReason.contains("权限"))
        #expect(!dirReason.contains("Traceback"))

        // 4) 路径同时含 $ 和单引号 ' 时，写入后状态应为 connected（不误报 broken）
        let trickyBase = fm.temporaryDirectory.appendingPathComponent("neko-O'Brien$1-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: trickyBase) }
        let trickyHome = trickyBase.appendingPathComponent("home")
        let trickyKit = trickyBase.appendingPathComponent("kit")
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        try fm.createDirectory(at: trickyHome.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try fm.createDirectory(at: trickyKit, withIntermediateDirectories: true)
        try fm.copyItem(at: repo.appendingPathComponent("plugin"), to: trickyKit.appendingPathComponent("plugin"))
        let trickyConnector = AgentConnector(home: trickyHome, kit: trickyKit)
        #expect(trickyConnector.connect(.claudeCode) == .done)
        #expect(trickyConnector.status(of: .claudeCode) == .connected)
        #expect(trickyConnector.disconnect(.claudeCode) == .done)
        #expect(trickyConnector.status(of: .claudeCode) == .disconnected)
    }

    @Test("全 7 个工具：原生 Swift 与 install_claude_hook.sh 全周期（冷启动/混合安装/幂等/卸载/特殊路径）JSON 100% 一致")
    func swiftAndShellScriptProduceIdenticalHookJSON() throws {
        let fm = FileManager.default
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let scriptPath = repo.appendingPathComponent("scripts/install_claude_hook.sh").path
        let dispatchURL = repo.appendingPathComponent("plugin/hooks/dispatch.sh")

        // 从 AgentKind.allCases 动态推导全量工具，新增接入工具时自动纳入对拍防漂移
        let allTools = AgentKind.allCases.flatMap { AgentConnector.hookTargets(of: $0) }.map(\.tool)
        #expect(allTools.count == 7)

        let tmp = fm.temporaryDirectory.appendingPathComponent("neko-parity-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        func runShell(script: String, tool: String, settings: URL, action: String) throws {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/bash")
            proc.arguments = [script, "--tool", tool, "--settings", settings.path, action]
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try proc.run()
            proc.waitUntilExit()
            #expect(proc.terminationStatus == 0, "shell 脚本对工具 \(tool) 执行 \(action) 应当成功")
        }

        func readJSON(_ url: URL) throws -> NSDictionary {
            try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary)
        }

        for tool in allTools {
            // 沙箱 A：纯冷启动（文件尚不存在）→ 安装 → 卸载（校验空 hooks 整块清理与 Trae version 保留）
            let coldSwift = tmp.appendingPathComponent("\(tool)-cold-swift.json")
            let coldShell = tmp.appendingPathComponent("\(tool)-cold-shell.json")

            try HookConfigEditor.applyBatch(targets: [(tool: tool, settingsURL: coldSwift)], dispatchScriptURL: dispatchURL, install: true)
            try runShell(script: scriptPath, tool: tool, settings: coldShell, action: "--apply")
            #expect(try readJSON(coldSwift) == readJSON(coldShell), "工具 \(tool) 冷启动安装产出不一致")

            try HookConfigEditor.applyBatch(targets: [(tool: tool, settingsURL: coldSwift)], dispatchScriptURL: dispatchURL, install: false)
            try runShell(script: scriptPath, tool: tool, settings: coldShell, action: "--uninstall")
            let coldAfterSwift = try readJSON(coldSwift)
            let coldAfterShell = try readJSON(coldShell)
            #expect(coldAfterSwift == coldAfterShell, "工具 \(tool) 冷启动卸载产出不一致")
            #expect(coldAfterSwift["hooks"] == nil, "工具 \(tool) 纯冷启动卸载后应彻底清理空 hooks 键")
            if tool == "trae" {
                #expect(coldAfterSwift["version"] as? Int == 1, "Trae 卸载后应保留 version 字段")
            } else {
                #expect(coldAfterSwift.count == 0, "工具 \(tool) 纯冷启动卸载后应回到空对象")
            }

            // 沙箱 B：预置同事件第三方 Hook → 首次安装 → 幂等重装 → 卸载（保留第三方、清理仅含己方的事件）
            let mixSwift = tmp.appendingPathComponent("\(tool)-mix-swift.json")
            let mixShell = tmp.appendingPathComponent("\(tool)-mix-shell.json")
            let seed = #"{"keep":"中文/path","hooks":{"Stop":[{"hooks":[{"type":"command","command":"/usr/bin/true"}]}]}}"#
            try Data(seed.utf8).write(to: mixSwift)
            try Data(seed.utf8).write(to: mixShell)

            try HookConfigEditor.applyBatch(targets: [(tool: tool, settingsURL: mixSwift)], dispatchScriptURL: dispatchURL, install: true)
            try runShell(script: scriptPath, tool: tool, settings: mixShell, action: "--apply")
            let firstInstall = try readJSON(mixSwift)
            #expect(firstInstall == (try readJSON(mixShell)), "工具 \(tool) 混合首次安装产出不一致")

            // 幂等二次安装：两端结果彼此一致且与首次安装完全一致
            try HookConfigEditor.applyBatch(targets: [(tool: tool, settingsURL: mixSwift)], dispatchScriptURL: dispatchURL, install: true)
            try runShell(script: scriptPath, tool: tool, settings: mixShell, action: "--apply")
            let secondInstall = try readJSON(mixSwift)
            #expect(secondInstall == (try readJSON(mixShell)), "工具 \(tool) 幂等二次安装两端不一致")
            #expect(secondInstall == firstInstall, "工具 \(tool) 二次安装不应重复追加 Hook")

            // 卸载：保留第三方 Stop Hook 与 keep 字段，移除仅含己方的其他事件
            try HookConfigEditor.applyBatch(targets: [(tool: tool, settingsURL: mixSwift)], dispatchScriptURL: dispatchURL, install: false)
            try runShell(script: scriptPath, tool: tool, settings: mixShell, action: "--uninstall")
            let mixAfterSwift = try readJSON(mixSwift)
            let mixAfterShell = try readJSON(mixShell)
            #expect(mixAfterSwift == mixAfterShell, "工具 \(tool) 混合卸载产出不一致")
            #expect(mixAfterSwift["keep"] as? String == "中文/path")
            let remainingHooks = try #require(mixAfterSwift["hooks"] as? [String: Any])
            #expect(Set(remainingHooks.keys) == ["Stop"], "工具 \(tool) 卸载后应仅保留含第三方 Hook 的 Stop 事件")
        }

        // 沙箱 C：含空格、单引号与 $ 的特殊脚本路径下，quoteDispatchPath 与 shlex.quote 跨端对拍
        let trickyRoot = tmp.appendingPathComponent("neko O'Brien$1", isDirectory: true)
        let trickyScripts = trickyRoot.appendingPathComponent("scripts", isDirectory: true)
        let trickyPlugin = trickyRoot.appendingPathComponent("plugin", isDirectory: true)
        try fm.createDirectory(at: trickyScripts, withIntermediateDirectories: true)
        try fm.copyItem(at: repo.appendingPathComponent("scripts/install_claude_hook.sh"), to: trickyScripts.appendingPathComponent("install_claude_hook.sh"))
        try fm.copyItem(at: repo.appendingPathComponent("plugin"), to: trickyPlugin)
        let trickyScript = trickyScripts.appendingPathComponent("install_claude_hook.sh").path
        let trickyDispatch = trickyPlugin.appendingPathComponent("hooks/dispatch.sh")

        for tool in ["claude", "codex", "trae"] {
            let swiftFile = tmp.appendingPathComponent("tricky-\(tool)-swift.json")
            let shellFile = tmp.appendingPathComponent("tricky-\(tool)-shell.json")
            try HookConfigEditor.applyBatch(targets: [(tool: tool, settingsURL: swiftFile)], dispatchScriptURL: trickyDispatch, install: true)
            try runShell(script: trickyScript, tool: tool, settings: shellFile, action: "--apply")
            #expect(try readJSON(swiftFile) == readJSON(shellFile), "特殊路径下工具 \(tool) 的引号转义跨端不一致")
        }
    }

    @Test("一键清理覆盖 Qoder 半接入态、单版坏配置不连坐健康版，以及 Antigravity 卸载残链")
    func uninstallCleanupCoversPartialQoderBrokenSiblingAndOrphanAntigravityLink() throws {
        let fm = FileManager.default
        let (home, kit, connector) = try makeSandbox()
        defer { try? fm.removeItem(at: home) }

        // 1) Qoder 半接入态：.qoder 已接入、.qoder-cn 存在但未接入
        let qoderDir = home.appendingPathComponent(".qoder")
        let qoderCNDir = home.appendingPathComponent(".qoder-cn")
        try fm.createDirectory(at: qoderDir, withIntermediateDirectories: true)
        #expect(connector.connect(.qoder) == .done)
        try fm.createDirectory(at: qoderCNDir, withIntermediateDirectories: true)
        // status(of:) 保持既有语义返回 .disconnected（让设置页显示“接入”补齐另一版），但一键清理必须识别
        #expect(connector.status(of: .qoder) == .disconnected)
        #expect(connector.hasAnyConfiguredEntry(of: .qoder) == true)
        #expect(connector.disconnect(.qoder) == .done)
        #expect(connector.hasAnyConfiguredEntry(of: .qoder) == false)
        // 未接入的 .qoder-cn 不应被平白新建文件或备份
        #expect(try fm.contentsOfDirectory(atPath: qoderCNDir.path).isEmpty)

        // 2) Qoder 卸载防连坐：.qoder 健康已接入，.qoder-cn 含损坏 JSON；卸载应如实报错但仍把健康版清干净
        let qoderSettings = qoderDir.appendingPathComponent("settings.json")
        let qoderCNSettings = qoderCNDir.appendingPathComponent("settings.json")
        try fm.removeItem(at: qoderCNDir)
        #expect(connector.connect(.qoder) == .done)
        try fm.createDirectory(at: qoderCNDir, withIntermediateDirectories: true)
        try Data("{broken json".utf8).write(to: qoderCNSettings)
        #expect(connector.hasAnyConfiguredEntry(of: .qoder) == true)
        guard case .failed(let partialErr) = connector.disconnect(.qoder) else {
            Issue.record("含坏配置的子目标应当返回失败详情")
            return
        }
        #expect(partialErr.contains("合法 JSON"))
        #expect(connector.hasAnyConfiguredEntry(of: .qoder) == false)
        let cleanedText = try String(contentsOf: qoderSettings, encoding: .utf8)
        #expect(!cleanedText.contains("dispatch.sh"))
        #expect(try String(contentsOf: qoderCNSettings, encoding: .utf8) == "{broken json")

        // 3) Antigravity 本体目录已删，但残余插件软链仍在：一键清理应识别并删除残链
        let plugin = home.appendingPathComponent(".gemini/config/plugins/gemini-neko-pet")
        try fm.createDirectory(at: plugin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: plugin, withDestinationURL: kit.appendingPathComponent("plugin"))
        #expect(connector.status(of: .antigravity) == .toolMissing)
        #expect(connector.hasAnyConfiguredEntry(of: .antigravity) == true)
        #expect(connector.disconnect(.antigravity) == .done)
        #expect(connector.hasAnyConfiguredEntry(of: .antigravity) == false)

        // 4) 本体目录不存在且同名目录并非双子猫娘插件：绝不纳入清理、不碰他人目录
        try fm.createDirectory(at: plugin, withIntermediateDirectories: true)
        try Data("other".utf8).write(to: plugin.appendingPathComponent("note.txt"))
        #expect(connector.hasAnyConfiguredEntry(of: .antigravity) == false)
    }

    @Test("UTF-8 BOM 与纯 3 字节 BOM 空文件在 Swift 与 Shell 两端一致兼容，Antigravity 带 BOM 禁用配置可自动打开")
    func utf8BOMParityAndAntigravityEnable() throws {
        let fm = FileManager.default
        let (home, kit, connector) = try makeSandbox()
        defer { try? fm.removeItem(at: home) }
        let bom = Data([0xEF, 0xBB, 0xBF])

        // 1) 带 BOM 的合法 JSON：Swift 接入、状态识别、幂等、卸载及与 Shell 产出对拍
        let claudeSettings = home.appendingPathComponent(".claude/settings.json")
        try fm.createDirectory(at: claudeSettings.deletingLastPathComponent(), withIntermediateDirectories: true)
        var bomPayload = bom
        bomPayload.append(Data(#"{"keep":"中文配置"}"#.utf8))
        try bomPayload.write(to: claudeSettings)
        #expect(connector.status(of: .claudeCode) == .disconnected)
        #expect(connector.connect(.claudeCode) == .done)
        #expect(connector.status(of: .claudeCode) == .connected)

        let shellCopy = home.appendingPathComponent(".claude/shell_bom.json")
        try bomPayload.write(to: shellCopy)
        let scriptPath = kit.appendingPathComponent("scripts/install_claude_hook.sh").path
        let proc1 = Process()
        proc1.executableURL = URL(fileURLWithPath: "/bin/bash")
        proc1.arguments = [scriptPath, "--tool", "claude", "--settings", shellCopy.path, "--apply"]
        proc1.standardInput = FileHandle.nullDevice
        proc1.standardOutput = FileHandle.nullDevice
        proc1.standardError = FileHandle.nullDevice
        try proc1.run()
        proc1.waitUntilExit()
        #expect(proc1.terminationStatus == 0)
        let swiftObj = try JSONSerialization.jsonObject(with: Data(contentsOf: claudeSettings)) as? NSDictionary
        let shellObj = try JSONSerialization.jsonObject(with: Data(contentsOf: shellCopy)) as? NSDictionary
        #expect(swiftObj == shellObj)
        #expect(connector.disconnect(.claudeCode) == .done)
        #expect(connector.status(of: .claudeCode) == .disconnected)

        // 2) 纯 3 字节 BOM 空文件：Swift 与 Shell 均按空对象 {} 接入成功且产出一致
        let codexSettings = home.appendingPathComponent(".codex/hooks.json")
        let codexShell = home.appendingPathComponent(".codex/hooks_shell.json")
        try fm.createDirectory(at: codexSettings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bom.write(to: codexSettings)
        try bom.write(to: codexShell)
        #expect(connector.connect(.codex) == .done)
        #expect(connector.status(of: .codex) == .connected)

        let proc2 = Process()
        proc2.executableURL = URL(fileURLWithPath: "/bin/bash")
        proc2.arguments = [scriptPath, "--tool", "codex", "--settings", codexShell.path, "--apply"]
        proc2.standardInput = FileHandle.nullDevice
        proc2.standardOutput = FileHandle.nullDevice
        proc2.standardError = FileHandle.nullDevice
        try proc2.run()
        proc2.waitUntilExit()
        #expect(proc2.terminationStatus == 0)
        let codexSwiftObj = try JSONSerialization.jsonObject(with: Data(contentsOf: codexSettings)) as? NSDictionary
        let codexShellObj = try JSONSerialization.jsonObject(with: Data(contentsOf: codexShell)) as? NSDictionary
        #expect(codexSwiftObj == codexShellObj)

        // 3) Antigravity 带 BOM 的 config.json 被禁用时可准确识别并自动打开，同时保留 0600 权限与备份
        try fm.createDirectory(at: home.appendingPathComponent(".gemini/antigravity"), withIntermediateDirectories: true)
        #expect(connector.connect(.antigravity) == .done)
        let agConfig = home.appendingPathComponent(".gemini/config/config.json")
        var agBom = bom
        agBom.append(Data(#"{"plugins":{"gemini-neko-pet":{"enabled":false}}}"#.utf8))
        try agBom.write(to: agConfig)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: agConfig.path)
        #expect(connector.status(of: .antigravity) == .disabled)
        #expect(connector.connect(.antigravity) == .done)
        #expect(connector.status(of: .antigravity) == .connected)
        #expect(try fm.attributesOfItem(atPath: agConfig.path)[.posixPermissions] as? Int == 0o600)
        let agSaved = try Data(contentsOf: agConfig)
        #expect(!agSaved.starts(with: [0xEF, 0xBB, 0xBF]))
    }

    @Test("跨路径源码包（gemini-neko-pet-main / 带空格 gemini-neko-pet-main 2）升级去重与卸载清空，且不误杀第三方插件")
    func crossRepoFolderUpgradeAndUninstall() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("neko-cross-path-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let home = root.appendingPathComponent("home")
        let kit = root.appendingPathComponent("support/connect")
        let claudeDir = home.appendingPathComponent(".claude")
        try fm.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: kit.appendingPathComponent("plugin/hooks"), withIntermediateDirectories: true)
        let dispatch = kit.appendingPathComponent("plugin/hooks/dispatch.sh")
        try Data("#!/bin/sh\necho '{}'\n".utf8).write(to: dispatch)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dispatch.path)

        let settingsFile = claudeDir.appendingPathComponent("settings.json")
        let preExisting = """
        {
          "hooks": {
            "Stop": [
              {"hooks": [{"type": "command", "command": "\\"/Users/dev/Downloads/gemini-neko-pet-main/plugin/hooks/dispatch.sh\\" Stop"}]},
              {"hooks": [{"type": "command", "command": "\\"/Users/dev/Downloads/gemini-neko-pet-main 2/plugin/hooks/dispatch.sh\\" Stop"}]},
              {"hooks": [{"type": "command", "command": "\\"/Users/dev/Downloads/gemini-neko-pets/plugin/hooks/dispatch.sh\\" Stop"}]},
              {"hooks": [{"type": "command", "command": "\\"/Users/dev/my-gemini-neko-pet/plugin/hooks/dispatch.sh\\" Stop"}]}
            ]
          }
        }
        """
        try Data(preExisting.utf8).write(to: settingsFile)

        let connector = AgentConnector(home: home, kit: kit)
        #expect(connector.connect(.claudeCode) == .done)
        let afterConnect = try JSONSerialization.jsonObject(with: Data(contentsOf: settingsFile)) as? [String: Any]
        let stopAfterConnect = ((afterConnect?["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]]) ?? []
        let cmdsAfterConnect = stopAfterConnect.compactMap { (($0["hooks"] as? [[String: Any]])?.first)?["command"] as? String }
        // 旧的 main 与 main 2 均被替换去重（仅剩 1 条正式 kit dispatch），第三方 gemini-neko-pets 与 my-gemini-neko-pet 完好保留
        #expect(cmdsAfterConnect.filter { $0.contains(dispatch.path) }.count == 1)
        #expect(cmdsAfterConnect.filter { $0.contains("gemini-neko-pet-main") }.isEmpty)
        #expect(cmdsAfterConnect.contains { $0.contains("gemini-neko-pets/plugin/hooks/dispatch.sh") })
        #expect(cmdsAfterConnect.contains { $0.contains("my-gemini-neko-pet/plugin/hooks/dispatch.sh") })

        #expect(connector.disconnect(.claudeCode) == .done)
        let afterDisconnect = try JSONSerialization.jsonObject(with: Data(contentsOf: settingsFile)) as? [String: Any]
        let stopAfterDisconnect = ((afterDisconnect?["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]]) ?? []
        let cmdsAfterDisconnect = stopAfterDisconnect.compactMap { (($0["hooks"] as? [[String: Any]])?.first)?["command"] as? String }
        #expect(cmdsAfterDisconnect.count == 2)
        #expect(cmdsAfterDisconnect.contains { $0.contains("gemini-neko-pets/plugin/hooks/dispatch.sh") })
        #expect(cmdsAfterDisconnect.contains { $0.contains("my-gemini-neko-pet/plugin/hooks/dispatch.sh") })
    }
}
