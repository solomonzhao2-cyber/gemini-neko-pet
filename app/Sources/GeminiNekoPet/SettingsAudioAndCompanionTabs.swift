import AppKit
import NekoCore
import SwiftUI

struct AudioSettingsTab: View {
    @Bindable var viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    var body: some View {
        SettingsSectionCard(title: "提示音与角色语音（未读视觉角标永不静音）") {
            NekoFormRow(title: "声音提醒策略") {
                NekoSegmentedControl(
                    items: SoundMode.allCases,
                    selection: viewModel.config.soundMode,
                    label: soundShortLabel,
                    onSelect: callbacks.onSelectSoundMode
                )
            }

            NekoFormDivider()

            NekoFormRow(title: "提示音音量") {
                HStack(spacing: 8) {
                    Slider(
                        value: $viewModel.draftSoundVolume,
                        in: 0.1...1.0,
                        onEditingChanged: { editing in
                            if !editing {
                                callbacks.onUpdateSoundVolume(Float(viewModel.draftSoundVolume))
                            }
                        }
                    )
                    .frame(width: 170)
                    Text("\(Int(viewModel.draftSoundVolume * 100))%")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
            }

            NekoFormDivider()

            NekoFormRow(
                title: "角色语音",
                subtitle: "打开后，提醒会先响提示音再由当前角色开口说话，点她也会回应；关掉就只响提示音、点她不出声"
            ) {
                Toggle("", isOn: Binding(
                    get: { viewModel.config.voiceEnabled },
                    set: { _ in callbacks.onToggleVoice() }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
        }

        SettingsAdvancedGroup(tab: .audio, hint: "桌宠没开时响铃、前台静音、表情试播", viewModel: viewModel) {
            SettingsSectionCard(title: "更多声音选项") {
                NekoFormRow(
                    title: "桌宠关闭时离线响铃兜底",
                    subtitle: "默认关闭 · 开启且非静音时，未运行桌宠仍响系统音（已过滤取消/后台/子智能体）"
                ) {
                    Toggle("", isOn: Binding(
                        get: { viewModel.config.offlineFallbackSoundEnabled },
                        set: { _ in callbacks.onToggleOfflineFallbackSound() }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                NekoFormDivider()

                NekoFormRow(
                    title: "来源 IDE 在前台时静音完成音",
                    subtitle: "默认关闭 · 仅识别应用级前台（报错提醒不受影响；多标签并行时建议保持关闭）"
                ) {
                    Toggle("", isOn: Binding(
                        get: { viewModel.config.muteWhenSourceAppActive },
                        set: { _ in callbacks.onToggleMuteWhenSourceAppActive() }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }

            SettingsSectionCard(title: "全状态表情与语音试播") {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        NekoSubtleButton(title: "待机") { callbacks.onPreviewMood(.idle) }
                        NekoSubtleButton(title: "思考") { callbacks.onPreviewMood(.thinking) }
                        NekoSubtleButton(title: "干活") { callbacks.onPreviewMood(.coding) }
                        NekoSubtleButton(title: "等你确认", action: callbacks.onPreviewWaiting)
                    }
                    HStack(spacing: 7) {
                        NekoSubtleButton(title: "庆祝") { callbacks.onPreviewMood(.celebrating) }
                        NekoSubtleButton(title: "报错") { callbacks.onPreviewMood(.apologizing) }
                        NekoSubtleButton(title: "打盹", action: callbacks.onPreviewSleepy)
                        NekoSubtleButton(title: "久坐提醒", action: callbacks.onTestSedentary)
                    }
                }
            }
        }
    }

    private func soundShortLabel(_ mode: SoundMode) -> String {
        switch mode {
        case .all: return "全开"
        case .importantOnly: return "仅重要"
        case .muted: return "静音"
        }
    }
}

struct CompanionSettingsTab: View {
    @Bindable var viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        AgentConnectCard(model: viewModel.agentConnect, ipcStartError: viewModel.ipcStartError)

        QuickChatSettingsCard(viewModel: viewModel, callbacks: callbacks)

        ChatMemoryCard(
            characterTitle: PetCharacter.current(in: viewModel.config).title,
            isEnabled: viewModel.config.quickChatMemoryEnabled,
            isRemote: !QuickChatEndpointPolicy.isLoopbackEndpoint(baseURL: viewModel.config.quickChatBaseURL),
            model: viewModel.chatMemory,
            onToggle: callbacks.onToggleQuickChatMemory
        )

        SettingsSectionCard(title: "休息提醒") {
            NekoFormRow(title: "久坐喝水伸懒腰提醒", subtitle: "每 45 分钟温柔提醒起身活动") {
                Toggle("", isOn: Binding(
                    get: { viewModel.config.sedentaryReminderEnabled },
                    set: { _ in callbacks.onToggleSedentary() }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
        }

        SettingsAdvancedGroup(tab: .companion, hint: "提醒内容、审批猜测", viewModel: viewModel) {
            SettingsSectionCard(title: "AI 编程伴随提醒") {
                NekoFormRow(
                    title: "提醒里显示 AI 最后说的话",
                    subtitle: "只在这台电脑上截取一句，不上传、不朗读；关掉就只说「完成了」"
                ) {
                    Toggle("", isOn: Binding(
                        get: { viewModel.config.replyDigestEnabled },
                        set: { _ in callbacks.onToggleReplyDigest() }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                NekoFormDivider()

                NekoFormRow(
                    title: "等太久就猜是在等你点允许（实验性）",
                    subtitle: "默认关闭 · 快速工具 \(Int(viewModel.config.fastToolApprovalTimeoutSeconds))s / 慢速工具 \(Int(viewModel.config.slowToolApprovalTimeoutSeconds))s 未响应自动提醒"
                ) {
                    Toggle("", isOn: Binding(
                        get: { viewModel.config.approvalReminderEnabled },
                        set: { _ in callbacks.onToggleApprovalReminder() }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
        }
    }
}

struct AboutSettingsTab: View {
    let viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    var body: some View {
        SettingsSectionCard(title: "数据与快捷维护") {
            NekoFormRow(
                title: "本地数据与模型目录",
                subtitle: "包含配置文件、提醒日志、内置模型与轻聊记忆"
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
        }

        SettingsSectionCard(title: "关于与致谢") {
            VStack(alignment: .leading, spacing: 6) {
                Text("免费的非官方同人作品，与 Google / Anthropic / OpenAI 无关，请勿售卖。")
                    .font(.system(size: 12, weight: .semibold))
                Text("""
                角色：Gemini、Claude、GPT
                角色设计：ZipZipPipe
                Gemini 骨骼与脸部：iswhater（身体由 Tripo AI 生成，已改动）
                Claude 3D 模型：身体由 Tripo AI 生成，双手改自 pixiv VRM1_Sample 样例模型
                GPT 3D 模型：改自 nanf4679-NAV 的白龙娘（Bailong 3D，CC BY 4.0）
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
