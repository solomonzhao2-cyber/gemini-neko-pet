import Foundation

/// 独立原子持久化 todos.json（按单条元素容错解码；整文件损毁时自动备份至 .corrupt 最多保留 3 份）
public struct TodoStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL = TodoStore.defaultURL) {
        self.fileURL = fileURL
    }

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GeminiNekoPet/todos.json")
    }

    public func load(now: Date = Date()) -> TodoState {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return .empty
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            fputs("[TodoStore] 读取 todos.json I/O 失败，已回退空待办: \(error.localizedDescription)\n", stderr)
            return .empty
        }
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var state = try decoder.decode(TodoState.self, from: data)
            state.pruneOldCompleted(now: now)
            return state
        } catch {
            AppConfigStore.backupCorruptFile(at: fileURL, maxBackups: 3)
            fputs("[TodoStore] todos.json 解析失败，已移至 .corrupt 备份并回退空待办: \(error.localizedDescription)\n", stderr)
            return .empty
        }
    }

    public func save(_ state: TodoState) {
        let dir = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(state)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            fputs("[TodoStore] 保存 todos.json 失败: \(error.localizedDescription)\n", stderr)
        }
    }
}
