import Foundation

/// 事件来自哪个 AI 工具（决定提醒上的名字与颜色）
/// WHY-NOT: 不能用 sourceApp 判断：它只表示从哪个程序启动，在 Antigravity 内置终端里跑 Claude Code 时会显示成 Antigravity。
public enum AgentKind: String, Sendable, Equatable, CaseIterable {
    case claudeCode
    case antigravity
    case codex
    case workBuddy
    case trae
    case codeBuddy
    case qoder

    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .antigravity: return "Antigravity"
        case .codex: return "Codex"
        case .workBuddy: return "WorkBuddy"
        case .trae: return "Trae"
        case .codeBuddy: return "CodeBuddy"
        case .qoder: return "Qoder"
        }
    }

    /// 菜单栏里用的色点（系统菜单文字不方便单独上色）
    public var menuSymbol: String {
        switch self {
        case .claudeCode: return "🟠"
        case .antigravity: return "🔵"
        case .codex: return "🟣"
        case .workBuddy: return "🟢"
        case .trae: return "🔴"
        case .codeBuddy: return "🟡"
        case .qoder: return "🟤"
        }
    }

    /// 只凭对话编号就能拼出的直达链接。目前只有 Codex（官方文档写明 `codex://threads/<id>`；Hook 的 session_id 就是主对话编号，子任务报的也是主对话）
    public func conversationURL(id: String) -> URL? {
        guard self == .codex, let uuid = UUID(uuidString: id) else { return nil }
        return URL(string: "codex://threads/\(uuid.uuidString.lowercased())")
    }

    /// 按 Hook 载荷字段判断：Claude Code 用下划线命名并带 session_id，Codex 另有 turn_id，Antigravity 用驼峰；手动调试载荷等认不出时返回 nil
    /// 会明说哪一步要审批；没明说的只是在跑，不用按时长去猜
    var announcesApproval: Bool {
        switch self {
        case .claudeCode, .antigravity: return false
        case .codex, .workBuddy, .trae, .codeBuddy, .qoder: return true
        }
    }

    /// 命令失败或被拒绝时可能收不到「工具结束」
    var mayOmitToolFailure: Bool {
        switch self {
        case .codex, .workBuddy, .trae: return true
        case .claudeCode, .antigravity, .codeBuddy, .qoder: return false
        }
    }

    /// 国产几家沿用 Claude Code 的字段名：靠会话记录所在目录区分；Trae 不给会话记录，但独有 workspace_roots
    static func detect(in dict: [String: Any], sourceApp: String? = nil) -> AgentKind? {
        if dict["hookEventName"] is String || dict["workspacePaths"] != nil { return .antigravity }
        guard dict["hook_event_name"] is String, dict["session_id"] is String else { return nil }
        // Gemini CLI 的 Hook 字段名与 Claude Code 相同，只能靠会话记录所在目录排除
        let transcript = dict["transcript_path"] as? String ?? ""
        if transcript.contains("/.gemini/") { return nil }
        if transcript.contains("/.claude/") { return .claudeCode }
        if transcript.contains("/.workbuddy") { return .workBuddy }
        if transcript.contains("/.codebuddy") { return .codeBuddy }
        if transcript.contains("/.qoder") { return .qoder }
        if dict["workspace_roots"] is [Any] { return .trae }
        // WorkBuddy 有些事件不带会话记录；只在没有记录时才看来源软件，免得把它终端里跑的 Claude Code 认错
        if transcript.isEmpty, sourceApp?.lowercased().contains("workbuddy") == true { return .workBuddy }
        // Codex 也用同一套字段名，但每个事件多带一个 turn_id
        return dict["turn_id"] is String || transcript.contains("/.codex/") ? .codex : .claudeCode
    }
}
