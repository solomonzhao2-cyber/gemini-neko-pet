import Foundation

/// App 安装与运行位置分类（仅枚举，绝不输出真实磁盘路径）
public enum DiagnosticsInstallLocation: String, Sendable, Equatable {
    case applications = "applications"
    case translocated = "translocated"
    case otherBundle = "other_bundle"
    case nonBundle = "non_bundle"

    public static func classify(bundlePath: String, homeDirectoryPath: String) -> Self {
        let normalized = URL(fileURLWithPath: bundlePath).standardizedFileURL.path
        if normalized.contains("/AppTranslocation/") {
            return .translocated
        }
        guard normalized.contains(".app") else {
            return .nonBundle
        }
        let userApps = URL(fileURLWithPath: homeDirectoryPath)
            .appendingPathComponent("Applications", isDirectory: true)
            .standardizedFileURL.path
        if normalized.hasPrefix("/Applications/") || normalized.hasPrefix(userApps + "/") {
            return .applications
        }
        return .otherBundle
    }
}

/// 3D VRM 回退原因分类（严格枚举化，绝不透传可能含本地路径的原始错误文本）
public enum DiagnosticsVRMFallbackKind: String, Sendable, Equatable {
    case none = "none"
    case missingWebAssets = "missing_web_assets"
    case webProcessCrash = "web_process_crash"
    case initTimeout = "init_timeout"
    case modelLoadTimeout = "model_load_timeout"
    case modelLoadFailed = "model_load_failed"
    case initFailed = "init_failed"
    case other = "other"

    public static func classify(isFallback: Bool, rawReason: String?) -> Self {
        guard isFallback else { return .none }
        guard let rawReason, !rawReason.isEmpty else { return .other }
        let lower = rawReason.lowercased()
        if lower.contains("vrm_web") || rawReason.contains("前端资源") {
            return .missingWebAssets
        }
        if rawReason.contains("连续异常") || lower.contains("webcontent") || lower.contains("terminate") {
            return .webProcessCrash
        }
        if rawReason.contains("初始化超时") || lower.contains("init timeout") {
            return .initTimeout
        }
        if rawReason.contains("加载超时") || rawReason.contains("超时") || lower.contains("timeout") {
            return .modelLoadTimeout
        }
        if rawReason.contains("模型加载失败") || lower.contains("load failed") {
            return .modelLoadFailed
        }
        if rawReason.contains("初始化失败") || lower.contains("init failed") {
            return .initFailed
        }
        return .other
    }
}

/// 本地 IPC 通道健康状态（仅枚举）
public enum DiagnosticsIPCStatus: String, Sendable, Equatable {
    case running = "running"
    case socketMissing = "socket_missing"
    case startFailed = "start_failed"
    case notStarted = "not_started"
}

/// 本地 IPC 启动失败分类（绝不透传带完整 socketPath 的原始错误文本）
public enum DiagnosticsIPCErrorKind: String, Sendable, Equatable {
    case permissionDenied = "permission_denied"
    case pathTooLong = "path_too_long"
    case bindFailed = "bind_failed"
    case socketCreateFailed = "socket_create_failed"
    case other = "other"

    public static func classify(rawError: String?) -> Self? {
        guard let rawError, !rawError.isEmpty else { return nil }
        let lower = rawError.lowercased()
        if lower.contains("permission") || rawError.contains("权限") || lower.contains("eacces") || lower.contains("eperm") {
            return .permissionDenied
        }
        if lower.contains("too long") || rawError.contains("过长") || lower.contains("pathTooLong".lowercased()) {
            return .pathTooLong
        }
        if lower.contains("bind") || lower.contains("listen") || rawError.contains("绑定") {
            return .bindFailed
        }
        if lower.contains("socket") {
            return .socketCreateFailed
        }
        return .other
    }
}

/// 轻聊接口端点分类（复用 QuickChatProvider 识别结果，不暴露 URL 原文或内网地址）
public enum DiagnosticsEndpointKind: String, Sendable, Equatable {
    case local = "local"
    case gemini = "gemini"
    case deepseek = "deepseek"
    case openai = "openai"
    case custom = "custom"

    public static func classify(baseURL: String) -> Self {
        switch QuickChatProvider.detect(baseURL: baseURL) {
        case .local: return .local
        case .gemini: return .gemini
        case .deepseek: return .deepseek
        case .openai: return .openai
        case .custom: return .custom
        }
    }
}

/// 本次启动以来某家 AI 工具收到事件的匿名计数
public struct DiagnosticsAgentEventStat: Sendable, Equatable {
    public let agent: AgentKind
    public let count: Int
    public let secondsSinceLast: Int?

    public init(agent: AgentKind, count: Int, secondsSinceLast: Int?) {
        self.agent = agent
        self.count = count
        self.secondsSinceLast = secondsSinceLast
    }
}

/// 诊断报告严格白名单输入（纯值类型，绝不包含原始 config.json、密钥、聊天内容或本地路径）
public struct DiagnosticsInput: Sendable, Equatable {
    public let generatedAt: Date
    public let appVersion: String
    public let appBuild: String
    public let cpuArch: String
    public let isRosettaTranslated: Bool
    public let hardwareModel: String
    public let macOSVersion: String
    public let installLocation: DiagnosticsInstallLocation
    public let screenCount: Int

    public let characterId: String
    public let renderMode: String
    public let displayMode: String
    public let roomScene: String
    public let roomWindowSize: String
    public let vrmQuality: String
    public let vrmModelClass: String
    public let vrmFallbackKind: DiagnosticsVRMFallbackKind
    public let vrmModelsCount: Int
    public let vrmAnimationsCount: Int
    public let bundledModelsReady: Bool

    public let soundMode: String
    public let voiceEnabled: Bool
    public let offlineFallbackEnabled: Bool
    public let offlineFallbackFlagValue: String
    public let muteWhenSourceAppActive: Bool
    public let autoHideInFullscreen: Bool
    public let interactionLocked: Bool
    public let roomReadingDodgeEnabled: Bool
    public let isHiddenByUser: Bool
    public let isHiddenByFullscreen: Bool
    public let approvalReminderEnabled: Bool
    public let replyDigestEnabled: Bool
    public let sedentaryReminderEnabled: Bool
    public let quickChatEnabled: Bool
    public let quickChatEndpointKind: DiagnosticsEndpointKind
    public let launchAtLoginStatus: String
    public let hotKeyStatus: String

    public let ipcStatus: DiagnosticsIPCStatus
    public let ipcErrorKind: DiagnosticsIPCErrorKind?
    public let cltInstalled: Bool
    public let connectKitReady: Bool
    public let codexHomeCustom: Bool
    public let agentStatuses: [AgentKind: AgentConnector.Status]
    public let agentEventStats: [DiagnosticsAgentEventStat]

    public let recentLogData: Data
    public let sensitiveLiterals: [String]

    public init(
        generatedAt: Date = Date(),
        appVersion: String,
        appBuild: String,
        cpuArch: String,
        isRosettaTranslated: Bool,
        hardwareModel: String,
        macOSVersion: String,
        installLocation: DiagnosticsInstallLocation,
        screenCount: Int,
        characterId: String,
        renderMode: String,
        displayMode: String,
        roomScene: String,
        roomWindowSize: String,
        vrmQuality: String,
        vrmModelClass: String,
        vrmFallbackKind: DiagnosticsVRMFallbackKind,
        vrmModelsCount: Int,
        vrmAnimationsCount: Int,
        bundledModelsReady: Bool,
        soundMode: String,
        voiceEnabled: Bool,
        offlineFallbackEnabled: Bool,
        offlineFallbackFlagValue: String,
        muteWhenSourceAppActive: Bool,
        autoHideInFullscreen: Bool,
        interactionLocked: Bool,
        roomReadingDodgeEnabled: Bool,
        isHiddenByUser: Bool,
        isHiddenByFullscreen: Bool,
        approvalReminderEnabled: Bool,
        replyDigestEnabled: Bool,
        sedentaryReminderEnabled: Bool,
        quickChatEnabled: Bool,
        quickChatEndpointKind: DiagnosticsEndpointKind,
        launchAtLoginStatus: String,
        hotKeyStatus: String,
        ipcStatus: DiagnosticsIPCStatus,
        ipcErrorKind: DiagnosticsIPCErrorKind?,
        cltInstalled: Bool,
        connectKitReady: Bool,
        codexHomeCustom: Bool,
        agentStatuses: [AgentKind: AgentConnector.Status],
        agentEventStats: [DiagnosticsAgentEventStat],
        recentLogData: Data,
        sensitiveLiterals: [String] = []
    ) {
        self.generatedAt = generatedAt
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.cpuArch = cpuArch
        self.isRosettaTranslated = isRosettaTranslated
        self.hardwareModel = hardwareModel
        self.macOSVersion = macOSVersion
        self.installLocation = installLocation
        self.screenCount = screenCount
        self.characterId = characterId
        self.renderMode = renderMode
        self.displayMode = displayMode
        self.roomScene = roomScene
        self.roomWindowSize = roomWindowSize
        self.vrmQuality = vrmQuality
        self.vrmModelClass = vrmModelClass
        self.vrmFallbackKind = vrmFallbackKind
        self.vrmModelsCount = vrmModelsCount
        self.vrmAnimationsCount = vrmAnimationsCount
        self.bundledModelsReady = bundledModelsReady
        self.soundMode = soundMode
        self.voiceEnabled = voiceEnabled
        self.offlineFallbackEnabled = offlineFallbackEnabled
        self.offlineFallbackFlagValue = offlineFallbackFlagValue
        self.muteWhenSourceAppActive = muteWhenSourceAppActive
        self.autoHideInFullscreen = autoHideInFullscreen
        self.interactionLocked = interactionLocked
        self.roomReadingDodgeEnabled = roomReadingDodgeEnabled
        self.isHiddenByUser = isHiddenByUser
        self.isHiddenByFullscreen = isHiddenByFullscreen
        self.approvalReminderEnabled = approvalReminderEnabled
        self.replyDigestEnabled = replyDigestEnabled
        self.sedentaryReminderEnabled = sedentaryReminderEnabled
        self.quickChatEnabled = quickChatEnabled
        self.quickChatEndpointKind = quickChatEndpointKind
        self.launchAtLoginStatus = launchAtLoginStatus
        self.hotKeyStatus = hotKeyStatus
        self.ipcStatus = ipcStatus
        self.ipcErrorKind = ipcErrorKind
        self.cltInstalled = cltInstalled
        self.connectKitReady = connectKitReady
        self.codexHomeCustom = codexHomeCustom
        self.agentStatuses = agentStatuses
        self.agentEventStats = agentEventStats
        self.recentLogData = recentLogData
        self.sensitiveLiterals = sensitiveLiterals
    }
}

/// 脱敏诊断摘要生成器（白名单结构化提取 + 安全尾读 + 二道兜底屏蔽）
public enum DiagnosticsReportBuilder {
    public static let agentOrder: [AgentKind] = [
        .claudeCode, .codex, .antigravity, .workBuddy, .trae, .codeBuddy, .qoder
    ]

    /// 三个随包内置 VRM 文件名；第三方自定义模型统一折叠为 custom，防止暴露私人文件名
    public static let builtInVRMFilenames: Set<String> = [
        "gemini_tripo.vrm",
        "claude_lady.vrm",
        "gpt_bailong.vrm",
    ]

    /// 内置工具白名单；其余（尤其 mcp__ 开头）统一折叠，避免暴露公司内部 MCP 服务名
    private static let builtInToolNames: Set<String> = [
        "bash", "read", "write", "edit", "multiedit", "glob", "grep", "ls",
        "webfetch", "websearch", "task", "todowrite", "notebookedit", "agent",
        "askuserquestion", "skill", "run_command", "read_file", "write_file",
        "edit_file", "grep_search", "find_by_name", "list_dir", "search_web",
        "view_file", "view_file_outline", "replace_file_content",
        "multi_replace_file_content", "command_status", "send_command_input",
    ]

    private static let validAgentValues: Set<String> = Set(AgentKind.allCases.map(\.rawValue) + ["none"])

    public static func classifyVRMModel(relativePath: String?) -> String {
        guard let relativePath, !relativePath.isEmpty else { return "none" }
        let base = URL(fileURLWithPath: relativePath).lastPathComponent
        if builtInVRMFilenames.contains(base) {
            return base
        }
        return "custom"
    }

    public static func statusLabel(_ status: AgentConnector.Status) -> String {
        switch status {
        case .connected: return "connected"
        case .disconnected: return "disconnected"
        case .outdated: return "outdated"
        case .broken: return "broken"
        case .disabled: return "disabled"
        case .toolMissing: return "tool_missing"
        }
    }

    /// 单句柄安全尾读当前日志；若刚发生轮转行数不足，自动从 events.log.old 尾部补足前序行
    public static func readRecentAuditLogBytes(
        currentLogURL: URL,
        rotatedLogURL: URL? = nil,
        maxBytesPerFile: Int = 32_768,
        desiredLines: Int = 30
    ) -> Data {
        let currentLines = readTailCompleteLines(from: currentLogURL, maxBytes: maxBytesPerFile)
        var combined = currentLines
        if combined.count < desiredLines, let rotatedLogURL {
            let olderLines = readTailCompleteLines(from: rotatedLogURL, maxBytes: maxBytesPerFile)
            combined = olderLines + currentLines
        }
        guard !combined.isEmpty else { return Data() }
        let tail = combined.suffix(desiredLines)
        return Data((tail.joined(separator: "\n") + "\n").utf8)
    }

    private static func readTailCompleteLines(from url: URL, maxBytes: Int) -> [String] {
        guard maxBytes > 0, let handle = try? FileHandle(forReadingFrom: url) else {
            return []
        }
        defer { try? handle.close() }
        let fileSize: UInt64
        do {
            fileSize = try handle.seekToEnd()
        } catch {
            return []
        }
        guard fileSize > 0 else { return [] }
        let limit = UInt64(maxBytes)
        let offset: UInt64 = fileSize > limit ? (fileSize - limit) : 0
        do {
            try handle.seek(toOffset: offset)
        } catch {
            return []
        }
        guard let rawData = try? handle.readToEnd(), !rawData.isEmpty else {
            return []
        }

        // WHY-NOT: 在随机字节偏移切入可能落在多字节 UTF-8 中间，必须用 String(decoding:as:UTF8.self) 避免整段返回 nil；
        // offset > 0 时丢弃首个换行前的残缺首行；末尾无换行时丢弃可能正在追加的半行。
        var text = String(decoding: rawData, as: UTF8.self)
        if offset > 0 {
            if let firstNewline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: firstNewline)...])
            } else {
                return []
            }
        }
        let endsWithNewline = text.hasSuffix("\n") || text.hasSuffix("\r\n")
        var parts = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        if !endsWithNewline, !parts.isEmpty {
            parts.removeLast()
        }
        return parts.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// 白名单结构化清洗 events.log 行，仅保留安全字段与合法值，未知字段直接丢弃
    public static func sanitizeAuditLines(
        from data: Data,
        maxLines: Int = 30,
        maxLineLength: Int = 240,
        sensitiveLiterals: [String] = []
    ) -> [String] {
        guard !data.isEmpty, maxLines > 0 else { return [] }
        let decoded = String(decoding: data, as: UTF8.self)
        let rawLines = decoded
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !rawLines.isEmpty else { return [] }

        var convAliases: [String: String] = [:]
        var sanitized: [String] = []
        sanitized.reserveCapacity(min(rawLines.count, maxLines))

        for rawLine in rawLines.suffix(maxLines) {
            if let cleanLine = sanitizeSingleAuditLine(
                rawLine,
                convAliases: &convAliases,
                maxLineLength: maxLineLength,
                sensitiveLiterals: sensitiveLiterals
            ) {
                sanitized.append(cleanLine)
            }
        }
        return sanitized
    }

    private static func sanitizeSingleAuditLine(
        _ rawLine: String,
        convAliases: inout [String: String],
        maxLineLength: Int,
        sensitiveLiterals: [String]
    ) -> String? {
        let tokens = rawLine.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard !tokens.isEmpty else { return nil }

        var outParts: [String] = []
        var idx = 0

        // 允许 ISO8601 时间戳（如 2026-12-30T09:12:00Z）或两段式日期时间（YYYY-MM-DD HH:MM:SS）
        if idx < tokens.count, isSafeTimestampToken(tokens[idx]) {
            outParts.append(tokens[idx])
            idx += 1
            if idx < tokens.count, isSafeTimeOnlyToken(tokens[idx]) {
                outParts.append(tokens[idx])
                idx += 1
            }
        }

        var hasWhitelistedField = false
        while idx < tokens.count {
            let token = tokens[idx]
            idx += 1
            guard let eq = token.firstIndex(of: "=") else { continue }
            let key = String(token[..<eq])
            let rawValue = String(token[token.index(after: eq)...])

            if let safeValue = sanitizeAuditField(key: key, value: rawValue, convAliases: &convAliases) {
                outParts.append("\(key)=\(safeValue)")
                hasWhitelistedField = true
            }
        }

        guard hasWhitelistedField else { return nil }
        let joined = redactSensitiveText(outParts.joined(separator: " "), sensitiveLiterals: sensitiveLiterals)
        return truncateSingleLine(joined, maxLength: maxLineLength)
    }

    private static func sanitizeAuditField(
        key: String,
        value: String,
        convAliases: inout [String: String]
    ) -> String? {
        switch key {
        case "kind", "type", "cue", "gate", "source":
            return isSafeShortIdentifier(value, maxLength: 32) ? value : "<redacted>"
        case "agent":
            return validAgentValues.contains(value) ? value : "<redacted>"
        case "bg", "subagent", "debounced":
            return (value == "true" || value == "false") ? value : "<redacted>"
        case "fullyIdle":
            return (value == "true" || value == "false" || value == "nil") ? value : "<redacted>"
        case "unread":
            guard !value.isEmpty, value.count <= 6, value.allSatisfy(\.isNumber) else { return "<redacted>" }
            return value
        case "reason":
            if value == "-" { return "-" }
            return isSafeShortIdentifier(value, maxLength: 40) ? value : "<redacted>"
        case "tool":
            if value == "-" { return "-" }
            let lower = value.lowercased()
            if lower.hasPrefix("mcp__") || lower.hasPrefix("mcp:") || lower.contains("__mcp") {
                return "mcp"
            }
            if builtInToolNames.contains(lower) {
                return "builtin:\(value)"
            }
            return "other"
        case "conv":
            if value == "-" || value.isEmpty { return "-" }
            if let existing = convAliases[value] { return existing }
            let alias = "c\(convAliases.count + 1)"
            convAliases[value] = alias
            return alias
        default:
            // 未知 key 直接丢弃，杜绝未来新增或污染字段带出敏感文本
            return nil
        }
    }

    /// 第二道兜底脱敏：先字面精确替换真实主目录与用户名（解决含空格用户名），再正则抹除路径与常见密钥特征
    public static func redactSensitiveText(_ text: String, sensitiveLiterals: [String] = []) -> String {
        var result = text
        // 按长度降序先替换较长字面量（如完整 home 路径优先于短用户名）
        let orderedLiterals = sensitiveLiterals
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 3 }
            .sorted { $0.count > $1.count }

        for literal in orderedLiterals {
            let replacement = literal.hasPrefix("/") ? "~" : "<redacted>"
            result = result.replacingOccurrences(of: literal, with: replacement)
        }

        let patterns: [(String, String)] = [
            // 其他未命中的 macOS 用户目录路径
            (#"/Users/[^/\r\n:"']+"#, "/Users/<user>"),
            // 常见凭证与令牌特征（使用拆分/泛化正则，自身不带敏感前缀字面量）
            (#"(?i)\bBearer\s+[A-Za-z0-9._\-+/=]{8,}"#, "Bearer <redacted>"),
            (#"\b(?:sk|rk|pk)-[A-Za-z0-9_\-]{12,}"#, "<redacted_key>"),
            (#"\bAIza[A-Za-z0-9_\-]{16,}"#, "<redacted_key>"),
            (#"\b(?:ghp|gho|ghu|ghs|ghr|github_pat|hf)_[A-Za-z0-9_]{12,}"#, "<redacted_token>"),
            (#"\bAKIA[0-9A-Z]{16}\b"#, "<redacted_key>"),
            (#"\beyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}"#, "<redacted_jwt>"),
            (#"(?i)([?&](?:api_?key|token|secret|auth|password)=)[^&\s]+"#, "$1<redacted>"),
            (#"(?i)([a-z][a-z0-9+\-.]*://)[^/\s:@]+:[^/\s@]+@"#, "$1<redacted>@"),
            (#"-----BEGIN\s+[A-Z ]*PRIVATE\s+KEY-----"#, "<redacted_private_key>"),
        ]

        for (pattern, template) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: template)
            }
        }

        return stripControlCharacters(result)
    }

    public static func build(_ input: DiagnosticsInput) -> String {
        let timestampFormatter = ISO8601DateFormatter()
        timestampFormatter.formatOptions = [.withInternetDateTime]

        let cleanVersion = sanitizeHeaderToken(input.appVersion, fallback: "dev")
        let cleanBuild = sanitizeHeaderToken(input.appBuild, fallback: "-")
        let cleanMacOS = truncateSingleLine(
            redactSensitiveText(input.macOSVersion, sensitiveLiterals: input.sensitiveLiterals),
            maxLength: 80
        )
        let cleanHardware = sanitizeHeaderToken(input.hardwareModel, fallback: "unknown")

        var lines: [String] = []
        lines.append("### 双子猫娘诊断摘要（已脱敏，不含密钥、聊天内容与本地路径）")
        lines.append("```text")
        lines.append("generated_at: \(timestampFormatter.string(from: input.generatedAt))")
        lines.append("app: \(cleanVersion) (build \(cleanBuild)) | install=\(input.installLocation.rawValue)")
        lines.append("system: macOS \(cleanMacOS) | arch=\(sanitizeHeaderToken(input.cpuArch, fallback: "unknown")) rosetta=\(input.isRosettaTranslated) | model=\(cleanHardware) | screens=\(input.screenCount)")
        lines.append("appearance: character=\(sanitizeHeaderToken(input.characterId, fallback: "unknown")) mode=\(sanitizeHeaderToken(input.renderMode, fallback: "unknown")) display=\(sanitizeHeaderToken(input.displayMode, fallback: "unknown")) room=\(sanitizeHeaderToken(input.roomScene, fallback: "unknown")) size=\(sanitizeHeaderToken(input.roomWindowSize, fallback: "unknown"))")
        lines.append("vrm: quality=\(sanitizeHeaderToken(input.vrmQuality, fallback: "unknown")) model=\(sanitizeHeaderToken(input.vrmModelClass, fallback: "none")) fallback=\(input.vrmFallbackKind.rawValue) models=\(input.vrmModelsCount) anims=\(input.vrmAnimationsCount) bundled_ready=\(input.bundledModelsReady)")
        lines.append("alerts: sound=\(sanitizeHeaderToken(input.soundMode, fallback: "unknown")) voice=\(input.voiceEnabled) offline_fallback=\(input.offlineFallbackEnabled)(flag=\(sanitizeHeaderToken(input.offlineFallbackFlagValue, fallback: "missing"))) mute_active_ide=\(input.muteWhenSourceAppActive) approval_guess=\(input.approvalReminderEnabled) reply_digest=\(input.replyDigestEnabled) sedentary=\(input.sedentaryReminderEnabled)")
        lines.append("visibility: hidden_user=\(input.isHiddenByUser) hidden_fullscreen=\(input.isHiddenByFullscreen) auto_hide_fs=\(input.autoHideInFullscreen) locked=\(input.interactionLocked) reading_dodge=\(input.roomReadingDodgeEnabled) launch_at_login=\(sanitizeHeaderToken(input.launchAtLoginStatus, fallback: "unknown")) hotkey=\(sanitizeHeaderToken(input.hotKeyStatus, fallback: "unknown"))")
        lines.append("quick_chat: enabled=\(input.quickChatEnabled) endpoint=\(input.quickChatEndpointKind.rawValue)")

        let ipcErrPart = input.ipcErrorKind.map { " error=\($0.rawValue)" } ?? ""
        lines.append("ipc: status=\(input.ipcStatus.rawValue)\(ipcErrPart) | clt=\(input.cltInstalled) connect_kit=\(input.connectKitReady) codex_home_custom=\(input.codexHomeCustom)")

        let statusSummary = agentOrder.map { agent -> String in
            let st = input.agentStatuses[agent] ?? .toolMissing
            return "\(agent.rawValue)=\(statusLabel(st))"
        }.joined(separator: " ")
        lines.append("agents: \(statusSummary)")

        if input.agentEventStats.isEmpty {
            lines.append("session_events: none")
        } else {
            let statsText = input.agentEventStats
                .sorted { lhs, rhs in
                    let li = agentOrder.firstIndex(of: lhs.agent) ?? Int.max
                    let ri = agentOrder.firstIndex(of: rhs.agent) ?? Int.max
                    return li < ri
                }
                .map { stat -> String in
                    let ago = stat.secondsSinceLast.map { "\($0)s_ago" } ?? "-"
                    return "\(stat.agent.rawValue):\(stat.count)(\(ago))"
                }
                .joined(separator: " ")
            lines.append("session_events: \(statsText)")
        }

        let cleanLogLines = sanitizeAuditLines(
            from: input.recentLogData,
            maxLines: 30,
            maxLineLength: 240,
            sensitiveLiterals: input.sensitiveLiterals
        )
        lines.append("recent_events (\(cleanLogLines.count)):")
        if cleanLogLines.isEmpty {
            lines.append("  (none)")
        } else {
            for logLine in cleanLogLines {
                lines.append("  \(logLine)")
            }
        }
        lines.append("```")
        return lines.joined(separator: "\n")
    }

    private static func isSafeTimestampToken(_ token: String) -> Bool {
        guard token.count >= 8, token.count <= 32 else { return false }
        return token.allSatisfy { ch in
            ch.isNumber || ch == "-" || ch == ":" || ch == "T" || ch == "Z" || ch == "+" || ch == "."
        }
    }

    private static func isSafeTimeOnlyToken(_ token: String) -> Bool {
        guard token.count >= 5, token.count <= 16, token.contains(":") else { return false }
        return token.allSatisfy { $0.isNumber || $0 == ":" || $0 == "." }
    }

    private static func isSafeShortIdentifier(_ value: String, maxLength: Int) -> Bool {
        guard !value.isEmpty, value.count <= maxLength else { return false }
        return value.allSatisfy { ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_" || ch == "-" || ch == ".")
        }
    }

    private static func sanitizeHeaderToken(_ value: String, fallback: String) -> String {
        let trimmed = stripControlCharacters(value).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 64 else { return fallback }
        return trimmed.replacingOccurrences(of: " ", with: "_")
    }

    private static func stripControlCharacters(_ text: String) -> String {
        String(text.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F
        })
    }

    private static func truncateSingleLine(_ text: String, maxLength: Int) -> String {
        let stripped = stripControlCharacters(text)
        guard stripped.count > maxLength else { return stripped }
        return String(stripped.prefix(maxLength)) + "…"
    }
}
