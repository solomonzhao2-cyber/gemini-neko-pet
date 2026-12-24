import Foundation

/// 轻聊回复的情绪；rawValue 须与 assets/vrm_web/vrm_chat_emotion.js 的键一致
public enum QuickChatEmotion: String, Sendable, Equatable, CaseIterable {
    case happy
    case shy
    case worried
    case sad
    case angry
    case surprised
    case curious
    case sleepy
    case neutral

    public var label: String {
        switch self {
        case .happy: return "开心"
        case .shy: return "害羞"
        case .worried: return "担心"
        case .sad: return "难过"
        case .angry: return "傲娇"
        case .surprised: return "惊讶"
        case .curious: return "好奇"
        case .sleepy: return "犯困"
        case .neutral: return "平静"
        }
    }

    public var tag: String { "[情绪:\(label)]" }

    public static var promptInstruction: String {
        let labels = allCases.map(\.label).joined(separator: "、")
        return "每次回复的最开头必须先写一个情绪标签，格式为 [情绪:X]，X 只能从「\(labels)」中选一个，表示你听到这句话时的心情；"
            + "标签只写一次，后面直接接正文，正文里不要提到标签。"
            + "参考：用户累了、病了、压力大选担心；被夸奖或撒娇选害羞；被逗弄或冷落选傲娇；有好消息选开心；用户问问题或聊新鲜事选好奇。"
    }
}

/// 一条模型回复拆出的正文与隐藏标签
public struct QuickChatParsedReply: Sendable, Equatable {
    public var emotion: QuickChatEmotion?
    public var remembers: [String] = []
    /// 对应提示词里的记忆编号，从 1 开始
    public var forgets: [Int] = []
    public var text: String = ""
}

/// 从模型回复里取出 [情绪:X] / [记住:X] / [忘记:N] 标签并还原正文；流式过程中隐藏尚未写完的半截标签
public enum QuickChatReplyParser {
    private static let names = ["情绪", "记住", "忘记"]
    private static let maxTagLength = 120

    public static func parse(_ raw: String, isFinal: Bool) -> QuickChatParsedReply {
        var reply = QuickChatParsedReply()
        var text = ""
        var rest = Substring(raw)

        while let open = rest.firstIndex(where: { $0 == "[" || $0 == "【" }) {
            text += rest[..<open]
            let body = rest[rest.index(after: open)...]
            let window = body.prefix(maxTagLength)
            if let close = window.firstIndex(where: { $0 == "]" || $0 == "】" }) {
                if let (name, value) = split(window[..<close]) {
                    apply(name, value, to: &reply)
                    rest = body[body.index(after: close)...]
                    continue
                }
            } else if body.count < maxTagLength {
                // 没有右括号：流式时可能还在写；结束时若已写出标签名，说明被截断，同样不外露
                if split(body) != nil || (!isFinal && isTagPrefix(body)) {
                    rest = ""
                    break
                }
            }
            text.append(rest[open])
            rest = body
        }
        text += rest
        reply.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return reply
    }

    private static func apply(_ name: String, _ value: String, to reply: inout QuickChatParsedReply) {
        switch name {
        case "情绪":
            // 认不出的情绪名同样要从正文里去掉，只是不产生情绪
            if reply.emotion == nil {
                reply.emotion = QuickChatEmotion.allCases.first { $0.label == value || $0.rawValue == value.lowercased() }
            }
        case "记住":
            if !value.isEmpty { reply.remembers.append(value) }
        default:
            reply.forgets += value.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        }
    }

    private static func split(_ inner: Substring) -> (String, String)? {
        guard let sep = inner.firstIndex(where: { $0 == ":" || $0 == "：" }) else { return nil }
        let name = inner[..<sep].trimmingCharacters(in: .whitespaces)
        guard names.contains(name) else { return nil }
        return (name, inner[inner.index(after: sep)...].trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func isTagPrefix(_ inner: Substring) -> Bool {
        let head = inner.trimmingCharacters(in: .whitespaces)
        return names.contains { $0.hasPrefix(head) }
    }
}
