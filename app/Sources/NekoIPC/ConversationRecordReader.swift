import Foundation
import NekoCore

/// 某个对话在来源软件里的标题与查看记录
public struct ConversationRecord: Sendable, Equatable {
    public let title: String?
    public let view: ConversationView?
    /// 能直接打开这个对话的链接；目前只有 Claude 桌面版有
    public let openURL: URL?
}

/// 只读 Claude 桌面版与 Antigravity 自己存的对话标题、上次点开时间；只取这几个字段，不读对话正文。
/// WHY-NOT: 这些文件没有公开格式说明，软件更新后可能变。任何一步读不到都当作「没有记录」，由调用方退回旧规则，不能报错或猜。
public final class ConversationRecordReader {
    private struct Entry {
        let id: String
        let title: String?
        let viewedAt: Date?
        var openURL: URL?
    }

    private static let recentWindow: TimeInterval = 3 * 24 * 3600
    private static let maxFileBytes = 2 * 1024 * 1024

    private let claudeRoot: URL
    private let antigravityRoot: URL
    /// 按修改时间缓存，没变过的文件不重读
    private var cache: [String: (modified: Date, entry: Entry?)] = [:]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        claudeRoot = home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        antigravityRoot = home.appendingPathComponent(".gemini/antigravity/annotations")
    }

    public func records(now: Date = Date()) -> [String: ConversationRecord] {
        let cutoff = now.addingTimeInterval(-Self.recentWindow)
        // Claude 的记录放在 <账号>/<组织>/local_*.json
        let claudeFiles = children(of: claudeRoot).flatMap(children).flatMap(children)
            .filter { $0.lastPathComponent.hasPrefix("local_") && $0.pathExtension == "json" }
        let antigravityFiles = children(of: antigravityRoot).filter { $0.pathExtension == "pbtxt" }

        var alive: [String: (modified: Date, entry: Entry?)] = [:]
        var result: [String: ConversationRecord] = [:]
        for (files, parse) in [(claudeFiles, Self.parseClaude), (antigravityFiles, Self.parseAntigravity)] {
            var entries: [Entry] = []
            for file in files {
                guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                      let modified = values.contentModificationDate, modified >= cutoff,
                      (values.fileSize ?? 0) <= Self.maxFileBytes else { continue }
                let cached = cache[file.path]
                let entry = cached?.modified == modified ? cached?.entry : (try? Data(contentsOf: file)).flatMap { parse(file, $0) }
                alive[file.path] = (modified, entry)
                if let entry { entries.append(entry) }
            }
            // Antigravity 切换对话时，离开的和点开的偶尔记成同一时刻，分不出先后就都算正停留
            let latest = entries.compactMap(\.viewedAt).max()
            for entry in entries {
                result[entry.id] = ConversationRecord(
                    title: entry.title,
                    view: entry.viewedAt.map { ConversationView(viewedAt: $0, isCurrent: $0 == latest) },
                    openURL: entry.openURL
                )
            }
        }
        cache = alive
        return result
    }

    private func children(of directory: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )) ?? []
    }

    private static func parseClaude(_ file: URL, _ data: Data) -> Entry? {
        guard let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let id = dict["cliSessionId"] as? String, !id.isEmpty else { return nil }
        let millis = (dict["lastFocusedAt"] as? NSNumber)?.doubleValue
        return Entry(
            id: id,
            title: cleanTitle(dict["title"] as? String),
            viewedAt: millis.map { Date(timeIntervalSince1970: $0 / 1000) },
            openURL: claudeOpenURL(dict)
        )
    }

    /// Claude 桌面版程序坞菜单自己在用的链接，没有公开说明。已归档的对话它打不开（会落到首页），不给链接，由调用方只切回软件。
    private static func claudeOpenURL(_ dict: [String: Any]) -> URL? {
        guard dict["isArchived"] as? Bool != true,
              let id = dict["sessionId"] as? String,
              id.wholeMatch(of: /local_[A-Za-z0-9-]{1,64}/) != nil else { return nil }
        return URL(string: "claude://code/continue?session=\(id)")
    }

    private static func parseAntigravity(_ file: URL, _ data: Data) -> Entry? {
        let text = String(decoding: data, as: UTF8.self)
        let title = text.firstMatch(of: /(?:^|\s)title\s*:\s*"((?:[^"\\]|\\.)*)"/).map { unescape(String($0.1)) }
        var viewedAt: Date?
        if let block = text.firstMatch(of: /last_user_view_time\s*:?\s*\{([^}]*)\}/)?.1,
           let seconds = block.firstMatch(of: /seconds\s*:\s*(\d+)/).flatMap({ Double($0.1) }) {
            // 切换对话时前后两个常记在同一秒，带上纳秒才可能分出现在停在哪个
            let nanos = block.firstMatch(of: /nanos\s*:\s*(\d+)/).flatMap { Double($0.1) } ?? 0
            viewedAt = Date(timeIntervalSince1970: seconds + nanos / 1_000_000_000)
        }
        return Entry(id: file.deletingPathExtension().lastPathComponent, title: cleanTitle(title), viewedAt: viewedAt)
    }

    private static func cleanTitle(_ raw: String?) -> String? {
        guard let line = raw?.split(whereSeparator: \.isNewline).first else { return nil }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(80))
    }

    /// 还原 protobuf 文本格式的转义（中文可能写成 \344\270 这样的八进制字节）
    private static func unescape(_ raw: String) -> String {
        guard raw.contains("\\") else { return raw }
        let input = Array(raw.utf8)
        var output: [UInt8] = []
        var i = 0
        while i < input.count {
            guard input[i] == UInt8(ascii: "\\"), i + 1 < input.count else {
                output.append(input[i])
                i += 1
                continue
            }
            let digits = input[(i + 1)...].prefix(3).prefix { (48...55).contains($0) }
            if !digits.isEmpty {
                output.append(UInt8(truncatingIfNeeded: digits.reduce(0) { $0 * 8 + Int($1 - 48) }))
                i += 1 + digits.count
            } else {
                output.append(input[i + 1] == UInt8(ascii: "n") ? 10 : input[i + 1])
                i += 2
            }
        }
        return String(decoding: output, as: UTF8.self)
    }
}
