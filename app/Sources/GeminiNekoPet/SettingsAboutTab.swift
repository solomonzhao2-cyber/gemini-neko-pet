import AppKit
import NekoCore
import SwiftUI

struct AboutSettingsTab: View {
    @Bindable var viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    var body: some View {
        SettingsSectionCard(title: "版本与反馈") {
            NekoFormRow(
                title: "当前版本",
                subtitle: "\(viewModel.appVersionDisplay) · 平时不联网，点右侧前往 GitHub 查看新版"
            ) {
                NekoSubtleButton(
                    title: "前往发布页",
                    systemImage: "arrow.up.right.square",
                    action: callbacks.onOpenReleasesPage
                )
            }

            NekoFormDivider()

            NekoFormRow(
                title: "问题反馈诊断摘要",
                subtitle: "一键复制系统环境、工具接入状态与脱敏事件摘要，不含密钥、聊天内容与本机路径"
            ) {
                HStack(spacing: 7) {
                    if viewModel.lastDiagnosticsPreview != nil {
                        NekoSubtleButton(
                            title: viewModel.showDiagnosticsPreview ? "收起内容" : "预览内容",
                            action: { viewModel.showDiagnosticsPreview.toggle() }
                        )
                    }
                    NekoSubtleButton(
                        title: viewModel.isCopyingDiagnostics ? "整理中…" : "复制诊断信息",
                        systemImage: "doc.on.doc",
                        isProminent: true,
                        isDisabled: viewModel.isCopyingDiagnostics,
                        action: callbacks.onCopyDiagnostics
                    )
                }
            }

            if let notice = viewModel.diagnosticsCopyNotice {
                Text(notice)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color(red: 0.16, green: 0.66, blue: 0.34))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if viewModel.showDiagnosticsPreview, let preview = viewModel.lastDiagnosticsPreview {
                ScrollView {
                    Text(preview)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 160)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
            }
        }

        SettingsSectionCard(title: "数据与快捷维护") {
            NekoFormRow(
                title: "本地数据与模型目录",
                subtitle: "包含配置文件、提醒日志、自定义模型与轻聊记忆"
            ) {
                NekoSubtleButton(title: "打开数据目录…", action: callbacks.onOpenAppSupportFolder)
            }

            NekoFormDivider()

            NekoFormRow(
                title: "未读提醒状态",
                subtitle: viewModel.snapshot.hasUnreadAlert
                    ? "当前有 \(viewModel.snapshot.unreadCount) 条未读提醒"
                    : "当前没有未读提醒"
            ) {
                NekoSubtleButton(
                    title: "清除未读角标",
                    isDisabled: !viewModel.snapshot.hasUnreadAlert && viewModel.snapshot.bubble == nil,
                    action: callbacks.onAcknowledge
                )
            }

            NekoFormDivider()

            NekoFormRow(
                title: "卸载前一键清理",
                subtitle: "自动取消全部已接入的 AI 工具并关闭开机自启（不会删除你的配置与聊天记忆）"
            ) {
                NekoSubtleButton(
                    title: viewModel.agentConnect.isCleaningAll ? "清理中…" : "一键清理…",
                    isDisabled: viewModel.agentConnect.isCleaningAll || viewModel.agentConnect.busyAgent != nil,
                    action: callbacks.onUninstallCleanup
                )
            }

            if let cleanupNotice = viewModel.uninstallCleanupNotice {
                Text(cleanupNotice)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(cleanupNotice.contains("失败") ? Color(red: 0.96, green: 0.36, blue: 0.42) : Color(red: 0.16, green: 0.66, blue: 0.34))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }

        SettingsSectionCard(title: "关于与致谢") {
            VStack(alignment: .leading, spacing: 6) {
                Text("免费的非官方同人作品，与 Google / Anthropic / OpenAI / DeepSeek 无关，请勿售卖。")
                    .font(.system(size: 12, weight: .semibold))
                Text("""
                角色：Gemini、Claude、GPT、大肥鱼（DeepSeek 鲸娘）
                角色设计：ZipZipPipe（大肥鱼原设：上善无形「溟月」/ ZipZipPipe）
                Gemini 骨骼与脸部：iswhater（身体由 Tripo AI 生成，已改动）
                Claude 3D 模型：身体由 Tripo AI 生成，双手改自 pixiv VRM1_Sample 样例模型
                GPT 3D 模型：改自 nanf4679-NAV 的白龙娘（Bailong 3D，CC BY 4.0）
                大肥鱼 3D 模型：改自 ニケ（tegnike/deepseek-chan-vrm，CC BY-NC-SA 4.0）
                角色模型与立绘按 CC BY-NC-SA 4.0 共享：要署名、不能商用、改编后用同样的授权
                动作：Quaternius、CMU 动作捕捉数据库、pixiv ChatVRM
                预录角色语音：基于 Qwen3-TTS（Apache 2.0）本地生成
                """)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineSpacing(3)
                .textSelection(.enabled)
                if let credits = Bundle.main.url(forResource: "CREDITS", withExtension: "txt") {
                    HStack {
                        Spacer()
                        NekoSubtleButton(title: "查看完整许可", systemImage: "doc.text") { NSWorkspace.shared.open(credits) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
