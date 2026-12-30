import Foundation

/// Claude Code 停下时还挂着的后台活：哪些值得等，哪些本来就不会结束
struct BackgroundWork: Sendable, Equatable {
    /// 会把它叫醒接着干的后台任务编号
    var pendingIDs: Set<String> = []
    /// 还有后台子智能体在跑
    var hasAgents = false
    /// 它给自己定的下一次醒来时间（一小时出头以内的才算）
    var wakeAt: Date?

    /// 定得更远的多半是「明天再看」，这一轮算干完了
    private static let wakeHorizon: TimeInterval = 65 * 60

    init(payload: [String: Any], now: Date) {
        for task in payload["background_tasks"] as? [[String: Any]] ?? [] {
            let type = task["type"] as? String ?? ""
            if ["subagent", "workflow", "teammate"].contains(type) {
                hasAgents = true
            } else if type != "shell" || !Self.isLongLived(command: task["command"] as? String ?? "") {
                pendingIDs.insert(task["id"] as? String ?? type)
            }
        }
        wakeAt = (payload["session_crons"] as? [[String: Any]] ?? [])
            .filter { $0["recurring"] as? Bool == false }
            .compactMap { Self.fireDate(schedule: $0["schedule"] as? String ?? "", after: now) }
            .filter { $0.timeIntervalSince(now) <= Self.wakeHorizon }
            .min()
    }

    /// 开发服务器、盯日志这类命令不会自己结束，不能等它
    static func isLongLived(command: String) -> Bool {
        let patterns = [
            #"\b(npm|pnpm|yarn|bun)( run)? (dev|start|serve|preview|watch)\b"#,
            #"\b(next|nuxt|astro|wrangler) dev\b"#, #"\bvite( preview)?\s*($|[-&;|>])"#,
            #"\bhttp\.server\b"#, #"\b(runserver|nodemon|uvicorn|gunicorn|ngrok|cloudflared|live-server)\b"#,
            #"\b(flask run|rails s|jupyter (lab|notebook)|php -s)"#,
            #"\bdocker[ -]compose .*\bup\b"#, #"\b(tail|journalctl|logs)\b.* (-[a-z]*f|--follow)\b"#,
            #"--watch\b"#, #"^\s*(watch|caffeinate)\b"#
        ]
        let text = command.lowercased()
        return patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    /// 一次性闹钟写成「分 时 日 月 *」，本地时间
    static func fireDate(schedule: String, after now: Date, calendar: Calendar = .current) -> Date? {
        let fields = schedule.split(separator: " ").map(String.init)
        guard fields.count == 5, let minute = Int(fields[0]), let hour = Int(fields[1]) else { return nil }
        var parts = DateComponents(hour: hour, minute: minute)
        parts.day = Int(fields[2])
        parts.month = Int(fields[3])
        // 闹钟只精确到分钟，正好定在这一分钟的也要算
        return calendar.nextDate(after: now.addingTimeInterval(-60), matching: parts, matchingPolicy: .nextTime)
    }
}
