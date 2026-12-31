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

    /// 只要任意一个已装配置目标仍残留猫娘 Hook，或 Antigravity 插件软链/自有目录仍存在，就应纳入「卸载前一键清理」
    public func hasAnyConfiguredEntry(of agent: AgentKind) -> Bool {
        if agent == .antigravity {
            let st = pluginStatus()
            if st != .toolMissing && st != .disconnected { return true }
            // Antigravity 本体目录已被删但我们留下的插件软链/自有目录仍在时，同样纳入清理（绝不误删他人同名目录）
            guard let type = pluginFileType else { return false }
            if type == .typeSymbolicLink { return true }
            return isOurPluginDirectory()
        }
        return installedTargets(of: agent).contains { target in
            hookStatus(
                file: home.appendingPathComponent(target.path),
                requires: target.tool == "claude" ? "PermissionRequest" : nil
            ) != .disconnected
        }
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
        guard let rawData = try? Data(contentsOf: file),
              let root = (try? JSONSerialization.jsonObject(with: HookConfigEditor.strippingUTF8BOM(rawData))) as? [String: Any],
              let hooks = root["hooks"] as? [String: Any] else { return .disconnected }
        let ours = hooks.values
            .compactMap { $0 as? [[String: Any]] }.joined()
            .compactMap { $0["hooks"] as? [[String: Any]] }.joined()
            .compactMap { $0["command"] as? String }
            .filter(isOurCommand)
        guard !ours.isEmpty else { return .disconnected }
        let allRunnable = ours.allSatisfy { FileManager.default.isExecutableFile(atPath: Self.scriptPath(in: $0)) }
        guard allRunnable else { return .broken }
        // 命令末尾就是事件名
        if let event, !ours.contains(where: { $0.hasSuffix(" \(event)") }) { return .outdated }
        return .connected
    }

    /// 与 install_claude_hook.sh 里的 is_our_hook_command 保持一致
    private var dispatchScriptPath: String {
        kit.appendingPathComponent("plugin/hooks/dispatch.sh").standardizedFileURL.path
    }

    private func isOurCommand(_ command: String) -> Bool {
        HookConfigEditor.isOurCommand(command, dispatchScriptPath: dispatchScriptPath)
    }

    private static func scriptPath(in command: String) -> String {
        HookConfigEditor.extractScriptPath(from: command)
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
        let normalized = HookConfigEditor.strippingUTF8BOM(config)
        let root = (try? JSONSerialization.jsonObject(with: normalized)) as? [String: Any]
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
        guard let rawData = try? Data(contentsOf: pluginConfigURL),
              let text = String(data: HookConfigEditor.strippingUTF8BOM(rawData), encoding: .utf8) else { return byHand }
        let updated = text.replacingOccurrences(
            of: #"("gemini-neko-pet"\s*:\s*\{[^{}]*"enabled"\s*:\s*)false"#, with: "$1true", options: .regularExpression
        )
        let updatedData = Data(updated.utf8)
        guard updated != text, (try? JSONSerialization.jsonObject(with: updatedData)) != nil,
              !Self.isDisabled(in: updatedData) else { return byHand }
        // 备份前先检只读锁，避免拒绝修改却留下备份垃圾
        if HookConfigEditor.isReadOnlyExistingFile(atPath: pluginConfigURL.path) {
            return .failed("Antigravity 配置文件被设为只读，请先取消只读权限，或到 Antigravity 插件页手动打开 gemini-neko-pet")
        }
        do {
            let fm = FileManager.default
            let permissions = try fm.attributesOfItem(atPath: pluginConfigURL.path)[.posixPermissions]
            let backup = pluginConfigURL.appendingPathExtension("bak.neko.\(Int(Date().timeIntervalSince1970))")
            if !fm.fileExists(atPath: backup.path) { try fm.copyItem(at: pluginConfigURL, to: backup) }
            try updatedData.write(to: pluginConfigURL, options: .atomic)
            if let permissions { try fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: pluginConfigURL.path) }
            return nil
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: 操作（会等脚本跑完，别在主线程调用）

    public func connect(_ agent: AgentKind) -> Outcome {
        let dispatchURL = kit.appendingPathComponent("plugin/hooks/dispatch.sh")
        guard FileManager.default.isExecutableFile(atPath: dispatchURL.path) else {
            return .failed("接入文件不完整，请退出后重新打开双子猫娘再试")
        }
        guard agent == .antigravity else { return editHookConfigs(for: agent, install: true) }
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
        guard agent == .antigravity else { return editHookConfigs(for: agent, install: false) }
        return removePlugin() ?? .done
    }

    /// 原生 Swift 安全读写 6 家工具 JSON 配置，不再依赖苹果命令行工具或 Python
    private func editHookConfigs(for agent: AgentKind, install: Bool) -> Outcome {
        let targets = installedTargets(of: agent)
        guard !targets.isEmpty else {
            return install
                ? .failed("没在这台电脑上找到 \(agent.displayName)，请先安装并打开一次")
                : .done
        }
        let dispatchURL = kit.appendingPathComponent("plugin/hooks/dispatch.sh")
        do {
            try HookConfigEditor.applyBatch(
                targets: targets.map { ($0.tool, home.appendingPathComponent($0.path)) },
                dispatchScriptURL: dispatchURL,
                install: install
            )
            return .done
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// 核验非软链目录是否为双子猫娘自有插件目录（兼容 UTF-8 BOM）
    private func isOurPluginDirectory() -> Bool {
        guard let raw = try? Data(contentsOf: pluginURL.appendingPathComponent("plugin.json")),
              let manifest = (try? JSONSerialization.jsonObject(with: HookConfigEditor.strippingUTF8BOM(raw))) as? [String: Any] else {
            return false
        }
        return manifest["name"] as? String == "gemini-neko-pet"
    }

    /// 链接只删链接本身；真实文件夹要确认是我们的插件才删。成功或本来就没有时返回 nil
    private func removePlugin() -> Outcome? {
        guard let type = pluginFileType else { return nil }
        if type != .typeSymbolicLink {
            guard isOurPluginDirectory() else {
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
}
