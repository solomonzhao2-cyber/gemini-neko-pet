import AppKit
import NekoCore
import SwiftUI

/// 设置页「聊一句」的接入草稿与测试状态
extension SettingsViewModel {
    /// 换服务商：地址和模型自动填好，密钥换成那一家自己的，绝不把 A 家的密钥带到 B 家
    func selectQuickChatProvider(_ provider: QuickChatProvider) {
        guard provider != quickChatProvider, !isTestingQuickChat else { return }
        quickChatProvider = provider
        quickChatTestResult = nil
        let isSaved = provider == QuickChatProvider.detect(baseURL: config.quickChatBaseURL)
        quickChatBaseURL = isSaved ? config.quickChatBaseURL : provider.baseURL
        quickChatModel = isSaved ? config.quickChatModel : provider.defaultModel
        quickChatAPIKey = SecretStore.loadDraftAPIKey(for: provider, savedBaseURL: config.quickChatBaseURL)
    }

    /// 丢掉没保存的草稿，回到正在用的配置
    func resetQuickChatDraft() {
        guard !isTestingQuickChat else { return }
        quickChatProvider = QuickChatProvider.detect(baseURL: config.quickChatBaseURL)
        quickChatBaseURL = config.quickChatBaseURL
        quickChatModel = config.quickChatModel
        quickChatAPIKey = SecretStore.loadAPIKey(for: config.quickChatBaseURL, savedBaseURL: config.quickChatBaseURL)
        quickChatTestResult = nil
    }

    /// 真发一句很短的话；通了才保存，保存失败明确报红，不通就保持原来的配置不动
    func testQuickChat(save: @escaping (String, String, String) -> Result<String, Error>) {
        guard !isTestingQuickChat else { return }
        let base = quickChatBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = quickChatModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = quickChatAPIKey
        guard QuickChatEndpointPolicy.resolveChatCompletionsURL(baseURL: base) != nil else {
            quickChatTestResult = .failure("接口地址无效，请填完整的 http:// 或 https:// 地址")
            return
        }
        if QuickChatSetupIssue.offlineCheck(baseURL: base, apiKey: key) != nil {
            quickChatTestResult = .failure("先把密钥粘贴进来")
            return
        }
        guard !model.isEmpty else {
            quickChatTestResult = .failure("先填上模型名")
            return
        }
        isTestingQuickChat = true
        quickChatTestResult = nil
        Task { @MainActor [weak self] in
            let result: QuickChatTestResult
            do {
                _ = try await QuickChatService.streamSend(
                    messages: [QuickChatWireMessage(role: "user", content: "只回复一个字：好")],
                    baseURL: base,
                    model: model,
                    apiKey: key,
                    totalTimeoutSeconds: QuickChatService.defaultTotalTimeoutSeconds,
                    onProgress: { _ in }
                )
                switch save(base, model, key) {
                case .success:
                    result = .success("连上了，已保存，可以去聊了")
                case .failure(let saveError):
                    result = .failure("接口已连通，但保存密钥失败：\(saveError.localizedDescription)")
                }
            } catch {
                result = .failure(QuickChatError.friendlyMessage(for: error, baseURL: base, model: model))
            }
            self?.isTestingQuickChat = false
            self?.quickChatTestResult = result
        }
    }
}

enum QuickChatTestResult: Equatable {
    case success(String)
    case failure(String)
}

/// 「聊一句」接入卡：选服务商 → 粘贴密钥 → 测试并保存
struct QuickChatSettingsCard: View {
    @Bindable var viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    @Environment(\.colorScheme) private var colorScheme

    private var provider: QuickChatProvider { viewModel.quickChatProvider }

    var body: some View {
        SettingsSectionCard(title: "聊一句：接上 AI（只在你发消息时联网）") {
            VStack(alignment: .leading, spacing: 9) {
                NekoSegmentedControl(
                    items: QuickChatProvider.allCases,
                    selection: provider,
                    label: { $0.title },
                    onSelect: { viewModel.selectQuickChatProvider($0) }
                )

                fields.disabled(viewModel.isTestingQuickChat)

                HStack(spacing: 8) {
                    statusLine
                    Spacer(minLength: 6)
                    if case .failure = viewModel.quickChatTestResult {
                        NekoSubtleButton(title: "仍然保存") {
                            let base = viewModel.quickChatBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                            let model = viewModel.quickChatModel.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard QuickChatEndpointPolicy.resolveChatCompletionsURL(baseURL: base) != nil else {
                                viewModel.quickChatTestResult = .failure("接口地址无效，请先填完整的 http:// 或 https:// 地址")
                                return
                            }
                            guard !model.isEmpty else {
                                viewModel.quickChatTestResult = .failure("模型名不能为空，请先填上模型名")
                                return
                            }
                            switch callbacks.onSaveQuickChatSettings(base, model, viewModel.quickChatAPIKey) {
                            case .success:
                                viewModel.quickChatTestResult = .success("已保存，没有测试通过")
                            case .failure(let err):
                                viewModel.quickChatTestResult = .failure("保存失败：\(err.localizedDescription)")
                            }
                        }
                    }
                    NekoSubtleButton(
                        title: viewModel.isTestingQuickChat ? "测试中…" : "测试并保存",
                        systemImage: "bolt.horizontal.fill",
                        isProminent: true,
                        isDisabled: viewModel.isTestingQuickChat
                    ) {
                        viewModel.testQuickChat { base, model, key in
                            callbacks.onSaveQuickChatSettings(base, model, key)
                        }
                    }
                    NekoSubtleButton(
                        title: "去聊一句",
                        systemImage: "bubble.left.and.bubble.right.fill",
                        action: callbacks.onOpenQuickChat
                    )
                }

                NekoFormDivider()

                NekoFormRow(
                    title: "聊天时告诉她你最近在忙什么",
                    subtitle: QuickChatEndpointPolicy.isLoopbackEndpoint(baseURL: viewModel.config.quickChatBaseURL)
                        ? "默认关闭 · 现在用的是本地模型，内容不会离开这台电脑"
                        : "默认关闭 · 只对本地模型生效；用联网的服务商时，开了也不会发出去"
                ) {
                    Toggle("", isOn: Binding(
                        get: { viewModel.config.quickChatInjectLocalContext },
                        set: { _ in callbacks.onToggleQuickChatLocalContext() }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
        }
    }

    @ViewBuilder
    private var fields: some View {
        if provider == .local || provider == .custom {
            field("接口地址") {
                TextField("如 http://localhost:11434/v1", text: $viewModel.quickChatBaseURL)
            }
            if isRemotePlaintextHTTP {
                Label("该远程地址未使用 HTTPS，密钥和聊天内容会以明文传输，建议改用 https://", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color(red: 0.96, green: 0.68, blue: 0.24))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if provider != .local {
            field("密钥") {
                SecureField(provider.requiresAPIKey ? "粘贴 \(provider.title) 的密钥" : "没有可留空", text: $viewModel.quickChatAPIKey)
            }
        }
        field("模型") {
            TextField("模型名", text: $viewModel.quickChatModel)
        }
        if let url = provider.helpURL {
            HStack(spacing: 6) {
                Text(provider == .local
                    ? "要先装 Ollama，再在终端运行：ollama pull \(viewModel.quickChatModel)"
                    : "密钥只存在这台电脑上；费用由 \(provider.title) 向你的账户收取")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Spacer(minLength: 6)
                NekoSubtleButton(
                    title: provider == .local ? "下载 Ollama" : "去申请密钥",
                    systemImage: "arrow.up.right.square"
                ) { NSWorkspace.shared.open(url) }
            }
        }
    }

    private var isRemotePlaintextHTTP: Bool {
        guard let url = QuickChatEndpointPolicy.resolveChatCompletionsURL(baseURL: viewModel.quickChatBaseURL),
              url.scheme?.lowercased() == "http" else { return false }
        return !QuickChatEndpointPolicy.isLoopbackEndpoint(baseURL: viewModel.quickChatBaseURL)
    }

    private func field(_ label: String, @ViewBuilder input: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)
            input()
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        switch viewModel.quickChatTestResult {
        case .success(let text):
            Label(text, systemImage: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color(red: 0.30, green: 0.78, blue: 0.55))
        case .failure(let text):
            Label(text, systemImage: "exclamationmark.circle.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color(red: 0.95, green: 0.42, blue: 0.48))
                .fixedSize(horizontal: false, vertical: true)
        case nil:
            Text(viewModel.isTestingQuickChat ? "正在发一句话试试…" : "测试会真的发一句很短的话")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
    }
}
