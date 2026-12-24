import Foundation

/// 独立原子持久化 wardrobe_state.json（与 config.json / care_state.json 解耦，坏文件最多保留 3 份 .corrupt 备份）
public struct WardrobeStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL = WardrobeStore.defaultURL) {
        self.fileURL = fileURL
    }

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GeminiNekoPet/wardrobe_state.json")
    }

    public func load() -> WardrobeState {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return .default
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            fputs("[WardrobeStore] 读取 wardrobe_state.json I/O 失败，已回退默认穿搭: \(error.localizedDescription)\n", stderr)
            return .default
        }
        do {
            return try JSONDecoder().decode(WardrobeState.self, from: data)
        } catch {
            AppConfigStore.backupCorruptFile(at: fileURL, maxBackups: 3)
            fputs("[WardrobeStore] wardrobe_state.json 解析失败，已移至 .corrupt 备份并回退默认穿搭: \(error.localizedDescription)\n", stderr)
            return .default
        }
    }

    public func save(_ state: WardrobeState) {
        let dir = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(state)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            fputs("[WardrobeStore] 保存 wardrobe_state.json 失败: \(error.localizedDescription)\n", stderr)
        }
    }
}
