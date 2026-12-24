import NekoCore
import SwiftUI

/// 提醒记录页：点未读角标直接打开，也能从右键面板进。打开就算看过，刚才没看的用亮点标出
struct AlertListView: View {
    static let maxRows = 6

    let alerts: [AlertHistoryItem]
    let freshIDs: Set<UUID>
    let hoveredID: String?
    let onHoverChanged: (String, Bool) -> Void
    let onOpen: (AlertHistoryItem) -> Void

    var body: some View {
        if alerts.isEmpty {
            Text("还没有提醒。AI 跑完、出错或在等你时，都会记在这里。")
                .font(.system(size: 11.5, design: .rounded))
                .foregroundStyle(.white.opacity(0.65))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
                .padding(.vertical, 10)
        } else {
            VStack(spacing: 5) {
                ForEach(alerts.prefix(Self.maxRows)) { row($0) }
            }
            if alerts.count > Self.maxRows {
                Text("更早的 \(alerts.count - Self.maxRows) 条，在菜单栏小猫的「最近提醒」里")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.50))
                    .padding(.horizontal, 2)
            }
        }
    }

    private func row(_ item: AlertHistoryItem) -> some View {
        let hoverID = "alert_\(item.id)"
        let isFresh = freshIDs.contains(item.id)
        let color = item.agent.map { NekoTheme.agentColor(for: $0) } ?? Color.white.opacity(0.45)
        let seconds = Date().timeIntervalSince(item.createdAt)
        let time = seconds < 60 ? "刚刚" : PetStateStore.durationText(seconds) + "前"
        let heading = [item.project, item.title].compactMap { $0 }.joined(separator: " · ")
        return Button { onOpen(item) } label: {
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(color)
                    .frame(width: 3, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if isFresh {
                            Circle().fill(NekoTheme.overlayGold).frame(width: 6, height: 6)
                        }
                        Text(heading)
                            .font(.system(size: 11.5, weight: isFresh ? .bold : .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(isFresh ? 1.0 : 0.80))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(time)
                            .font(.system(size: 10, design: .rounded))
                            .foregroundStyle(.white.opacity(0.55))
                            .monospacedDigit()
                            .fixedSize()
                    }
                    Text(item.agent.map { "\($0.displayName)：\(item.body)" } ?? item.body)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.60))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hoveredID == hoverID ? NekoTheme.overlayTileHoverFill : NekoTheme.overlayTileFill)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(NekoPressButtonStyle())
        .onHover { onHoverChanged(hoverID, $0) }
        .help(item.body)
        .accessibilityLabel("\(isFresh ? "未读，" : "")\(heading)，\(time)，\(item.body)")
    }
}
