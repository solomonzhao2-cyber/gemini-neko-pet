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
        guard busyAgent == nil else { return }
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

    /// 弹出系统自己的安装窗口，由用户确认
    func installCommandLineTools() {
        _ = try? Process.run(URL(fileURLWithPath: "/usr/bin/xcode-select"), arguments: ["--install"])
    }
}

/// 「伴侣与 AI」页最上面：把桌宠接到各家 AI 工具
struct AgentConnectCard: View {
    let model: AgentConnectModel

    var body: some View {
        SettingsSectionCard(title: "AI 跑完来叫你") {
            ForEach([AgentKind.claudeCode, .codex, .antigravity], id: \.self) { agent in
                if agent != .claudeCode { NekoFormDivider() }
                row(agent)
            }
        }
        .onAppear { model.refresh() }
    }

    @ViewBuilder private func row(_ agent: AgentKind) -> some View {
        let status = model.statuses[agent] ?? .toolMissing
        let needsTools = model.outcomes[agent] == .needsCommandLineTools
        NekoFormRow(title: agent.displayName, subtitle: subtitle(agent, status)) {
            if needsTools {
                NekoSubtleButton(title: "安装命令行工具", isProminent: true, action: model.installCommandLineTools)
            }
            NekoSubtleButton(
                title: model.busyAgent == agent ? "请稍等…" : buttonTitle(status),
                isProminent: !needsTools && (status == .disconnected || status == .broken),
                isDisabled: status == .toolMissing || model.busyAgent != nil
            ) {
                model.perform(on: agent)
            }
        }
    }

    private func buttonTitle(_ status: AgentConnector.Status) -> String {
        switch status {
        case .connected: return "取消接入"
        case .broken: return "重新接入"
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
            return agent == .antigravity ? "还没接。点一下就好" : "还没接。点一下就好，会先备份你原来的设置"
        case .broken: return "之前接过，但已经失效，重新接一下就好"
        case .connected:
            if agent == .codex { return "已写好。还要在 Codex 里输入 /hooks，把新加的几条设为信任，她才会叫你" }
            return model.outcomes[agent] == .done ? "接好了。已经开着的对话可能要重开才生效" : "已接上。跑完、出错都会叫你"
        }
    }
}
