import AppKit
import NekoCore
import Observation
import SwiftUI

/// 按需轻聊状态模型（遵循 CLT 无 SwiftUIMacros 约束，统一用 @Observable 管理视图状态）
@MainActor
@Observable
final class QuickChatViewModel {
    var inputText: String = ""
    var history: QuickChatHistory = QuickChatHistory()
    var statusText: String = ""
    var errorText: String = ""
    var canRetry: Bool = false
    var isSending: Bool = false
    /// 还没接好 AI 时显示引导，nil 表示可以聊
    var setupIssue: QuickChatSetupIssue?
    var scrollTick: Int = 0
    var baseURL: String
    var modelName: String
    var injectLocalContext: Bool
    var memoryEnabled: Bool
    var avatarImage: NSImage?
    var avatarStage: PetGrowthStage = .kitten

    var isLocalContextActive: Bool {
        QuickChatEndpointPolicy.shouldInjectLocalContext(enabled: injectLocalContext, baseURL: baseURL)
    }

    init(
        baseURL: String,
        modelName: String,
        injectLocalContext: Bool,
        memoryEnabled: Bool,
        avatarImage: NSImage? = nil,
        avatarStage: PetGrowthStage = .kitten
    ) {
        self.baseURL = baseURL
        self.modelName = modelName
        self.injectLocalContext = injectLocalContext
        self.memoryEnabled = memoryEnabled
        self.avatarImage = avatarImage
        self.avatarStage = avatarStage
    }
}

/// 按需快捷轻聊浮窗（暗色磨砂 HUD + 多轮 SSE 流式对话 + 失败回填红色重试 + 设置直达去重）
/// 仅用户主动打开时存在，默认零后台网络活动；关闭或清空时自动取消进行中的流式请求。
@MainActor
final class QuickChatWindowController: NSObject, NSWindowDelegate {
    let viewModel: QuickChatViewModel
    private var panel: NSPanel?
    private var activeTask: Task<Void, Never>?
    private var activeToken: UUID?
    private var lastFailedPrompt: String?

    private let memoryModel: ChatMemoryModel
    private let petTitleProvider: () -> String
    private let contextProvider: () -> QuickChatContextSnapshot?
    /// 参数是要预选的服务商，nil 表示只打开设置
    private let onOpenSettings: (QuickChatProvider?) -> Void
    private var setupCheckTask: Task<Void, Never>?
    private let onReplyReceived: (String, QuickChatEmotion) -> Void
    /// 情绪标签一到就回调，让身体先于正文反应
    private let onEmotion: (QuickChatEmotion) -> Void

    private static let defaultWidth: CGFloat = 396
    private static let defaultHeight: CGFloat = 336

    init(
        config: AppConfig,
        memoryModel: ChatMemoryModel,
        avatarImage: NSImage? = nil,
        petTitleProvider: @escaping () -> String,
        contextProvider: @escaping () -> QuickChatContextSnapshot?,
        onOpenSettings: @escaping (QuickChatProvider?) -> Void,
        onEmotion: @escaping (QuickChatEmotion) -> Void,
        onReplyReceived: @escaping (String, QuickChatEmotion) -> Void
    ) {
        self.viewModel = QuickChatViewModel(
            baseURL: config.quickChatBaseURL,
            modelName: config.quickChatModel,
            injectLocalContext: config.quickChatInjectLocalContext,
            memoryEnabled: config.quickChatMemoryEnabled,
            avatarImage: avatarImage
        )
        self.memoryModel = memoryModel
        self.petTitleProvider = petTitleProvider
        self.contextProvider = contextProvider
        self.onOpenSettings = onOpenSettings
        self.onEmotion = onEmotion
        self.onReplyReceived = onReplyReceived
        super.init()
    }

    var currentPanel: NSPanel? { panel }

    func updateConfig(_ config: AppConfig, avatarImage: NSImage? = nil, avatarStage: PetGrowthStage? = nil) {
        if viewModel.baseURL != config.quickChatBaseURL {
            viewModel.baseURL = config.quickChatBaseURL
        }
        if viewModel.modelName != config.quickChatModel {
            viewModel.modelName = config.quickChatModel
        }
        if viewModel.injectLocalContext != config.quickChatInjectLocalContext {
            viewModel.injectLocalContext = config.quickChatInjectLocalContext
        }
        if viewModel.memoryEnabled != config.quickChatMemoryEnabled {
            viewModel.memoryEnabled = config.quickChatMemoryEnabled
        }
        if let avatarImage {
            viewModel.avatarImage = avatarImage
        }
        if let avatarStage, viewModel.avatarStage != avatarStage {
            viewModel.avatarStage = avatarStage
        }
        // 引导开着时，设置里一保存就自动收起
        if viewModel.setupIssue != nil, panel?.isVisible == true {
            refreshSetupIssue()
        }
    }

    func refreshSetupIssue() {
        setupCheckTask?.cancel()
        setupCheckTask = Task { @MainActor [weak self] in
            guard let base = self?.viewModel.baseURL, let model = self?.viewModel.modelName else { return }
            let issue = await QuickChatService.checkSetup(baseURL: base, model: model, apiKey: SecretStore.loadAPIKey())
            guard !Task.isCancelled, let self, self.viewModel.setupIssue != issue else { return }
            self.viewModel.setupIssue = issue
        }
    }

    func showNear(petFrame: NSRect, avatarImage: NSImage? = nil, avatarStage: PetGrowthStage? = nil) {
        if let avatarImage { viewModel.avatarImage = avatarImage }
        if let avatarStage { viewModel.avatarStage = avatarStage }
        refreshSetupIssue()

        if let existing = panel {
            reposition(existing, near: petFrame)
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let size = NSSize(width: Self.defaultWidth, height: Self.defaultHeight)
        // WHY-NOT: 统一锁定 .darkAqua 暗色磨砂 HUD 消除浅色系统下与右键面板同屏割裂；
        // 关闭 isMovableByWindowBackground 避免正文划词选择与输入框交互被误判为拖窗。
        let newPanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.appearance = NSAppearance(named: .darkAqua)
        newPanel.minSize = NSSize(width: 344, height: 256)
        newPanel.maxSize = NSSize(width: 620, height: 640)
        newPanel.title = "和猫娘聊一句"
        newPanel.titleVisibility = .hidden
        newPanel.titlebarAppearsTransparent = true
        newPanel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        newPanel.standardWindowButton(.zoomButton)?.isHidden = true
        newPanel.isMovableByWindowBackground = false
        newPanel.level = .floating
        newPanel.isFloatingPanel = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.delegate = self

        let view = QuickChatContentView(
            viewModel: viewModel,
            onSend: { [weak self] in self?.handleSend() },
            onStop: { [weak self] in self?.handleStopGeneration() },
            onRetry: { [weak self] in self?.handleRetry() },
            onClear: { [weak self] in self?.handleClearHistory() },
            onRecheckSetup: { [weak self] in self?.refreshSetupIssue() },
            onOpenSettings: { [weak self] provider in self?.onOpenSettings(provider) }
        )
        newPanel.contentView = NSHostingView(rootView: view)
        reposition(newPanel, near: petFrame)
        self.panel = newPanel
        NSApp.activate(ignoringOtherApps: true)
        newPanel.makeKeyAndOrderFront(nil)
    }

    func close() {
        cancelActiveStream()
        panel?.orderOut(nil)
    }

    func windowWillClose(_ notification: Notification) {
        cancelActiveStream()
    }

    private func reposition(_ target: NSPanel, near petFrame: NSRect) {
        let size = target.frame.size
        var x = petFrame.minX - size.width - 14.0
        var y = petFrame.midY - size.height * 0.5
        if let visible = (NSScreen.screens.first(where: { $0.frame.intersects(petFrame) }) ?? NSScreen.main)?.visibleFrame {
            if x < visible.minX + 12.0 {
                x = min(visible.maxX - size.width - 12.0, petFrame.maxX + 14.0)
            }
            y = max(visible.minY + 12.0, min(y, visible.maxY - size.height - 12.0))
        }
        target.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func cancelActiveStream() {
        activeTask?.cancel()
        activeTask = nil
    }

    private func handleStopGeneration() {
        guard viewModel.isSending else { return }
        cancelActiveStream()
    }

    private func handleClearHistory() {
        cancelActiveStream()
        activeToken = nil
        lastFailedPrompt = nil
        viewModel.isSending = false
        viewModel.history.clear()
        viewModel.errorText = ""
        viewModel.canRetry = false
        viewModel.statusText = "对话记录已清空"
    }

    private func handleRetry() {
        guard !viewModel.isSending else { return }
        let current = viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !current.isEmpty {
            handleSend(overridePrompt: current)
        } else if let failed = lastFailedPrompt, !failed.isEmpty {
            handleSend(overridePrompt: failed)
        }
    }

    private func handleSend(overridePrompt: String? = nil) {
        let rawPrompt = overridePrompt ?? viewModel.inputText
        let prompt = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !viewModel.isSending, viewModel.setupIssue == nil else { return }

        let base = viewModel.baseURL
        let model = viewModel.modelName
        let apiKey = SecretStore.loadAPIKey()
        let title = petTitleProvider()
        let localContext: QuickChatContextSnapshot? = viewModel.isLocalContextActive
            ? contextProvider()
            : nil
        let sentMemory: QuickChatMemory? = viewModel.memoryEnabled ? memoryModel.memory : nil
        let systemPrompt = QuickChatPromptBuilder.buildSystemPrompt(
            petTitle: title,
            localContext: localContext,
            memory: sentMemory
        )

        let userMsg = viewModel.history.append(QuickChatMessage(role: .user, content: prompt))
        let assistantMsg = viewModel.history.append(QuickChatMessage(
            role: .assistant,
            content: "",
            isStreaming: true
        ))
        let wireMessages = viewModel.history.buildWireMessages(
            systemPrompt: systemPrompt,
            excludingIds: [assistantMsg.id]
        )

        viewModel.inputText = ""
        viewModel.errorText = ""
        viewModel.canRetry = false
        viewModel.statusText = localContext != nil ? "已附带本机实时上下文 · 连接中…" : "猫娘正在想怎么回你…"
        viewModel.isSending = true
        viewModel.scrollTick &+= 1
        lastFailedPrompt = nil

        let token = UUID()
        activeToken = token
        let assistantId = assistantMsg.id
        let userId = userMsg.id

        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let finalReply = try await QuickChatService.streamSend(
                    messages: wireMessages,
                    baseURL: base,
                    model: model,
                    apiKey: apiKey
                ) { [weak self] progress in
                    await MainActor.run {
                        guard let self, self.activeToken == token else { return }
                        let parsed = QuickChatReplyParser.parse(progress.content, isFinal: false)
                        let known = self.viewModel.history.messages.first(where: { $0.id == assistantId })?.emotion
                        if known == nil, let emotion = parsed.emotion {
                            self.onEmotion(emotion)
                        }
                        self.viewModel.history.updateMessage(
                            id: assistantId,
                            content: parsed.text,
                            emotion: parsed.emotion,
                            isStreaming: true,
                            isThinkingReasoning: progress.isThinkingReasoning
                        )
                        if progress.isThinkingReasoning {
                            self.viewModel.statusText = "推理模型深度思考中…"
                        } else if !parsed.text.isEmpty {
                            self.viewModel.statusText = "正在回复…"
                        }
                        self.viewModel.scrollTick &+= 1
                    }
                }

                guard self.activeToken == token else { return }
                let parsed = QuickChatReplyParser.parse(finalReply.content, isFinal: true)
                let replyText = parsed.text.isEmpty ? "喵～" : parsed.text
                self.viewModel.history.updateMessage(
                    id: assistantId,
                    content: replyText,
                    emotion: parsed.emotion,
                    isStreaming: false,
                    isThinkingReasoning: false,
                    isTruncated: finalReply.isTruncated,
                    isStopped: false
                )
                if finalReply.isTruncated {
                    self.viewModel.statusText = "回复较长，已达服务端长度上限"
                } else if finalReply.usedReasoningFallback {
                    self.viewModel.statusText = "该模型未返回独立正文，已展示推理输出"
                } else {
                    self.viewModel.statusText = ""
                }
                // 生成途中用户可能刚关掉记忆，以当前开关为准；记了什么要让用户当场看见
                if let sentMemory, self.viewModel.memoryEnabled {
                    let before = self.memoryModel.memory.items.count
                    let added = self.memoryModel.apply(
                        remembers: parsed.remembers,
                        forgetNumbers: parsed.forgets,
                        sentItems: sentMemory.items
                    )
                    if !added.isEmpty {
                        self.viewModel.statusText = "记住了：" + added.joined(separator: "；")
                    } else if self.memoryModel.memory.items.count < before {
                        self.viewModel.statusText = "已忘掉那件事"
                    }
                }
                self.viewModel.isSending = false
                self.activeTask = nil
                self.viewModel.scrollTick &+= 1
                self.onReplyReceived(replyText, parsed.emotion ?? .neutral)
            } catch let error as QuickChatError where error == .cancelled {
                guard self.activeToken == token else { return }
                self.finishStoppedRequest(assistantId: assistantId, userId: userId, originalPrompt: prompt)
            } catch {
                guard self.activeToken == token else { return }
                self.finishFailedRequest(
                    assistantId: assistantId,
                    userId: userId,
                    originalPrompt: prompt,
                    message: QuickChatError.friendlyMessage(for: error, baseURL: base, model: model)
                )
            }
        }
    }

    private func finishStoppedRequest(assistantId: UUID, userId: UUID, originalPrompt: String) {
        let partial = viewModel.history.messages
            .first(where: { $0.id == assistantId })?
            .content
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if partial.isEmpty {
            viewModel.history.removeMessage(id: assistantId)
            viewModel.history.removeMessage(id: userId)
            if viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                viewModel.inputText = originalPrompt
            }
            viewModel.statusText = "已取消发送，原输入已回填"
        } else {
            viewModel.history.updateMessage(
                id: assistantId,
                content: partial,
                isStreaming: false,
                isThinkingReasoning: false,
                isStopped: true
            )
            viewModel.statusText = "已停止生成"
        }
        viewModel.isSending = false
        activeTask = nil
    }

    private func finishFailedRequest(
        assistantId: UUID,
        userId: UUID,
        originalPrompt: String,
        message: String
    ) {
        let partial = viewModel.history.messages
            .first(where: { $0.id == assistantId })?
            .content
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if partial.isEmpty {
            viewModel.history.removeMessage(id: assistantId)
            viewModel.history.removeMessage(id: userId)
            if viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                viewModel.inputText = originalPrompt
            }
        } else {
            viewModel.history.updateMessage(
                id: assistantId,
                content: partial,
                isStreaming: false,
                isThinkingReasoning: false,
                isStopped: true
            )
        }
        lastFailedPrompt = originalPrompt
        viewModel.errorText = message
        viewModel.canRetry = true
        viewModel.statusText = ""
        viewModel.isSending = false
        activeTask = nil
    }
}
