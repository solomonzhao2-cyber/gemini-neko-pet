import Foundation

/// 分级卡审批追踪器：按 toolCallId 精准登记/结案，仅针对可能弹窗审批的工具按快速 15s / 慢速 60s 提醒一次
struct ApprovalTracker {
    /// 登记工具开始（始终追踪活跃并行工具以保证 .coding 姿态准确；是否超时提醒由 evaluateTimeouts 独立门控）
    static func registerPendingTool(
        in session: inout ConversationSessionState,
        event: PetEvent,
        timestamp: Date,
        config: AppConfig
    ) {
        if event.isApprovalRequest {
            markApprovalRequested(in: &session, event: event, timestamp: timestamp)
            return
        }
        let callId = event.toolCallId ?? "tool-\(timestamp.timeIntervalSince1970)-\(session.pendingTools.count)"
        let name = event.toolName ?? "工具"
        session.pendingTools[callId] = PendingToolCall(
            id: callId,
            name: name,
            startedAt: timestamp,
            alertFired: false
        )
        session.pendingTools[callId]?.isInnerAgent = event.isInnerAgent
        // 这几个工具本身就是在等人回答，不必等审批信号。Antigravity 没有权限弹窗信号，只有提问能准确知道
        session.pendingTools[callId]?.approvalRequested = 
            (event.agent == .claudeCode && questionTools.contains(name)) || (event.agent == .antigravity && name == "ask_question")
    }

    private static let questionTools: Set<String> = ["AskUserQuestion", "ExitPlanMode"]

    /// 审批请求不带调用编号，按工具名对到最近开始的那一次；对不上就用带递增序号的兜底 key，防止同名并行碰撞覆盖
    private static func markApprovalRequested(
        in session: inout ConversationSessionState,
        event: PetEvent,
        timestamp: Date
    ) {
        let name = event.toolName ?? "工具"
        if questionTools.contains(name), session.pendingTools.values.contains(where: { $0.name == name && $0.approvalRequested }) { return }
        var call: PendingToolCall
        if let matched = session.pendingTools.values
            .filter({ $0.name == name && !$0.approvalRequested })
            .max(by: { $0.startedAt < $1.startedAt }) {
            call = matched
        } else {
            var seq = 1
            while session.pendingTools["approval-\(name)-\(seq)"] != nil {
                seq += 1
            }
            call = PendingToolCall(id: "approval-\(name)-\(seq)", name: name, startedAt: timestamp)
        }
        call.startedAt = timestamp
        call.approvalRequested = true
        call.isInnerAgent = event.isInnerAgent
        session.pendingTools[call.id] = call
    }

    /// Codex 等几家的命令失败或被拒绝时不发「工具结束」。同一批工具几乎同时开始，主循环又开了新工具就说明上一批已经过去
    static func dropFinishedCodexTools(in session: inout ConversationSessionState, event: PetEvent, timestamp: Date) {
        guard event.agent?.mayOmitToolFailure == true, !event.isInnerAgent, !event.isApprovalRequest else { return }
        session.pendingTools = session.pendingTools.filter { timestamp.timeIntervalSince($0.value.startedAt) < 2.0 }
    }

    /// 被你拒绝的那一步 Claude Code 不会发「工具结束」；主循环又开了新工具，就说明之前那次已经答过了
    static func dropAnsweredApprovals(in session: inout ConversationSessionState, event: PetEvent, timestamp: Date) {
        guard event.agent == .claudeCode, !event.isInnerAgent, !event.isApprovalRequest else { return }
        session.pendingTools = session.pendingTools.filter { _, call in
            !call.approvalRequested || call.isInnerAgent || timestamp.timeIntervalSince(call.startedAt) < 2.0
        }
    }

    /// 主循环停下或开始新一轮：它自己的工具都结束了。Claude Code 的后台子智能体可能还在等你点允许，留着
    static func endMainLoopTools(in session: inout ConversationSessionState) {
        let keepsInner = session.agent == .claudeCode
        session.pendingTools = session.pendingTools.filter { keepsInner && $0.value.isInnerAgent }
    }

    /// 已经按审批请求叫过你，返回 true；还没来得及叫的，交给这条通知来叫
    static func absorbsPermissionNotice(in session: inout ConversationSessionState) -> Bool {
        let requested = session.pendingTools.values.filter(\.approvalRequested)
        for call in requested where !call.alertFired { session.pendingTools[call.id]?.alertFired = true }
        return requested.contains(where: \.alertFired)
    }

    /// 结案已结束的工具调用，不影响同一回合仍在并发执行的其他工具
    static func resolvePendingTool(
        in session: inout ConversationSessionState,
        toolCallId: String?,
        toolName: String? = nil
    ) {
        if let callId = toolCallId {
            if session.pendingTools.removeValue(forKey: callId) == nil, let toolName {
                // 同步清理无 ID 审批的兜底 key（含带序号 "approval-<name>-<seq>" 及兼容旧 "approval-<name>"），优先结案最早一条
                let prefix = "approval-\(toolName)-"
                if let fallbackKey = session.pendingTools
                    .filter({ $0.key == "approval-\(toolName)" || $0.key.hasPrefix(prefix) })
                    .min(by: { $0.value.startedAt < $1.value.startedAt })?.key {
                    session.pendingTools.removeValue(forKey: fallbackKey)
                }
            }
        } else if let oldestKey = session.pendingTools.min(by: { $0.value.startedAt < $1.value.startedAt })?.key {
            session.pendingTools.removeValue(forKey: oldestKey)
        }
    }

    /// 巡检所有挂起工具，触发超时的审批等待提醒并返回本轮全部新生成的气泡（不丢失同秒多会话超时）
    static func evaluateTimeouts(
        sessions: inout [String: ConversationSessionState],
        config: AppConfig,
        now: Date,
        makeBubble: (String, String, PetMood, String?, String?, AgentKind?, Date, Bool, TimeInterval?) -> BubbleMessage
    ) -> [BubbleMessage] {
        var triggeredBubbles: [BubbleMessage] = []

        for convId in sessions.keys.sorted() {
            guard var session = sessions[convId], !session.pendingTools.isEmpty else {
                continue
            }

            var updated = false
            for callId in session.pendingTools.keys.sorted() {
                guard var call = session.pendingTools[callId], !call.alertFired else {
                    continue
                }
                // Codex 和国产几家会明说哪一步要审批，没说的只是在跑，不猜；明说的也不归「猜测卡审批」那个开关管
                guard call.approvalRequested || (session.agent?.announcesApproval != true && config.shouldTrackApproval(forToolName: call.name)) else {
                    continue
                }
                // WHY-NOT: Codex 等收到审批请求也不能马上提醒：开着自动审批时同样会发，要留时间给它自己通过。Claude Code 是真要弹窗才发
                let isPrompt = call.approvalRequested && (session.agent == .claudeCode || session.agent == .antigravity)
                let threshold = isPrompt ? config.approvalPromptGraceSeconds
                    : call.approvalRequested ? config.fastToolApprovalTimeoutSeconds
                    : config.approvalTimeout(forToolName: call.name)
                guard now.timeIntervalSince(call.startedAt) >= threshold else {
                    continue
                }

                call.alertFired = true
                session.pendingTools[callId] = call
                session.mood = isPrompt ? max(session.mood, .thinking) : .apologizing
                // 一次弹出好几个权限窗也只算一件事
                if !session.alertIsApproval || session.unreadAlerts == 0 { session.unreadAlerts += 1 }
                session.alertIsApproval = call.approvalRequested
                session.lastUpdatedAt = now
                let body = isPrompt ? promptText(for: call.name) : "「\(call.name)」已等待超过 \(Int(threshold)) 秒，请确认是否在等你点审批喵～"
                session.statusMessage = body
                updated = true

                var bubble = makeBubble(
                    isPrompt ? "在等你" : "可能在等审批",
                    body,
                    session.mood,
                    session.displayName,
                    session.sourceApp,
                    session.agent,
                    now,
                    true,
                    call.approvalRequested ? config.longTaskAlertDisplaySeconds : nil
                )
                bubble.conversationId = session.conversationId
                session.alertBubbleID = bubble.id
                session.alertedAt = now
                session.alertPhase = .needsYou
                // 明说要审批的，被别的气泡盖住后还要再举起来
                session.heldBubble = call.approvalRequested ? bubble : nil
                triggeredBubbles.append(bubble)
            }

            if updated {
                sessions[convId] = session
            }
        }

        return triggeredBubbles
    }

    private static func promptText(for toolName: String) -> String {
        switch toolName {
        case "AskUserQuestion", "ask_question": return "有问题要你选一下，选完它才能接着干喵～"
        case "ExitPlanMode": return "计划写好了，等你点头喵～"
        default: return "想用「\(toolName)」，等你点允许喵～"
        }
    }
}
