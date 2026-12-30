import AppKit
import Darwin
import Foundation
import NekoCore
import NekoIPC

/// 诊断摘要主线程快照（全部纯值类型 Sendable，传给后台线程采集文件与工具状态）
struct DiagnosticsAppSnapshot: Sendable {
    let appVersion: String
    let appBuild: String
    let bundlePath: String
    let screenCount: Int

    let characterId: String
    let renderMode: String
    let displayMode: String
    let roomScene: String
    let roomWindowSize: String
    let vrmQuality: String
    let selectedVRMModel: String?
    let isVRMFailedFallback: Bool
    let lastVRMFallbackReason: String?

    let soundMode: String
    let voiceEnabled: Bool
    let offlineFallbackEnabled: Bool
    let muteWhenSourceAppActive: Bool
    let autoHideInFullscreen: Bool
    let interactionLocked: Bool
    let roomReadingDodgeEnabled: Bool
    let isHiddenByUser: Bool
    let isHiddenByFullscreen: Bool
    let approvalReminderEnabled: Bool
    let replyDigestEnabled: Bool
    let sedentaryReminderEnabled: Bool
    let quickChatEnabled: Bool
    let quickChatBaseURL: String
    let launchAtLoginStatus: String
    let hotKeyStatus: String

    let ipcServerRunning: Bool
    let ipcStartError: String?
    let socketPath: String
    let appSupportDirectory: URL
    let vrmRootDirectory: URL
    let bundledVRMRootDirectory: URL?
    let agentEventStats: [DiagnosticsAgentEventStat]
}

/// 脱敏诊断信息采集器（壳层负责系统信息、文件尾读与工具探针，不读密钥与聊天记录）
enum DiagnosticsCollector {
    static let releasesPageURL = URL(string: "https://github.com/solomonzhao2-cyber/gemini-neko-pet/releases")!

    /// 供「关于」页展示的版本文本（仅显示清爽版本号，内部 Build 号留在诊断摘要里；开发运行无 Info.plist 时显示「开发构建」）
    static var currentVersionDisplay: String {
        if let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           !short.isEmpty {
            return "v\(short)"
        }
        return "开发构建"
    }

    static var currentShortVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "dev"
    }

    static var currentBuildNumber: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "-"
    }

    static func launchAtLoginLabel(_ status: LaunchAtLoginStatus) -> String {
        switch status {
        case .enabled: return "enabled"
        case .requiresApproval: return "requires_approval"
        case .notRegistered: return "not_registered"
        case .unavailableNotAppBundle: return "unavailable_non_bundle"
        case .failed: return "failed"
        }
    }

    static func hotKeyLabel(_ status: HotKeyRegistrationStatus) -> String {
        switch status {
        case .disabled: return "disabled"
        case .registered: return "registered"
        case .conflict: return "conflict"
        }
    }

    /// 后台执行磁盘与轻探针采集，拼装完整脱敏诊断摘要
    static func collectReport(from snapshot: DiagnosticsAppSnapshot) -> String {
        let homeURL = FileManager.default.homeDirectoryForCurrentUser
        let homePath = homeURL.path
        let connectKitDir = snapshot.appSupportDirectory.appendingPathComponent("connect", isDirectory: true)
        let connector = AgentConnector(home: homeURL, kit: connectKitDir)

        var agentStatuses: [AgentKind: AgentConnector.Status] = [:]
        for agent in DiagnosticsReportBuilder.agentOrder {
            agentStatuses[agent] = connector.status(of: agent)
        }

        let connectKitReady = FileManager.default.isExecutableFile(
            atPath: connectKitDir.appendingPathComponent("plugin/hooks/dispatch.sh").path
        )
        let cltInstalled = checkCommandLineToolsInstalled()
        let codexHomeRaw = ProcessInfo.processInfo.environment["CODEX_HOME"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let codexHomeCustom = !codexHomeRaw.isEmpty

        let vrmCatalog = VRMModelCatalog(
            rootURL: snapshot.vrmRootDirectory,
            bundledRootURL: snapshot.bundledVRMRootDirectory
        )
        let models = vrmCatalog.scanModels()
        let animations = vrmCatalog.scanAnimations()
        let modelBasenames = Set(models.map { URL(fileURLWithPath: $0.relativePath).lastPathComponent })
        let bundledModelsReady = DiagnosticsReportBuilder.builtInVRMFilenames.isSubset(of: modelBasenames)

        let offlineFlagURL = snapshot.appSupportDirectory.appendingPathComponent("offline_fallback_enabled")
        let offlineFlagValue: String = {
            guard let text = try? String(contentsOf: offlineFlagURL, encoding: .utf8) else { return "missing" }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return (trimmed == "1" || trimmed == "0") ? trimmed : "other"
        }()

        let ipcStatus: DiagnosticsIPCStatus = {
            if snapshot.ipcStartError != nil { return .startFailed }
            guard snapshot.ipcServerRunning else { return .notStarted }
            return isUnixSocketFile(atPath: snapshot.socketPath) ? .running : .socketMissing
        }()

        let currentLogURL = snapshot.appSupportDirectory.appendingPathComponent("events.log")
        let rotatedLogURL = snapshot.appSupportDirectory.appendingPathComponent("events.log.old")
        let recentLogData = DiagnosticsReportBuilder.readRecentAuditLogBytes(
            currentLogURL: currentLogURL,
            rotatedLogURL: rotatedLogURL,
            maxBytesPerFile: 32_768,
            desiredLines: 30
        )

        var sensitiveLiterals: [String] = [homePath, NSUserName(), NSFullUserName()]
        if let hostName = Host.current().localizedName, !hostName.isEmpty {
            sensitiveLiterals.append(hostName)
        }

        let input = DiagnosticsInput(
            generatedAt: Date(),
            appVersion: snapshot.appVersion,
            appBuild: snapshot.appBuild,
            cpuArch: currentCPUArch,
            isRosettaTranslated: checkRosettaTranslated(),
            hardwareModel: readHardwareModel(),
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            installLocation: DiagnosticsInstallLocation.classify(
                bundlePath: snapshot.bundlePath,
                homeDirectoryPath: homePath
            ),
            screenCount: snapshot.screenCount,
            characterId: snapshot.characterId,
            renderMode: snapshot.renderMode,
            displayMode: snapshot.displayMode,
            roomScene: snapshot.roomScene,
            roomWindowSize: snapshot.roomWindowSize,
            vrmQuality: snapshot.vrmQuality,
            vrmModelClass: DiagnosticsReportBuilder.classifyVRMModel(relativePath: snapshot.selectedVRMModel),
            vrmFallbackKind: DiagnosticsVRMFallbackKind.classify(
                isFallback: snapshot.isVRMFailedFallback,
                rawReason: snapshot.lastVRMFallbackReason
            ),
            vrmModelsCount: models.count,
            vrmAnimationsCount: animations.count,
            bundledModelsReady: bundledModelsReady,
            soundMode: snapshot.soundMode,
            voiceEnabled: snapshot.voiceEnabled,
            offlineFallbackEnabled: snapshot.offlineFallbackEnabled,
            offlineFallbackFlagValue: offlineFlagValue,
            muteWhenSourceAppActive: snapshot.muteWhenSourceAppActive,
            autoHideInFullscreen: snapshot.autoHideInFullscreen,
            interactionLocked: snapshot.interactionLocked,
            roomReadingDodgeEnabled: snapshot.roomReadingDodgeEnabled,
            isHiddenByUser: snapshot.isHiddenByUser,
            isHiddenByFullscreen: snapshot.isHiddenByFullscreen,
            approvalReminderEnabled: snapshot.approvalReminderEnabled,
            replyDigestEnabled: snapshot.replyDigestEnabled,
            sedentaryReminderEnabled: snapshot.sedentaryReminderEnabled,
            quickChatEnabled: snapshot.quickChatEnabled,
            quickChatEndpointKind: DiagnosticsEndpointKind.classify(baseURL: snapshot.quickChatBaseURL),
            launchAtLoginStatus: snapshot.launchAtLoginStatus,
            hotKeyStatus: snapshot.hotKeyStatus,
            ipcStatus: ipcStatus,
            ipcErrorKind: DiagnosticsIPCErrorKind.classify(rawError: snapshot.ipcStartError),
            cltInstalled: cltInstalled,
            connectKitReady: connectKitReady,
            codexHomeCustom: codexHomeCustom,
            agentStatuses: agentStatuses,
            agentEventStats: snapshot.agentEventStats,
            recentLogData: recentLogData,
            sensitiveLiterals: sensitiveLiterals
        )

        return DiagnosticsReportBuilder.build(input)
    }

    private static var currentCPUArch: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }

    private static func checkRosettaTranslated() -> Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let rc = sysctlbyname("sysctl.proc_translated", &value, &size, nil, 0)
        return rc == 0 && value == 1
    }

    private static func readHardwareModel() -> String {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 1, size <= 128 else {
            return "unknown"
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else {
            return "unknown"
        }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let model = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return model.isEmpty ? "unknown" : model
    }

    private static func isUnixSocketFile(atPath path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFSOCK
    }

    private static func checkCommandLineToolsInstalled() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["-p"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }
}
