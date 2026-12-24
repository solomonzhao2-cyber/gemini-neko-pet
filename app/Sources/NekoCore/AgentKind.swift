import Foundation

/// 事件来自哪个 AI 工具（决定提醒上的名字与颜色）
/// WHY-NOT: 不能用 sourceApp 判断：它只表示从哪个程序启动，在 Antigravity 内置终端里跑 Claude Code 时会显示成 Antigravity。
public enum AgentKind: String, Sendable, Equatable, CaseIterable {
    case claudeCode
    case antigravity
    case codex

    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .antigravity: return "Antigravity"
        case .codex: return "Codex"
        }
    }

    /// 菜单栏里用的色点（系统菜单文字不方便单独上色）
    public var menuSymbol: String {
        switch self {
        case .claudeCode: return "🟠"
        case .antigravity: return "🔵"
        case .codex: return "🟣"
        }
    }

    /// 只凭对话编号就能拼出的直达链接。目前只有 Codex（官方文档写明 `codex://threads/<id>`；Hook 的 session_id 就是主对话编号，子任务报的也是主对话）
    public func conversationURL(id: String) -> URL? {
        guard self == .codex, let uuid = UUID(uuidString: id) else { return nil }
        return URL(string: "codex://threads/\(uuid.uuidString.lowercased())")
    }

    /// 按 Hook 载荷字段判断：Claude Code 用下划线命名并带 session_id，Codex 另有 turn_id，Antigravity 用驼峰；手动调试载荷等认不出时返回 nil
    static func detect(in dict: [String: Any]) -> AgentKind? {
        if dict["hookEventName"] is String || dict["workspacePaths"] != nil { return .antigravity }
        guard dict["hook_event_name"] is String, dict["session_id"] is String else { return nil }
        // Gemini CLI 的 Hook 字段名与 Claude Code 相同，只能靠会话记录所在目录排除
        let transcript = dict["transcript_path"] as? String ?? ""
        if transcript.contains("/.gemini/") { return nil }
        if transcript.contains("/.claude/") { return .claudeCode }
        // Codex 也用同一套字段名，但每个事件多带一个 turn_id
        return dict["turn_id"] is String || transcript.contains("/.codex/") ? .codex : .claudeCode
    }
}
