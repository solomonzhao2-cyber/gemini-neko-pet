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
    }

    /// 审批请求不带调用编号，按工具名对到最近开始的那一次；对不上就单独记一条
    private static func markApprovalRequested(
        in session: inout ConversationSessionState,
        event: PetEvent,
        timestamp: Date
    ) {
        let name = event.toolName ?? "工具"
        var call = session.pendingTools.values
            .filter { $0.name == name && !$0.approvalRequested }
            .max { $0.startedAt < $1.startedAt }
            ?? PendingToolCall(id: "approval-\(name)", name: name, startedAt: timestamp)
        call.startedAt = timestamp
        call.approvalRequested = true
        session.pendingTools[call.id] = call
    }

    /// Codex 等几家的命令失败或被拒绝时不发「工具结束」。同一批工具几乎同时开始，主循环又开了新工具就说明上一批已经过去
    static func dropFinishedCodexTools(in session: inout ConversationSessionState, event: PetEvent, timestamp: Date) {
        guard event.agent?.mayOmitToolFailure == true, !event.isInnerAgent, !event.isApprovalRequest else { return }
        session.pendingTools = session.pendingTools.filter { timestamp.timeIntervalSince($0.value.startedAt) < 2.0 }
    }

    /// 结案已结束的工具调用，不影响同一回合仍在并发执行的其他工具
    static func resolvePendingTool(
        in session: inout ConversationSessionState,
        toolCallId: String?
    ) {
        if let callId = toolCallId {
            session.pendingTools.removeValue(forKey: callId)
        } else if let oldestKey = session.pendingTools.min(by: { $0.value.startedAt < $1.value.startedAt })?.key {
            session.pendingTools.removeValue(forKey: oldestKey)
        }
    }

    /// 巡检所有挂起工具，触发超时的审批等待提醒并返回最新生成的气泡（若有）
    static func evaluateTimeouts(
        sessions: inout [String: ConversationSessionState],
        config: AppConfig,
        now: Date,
        makeBubble: (String, String, PetMood, String?, String?, AgentKind?, Date, Bool) -> BubbleMessage
    ) -> BubbleMessage? {
        var triggeredBubble: BubbleMessage?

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
                // WHY-NOT: 收到审批请求也不能马上提醒：Codex 开着自动审批时同样会发，要留时间给它自己通过
                let threshold = call.approvalRequested
                    ? config.fastToolApprovalTimeoutSeconds
                    : config.approvalTimeout(forToolName: call.name)
                guard now.timeIntervalSince(call.startedAt) >= threshold else {
                    continue
                }

                call.alertFired = true
                session.pendingTools[callId] = call
                session.mood = .apologizing
                session.unreadAlerts += 1
                session.lastUpdatedAt = now
                let body = "「\(call.name)」已等待超过 \(Int(threshold)) 秒，请确认是否在等你点审批喵～"
                session.statusMessage = body
                updated = true

                triggeredBubble = makeBubble(
                    "可能在等审批",
                    body,
                    .apologizing,
                    session.displayName,
                    session.sourceApp,
                    session.agent,
                    now,
                    true
                )
                triggeredBubble?.conversationId = session.conversationId
                session.alertBubbleID = triggeredBubble?.id
                session.alertedAt = now
                session.alertPhase = .needsYou
            }

            if updated {
                sessions[convId] = session
            }
        }

        return triggeredBubble
    }
}
