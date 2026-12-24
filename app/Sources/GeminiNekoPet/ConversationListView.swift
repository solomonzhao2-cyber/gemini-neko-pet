import NekoCore
import SwiftUI

/// 右键面板顶部的 AI 对话列表：一个对话一行，点一行切回那个软件并只消这一条
struct ConversationListView: View {
    static let maxRows = 4

    let conversations: [ConversationSummary]
    let hoveredID: String?
    let onHoverChanged: (String, Bool) -> Void
    let onOpen: (ConversationSummary) -> Void
    let onAcknowledgeAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("AI 对话")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.60))
                Spacer()
                if conversations.filter(\.phase.isAlert).count > 1 {
                    Button("全部看过了", action: onAcknowledgeAll)
                        .buttonStyle(NekoPressButtonStyle())
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(NekoTheme.overlayGold)
                }
            }
            .padding(.horizontal, 2)

            ForEach(conversations.prefix(Self.maxRows)) { row($0) }

            if conversations.count > Self.maxRows {
                Text("还有 \(conversations.count - Self.maxRows) 个，在菜单栏小猫里看")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.50))
                    .padding(.horizontal, 2)
            }
        }
    }

    private func row(_ item: ConversationSummary) -> some View {
        let hoverID = "conversation_\(item.id)"
        let isHovered = hoveredID == hoverID
        let agentName = item.agent?.displayName ?? "其他来源"
        return Button { onOpen(item) } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(item.agent.map { NekoTheme.agentColor(for: $0) } ?? .white.opacity(0.45))
                    .frame(width: 7, height: 7)
                Text(item.name)
                    .font(.system(size: 11.5, weight: item.phase.isAlert ? .bold : .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(item.phase.isAlert ? 1.0 : 0.78))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text("\(item.phase.label) · \(item.timeText())")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(NekoTheme.conversationColor(for: item.phase))
                    .monospacedDigit()
                    .fixedSize()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? NekoTheme.overlayTileHoverFill : NekoTheme.overlayTileFill)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(NekoPressButtonStyle())
        .onHover { onHoverChanged(hoverID, $0) }
        .help("\(agentName)：\(item.name)")
        .accessibilityLabel("\(agentName)，\(item.name)，\(item.phase.label)，\(item.timeText())")
    }
}
