import AppKit
import NekoCore
import NekoIPC
import SwiftUI

struct AudioSettingsTab: View {
    let viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    var body: some View {
        SettingsSectionCard(title: "提示音与猫娘语音（未读视觉角标永不静音）") {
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
                        value: Binding(
                            get: { Double(viewModel.config.soundVolume) },
                            set: { callbacks.onUpdateSoundVolume(Float($0)) }
                        ),
                        in: 0.1...1.0
                    )
                    .frame(width: 170)
                    Text("\(Int(viewModel.config.soundVolume * 100))%")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
            }

            NekoFormDivider()

            NekoFormRow(
                title: "开启猫娘语音播报",
                subtitle: "她会把提醒念出来，是电脑合成的声音；关掉就只响提示音"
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
        AgentConnectCard(model: viewModel.agentConnect)

        QuickChatSettingsCard(viewModel: viewModel, callbacks: callbacks)

        ChatMemoryCard(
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

        SettingsSectionCard(title: "内置番茄钟专注陪跑") {
            NekoFormRow(
                title: "专注与休息节奏",
                subtitle: "默认专注 \(viewModel.config.pomodoroFocusMinutes) 分钟 · 短休 \(viewModel.config.pomodoroBreakMinutes) 分钟"
            ) {
                if let badge = viewModel.snapshot.pomodoro.badgeText {
                    Text(badge)
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(NekoTheme.starlightGold(for: colorScheme))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(NekoTheme.goldChipFill(for: colorScheme)))
                        .overlay(Capsule().stroke(NekoTheme.goldChipBorder(for: colorScheme), lineWidth: 0.8))
                }
            }

            HStack(spacing: 8) {
                if viewModel.snapshot.pomodoro.isActive {
                    NekoSubtleButton(
                        title: viewModel.snapshot.pomodoro.phase == .paused ? "恢复专注" : "暂停",
                        systemImage: viewModel.snapshot.pomodoro.phase == .paused ? "play.fill" : "pause.fill",
                        isProminent: true,
                        action: callbacks.onTogglePausePomodoro
                    )
                    NekoSubtleButton(title: "结束本次番茄钟", action: callbacks.onStopPomodoro)
                } else {
                    NekoSubtleButton(
                        title: "开始 \(viewModel.config.pomodoroFocusMinutes) 分钟专注",
                        systemImage: "timer",
                        isProminent: true
                    ) {
                        callbacks.onStartPomodoro(viewModel.config.pomodoroFocusMinutes)
                    }
                    ForEach([15, 25, 45], id: \.self) { mins in
                        NekoSubtleButton(title: "\(mins)m") {
                            callbacks.onUpdatePomodoroConfig(mins, viewModel.config.pomodoroBreakMinutes)
                            callbacks.onStartPomodoro(mins)
                        }
                    }
                }
                Spacer()
            }

            NekoFormDivider()

            HStack(spacing: 14) {
                Stepper(
                    value: Binding(
                        get: { viewModel.config.pomodoroFocusMinutes },
                        set: { callbacks.onUpdatePomodoroConfig($0, viewModel.config.pomodoroBreakMinutes) }
                    ),
                    in: 5...90,
                    step: 5
                ) {
                    Text("自定义专注：\(viewModel.config.pomodoroFocusMinutes) 分钟")
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                }
                .controlSize(.small)

                Stepper(
                    value: Binding(
                        get: { viewModel.config.pomodoroBreakMinutes },
                        set: { callbacks.onUpdatePomodoroConfig(viewModel.config.pomodoroFocusMinutes, $0) }
                    ),
                    in: 1...30,
                    step: 1
                ) {
                    Text("短休：\(viewModel.config.pomodoroBreakMinutes) 分钟")
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                }
                .controlSize(.small)
                Spacer()
            }
        }

        SettingsAdvancedGroup(tab: .companion, hint: "提醒内容、审批猜测、说话语气、跟着敲键盘", viewModel: viewModel) {
            SettingsSectionCard(title: "AI 编程伴随提醒与敲键节拍") {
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

                NekoFormDivider()

                NekoFormRow(title: "对话猫娘人设语气增强", subtitle: "仅在会话启动时温和注入对话语气，严禁污染代码、注释与 commit") {
                    Toggle("", isOn: Binding(
                        get: { viewModel.config.personaInjectionEnabled },
                        set: { _ in callbacks.onTogglePersona() }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                NekoFormDivider()

                NekoFormRow(
                    title: "BongoCat 同步敲键",
                    subtitle: viewModel.accessibilityTrusted
                        ? "仅采匿名节拍脉冲，绝不读字符 · 辅助功能已授权 ✓"
                        : "仅采匿名节拍脉冲，绝不读字符 · 需先授予系统辅助功能"
                ) {
                    HStack(spacing: 8) {
                        if !viewModel.accessibilityTrusted {
                            NekoSubtleButton(title: "去授权…", action: callbacks.onOpenAccessibilitySettings)
                        }
                        Toggle("", isOn: Binding(
                            get: { viewModel.config.bongoCatTypingEnabled },
                            set: { _ in callbacks.onToggleBongoCatTyping() }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                }
            }
        }
    }
}

struct DiagnosticsSettingsTab: View {
    let viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    var body: some View {
        SettingsSectionCard(title: "实时运行状态与本地 IPC") {
            NekoFormRow(
                title: "情绪与姿态状态机",
                subtitle: "当前情绪：\(viewModel.snapshot.mood.displayName) · 活动层：\(viewModel.snapshot.activity.displayName)"
            ) {
                Text("活跃会话 \(viewModel.snapshot.activeSessionCount) · 未读 \(viewModel.snapshot.unreadCount)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            NekoFormDivider()

            VStack(alignment: .leading, spacing: 4) {
                Text("本地 Unix Socket 路径")
                    .font(.system(size: 11.5, weight: .medium))
                Text(NekoIPCDefaults.socketPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            NekoFormDivider()

            HStack(spacing: 8) {
                NekoSubtleButton(
                    title: "清除未读角标",
                    isDisabled: !viewModel.snapshot.hasUnreadAlert && viewModel.snapshot.bubble == nil,
                    action: callbacks.onAcknowledge
                )
                NekoSubtleButton(title: "复制 Socket 路径", action: callbacks.onCopySocketPath)
                Spacer()
                NekoSubtleButton(title: "打开数据目录…", action: callbacks.onOpenAppSupportFolder)
            }
        }

        SettingsSectionCard(title: "关于与致谢") {
            VStack(alignment: .leading, spacing: 6) {
                Text("免费的非官方同人作品，与 Google 无关，请勿售卖。")
                    .font(.system(size: 12, weight: .semibold))
                Text("""
                角色设计：ZipZipPipe
                骨骼与脸部：iswhater（模型身体由 Tripo AI 生成，已改动）
                模型与立绘按 CC BY-NC-SA 4.0 共享：要署名、不能商用、改编后用同样的授权
                动作：Quaternius、CMU 动作捕捉数据库、pixiv ChatVRM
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
