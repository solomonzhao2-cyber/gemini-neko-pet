import Darwin
import Foundation
import NekoCore

/// 按需轻聊 API Key 凭据隔离存储
/// WHY-NOT: API Key 严禁写入 config.json 或日志；
/// 本应用为纯 CLT 本地自签构建（无 Apple Developer ID TeamIdentifier），
/// 若访问 macOS 传统登录钥匙串（Legacy Keychain），每次重新编译打包二进制哈希变化后
/// 系统都会无视“始终允许”反复弹出登录钥匙串密码框并阻塞主线程；
/// 因此统一采用 0700 应用专属目录下的 0600 隐藏凭据文件（与 neko.sock 同级权限隔离），做到安全隔离且永久零弹窗。
enum SecretStore {
    private static var secretFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GeminiNekoPet/.chat_secret")
    }

    /// 换服务商时，上一家的密钥单独留一份，换回来不用重新粘贴
    private static func stashURL(for provider: QuickChatProvider) -> URL {
        secretFileURL.deletingLastPathComponent().appendingPathComponent(".chat_secret_\(provider.rawValue)")
    }

    static func loadAPIKey() -> String { readSecretFile(secretFileURL) }

    /// 自定义接口的地址会变，不自动带出旧密钥，免得发给别的服务器
    static func loadStashedAPIKey(for provider: QuickChatProvider) -> String {
        provider.requiresAPIKey ? readSecretFile(stashURL(for: provider)) : ""
    }

    private static func readSecretFile(_ url: URL) -> String {
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return ""
        }
        return text
    }

    /// 保存或清空 API Key；返回存储媒介简述
    @discardableResult
    static func saveAPIKey(_ rawKey: String, for provider: QuickChatProvider, replacing previous: QuickChatProvider) -> String {
        let old = loadAPIKey()
        if previous != provider, previous.requiresAPIKey, !old.isEmpty {
            writeSecretFile(old, to: stashURL(for: previous))
        }
        try? FileManager.default.removeItem(at: stashURL(for: provider))
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try? FileManager.default.removeItem(at: secretFileURL)
            return "已清除"
        }

        writeSecretFile(trimmed, to: secretFileURL)
        return "0600 本地隔离文件"
    }

    private static func writeSecretFile(_ value: String, to url: URL) {
        let dir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            _ = Darwin.chmod(dir.path, 0o700)
            try Data((value + "\n").utf8).write(to: url, options: .atomic)
            _ = Darwin.chmod(url.path, 0o600)
        } catch {
            fputs("[SecretStore] 写入 0600 凭据文件失败: \(error.localizedDescription)\n", stderr)
        }
    }
}
