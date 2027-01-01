import Darwin
import Foundation
import Testing
@testable import NekoCore

@Suite("SecretStore 本地 0600 隔离密钥存储测试")
struct SecretStoreTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-secret-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func posixMode(of url: URL) throws -> Int {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let num = try #require(attrs[.posixPermissions] as? NSNumber)
        return num.intValue & 0o777
    }

    @Test("保存收紧目录 0700 与文件 0600 权限，去空白读写，空串幂等清除")
    func permissionsSaveReadAndClear() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let storeDir = root.appendingPathComponent("nested-store", isDirectory: true)
        let geminiURL = QuickChatProvider.gemini.baseURL

        let medium = try SecretStore.saveAPIKey(
            "  gemini-test-token-01 \n",
            for: geminiURL,
            replacing: geminiURL,
            directory: storeDir
        )
        #expect(medium == "0600 本地隔离文件")
        #expect(try posixMode(of: storeDir) == 0o700)

        let secretFile = storeDir.appendingPathComponent(".chat_secret_gemini")
        #expect(FileManager.default.fileExists(atPath: secretFile.path))
        #expect(try posixMode(of: secretFile) == 0o600)
        #expect(SecretStore.loadAPIKey(for: geminiURL, savedBaseURL: geminiURL, directory: storeDir) == "gemini-test-token-01")

        let cleared = try SecretStore.saveAPIKey("   ", for: geminiURL, replacing: geminiURL, directory: storeDir)
        #expect(cleared == "已清除")
        #expect(!FileManager.default.fileExists(atPath: secretFile.path))
        #expect(SecretStore.loadAPIKey(for: geminiURL, savedBaseURL: geminiURL, directory: storeDir) == "")

        // 重复清除不存在的文件保持幂等
        let clearedAgain = try SecretStore.saveAPIKey("", for: geminiURL, replacing: geminiURL, directory: storeDir)
        #expect(clearedAgain == "已清除")
    }

    @Test("官方多服务商（Gemini / DeepSeek / OpenAI）彼此独立隔离互不串味")
    func officialProvidersAreIsolated() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let gURL = QuickChatProvider.gemini.baseURL
        let dURL = QuickChatProvider.deepseek.baseURL
        let oURL = QuickChatProvider.openai.baseURL

        try SecretStore.saveAPIKey("gem-token-alpha", for: gURL, replacing: gURL, directory: dir)
        try SecretStore.saveAPIKey("ds-token-beta", for: dURL, replacing: gURL, directory: dir)
        try SecretStore.saveAPIKey("oa-token-gamma", for: oURL, replacing: dURL, directory: dir)

        #expect(SecretStore.loadAPIKey(for: gURL, savedBaseURL: oURL, directory: dir) == "gem-token-alpha")
        #expect(SecretStore.loadAPIKey(for: dURL, savedBaseURL: oURL, directory: dir) == "ds-token-beta")
        #expect(SecretStore.loadAPIKey(for: oURL, savedBaseURL: oURL, directory: dir) == "oa-token-gamma")

        #expect(SecretStore.loadDraftAPIKey(for: .gemini, savedBaseURL: oURL, directory: dir) == "gem-token-alpha")
        #expect(SecretStore.loadDraftAPIKey(for: .deepseek, savedBaseURL: oURL, directory: dir) == "ds-token-beta")
        #expect(SecretStore.loadDraftAPIKey(for: .openai, savedBaseURL: oURL, directory: dir) == "oa-token-gamma")

        // 清空其中一个不影响其余服务商
        try SecretStore.saveAPIKey("", for: dURL, replacing: oURL, directory: dir)
        #expect(SecretStore.loadAPIKey(for: dURL, savedBaseURL: oURL, directory: dir) == "")
        #expect(SecretStore.loadAPIKey(for: gURL, savedBaseURL: oURL, directory: dir) == "gem-token-alpha")
        #expect(SecretStore.loadAPIKey(for: oURL, savedBaseURL: oURL, directory: dir) == "oa-token-gamma")
    }

    @Test("自定义地址严格按已保存地址隔离不串密钥，切回官方时自动清掉旧 .chat_secret")
    func customEndpointIsolationAndCleanup() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let customA = "https://alpha.example.test/v1"
        let customB = "https://beta.example.test/v1"
        let legacyFile = dir.appendingPathComponent(".chat_secret")

        try SecretStore.saveAPIKey("custom-token-a", for: customA, replacing: customA, directory: dir)
        #expect(FileManager.default.fileExists(atPath: legacyFile.path))

        // 同地址大小写与尾随斜杠归一化后可读
        #expect(SecretStore.loadAPIKey(for: "HTTPS://ALPHA.EXAMPLE.TEST/v1/", savedBaseURL: customA, directory: dir) == "custom-token-a")
        // 换到 B 服务器地址绝不能读出 A 服务器密钥
        #expect(SecretStore.loadAPIKey(for: customB, savedBaseURL: customA, directory: dir) == "")
        // 设置页从 custom 切草稿到 local 不带出 custom 密钥；切到 custom 本身才读出
        #expect(SecretStore.loadDraftAPIKey(for: .local, savedBaseURL: customA, directory: dir) == "")
        #expect(SecretStore.loadDraftAPIKey(for: .custom, savedBaseURL: customA, directory: dir) == "custom-token-a")
        // 已保存为官方服务商时切入 custom 草稿不带出旧 .chat_secret
        #expect(SecretStore.loadDraftAPIKey(for: .custom, savedBaseURL: QuickChatProvider.gemini.baseURL, directory: dir) == "")

        // 切离自定义地址保存到 DeepSeek 时，自动清理旧 `.chat_secret`
        let dsURL = QuickChatProvider.deepseek.baseURL
        try SecretStore.saveAPIKey("ds-token-fresh", for: dsURL, replacing: customA, directory: dir)
        #expect(!FileManager.default.fileExists(atPath: legacyFile.path))
        #expect(SecretStore.loadAPIKey(for: dsURL, savedBaseURL: dsURL, directory: dir) == "ds-token-fresh")
    }

    @Test("老版本 .chat_secret 仅按已保存服务商一次性迁移，草稿切换不误迁且不覆盖新文件")
    func legacySecretMigratesSafelyBySavedBaseURL() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let legacyFile = dir.appendingPathComponent(".chat_secret")
        try Data("legacy-ds-token-99\n".utf8).write(to: legacyFile)

        let dsURL = QuickChatProvider.deepseek.baseURL
        let gemURL = QuickChatProvider.gemini.baseURL

        // 设置页草稿切到 Gemini，但已保存地址是 DeepSeek：必须迁移到 DeepSeek 而非 Gemini
        let gemDraft = SecretStore.loadDraftAPIKey(for: .gemini, savedBaseURL: dsURL, directory: dir)
        #expect(gemDraft == "")
        #expect(!FileManager.default.fileExists(atPath: legacyFile.path))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(".chat_secret_gemini").path))
        #expect(SecretStore.loadAPIKey(for: dsURL, savedBaseURL: dsURL, directory: dir) == "legacy-ds-token-99")
        #expect(SecretStore.loadAPIKey(for: gemURL, savedBaseURL: dsURL, directory: dir) == "")

        // 若目标官方文件已存在，再出现遗留 `.chat_secret` 时不覆盖已有新密钥且清掉旧文件
        let oaURL = QuickChatProvider.openai.baseURL
        try SecretStore.saveAPIKey("oa-newer-token", for: oaURL, replacing: oaURL, directory: dir)
        try Data("oa-older-token\n".utf8).write(to: legacyFile)
        #expect(SecretStore.loadAPIKey(for: oaURL, savedBaseURL: oaURL, directory: dir) == "oa-newer-token")
        #expect(!FileManager.default.fileExists(atPath: legacyFile.path))
    }

    @Test("写盘失败显式抛错：同名目录占位抛 SecretStoreError.renameFailed 且清理临时文件，普通文件占目录亦抛错")
    func writeFailuresThrowExplicitlyWithoutTempLeak() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let gemURL = QuickChatProvider.gemini.baseURL
        // 1) 在目标凭据路径预建同名子目录，触发 Darwin.rename 返回 EISDIR
        let blockingSubdir = dir.appendingPathComponent(".chat_secret_gemini", isDirectory: true)
        try FileManager.default.createDirectory(at: blockingSubdir, withIntermediateDirectories: true)

        var caughtRenameCode: Int32?
        do {
            _ = try SecretStore.saveAPIKey("gem-token-fail", for: gemURL, replacing: gemURL, directory: dir)
            Issue.record("目标路径被目录占用时应抛出 SecretStoreError.renameFailed")
        } catch let err as SecretStoreError {
            #expect(err.errorDescription?.isEmpty == false)
            if case .renameFailed(let code) = err {
                caughtRenameCode = code
            } else {
                Issue.record("预期 SecretStoreError.renameFailed，实际收到: \(err)")
            }
        }
        #expect(caughtRenameCode == EISDIR)

        // 确认失败路径已 unlink 临时文件，不留 .tmp. 残留
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { $0.contains(".tmp.") }
        #expect(leftovers.isEmpty)

        // 2) directory 路径被普通文件占用时，显式抛出 Error 而非静默成功
        let fileAsDir = dir.appendingPathComponent("not-a-directory")
        try Data("occupy".utf8).write(to: fileAsDir)
        #expect(throws: (any Error).self) {
            _ = try SecretStore.saveAPIKey("gem-token-fail-2", for: gemURL, replacing: gemURL, directory: fileAsDir)
        }
    }
}
