import Foundation
import ServiceManagement

/// 基于 macOS 原生 SMAppService.mainApp 的图形化开机自启状态
/// WHY-NOT: 严禁在运行时调用 `launchctl bootout` 关闭自启（会连带杀掉当前桌宠进程本身）；
/// 统一采用 SMAppService.mainApp.register()/unregister()，安全无自杀且符合 macOS 13+ 登录项规范。
enum LaunchAtLoginStatus: Equatable, Sendable {
    case enabled
    case requiresApproval
    case notRegistered
    case unavailableNotAppBundle
    case failed(String)

    var isEnabled: Bool {
        self == .enabled || self == .requiresApproval
    }

    var needsSystemApproval: Bool {
        self == .requiresApproval
    }

    var canToggle: Bool {
        self != .unavailableNotAppBundle
    }

    var subtitle: String {
        switch self {
        case .enabled:
            return "已开启（系统登录项生效，退出桌宠不会触发强制重启）"
        case .requiresApproval:
            return "已提交注册，请前往「系统设置 → 通用 → 登录项」允许 双子猫娘"
        case .notRegistered:
            return "未开启（默认关闭；需要时可一键加入 macOS 系统登录项）"
        case .unavailableNotAppBundle:
            return "当前非 .app Bundle 运行态，请打包并打开 GeminiNekoPet.app 后设置自启"
        case .failed(let message):
            return "操作失败：\(message)"
        }
    }
}

@MainActor
enum LaunchAtLoginManager {
    static var isRunningFromAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    static func currentStatus() -> LaunchAtLoginStatus {
        guard isRunningFromAppBundle else {
            return .unavailableNotAppBundle
        }
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notRegistered, .notFound:
            return .notRegistered
        @unknown default:
            return .notRegistered
        }
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> LaunchAtLoginStatus {
        guard isRunningFromAppBundle else {
            return .unavailableNotAppBundle
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return currentStatus()
        } catch {
            fputs("[LaunchAtLogin] SMAppService.mainApp \(enabled ? "register" : "unregister") 失败: \(error.localizedDescription)\n", stderr)
            return .failed(error.localizedDescription)
        }
    }

    static func openSystemLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
