import Foundation

/// 设置页「一键接入」背后的判断与操作。除 Antigravity 外都直接跑随包的接入脚本（备份、校验、保留别人的设置都在脚本里），
/// Antigravity 是在它的插件目录放一个指向数据目录的链接；插件开关被关掉时，再把它配置里那一项打开。
public struct AgentConnector: Sendable {
    public enum Status: Equatable, Sendable {
        case toolMissing
        case disconnected
        case connected
        /// 接着的是旧版：少了弹权限时的即时信号
        case outdated
        /// 写过接入，但指向的脚本已经不在了（App 换过位置、数据目录被删过）
        case broken
        /// 插件还在，但在 Antigravity 里被关掉了，一条消息都收不到
        case disabled
    }

    public enum Outcome: Equatable, Sendable {
        case done
        case needsCommandLineTools
        case failed(String)
    }

    private let home: URL
    private let kit: URL

    public init(home: URL, kit: URL) {
        self.home = home
        self.kit = kit
    }

    // MARK: 状态

    public func status(of agent: AgentKind) -> Status {
        guard agent != .antigravity else { return pluginStatus() }
        let statuses = installedTargets(of: agent).map { target in
            hookStatus(file: home.appendingPathComponent(target.path), requires: target.tool == "claude" ? "PermissionRequest" : nil)
        }
        guard !statuses.isEmpty else { return .toolMissing }
        if statuses.contains(.broken) { return .broken }
        if statuses.contains(.outdated) { return .outdated }
        return statuses.contains(.disconnected) ? .disconnected : .connected
    }

    /// 接入脚本认的工具名，和它要改的设置文件（相对用户目录，与 install_claude_hook.sh 保持一致）
    struct HookTarget: Equatable {
        let tool: String
        let path: String
    }

    static func hookTargets(of agent: AgentKind) -> [HookTarget] {
        switch agent {
        case .claudeCode: return [HookTarget(tool: "claude", path: ".claude/settings.json")]
        case .codex: return [HookTarget(tool: "codex", path: ".codex/hooks.json")]
        case .workBuddy: return [HookTarget(tool: "workbuddy", path: ".workbuddy/settings.json")]
        case .trae: return [HookTarget(tool: "trae", path: ".trae-cn/hooks.json")]
        case .codeBuddy: return [HookTarget(tool: "codebuddy", path: ".codebuddy/settings.json")]
        // 国际版和国内版各用各的目录，装了哪个接哪个
        case .qoder: return [HookTarget(tool: "qoder", path: ".qoder/settings.json"), HookTarget(tool: "qoder-cn", path: ".qoder-cn/settings.json")]
        case .antigravity: return []
        }
    }

    /// 设置所在的目录在，才算装过
    private func installedTargets(of agent: AgentKind) -> [HookTarget] {
        Self.hookTargets(of: agent).filter {
            FileManager.default.fileExists(atPath: home.appendingPathComponent($0.path).deletingLastPathComponent().path)
        }
    }

    private func hookStatus(file: URL, requires event: String?) -> Status {
        guard let data = try? Data(contentsOf: file),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let hooks = root["hooks"] as? [String: Any] else { return .disconnected }
        let ours = hooks.values
            .compactMap { $0 as? [[String: Any]] }.joined()
            .compactMap { $0["hooks"] as? [[String: Any]] }.joined()
            .compactMap { $0["command"] as? String }
            .filter(Self.isOurCommand)
        guard !ours.isEmpty else { return .disconnected }
        let allRunnable = ours.allSatisfy { FileManager.default.isExecutableFile(atPath: Self.scriptPath(in: $0)) }
        guard allRunnable else { return .broken }
        // 命令末尾就是事件名
        if let event, !ours.contains(where: { $0.hasSuffix(" \(event)") }) { return .outdated }
        return .connected
    }

    /// 与 install_claude_hook.sh 里的 is_our_hook_command 保持一致
    private static func isOurCommand(_ command: String) -> Bool {
        ["gemini-neko-pet/plugin/hooks/dispatch.sh",
         "GeminiNekoPet/connect/plugin/hooks/dispatch.sh",
         ".app/Contents/Resources/connect/plugin/hooks/dispatch.sh"].contains { command.contains($0) }
    }

    /// 写进去的格式通常是 `"脚本路径" 事件名`，若路径含 `$` 等特殊字符可能为单引号 `shlex.quote` 格式
    private static func scriptPath(in command: String) -> String {
        if command.hasPrefix("\""), let end = command.dropFirst().firstIndex(of: "\"") {
            return String(command[command.index(after: command.startIndex)..<end])
        }
        if command.hasPrefix("'"), let end = command.dropFirst().firstIndex(of: "'") {
            return String(command[command.index(after: command.startIndex)..<end])
        }
        return String(command.prefix { $0 != " " })
    }

    private var pluginURL: URL {
        home.appendingPathComponent(".gemini/config/plugins/gemini-neko-pet")
    }

    /// 不跟随链接，所以失效的链接也算「有东西」
    private var pluginFileType: FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: pluginURL.path))?[.type] as? FileAttributeType
    }

    private func pluginStatus() -> Status {
        // ~/.gemini 可能只是 Gemini CLI 建的，要看到 antigravity 开头的目录才算装过
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent(".gemini").path)) ?? []
        guard entries.contains(where: { $0.hasPrefix("antigravity") }) else { return .toolMissing }
        guard pluginFileType != nil else { return .disconnected }
        let script = pluginURL.appendingPathComponent("hooks/dispatch.sh")
        guard FileManager.default.isExecutableFile(atPath: script.path) else { return .broken }
        return isPluginDisabled ? .disabled : .connected
    }

    private var pluginConfigURL: URL {
        home.appendingPathComponent(".gemini/config/config.json").resolvingSymlinksInPath()
    }

    private static func isDisabled(in config: Data) -> Bool {
        let root = (try? JSONSerialization.jsonObject(with: config)) as? [String: Any]
        let entry = (root?["plugins"] as? [String: Any])?["gemini-neko-pet"] as? [String: Any]
        return entry?["enabled"] as? Bool == false
    }

    /// 没写过这一项就是默认开着
    private var isPluginDisabled: Bool {
        (try? Data(contentsOf: pluginConfigURL)).map(Self.isDisabled) ?? false
    }

    /// 只改我们自己那一项，别的内容和排版一个字都不动；改前留一份备份。成功或本来就开着时返回 nil
    private func enablePlugin() -> Outcome? {
        guard isPluginDisabled else { return nil }
        let byHand = Outcome.failed("没能自动打开，请到 Antigravity 的插件页里手动打开 gemini-neko-pet")
        guard let text = try? String(contentsOf: pluginConfigURL, encoding: .utf8) else { return byHand }
        let updated = text.replacingOccurrences(
            of: #"("gemini-neko-pet"\s*:\s*\{[^{}]*"enabled"\s*:\s*)false"#, with: "$1true", options: .regularExpression
        )
        guard updated != text, (try? JSONSerialization.jsonObject(with: Data(updated.utf8))) != nil,
              !Self.isDisabled(in: Data(updated.utf8)) else { return byHand }
        do {
            let fm = FileManager.default
            let permissions = try fm.attributesOfItem(atPath: pluginConfigURL.path)[.posixPermissions]
            let backup = pluginConfigURL.appendingPathExtension("bak.neko.\(Int(Date().timeIntervalSince1970))")
            if !fm.fileExists(atPath: backup.path) { try fm.copyItem(at: pluginConfigURL, to: backup) }
            try Data(updated.utf8).write(to: pluginConfigURL, options: .atomic)
            if let permissions { try fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: pluginConfigURL.path) }
            return nil
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: 操作（会等脚本跑完，别在主线程调用）

    public func connect(_ agent: AgentKind) -> Outcome {
        guard FileManager.default.isExecutableFile(atPath: kit.appendingPathComponent("plugin/hooks/dispatch.sh").path) else {
            return .failed("接入文件不完整，请退出后重新打开双子猫娘再试")
        }
        guard agent == .antigravity else { return runScript(for: agent, argument: "--apply") }
        switch pluginStatus() {
        case .connected: return .done
        case .disabled: return enablePlugin() ?? .done
        default: break
        }
        if let failure = removePlugin() { return failure }
        do {
            try FileManager.default.createDirectory(at: pluginURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: pluginURL, withDestinationURL: kit.appendingPathComponent("plugin"))
            return enablePlugin() ?? .done
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    public func disconnect(_ agent: AgentKind) -> Outcome {
        guard agent == .antigravity else { return runScript(for: agent, argument: "--uninstall") }
        return removePlugin() ?? .done
    }

    /// 链接只删链接本身；真实文件夹要确认是我们的插件才删。成功或本来就没有时返回 nil
    private func removePlugin() -> Outcome? {
        guard let type = pluginFileType else { return nil }
        if type != .typeSymbolicLink {
            let manifest = (try? Data(contentsOf: pluginURL.appendingPathComponent("plugin.json")))
                .flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
            guard manifest?["name"] as? String == "gemini-neko-pet" else {
                return .failed("插件目录里已经有一个同名但不认识的文件夹，没有动它：\(pluginURL.path)")
            }
        }
        do {
            try FileManager.default.removeItem(at: pluginURL)
            return nil
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func runScript(for agent: AgentKind, argument: String) -> Outcome {
        // 脚本要用系统自带的 python3，没装命令行工具时它只是个空壳
        guard Self.run("/usr/bin/xcode-select", ["-p"], home: home)?.status == 0 else { return .needsCommandLineTools }
        let targets = installedTargets(of: agent)
        guard !targets.isEmpty else { return .failed("没在这台电脑上找到 \(agent.displayName)，请先安装并打开一次") }
        let script = kit.appendingPathComponent("scripts/install_claude_hook.sh")
        for target in targets {
            guard let result = Self.run("/bin/bash", [script.path, argument], home: home, tool: target.tool) else {
                return .failed("接入脚本没能启动")
            }
            guard result.status == 0 else {
                let lastLine = result.output.split(separator: "\n").last.map(String.init) ?? "退出码 \(result.status)"
                return .failed(lastLine.replacingOccurrences(of: #"^\[[a-z_-]+\] (错误：)?"#, with: "", options: .regularExpression))
            }
        }
        return .done
    }

    private static func run(_ path: String, _ arguments: [String], home: URL, tool: String? = nil) -> (status: Int32, output: String)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = home.path
        // 状态按 ~/.codex 判断，写入也要落在同一处
        environment["CODEX_HOME"] = nil
        environment["NEKO_HOOK_TOOL"] = tool
        process.environment = environment
        let pipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
