import Foundation

/// 设置页「一键接入」背后的判断与操作。Claude Code / Codex 直接跑随包的接入脚本（备份、校验、保留别人的设置都在脚本里），
/// Antigravity 没有配置要改，只在它的插件目录放一个指向数据目录的链接。
public struct AgentConnector: Sendable {
    public enum Status: Equatable, Sendable {
        case toolMissing
        case disconnected
        case connected
        /// 写过接入，但指向的脚本已经不在了（App 换过位置、数据目录被删过）
        case broken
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
        switch agent {
        case .claudeCode: return hookStatus(directory: ".claude", file: "settings.json")
        case .codex: return hookStatus(directory: ".codex", file: "hooks.json")
        case .antigravity: return pluginStatus()
        }
    }

    private func hookStatus(directory: String, file: String) -> Status {
        let dir = home.appendingPathComponent(directory, isDirectory: true)
        guard FileManager.default.fileExists(atPath: dir.path) else { return .toolMissing }
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(file)),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let hooks = root["hooks"] as? [String: Any] else { return .disconnected }
        let ours = hooks.values
            .compactMap { $0 as? [[String: Any]] }.joined()
            .compactMap { $0["hooks"] as? [[String: Any]] }.joined()
            .compactMap { $0["command"] as? String }
            .filter(Self.isOurCommand)
        guard !ours.isEmpty else { return .disconnected }
        let allRunnable = ours.allSatisfy { FileManager.default.isExecutableFile(atPath: Self.scriptPath(in: $0)) }
        return allRunnable ? .connected : .broken
    }

    /// 与 install_claude_hook.sh 里的 is_our_hook_command 保持一致
    private static func isOurCommand(_ command: String) -> Bool {
        ["gemini-neko-pet/plugin/hooks/dispatch.sh",
         "GeminiNekoPet/connect/plugin/hooks/dispatch.sh",
         ".app/Contents/Resources/connect/plugin/hooks/dispatch.sh"].contains { command.contains($0) }
    }

    /// 写进去的格式是 `"脚本路径" 事件名`
    private static func scriptPath(in command: String) -> String {
        let quoted = command.split(separator: "\"", omittingEmptySubsequences: false)
        return quoted.count >= 3 ? String(quoted[1]) : String(command.prefix { $0 != " " })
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
        return FileManager.default.isExecutableFile(atPath: script.path) ? .connected : .broken
    }

    // MARK: 操作（会等脚本跑完，别在主线程调用）

    public func connect(_ agent: AgentKind) -> Outcome {
        guard FileManager.default.isExecutableFile(atPath: kit.appendingPathComponent("plugin/hooks/dispatch.sh").path) else {
            return .failed("接入文件不完整，请退出后重新打开双子猫娘再试")
        }
        guard agent == .antigravity else { return runScript(for: agent, argument: "--apply") }
        guard pluginStatus() != .connected else { return .done }
        if let failure = removePlugin() { return failure }
        do {
            try FileManager.default.createDirectory(at: pluginURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: pluginURL, withDestinationURL: kit.appendingPathComponent("plugin"))
            return .done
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
        let name = agent == .codex ? "install_codex_hook.sh" : "install_claude_hook.sh"
        let script = kit.appendingPathComponent("scripts/\(name)")
        guard let result = Self.run("/bin/bash", [script.path, argument], home: home) else {
            return .failed("接入脚本没能启动")
        }
        guard result.status == 0 else {
            let lastLine = result.output.split(separator: "\n").last.map(String.init) ?? "退出码 \(result.status)"
            return .failed(lastLine.replacingOccurrences(of: #"^\[[a-z_]+\] (错误：)?"#, with: "", options: .regularExpression))
        }
        return .done
    }

    private static func run(_ path: String, _ arguments: [String], home: URL) -> (status: Int32, output: String)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = home.path
        // 状态按 ~/.codex 判断，写入也要落在同一处
        environment["CODEX_HOME"] = nil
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
