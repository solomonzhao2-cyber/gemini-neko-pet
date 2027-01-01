import Foundation
import NekoCore
import Testing

@Suite("DiagnosticsReport 脱敏与尾读边界测试")
struct DiagnosticsReportTests {
    @Test("安装位置分类仅返回枚举，精准识别 AppTranslocation 与 Applications")
    func installLocationClassification() {
        #expect(
            DiagnosticsInstallLocation.classify(
                bundlePath: "/Applications/双子猫娘.app",
                homeDirectoryPath: "/Users/alice"
            ) == .applications
        )
        #expect(
            DiagnosticsInstallLocation.classify(
                bundlePath: "/Users/alice/Applications/GeminiNekoPet.app",
                homeDirectoryPath: "/Users/alice"
            ) == .applications
        )
        #expect(
            DiagnosticsInstallLocation.classify(
                bundlePath: "/private/var/folders/xx/yy/T/AppTranslocation/1234-ABCD/d/双子猫娘.app",
                homeDirectoryPath: "/Users/alice"
            ) == .translocated
        )
        #expect(
            DiagnosticsInstallLocation.classify(
                bundlePath: "/Users/alice/Downloads/双子猫娘/双子猫娘.app",
                homeDirectoryPath: "/Users/alice"
            ) == .otherBundle
        )
        #expect(
            DiagnosticsInstallLocation.classify(
                bundlePath: "/tmp/swift-build/GeminiNekoPet",
                homeDirectoryPath: "/Users/alice"
            ) == .nonBundle
        )
    }

    @Test("3D 回退原因与 IPC 错误均严格折叠为枚举，绝不透传本地路径")
    func fallbackAndIPCErrorClassification() {
        #expect(DiagnosticsVRMFallbackKind.classify(isFallback: false, rawReason: "超时") == .none)
        #expect(DiagnosticsVRMFallbackKind.classify(isFallback: true, rawReason: "缺少离线 vrm_web 前端资源目录") == .missingWebAssets)
        #expect(DiagnosticsVRMFallbackKind.classify(isFallback: true, rawReason: "3D 渲染进程连续异常，本次已临时换成 Q 版图片") == .webProcessCrash)
        #expect(DiagnosticsVRMFallbackKind.classify(isFallback: true, rawReason: "3D VRM 加载超时（25s）") == .modelLoadTimeout)
        #expect(DiagnosticsVRMFallbackKind.classify(isFallback: true, rawReason: "渲染引擎初始化超时") == .initTimeout)
        #expect(DiagnosticsVRMFallbackKind.classify(isFallback: true, rawReason: "3D VRM 模型加载失败: file:///Users/secret/a.vrm") == .modelLoadFailed)

        #expect(DiagnosticsIPCErrorKind.classify(rawError: nil) == nil)
        #expect(DiagnosticsIPCErrorKind.classify(rawError: "permission denied: /Users/John Doe/Library/Application Support/GeminiNekoPet/neko.sock") == .permissionDenied)
        #expect(DiagnosticsIPCErrorKind.classify(rawError: "socket path too long: /Users/John Doe/...") == .pathTooLong)
        #expect(DiagnosticsIPCErrorKind.classify(rawError: "bind() failed") == .bindFailed)
    }

    @Test("日志白名单解析：丢弃未知字段、折叠 MCP 工具名、匿名化会话 ID、防止空格用户名与拼接假密钥泄露")
    func auditLogWhitelistAndRedaction() {
        // 运行时拼接测试假密钥，避免源码出现触发防泄密门禁的静态字面量
        let fakeOpenAI = ["sk", "-", String(repeating: "a", count: 24)].joined()
        let fakeGitHub = ["ghp", "_", String(repeating: "b", count: 24)].joined()
        let fakeGoogle = ["AIza", String(repeating: "c", count: 32)].joined()
        let fakeHome = "/Users/John Doe"

        let rawLog = """
        2026-12-30T09:10:00Z kind=pre_tool_use agent=claudeCode type=- bg=false conv=deadbeef subagent=false fullyIdle=nil reason=- tool=mcp__corp_secret_db__query debounced=false cue=none gate=ok unread=0 secret_note=\(fakeOpenAI)
        2026-12-30T09:10:05Z kind=pre_tool_use agent=codex type=- bg=false conv=deadbeef subagent=false fullyIdle=nil reason=- tool=Bash debounced=false cue=none gate=ok unread=0
        2026-12-30T09:10:12Z kind=stop agent=trae type=permission_prompt bg=false conv=cafebabe subagent=false fullyIdle=true reason=error:\(fakeHome)/Desktop/\(fakeGitHub) tool=CustomInternalTool debounced=false cue=done gate=ok unread=2 extra=\(fakeGoogle)
        2026-12-30T09:10:20Z kind=periodic source=sedentary cue=done gate=ok unread=1
        garbage line without any key value
        """

        let cleaned = DiagnosticsReportBuilder.sanitizeAuditLines(
            from: Data(rawLog.utf8),
            maxLines: 30,
            maxLineLength: 240,
            sensitiveLiterals: [fakeHome, "John Doe"]
        )

        #expect(cleaned.count == 4)
        let joined = cleaned.joined(separator: "\n")

        // MCP 与未知工具均折叠；内置工具保留 builtin: 前缀
        #expect(cleaned[0].contains("tool=mcp"))
        #expect(cleaned[1].contains("tool=builtin:Bash"))
        #expect(cleaned[2].contains("tool=other"))

        // 同会话匿名编号一致，不同会话递增，绝不输出原 conv 前缀
        #expect(cleaned[0].contains("conv=c1"))
        #expect(cleaned[1].contains("conv=c1"))
        #expect(cleaned[2].contains("conv=c2"))
        #expect(!joined.contains("deadbeef"))
        #expect(!joined.contains("cafebabe"))

        // 未知字段与含非法字符的 reason 被彻底拦截
        #expect(!joined.contains("secret_note"))
        #expect(!joined.contains("corp_secret_db"))
        #expect(!joined.contains("John"))
        #expect(!joined.contains("Doe"))
        #expect(!joined.contains(fakeOpenAI))
        #expect(!joined.contains(fakeGitHub))
        #expect(!joined.contains(fakeGoogle))
        #expect(cleaned[2].contains("reason=<redacted>"))
    }

    @Test("第二道兜底脱敏覆盖含空格用户名与常见令牌模式")
    func fallbackRedactionHandlesSpaceUserAndTokens() {
        let fakeBearer = ["Bearer ", String(repeating: "x", count: 20)].joined()
        let fakeKey = ["sk", "-", String(repeating: "z", count: 22)].joined()
        let sample = "err at /Users/John Doe/app with \(fakeBearer) and \(fakeKey) and https://user:pass@example.com/?api_key=12345"

        let redacted = DiagnosticsReportBuilder.redactSensitiveText(
            sample,
            sensitiveLiterals: ["/Users/John Doe", "John Doe"]
        )

        #expect(!redacted.contains("John"))
        #expect(!redacted.contains("Doe"))
        #expect(!redacted.contains(fakeBearer))
        #expect(!redacted.contains(fakeKey))
        #expect(!redacted.contains("user:pass"))
        #expect(!redacted.contains("12345"))
        #expect(redacted.contains("~/app"))
    }

    @Test("大文件尾读正确处理 UTF-8 截断、半行丢弃与 events.log.old 轮转补足")
    func tailReadHandlesRotationLargeFileAndMalformedUTF8() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-diag-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let currentURL = tmpDir.appendingPathComponent("events.log")
        let oldURL = tmpDir.appendingPathComponent("events.log.old")

        // 旧日志写入 > 40KB（含中文注释干扰与多行），验证 32KB 尾读切在中间也不会返回 nil
        var oldContent = ""
        for i in 1...450 {
            oldContent += "2026-12-30T08:00:00Z kind=stop agent=claudeCode conv=old\(i) unread=\(i) note=中文填充内容防止边界误差\n"
        }
        try Data(oldContent.utf8).write(to: oldURL)

        // 当前日志模拟刚轮转只有 2 行完整行 + 1 行正在写入的未换行半行 + 非法 UTF-8 字节
        var curBytes = Data("2026-12-30T09:00:01Z kind=stop agent=antigravity conv=cur1 unread=1\n".utf8)
        curBytes.append(contentsOf: [0xFF, 0xFE]) // 非法 UTF-8 字节
        curBytes.append(Data(" kind=stop agent=codex conv=cur2 unread=2\n".utf8))
        curBytes.append(Data("2026-12-30T09:00:09Z kind=stop agent=trae unread=3".utf8)) // 无换行半行应丢弃
        try curBytes.write(to: currentURL)

        let tailData = DiagnosticsReportBuilder.readRecentAuditLogBytes(
            currentLogURL: currentURL,
            rotatedLogURL: oldURL,
            maxBytesPerFile: 4_096,
            desiredLines: 10
        )
        let lines = DiagnosticsReportBuilder.sanitizeAuditLines(from: tailData, maxLines: 10)

        #expect(lines.count == 10)
        // 前 8 行从 events.log.old 补足，最后 2 行来自当前日志，未换行半行（trae）被丢弃
        #expect(lines.first?.contains("agent=claudeCode") == true)
        #expect(lines.last?.contains("agent=codex") == true)
        #expect(!lines.joined(separator: "\n").contains("agent=trae"))
    }

    @Test("完整诊断摘要输出包含全 7 家工具、架构与白名单字段，且不泄露自定义模型名与敏感路径")
    func fullReportBuild() {
        let input = DiagnosticsInput(
            generatedAt: Date(timeIntervalSince1970: 1_767_085_200),
            appVersion: "0.3.1",
            appBuild: "6",
            cpuArch: "arm64",
            isRosettaTranslated: false,
            hardwareModel: "Mac14,7",
            macOSVersion: "Version 15.2 (Build 24C101)",
            installLocation: .applications,
            screenCount: 2,
            characterId: "gemini",
            renderMode: "vrm",
            displayMode: "cozyRoom",
            roomScene: "living",
            roomWindowSize: "medium",
            vrmQuality: "balanced",
            vrmModelClass: DiagnosticsReportBuilder.classifyVRMModel(relativePath: "/Users/secret/my_private_avatar.vrm"),
            vrmFallbackKind: .none,
            vrmModelsCount: 3,
            vrmAnimationsCount: 18,
            bundledModelsReady: true,
            soundMode: "all",
            voiceEnabled: true,
            offlineFallbackEnabled: false,
            offlineFallbackFlagValue: "0",
            muteWhenSourceAppActive: false,
            autoHideInFullscreen: true,
            interactionLocked: false,
            roomReadingDodgeEnabled: true,
            isHiddenByUser: false,
            isHiddenByFullscreen: false,
            approvalReminderEnabled: false,
            replyDigestEnabled: true,
            sedentaryReminderEnabled: true,
            quickChatEnabled: false,
            quickChatEndpointKind: DiagnosticsEndpointKind.classify(baseURL: "https://api.deepseek.com/v1"),
            launchAtLoginStatus: "notRegistered",
            hotKeyStatus: "registered",
            ipcStatus: .running,
            ipcErrorKind: nil,
            cltInstalled: true,
            connectKitReady: true,
            codexHomeCustom: false,
            agentStatuses: [
                .claudeCode: .connected,
                .antigravity: .disabled,
                .trae: .outdated,
            ],
            agentEventStats: [
                DiagnosticsAgentEventStat(agent: .claudeCode, count: 4, secondsSinceLast: 12),
            ],
            recentLogData: Data("2026-12-30T09:10:00Z kind=stop agent=claudeCode conv=abc12345 unread=1 cue=done gate=ok\n".utf8),
            sensitiveLiterals: ["/Users/secret", "secret"]
        )

        let report = DiagnosticsReportBuilder.build(input)

        #expect(report.contains("app: 0.3.1 (build 6) | install=applications"))
        #expect(report.contains("model=custom"))
        #expect(!report.contains("my_private_avatar"))
        #expect(report.contains("endpoint=deepseek"))
        #expect(report.contains("claudeCode=connected"))
        #expect(report.contains("antigravity=disabled"))
        #expect(report.contains("trae=outdated"))
        #expect(report.contains("workBuddy=tool_missing"))
        #expect(report.contains("qoder=tool_missing"))
        #expect(report.contains("session_events: claudeCode:4(12s_ago)"))
        #expect(report.contains("recent_events (1):"))
        #expect(report.contains("conv=c1"))
        #expect(!report.contains("abc12345"))
        #expect(DiagnosticsReportBuilder.classifyVRMModel(relativePath: "deepseek_whale.vrm") == "deepseek_whale.vrm")
    }
}
