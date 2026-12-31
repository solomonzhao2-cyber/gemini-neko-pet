import AppKit
import NekoCore
import NekoIPC
import Observation
import SwiftUI

@MainActor
@Observable
final class AgentConnectModel {
    private(set) var statuses: [AgentKind: AgentConnector.Status] = [:]
    private(set) var outcomes: [AgentKind: AgentConnector.Outcome] = [:]
    private(set) var busyAgent: AgentKind?
    private(set) var isCleaningAll: Bool = false
    private let connector: AgentConnector

    init(connector: AgentConnector = AgentConnector(
        home: FileManager.default.homeDirectoryForCurrentUser,
        kit: NekoIPCDefaults.socketDirectoryURL.appendingPathComponent("connect", isDirectory: true)
    )) {
        self.connector = connector
    }

    func refresh() {
        for agent in AgentKind.allCases { statuses[agent] = connector.status(of: agent) }
    }

    func perform(on agent: AgentKind) {
        guard busyAgent == nil, !isCleaningAll else { return }
        busyAgent = agent
        outcomes[agent] = nil
        let connector = connector
        let disconnecting = statuses[agent] == .connected
        Task {
            let outcome = await Task.detached {
                disconnecting ? connector.disconnect(agent) : connector.connect(agent)
            }.value
            outcomes[agent] = outcome
            busyAgent = nil
            refresh()
        }
    }

    /// 卸载前一键清理：断开所有已接入/失效/旧版/被关闭的 AI 工具，防止与单工具点击并发写同一文件
    func disconnectAllActive() async -> (disconnected: [AgentKind], failed: [(AgentKind, String)]) {
        guard busyAgent == nil, !isCleaningAll else { return ([], []) }
        isCleaningAll = true
        defer {
            isCleaningAll = false
            refresh()
        }
        let connector = connector
        let activeAgents = AgentKind.allCases.filter { connector.hasAnyConfiguredEntry(of: $0) }
        guard !activeAgents.isEmpty else { return ([], []) }
        return await Task.detached {
            var disconnected: [AgentKind] = []
            var failed: [(AgentKind, String)] = []
            for agent in activeAgents {
                switch connector.disconnect(agent) {
                case .done:
                    disconnected.append(agent)
                case .failed(let reason):
                    failed.append((agent, reason))
                case .needsCommandLineTools:
                    failed.append((agent, "缺少苹果命令行工具"))
                }
            }
            return (disconnected, failed)
        }.value
    }

    /// 弹出系统自己的安装窗口，由用户确认
    func installCommandLineTools() {
        _ = try? Process.run(URL(fileURLWithPath: "/usr/bin/xcode-select"), arguments: ["--install"])
    }
}

/// 「伴侣与 AI」页最上面：把桌宠接到各家 AI 工具
struct AgentConnectCard: View {
    let model: AgentConnectModel
    var ipcStartError: String? = nil
    private static let order: [AgentKind] = [.claudeCode, .codex, .antigravity, .workBuddy, .trae, .codeBuddy, .qoder]

    var body: some View {
        SettingsSectionCard(title: "AI 跑完来叫你") {
            if let ipcStartError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color(red: 0.96, green: 0.36, blue: 0.42))
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("本地提醒通道启动失败，当前收不到任何 AI 提醒")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.96, green: 0.36, blue: 0.42))
                        Text("\(ipcStartError)。请检查数据目录权限或退出重开；如反复出现，可到「关于」页点「复制诊断信息」反馈。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(red: 0.96, green: 0.36, blue: 0.42).opacity(0.10)))
                NekoFormDivider()
            }
            // 装了的排前面，没装的合成一行，免得列表一长串灰按钮
            let missing = Self.order.filter { (model.statuses[$0] ?? .toolMissing) == .toolMissing }
            let found = Self.order.filter { !missing.contains($0) }
            ForEach(found, id: \.self) { agent in
                if agent != found.first { NekoFormDivider() }
                row(agent)
            }
            if !missing.isEmpty {
                if !found.isEmpty { NekoFormDivider() }
                NekoFormRow(
                    title: found.isEmpty ? "还没找到能接的 AI 工具" : "还支持这些",
                    subtitle: missing.map(\.displayName).joined(separator: "、") + "。装好并打开过一次，再回到这页就会出现"
                ) { EmptyView() }
            }
        }
        .onAppear { model.refresh() }
    }

    /// 尚未在真实软件中实测验证的工具（仅展示层标注「测试中」，绝不修改 AgentKind.displayName）
    private static let betaAgents: Set<AgentKind> = [.codex, .workBuddy, .trae, .codeBuddy, .qoder]

    @ViewBuilder private func row(_ agent: AgentKind) -> some View {
        let status = model.statuses[agent] ?? .toolMissing
        let needsTools = model.outcomes[agent] == .needsCommandLineTools
        let titleText = Self.betaAgents.contains(agent) ? "\(agent.displayName)（测试中）" : agent.displayName
        NekoFormRow(title: titleText, subtitle: subtitle(agent, status)) {
            if needsTools {
                NekoSubtleButton(title: "安装命令行工具", isProminent: true, action: model.installCommandLineTools)
            }
            NekoSubtleButton(
                title: model.busyAgent == agent ? "请稍等…" : buttonTitle(status),
                isProminent: !needsTools && (status == .disconnected || status == .broken || status == .outdated || status == .disabled),
                isDisabled: status == .toolMissing || model.busyAgent != nil || model.isCleaningAll
            ) {
                model.perform(on: agent)
            }
        }
    }

    private func buttonTitle(_ status: AgentConnector.Status) -> String {
        switch status {
        case .connected: return "取消接入"
        case .broken: return "重新接入"
        case .outdated: return "更新接入"
        case .disabled: return "打开"
        case .toolMissing, .disconnected: return "接入"
        }
    }

    private func subtitle(_ agent: AgentKind, _ status: AgentConnector.Status) -> String {
        switch model.outcomes[agent] {
        case .needsCommandLineTools: return "还缺苹果的命令行工具。装好后再点一次就行"
        case .failed(let reason): return "没成功：\(reason)"
        case .done, nil: break
        }
        switch status {
        case .toolMissing: return "没在这台电脑上找到。装好并打开过一次再来"
        case .disconnected:
            if agent == .antigravity { return "还没接。点一下就好" }
            if agent == .codex { return "还没接。点一下写入配置（会先备份原设置），之后需在 Codex 的 /hooks 里点信任" }
            return "还没接。点一下就好，会先备份你原来的设置"
        case .broken: return "之前接过，但已经失效，重新接一下就好"
        case .disabled: return "插件在 \(agent.displayName) 里被关掉了，现在收不到它的消息。点一下打开，会先备份设置"
        case .outdated: return "接的是旧版，弹权限时叫你会慢好几秒，更新一下就好"
        case .connected:
            if agent == .codex { return "已写好。还要在 Codex 里输入 /hooks，把新加的几条设为信任（桌面版在 设置 → Hooks），她才会叫你；升级或改过配置后也要重新信任一次" }
            guard model.outcomes[agent] == .done else { return "已接上。跑完会叫你" }
            switch agent {
            case .trae: return "已写好。重启 Trae，再到它的 设置 → Hooks 里确认新加的配置是启用的"
            case .workBuddy, .codeBuddy, .qoder: return "接好了。要完全退出 \(agent.displayName) 再打开才生效"
            default: return "接好了。已经开着的对话可能要重开才生效"
            }
        }
    }
}
