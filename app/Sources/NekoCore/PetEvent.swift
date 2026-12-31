import Foundation

/// 桌宠事件类型（对齐 Antigravity Hook 语义与手动调试协议）
public enum PetEventKind: String, Codable, Sendable, Equatable {
    case preInvocation = "pre_invocation"
    case preToolUse = "pre_tool_use"
    case postToolUse = "post_tool_use"
    case stop = "stop"
    case notification = "notification"
    case idle = "idle"
    case ping = "ping"
    case wake = "wake"

    /// 兼容驼峰、下划线、大小写变体解析
    public init?(flexible raw: String) {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")

        switch normalized {
        case "preinvocation", "thinking", "start", "sessionstart", "userpromptsubmit":
            self = .preInvocation
        case "pretooluse", "permissionrequest", "coding", "toolstart", "working":
            self = .preToolUse
        case "posttooluse", "posttoolusefailure", "toolend", "postinvocation":
            self = .postToolUse
        case "stop", "subagentstop", "stopfailure", "interrupt", "done", "complete", "completed", "finish", "finished", "celebrating":
            self = .stop
        case "notification", "notify", "alert", "approval", "waitingapproval", "apologizing", "error":
            self = .notification
        case "idle", "reset", "clear":
            self = .idle
        case "ping", "health":
            self = .ping
        case "wake", "show", "activate":
            self = .wake
        default:
            return nil
        }
    }
}

/// 外部输入事件解析错误
public enum PetEventParseError: Error, LocalizedError, Sendable, Equatable, CustomStringConvertible {
    case emptyPayload
    case invalidJSON
    case missingEventKind
    case unknownEventKind(String)

    public var description: String {
        switch self {
        case .emptyPayload:
            return "事件载荷为空"
        case .invalidJSON:
            return "事件载荷不是合法 JSON 对象"
        case .missingEventKind:
            return "缺少 event / type / hookEventName 字段"
        case .unknownEventKind(let raw):
            return "无法识别的事件类型: \(raw)"
        }
    }

    public var errorDescription: String? { description }

    /// 供 events.log 与脱敏诊断报告使用的安全短枚举码（绝不包含原始用户输入）
    public var auditCode: String {
        switch self {
        case .emptyPayload: return "empty_payload"
        case .invalidJSON: return "invalid_json"
        case .missingEventKind: return "missing_event_kind"
        case .unknownEventKind: return "unknown_event_kind"
        }
    }
}

/// 跨工具嵌套或无头 CLI 调用的单次静默原因（与原生子智能体解耦，不写入永久黑名单）
public enum PetSilenceReason: String, Codable, Sendable, Equatable {
    case envNested = "silenced_env_nested"
    case procHeadless = "silenced_proc_headless"
    case procNested = "silenced_proc_nested"

    /// 供 events.log 与 DiagnosticsReport 白名单使用的短标识符（≤32 字符）
    public var auditGateLabel: String { rawValue }
}

/// 标准化的桌宠事件模型（兼容手动调试扁平 JSON 与 Antigravity Hook 原始 stdin）
public struct PetEvent: Sendable, Equatable {
    public let kind: PetEventKind
    public let conversationId: String
    public let status: String?
    public private(set) var message: String?
    public let project: String?
    public let toolName: String?
    public let toolCallId: String?
    public let terminationReason: String?
    /// Antigravity Stop 字段：仅当 true（或未传）时代表所有后台任务已彻底结束；false 表示仍有后台任务等待唤醒
    public let fullyIdle: Bool?
    public let continuationActive: Bool?
    /// 触发该事件的来源应用 Bundle ID 或终端标识（通过 X-Neko-Source-App Header 透传）
    public let sourceApp: String?
    /// Antigravity / Claude Code 会话转录文件路径（仅用于后台只读首行识别子智能体）
    public let transcriptPath: String?
    /// 是否已判定为子智能体/后台 worker 会话（全生命周期静默，避免放大通知次数）
    public private(set) var isSubagent: Bool
    /// 单次调用静默原因（跨工具嵌套/无头脚本调用；仅静默本次事件，不污染同 ID 交互会话）
    public private(set) var silenceReason: PetSilenceReason?
    /// 来自哪个 AI 工具；认不出时为 nil
    public let agent: AgentKind?
    /// Claude Code 停下时还有后台命令没跑完，或给自己定了闹钟：之后会自己醒来接着干，不算完成
    public private(set) var hasBackgroundCommand = false
    /// 在等哪些后台命令、几点会自己醒
    private(set) var backgroundIDs: Set<String> = []
    private(set) var wakeAt: Date?
    /// 后台命令等太久了还没完，放出来提醒一声（不是完成）
    private(set) var isBackgroundOverdue = false
    /// 子智能体结束（主循环还在不在跑，这个事件说不清）
    private(set) var isSubagentStop = false
    /// 通知的种类（permission_prompt 等），只用于去重和日志
    public private(set) var notificationType: String?
    /// 与主循环共用会话 ID 的内部子智能体发来的事件（Claude Code 的 agent_id）
    public private(set) var isInnerAgent = false
    /// 明确发来的审批请求（工具开始之后、执行之前）
    public private(set) var isApprovalRequest = false
    /// 对话标题；Hook 只在部分事件里带，其余由应用层读来源软件的记录补上
    public var title: String?
    /// 停下时 AI 的最后一条回复原文；只用来提炼一句话，不写日志不落盘
    public var reply: String?
    public private(set) var timestamp: Date

    public init(
        kind: PetEventKind,
        conversationId: String = "default",
        status: String? = nil,
        message: String? = nil,
        project: String? = nil,
        toolName: String? = nil,
        toolCallId: String? = nil,
        terminationReason: String? = nil,
        fullyIdle: Bool? = nil,
        continuationActive: Bool? = nil,
        sourceApp: String? = nil,
        transcriptPath: String? = nil,
        isSubagent: Bool = false,
        silenceReason: PetSilenceReason? = nil,
        agent: AgentKind? = nil,
        timestamp: Date = Date()
    ) {
        self.kind = kind
        let trimmedId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.conversationId = trimmedId.isEmpty ? "default" : trimmedId
        self.status = status?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        self.message = message?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        self.project = project?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        self.toolName = toolName?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        self.toolCallId = toolCallId?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        self.terminationReason = terminationReason?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        self.fullyIdle = fullyIdle
        self.continuationActive = continuationActive
        self.sourceApp = sourceApp?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        self.transcriptPath = transcriptPath?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        self.isSubagent = isSubagent
        self.silenceReason = silenceReason
        self.agent = agent
        self.timestamp = timestamp
    }

    /// 返回携带更新后 isSubagent 标记的事件副本（供 IPC 后台探测后附加）
    public func withSubagent(_ flag: Bool) -> PetEvent {
        var copy = self
        copy.isSubagent = flag
        return copy
    }

    /// 返回携带单次调用静默原因的事件副本（供 IPC 跨工具/无头探测后附加）
    public func withSilenceReason(_ reason: PetSilenceReason?) -> PetEvent {
        var copy = self
        copy.silenceReason = reason
        return copy
    }

    /// 等后台命令等满时限后，改按「停下来了」正式提醒
    func releasedFromBackgroundWait(at now: Date) -> PetEvent {
        var copy = self
        copy.hasBackgroundCommand = false
        copy.isBackgroundOverdue = true
        copy.message = "后台跑了 \(PetStateStore.durationText(now.timeIntervalSince(timestamp))) 还没完，来看看是不是卡住了喵～"
        copy.reply = nil
        copy.timestamp = now
        return copy
    }

    /// 显式校验并解析外部 JSON 字节流（同时支持扁平调试 JSON 与 Antigravity Hook 原始 stdin）
    public static func decode(
        from data: Data,
        sourceApp headerSourceApp: String? = nil,
        isSubagentHint: Bool = false,
        receivedAt: Date = Date()
    ) throws -> PetEvent {
        guard !data.isEmpty else {
            throw PetEventParseError.emptyPayload
        }
        let rawObject: Any
        do {
            rawObject = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw PetEventParseError.invalidJSON
        }
        guard let dict = rawObject as? [String: Any] else {
            throw PetEventParseError.invalidJSON
        }

        let rawKind = firstString(in: dict, keys: ["event", "type", "hookEventName", "hook_event_name"])
        guard let rawKind else {
            throw PetEventParseError.missingEventKind
        }
        guard let kind = PetEventKind(flexible: rawKind) else {
            throw PetEventParseError.unknownEventKind(rawKind)
        }

        let normalizedKind = rawKind
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "_", with: "")

        let conversationId = firstString(
            in: dict,
            keys: ["conversationId", "conversation_id", "sessionId", "session_id"]
        ) ?? "default"

        let toolCallDict = dict["toolCall"] as? [String: Any]
        let toolName = firstString(in: dict, keys: ["toolName", "tool_name", "tool"])
            ?? toolCallDict.flatMap { firstString(in: $0, keys: ["name", "toolName"]) }
        let toolCallId = firstString(in: dict, keys: ["toolCallId", "tool_call_id", "toolUseId", "tool_use_id", "call_id"])
            ?? toolCallDict.flatMap { firstString(in: $0, keys: ["id", "tool_use_id", "toolUseId"]) }

        let terminationReason = firstString(in: dict, keys: ["terminationReason", "termination_reason"])
        let errorText = firstString(in: dict, keys: ["error", "errorMessage", "error_message"])
        let notificationType = firstString(in: dict, keys: ["notification_type", "notificationType"])

        let explicitStatus = firstString(in: dict, keys: ["status", "result", "level"])
        let derivedStatus: String?
        if let explicitStatus {
            derivedStatus = explicitStatus
        } else if normalizedKind == "posttoolusefailure" || normalizedKind == "stopfailure" || errorText != nil {
            derivedStatus = "error"
        } else if normalizedKind == "interrupt" {
            // 用户自己打断的，不算完成也不算出错
            derivedStatus = "cancelled"
        } else if let terminationReason {
            derivedStatus = mapTerminationReasonToStatus(terminationReason)
        } else if rawKind.lowercased() == "error" || rawKind.lowercased() == "apologizing" {
            derivedStatus = "error"
        } else {
            derivedStatus = nil
        }

        let agent = AgentKind.detect(in: dict, sourceApp: headerSourceApp)
        let agentName = (agent ?? .claudeCode).displayName
        let defaultNotificationMessage: String? = {
            guard kind == .notification, let notificationType else { return nil }
            switch notificationType.lowercased() {
            case "permission_prompt":
                return "\(agentName) 正在等待你的权限确认喵～"
            case "idle_prompt":
                return "\(agentName) 正在等你下一步指示喵～"
            case "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input", "ask_user_question":
                return "\(agentName) 需要你补充确认信息喵～"
            case "document_review", "browser_interaction":
                return "\(agentName) 有东西要你看一眼喵～"
            default:
                return nil
            }
        }()

        // Claude Code 自带的通知正文是英文，认得的类型优先用中文说明
        let message = defaultNotificationMessage
            ?? firstString(in: dict, keys: ["message", "text", "summary", "body"])
            ?? (normalizedKind == "stopfailure" ? "接口报错，任务中断了喵～（\(errorText ?? "未知原因")）" : errorText)
        let project = extractProjectName(from: dict)
        // WHY-NOT: Claude Code 的 SubagentStop 仅代表子智能体结束，主循环仍在运行；
        // 当未显式提供 fullyIdle 时默认标为 false，复用 Stop(fullyIdle:false) 静默保持干活态防提前响铃。
        let explicitFullyIdle = dict["fullyIdle"] as? Bool ?? dict["fully_idle"] as? Bool
        // Claude Code 主循环停下但后台子智能体还在跑，同样不算完成；后台命令有上限地等，免得卡死了没人知道
        let background = BackgroundWork(payload: agent == .claudeCode ? dict : [:], now: receivedAt)
        let stillBusy = normalizedKind == "subagentstop" || background.hasAgents
        let fullyIdle: Bool? = explicitFullyIdle ?? (stillBusy ? false : nil)
        let continuationActive = dict["continuationActive"] as? Bool ?? dict["continuation_active"] as? Bool
            ?? dict["stop_hook_active"] as? Bool
        let jsonSourceApp = firstString(in: dict, keys: ["sourceApp", "source_app", "bundleId", "bundle_id"])
        let resolvedSourceApp = jsonSourceApp ?? headerSourceApp?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        let transcriptPath = firstString(in: dict, keys: ["transcriptPath", "transcript_path"])
        let jsonIsSubagent = (dict["isSubagent"] as? Bool) ?? (dict["is_subagent"] as? Bool) ?? false

        var event = PetEvent(
            kind: kind,
            conversationId: conversationId,
            status: derivedStatus,
            message: message,
            project: project,
            toolName: toolName,
            toolCallId: toolCallId,
            terminationReason: terminationReason,
            fullyIdle: fullyIdle,
            continuationActive: continuationActive,
            sourceApp: resolvedSourceApp,
            transcriptPath: transcriptPath,
            isSubagent: isSubagentHint || jsonIsSubagent,
            agent: agent,
            timestamp: receivedAt
        )
        event.isSubagentStop = normalizedKind == "subagentstop"
        event.backgroundIDs = background.pendingIDs
        event.wakeAt = background.wakeAt
        event.hasBackgroundCommand = kind == .stop && !stillBusy && (!background.pendingIDs.isEmpty || background.wakeAt != nil)
        event.notificationType = kind == .notification ? notificationType?.lowercased() : nil
        event.isInnerAgent = dict["agent_id"] is String
        event.isApprovalRequest = normalizedKind == "permissionrequest"
        event.title = firstString(in: dict, keys: ["session_title"])
        event.reply = kind == .stop ? firstString(in: dict, keys: ["last_assistant_message"]) : nil
        return event
    }

    private static func mapTerminationReasonToStatus(_ reason: String) -> String {
        let upper = reason.uppercased()
        switch upper {
        case "NO_TOOL_CALL", "TERMINAL_STEP_TYPE", "INJECTED_RESPONSE":
            return "ok"
        // WHY-NOT: TERMINAL_CUSTOM_HOOK 常由 /compact 或自定义拦截 Hook 正常触发，
        // 若无显式 error 文本绝不可映射为 error 误播道歉音（有 error 时已被上方 errorText != nil 优先判错）。
        case "USER_CANCELED", "USER_CANCELLED", "TERMINAL_CUSTOM_HOOK":
            return "cancelled"
        case "ERROR", "MAX_INVOCATIONS", "MAX_FORCED_INVOCATIONS", "MAX_TOKEN_BUDGET_EXCEEDED":
            return "error"
        default:
            return upper.contains("ERROR") || upper.contains("CANCEL") ? "error" : "ok"
        }
    }

    private static func extractProjectName(from dict: [String: Any]) -> String? {
        if let explicit = firstString(in: dict, keys: ["project", "projectName", "project_name", "workspace"]) {
            return basenameOrSelf(explicit)
        }
        for key in ["workspacePaths", "workspace_roots"] {
            if let paths = dict[key] as? [String] {
                for path in paths {
                    if let name = basenameOrSelf(path) {
                        return name
                    }
                }
            }
        }
        if let cwd = firstString(in: dict, keys: ["cwd"]) {
            return basenameOrSelf(cwd)
        }
        return nil
    }

    private static func basenameOrSelf(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("/") {
            let name = URL(fileURLWithPath: trimmed).lastPathComponent
            return (name.isEmpty || name == "/") ? nil : name
        }
        return trimmed
    }

    private static func firstString(in dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = dict[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        return nil
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
