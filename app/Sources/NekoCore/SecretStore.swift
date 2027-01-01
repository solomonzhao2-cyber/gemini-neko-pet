import Darwin
import Foundation

public enum SecretStoreError: Error, LocalizedError {
    case directoryPermissionFailed(Int32)
    case createTempFailed(Int32)
    case writeFailed(Int32)
    case renameFailed(Int32)

    public var errorDescription: String? {
        switch self {
        case .directoryPermissionFailed(let code):
            return "无法收紧凭据目录权限（错误码 \(code)）"
        case .createTempFailed(let code):
            return "无法创建受保护的密钥文件（错误码 \(code)）"
        case .writeFailed(let code):
            return "写入密钥文件失败（错误码 \(code)）"
        case .renameFailed(let code):
            return "替换密钥文件失败（错误码 \(code)）"
        }
    }
}

/// 按需轻聊 API Key 凭据隔离存储
/// WHY-NOT: API Key 严禁写入 config.json 或日志；
/// 本应用为纯 CLT 本地自签构建（无 Apple Developer ID TeamIdentifier），
/// 若访问 macOS 传统登录钥匙串（Legacy Keychain），每次重新编译打包二进制哈希变化后
/// 系统都会无视“始终允许”反复弹出登录钥匙串密码框并阻塞主线程；
/// 因此采用 0700 应用专属目录下的 0600 隐藏凭据文件（创建瞬间即为 0600 + rename 原子替换）：
/// 1) 固定官方服务商（Gemini / DeepSeek / OpenAI）按 `.chat_secret_<provider>` 独立隔离存储；
/// 2) 自定义/本地接口绑定 `.chat_secret`，仅在接口地址与已保存配置一致时读取，切离或换自定义地址时绝不把 A 服务器的密钥带给 B；
/// 3) 老版本遗留的 `.chat_secret` 仅按已保存的 `config.quickChatBaseURL` 归属一次性迁移，绝不按设置页草稿切换误迁。
public enum SecretStore {
    private static var defaultDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GeminiNekoPet", isDirectory: true)
    }

    private static func legacySecretURL(in dir: URL) -> URL {
        dir.appendingPathComponent(".chat_secret")
    }

    private static func providerSecretURL(for provider: QuickChatProvider, in dir: URL) -> URL {
        dir.appendingPathComponent(".chat_secret_\(provider.rawValue)")
    }

    private static func normalizedBase(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
    }

    /// 一次性将老版本 `.chat_secret` 按「已保存的接口地址」迁移到对应的官方服务商独立文件
    private static func migrateLegacySecretIfNeeded(savedBaseURL: String, in dir: URL) {
        let legacyURL = legacySecretURL(in: dir)
        guard FileManager.default.fileExists(atPath: legacyURL.path) else { return }
        let savedProvider = QuickChatProvider.detect(baseURL: savedBaseURL)
        guard savedProvider.requiresAPIKey else { return }
        let targetURL = providerSecretURL(for: savedProvider, in: dir)
        if !FileManager.default.fileExists(atPath: targetURL.path) {
            let value = readSecretFile(legacyURL)
            if !value.isEmpty {
                do {
                    try writeSecretFile(value, to: targetURL)
                } catch {
                    // 迁移写盘失败时保留旧文件，待下次再试
                    return
                }
            }
        }
        try? FileManager.default.removeItem(at: legacyURL)
    }

    /// 读取指定接口地址对应的密钥（`savedBaseURL` 用于归属老文件迁移及校验 `.custom` 绑定边界）
    public static func loadAPIKey(
        for baseURL: String,
        savedBaseURL: String? = nil,
        directory: URL? = nil
    ) -> String {
        let dir = directory ?? defaultDirectoryURL
        let saved = savedBaseURL ?? baseURL
        migrateLegacySecretIfNeeded(savedBaseURL: saved, in: dir)

        let provider = QuickChatProvider.detect(baseURL: baseURL)
        if provider.requiresAPIKey {
            let direct = readSecretFile(providerSecretURL(for: provider, in: dir))
            if !direct.isEmpty { return direct }
            // 仅当目标与已保存服务商一致时才回退旧文件（防迁移写盘失败场景丢失当前密钥）
            if provider == QuickChatProvider.detect(baseURL: saved) {
                return readSecretFile(legacySecretURL(in: dir))
            }
            return ""
        }

        // WHY-NOT: 自定义接口地址会变，仅当与当前已保存地址完全一致时才读取 `.chat_secret`，避免把旧服务器密钥发给新服务器。
        guard normalizedBase(baseURL) == normalizedBase(saved) else { return "" }
        return readSecretFile(legacySecretURL(in: dir))
    }

    /// 设置页切换服务商标签时加载该服务商自己的密钥；`.custom` / `.local` 切入时不自动带出其他地址旧密钥
    public static func loadDraftAPIKey(
        for provider: QuickChatProvider,
        savedBaseURL: String,
        directory: URL? = nil
    ) -> String {
        let dir = directory ?? defaultDirectoryURL
        migrateLegacySecretIfNeeded(savedBaseURL: savedBaseURL, in: dir)

        if provider.requiresAPIKey {
            let direct = readSecretFile(providerSecretURL(for: provider, in: dir))
            if !direct.isEmpty { return direct }
            if provider == QuickChatProvider.detect(baseURL: savedBaseURL) {
                return readSecretFile(legacySecretURL(in: dir))
            }
            return ""
        }
        guard provider == QuickChatProvider.detect(baseURL: savedBaseURL) else { return "" }
        return readSecretFile(legacySecretURL(in: dir))
    }

    /// 保存或清空指定接口的 API Key；写入失败时直接抛出，绝不向界面谎报保存成功
    @discardableResult
    public static func saveAPIKey(
        _ rawKey: String,
        for baseURL: String,
        replacing previousBaseURL: String,
        directory: URL? = nil
    ) throws -> String {
        let dir = directory ?? defaultDirectoryURL
        migrateLegacySecretIfNeeded(savedBaseURL: previousBaseURL, in: dir)

        let nextProvider = QuickChatProvider.detect(baseURL: baseURL)
        let prevProvider = QuickChatProvider.detect(baseURL: previousBaseURL)
        let targetURL = nextProvider.requiresAPIKey
            ? providerSecretURL(for: nextProvider, in: dir)
            : legacySecretURL(in: dir)

        // 切离自定义/本地接口到固定官方服务商时，顺手清掉旧自定义凭据文件，不留残留
        if !prevProvider.requiresAPIKey && nextProvider.requiresAPIKey {
            try? FileManager.default.removeItem(at: legacySecretURL(in: dir))
        }

        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if FileManager.default.fileExists(atPath: targetURL.path) {
                try FileManager.default.removeItem(at: targetURL)
            }
            return "已清除"
        }

        try writeSecretFile(trimmed, to: targetURL)
        return "0600 本地隔离文件"
    }

    private static func readSecretFile(_ url: URL) -> String {
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return ""
        }
        return text
    }

    /// 创建瞬间即带 0600 权限的原子写盘（消灭先 0644 落盘再 chmod 的时间窗，并校验全部系统调用返回值）
    private static func writeSecretFile(_ value: String, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard Darwin.chmod(dir.path, 0o700) == 0 else {
            throw SecretStoreError.directoryPermissionFailed(errno)
        }

        let tmpURL = dir.appendingPathComponent(".\(url.lastPathComponent).tmp.\(UUID().uuidString)")
        let fd = Darwin.open(tmpURL.path, O_CREAT | O_WRONLY | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            throw SecretStoreError.createTempFailed(errno)
        }

        let payload = Data((value + "\n").utf8)
        var writeErrno: Int32 = 0
        let wroteAll: Bool = payload.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return true }
            var total = 0
            while total < payload.count {
                let n = Darwin.write(fd, base.advanced(by: total), payload.count - total)
                if n > 0 {
                    total += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    writeErrno = errno
                    return false
                }
            }
            return true
        }
        let closeResult = Darwin.close(fd)
        guard wroteAll else {
            Darwin.unlink(tmpURL.path)
            throw SecretStoreError.writeFailed(writeErrno)
        }
        guard closeResult == 0 else {
            Darwin.unlink(tmpURL.path)
            throw SecretStoreError.writeFailed(errno)
        }

        guard Darwin.rename(tmpURL.path, url.path) == 0 else {
            let err = errno
            Darwin.unlink(tmpURL.path)
            throw SecretStoreError.renameFailed(err)
        }
    }
}
