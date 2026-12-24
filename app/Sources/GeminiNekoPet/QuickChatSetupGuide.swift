import NekoCore
import SwiftUI

/// 还没接上 AI 时，聊天窗里的引导：挑一家 → 直接跳到设置里对应的那一项
struct QuickChatSetupGuide: View {
    let issue: QuickChatSetupIssue
    let onRecheck: () -> Void
    let onChoose: (QuickChatProvider) -> Void

    private static let choices: [(provider: QuickChatProvider, icon: String, note: String)] = [
        (.gemini, "sparkles", "谷歌账号就能申请密钥"),
        (.deepseek, "bolt.fill", "国内网络可以直接用"),
        (.openai, "circle.hexagongrid.fill", "ChatGPT 的官方接口"),
        (.local, "desktopcomputer", "不用密钥，要下载几个 GB 的模型")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(issue.message)
                .font(.system(size: 12))
                .foregroundStyle(.primary.opacity(0.92))
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(Self.choices, id: \.provider) { choice in
                Button { onChoose(choice.provider) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: choice.icon)
                            .font(.system(size: 11.5, weight: .semibold))
                            .frame(width: 18)
                        Text(choice.provider.title)
                            .font(.system(size: 12, weight: .semibold))
                        Text(choice.note)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.07)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(NekoPressButtonStyle(scale: 0.98))
            }

            HStack {
                Text("不接也没关系，其它玩法都能用")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                NekoSubtleButton(title: "我弄好了，再看看", systemImage: "arrow.clockwise", action: onRecheck)
            }
        }
        .padding(4)
    }
}
