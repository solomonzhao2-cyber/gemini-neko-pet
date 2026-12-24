import AppKit
import NekoCore
import SwiftUI

struct QuickChatContentView: View {
    @Bindable var viewModel: QuickChatViewModel
    let onSend: () -> Void
    let onStop: () -> Void
    let onRetry: () -> Void
    let onClear: () -> Void
    let onRecheckSetup: () -> Void
    let onOpenSettings: (QuickChatProvider?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var canSend: Bool {
        !viewModel.isSending && viewModel.setupIssue == nil && !viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            headerBar
            conversationArea
            if !viewModel.errorText.isEmpty {
                errorBanner
            } else if !viewModel.statusText.isEmpty {
                statusFooter
            }
            inputRow
        }
        .padding(.horizontal, 14)
        .padding(.top, 9)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            ZStack {
                NekoVisualEffectView(
                    material: .hudWindow,
                    blendingMode: .behindWindow,
                    state: .active,
                    forcedDark: true
                )
                LinearGradient(
                    colors: [NekoTheme.overlayPopoverTop, NekoTheme.overlayPopoverBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .ignoresSafeArea(.container, edges: .top)
        )
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea(.container, edges: .top)
    }

    private var headerBar: some View {
        HStack(spacing: 7) {
            Color.clear.frame(width: 20, height: 1)

            NekoAvatarBadge(image: viewModel.avatarImage, stage: viewModel.avatarStage, size: 24, cornerRadius: 8)

            Text("轻聊")
                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)

            if !viewModel.modelName.isEmpty {
                Text(viewModel.modelName)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(NekoTheme.accentBright(for: colorScheme))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(NekoTheme.accentSoftFill(for: colorScheme)))
                    .lineLimit(1)
            }

            if viewModel.isLocalContextActive {
                Text("本机上下文")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.45, green: 0.90, blue: 0.72))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color(red: 0.20, green: 0.72, blue: 0.52).opacity(0.20)))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if viewModel.history.turnCount > 0 {
                Text("\(viewModel.history.turnCount)/\(viewModel.history.maxTurns) 轮")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Button(action: onClear) {
                Image(systemName: "trash")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(viewModel.history.isEmpty && !viewModel.isSending ? Color.secondary.opacity(0.45) : Color.secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(NekoTheme.subtleButtonFill(for: colorScheme))
                    )
            }
            .buttonStyle(NekoPressButtonStyle())
            .disabled(viewModel.history.isEmpty && !viewModel.isSending)
            .help("清空当前多轮对话历史")
            .accessibilityLabel("清空对话历史")

            Button { onOpenSettings(nil) } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(NekoTheme.subtleButtonFill(for: colorScheme))
                    )
            }
            .buttonStyle(NekoPressButtonStyle())
            .help("在偏好设置中配置模型接口、Key、记忆与本机上下文")
            .accessibilityLabel("打开轻聊偏好设置")
        }
        .padding(.top, 2)
    }

    private var conversationArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if let issue = viewModel.setupIssue {
                        QuickChatSetupGuide(issue: issue, onRecheck: onRecheckSetup, onChoose: { onOpenSettings($0) })
                    }
                    if viewModel.history.isEmpty {
                        if viewModel.setupIssue == nil { emptyWelcomeCard }
                    } else {
                        ForEach(viewModel.history.messages) { msg in
                            messageRow(msg)
                        }
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("quick-chat-bottom")
                }
                .padding(10)
            }
            .onChange(of: viewModel.scrollTick) { _, _ in
                if reduceMotion {
                    proxy.scrollTo("quick-chat-bottom", anchor: .bottom)
                } else {
                    withAnimation(.easeOut(duration: 0.14)) {
                        proxy.scrollTo("quick-chat-bottom", anchor: .bottom)
                    }
                }
            }
        }
        .frame(minHeight: 130, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(NekoTheme.cardFill(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(NekoTheme.cardBorder(for: colorScheme), lineWidth: 0.9)
        )
    }

    private var emptyWelcomeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("有什么想和猫娘聊一句的吗喵？她能记住最近 10 轮对话。")
                .font(.system(size: 12))
                .foregroundStyle(.primary.opacity(0.92))
                .lineSpacing(2.5)
            HStack(spacing: 8) {
                Text("正在用：\(QuickChatProvider.detect(baseURL: viewModel.baseURL).title)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                NekoSubtleButton(title: "换一家", systemImage: "slider.horizontal.3") { onOpenSettings(nil) }
            }
        }
        .padding(4)
    }

    @ViewBuilder
    private func messageRow(_ msg: QuickChatMessage) -> some View {
        if msg.role == .user {
            HStack {
                Spacer(minLength: 36)
                Text(msg.content)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(NekoTheme.accent(for: colorScheme).opacity(0.72))
                    )
            }
        } else {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    if msg.content.isEmpty && msg.isStreaming {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.mini)
                            Text(msg.isThinkingReasoning ? "推理思考中…" : "连接模型中…")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text(msg.content + (msg.isStreaming ? " ▍" : ""))
                            .font(.system(size: 12.2))
                            .foregroundStyle(.primary)
                            .lineSpacing(2.5)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if msg.isTruncated {
                        Label("已达服务端长度上限，回复可能不完整", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color(red: 0.99, green: 0.80, blue: 0.36))
                    } else if msg.isStopped {
                        Text("已停止生成")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.white.opacity(0.09), lineWidth: 0.8)
                )
                Spacer(minLength: 22)
            }
        }
    }

    private var errorBanner: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.48))
            Text(viewModel.errorText)
                .font(.system(size: 11))
                .foregroundStyle(Color(red: 1.0, green: 0.80, blue: 0.82))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if viewModel.canRetry {
                Button(action: onRetry) {
                    Text("重试")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color(red: 0.88, green: 0.24, blue: 0.34))
                        )
                }
                .buttonStyle(NekoPressButtonStyle())
                .accessibilityLabel("重试发送刚才的轻聊消息")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(red: 0.85, green: 0.20, blue: 0.30).opacity(0.20))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Color(red: 1.0, green: 0.38, blue: 0.46).opacity(0.50), lineWidth: 0.9)
        )
    }

    private var statusFooter: some View {
        Text(viewModel.statusText)
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private var inputRow: some View {
        HStack(spacing: 8) {
            TextField(viewModel.setupIssue == nil ? "说点什么吧…（回车发送）" : "接上 AI 后就能聊了", text: $viewModel.inputText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                        .fill(NekoTheme.segmentedTrackFill(for: colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                        .stroke(NekoTheme.accentBorder(for: colorScheme).opacity(0.6), lineWidth: 0.9)
                )
                .disabled(viewModel.isSending || viewModel.setupIssue != nil)
                .onSubmit(onSend)

            if viewModel.isSending {
                Button(action: onStop) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color(red: 0.88, green: 0.26, blue: 0.36))
                        )
                }
                .buttonStyle(NekoPressButtonStyle())
                .help("停止本次流式生成")
                .accessibilityLabel("停止生成")
            } else {
                Button(action: onSend) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(
                                    canSend
                                        ? NekoTheme.accent(for: colorScheme)
                                        : NekoTheme.accent(for: colorScheme).opacity(0.35)
                                )
                        )
                }
                .buttonStyle(NekoPressButtonStyle())
                .disabled(!canSend)
                .accessibilityLabel("发送轻聊消息")
            }
        }
    }
}
