import Foundation

/// 从 AI 的最后一条回复里取一句给人看的话：在问你就取问题，否则取开头的结论。只在本机处理，不落盘
public struct ReplyDigest: Sendable, Equatable {
    /// 气泡正文每行约 20 个汉字、最多三行；完成提醒还要留一行写跑了多久
    static let maxQuestionLength = 60
    static let maxLineLength = 40

    public let line: String
    /// 结尾是个问题，在等你拿主意
    public let asksUser: Bool

    public init?(reply: String) {
        let lines = Self.plainLines(in: reply)
        guard let first = lines.first, let last = lines.last else { return nil }
        if let question = Self.sentences(in: last).last, question.hasSuffix("？") || question.hasSuffix("?") {
            line = Self.clip(question, to: Self.maxQuestionLength)
            asksUser = true
        } else {
            line = Self.clip(Self.sentences(in: first).first ?? first, to: Self.maxLineLength)
            asksUser = false
        }
    }

    /// 去掉代码块、标题、表格和 Markdown 记号，只留能直接读的行
    private static func plainLines(in reply: String) -> [String] {
        var inCode = false
        var result: [String] = []
        for raw in reply.split(whereSeparator: \.isNewline) {
            var text = raw.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("```") || text.hasPrefix("~~~") {
                inCode.toggle()
                continue
            }
            if inCode || text.hasPrefix("#") || text.hasPrefix("|") || text.hasPrefix("<") { continue }
            text = text.replacingOccurrences(of: #"^(?:[-*+>]\s+|\d+[.、)]\s*)+"#, with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            text = text.replacingOccurrences(of: #"\*\*|__|`"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            // 「---」这类没有文字的分隔线不要
            if text.contains(where: { $0.isLetter || $0.isNumber }) { result.append(text) }
        }
        return result
    }

    private static func sentences(in line: String) -> [String] {
        var result: [String] = []
        var current = ""
        let characters = Array(line)
        for (index, character) in characters.enumerated() {
            current.append(character)
            let next = index + 1 < characters.count ? characters[index + 1] : " "
            // 英文句号等后面要跟空格才算断句，免得切开 0.1.2 和文件名
            let ends = "。！？".contains(character) || (".!?".contains(character) && next.isWhitespace)
            if ends, !"。！？!?」”）)".contains(next) {
                result.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? result : result + [rest]
    }

    private static func clip(_ text: String, to limit: Int) -> String {
        text.count <= limit ? text : text.prefix(limit - 1) + "…"
    }
}
