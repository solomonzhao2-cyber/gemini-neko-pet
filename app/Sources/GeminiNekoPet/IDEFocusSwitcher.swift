import AppKit
import NekoCore

/// 点击气泡或「最近提醒」一键切回来源 IDE / 终端（应用级激活）
/// WHY-NOT: 严禁调用 NSApp.activate() 或辅助功能强抢具体窗口焦点，亦严禁对运行中的应用做 `.contains(...)` 模糊子串匹配；
/// 统一优先按精确 `__CFBundleIdentifier` / 受控白名单别名解析，通过 `NSWorkspace.shared.openApplication(at:configuration:)` 温和切回。
@MainActor
enum IDEFocusSwitcher {
    /// 直达链接 -> 认它的应用。Codex 桌面版已并入 ChatGPT.app，标识沿用 com.openai.codex
    private static let linkOwners = ["claude": "com.anthropic.claudefordesktop", "codex": "com.openai.codex"]

    /// 将原始 Bundle ID 或 TERM_PROGRAM 标识翻译为可读应用名称，避免在 UI 裸露如 com.todesktop.*
    static func displayName(for rawIdentifier: String) -> String {
        let trimmed = rawIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "原应用" }

        let lower = trimmed.lowercased()
        if let mapped = IDEFocusIdentifierResolver.friendlyDisplayNames[lower] {
            return mapped
        }

        if IDEFocusIdentifierResolver.looksLikeBundleIdentifier(trimmed),
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: trimmed) {
            let localized = FileManager.default.displayName(atPath: appURL.path)
            if !localized.isEmpty {
                return localized.hasSuffix(".app") ? String(localized.dropLast(4)) : localized
            }
        }
        return IDEFocusIdentifierResolver.friendlyDisplayName(for: trimmed)
    }

    /// 判定事件来源应用是否正处于系统最前台（严格 fail-open：缺失或无法精确解析为 Bundle ID 时返回 false，绝不误静音）
    static func isSourceApplicationFrontmost(sourceApp: String?) -> Bool {
        guard let raw = sourceApp?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        guard let targetBundleID = IDEFocusIdentifierResolver.resolveBundleIdentifier(for: raw) else {
            return false
        }
        guard let frontBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else {
            return false
        }
        return frontBundleID.caseInsensitiveCompare(targetBundleID) == .orderedSame
    }

    /// 用户最近一次按键 / 点击 / 滚动的时间。只认真实硬件输入，AI 操控电脑产生的不算；仅取距今秒数，不读内容、无需授权
    static func lastUserInputDate() -> Date {
        let kinds: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]
        let idle = kinds.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
        return Date().addingTimeInterval(-idle)
    }

    /// 根据透传的 sourceApp（优先 `__CFBundleIdentifier`，其次受控 `TERM_PROGRAM` 别名）应用级切回对应 IDE/终端
    /// 给了 `conversationURL` 就让该应用直接打开那个对话，打不开则退回只切应用。返回是否成功解析并发起切回请求
    @discardableResult
    static func switchToApplication(sourceApp: String?, conversationURL: URL? = nil, report: (@MainActor (String) -> Void)? = nil) -> Bool {
        guard let raw = sourceApp?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        guard let appURL = resolveApplicationURL(for: raw) else {
            return false
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        confirmFrontmost(appURL: appURL, report: report)
        // 只把链接交给来源应用本身：同一对话若是在终端里跑的，仍切回终端
        if let conversationURL, let owner = conversationURL.scheme.flatMap({ linkOwners[$0] }),
           Bundle(url: appURL)?.bundleIdentifier == owner {
            NSWorkspace.shared.open([conversationURL], withApplicationAt: appURL, configuration: config) { _, error in
                guard let error else { return }
                fputs("[IDEFocusSwitcher] 打开对话失败，改为只切回应用: \(error.localizedDescription)\n", stderr)
                Task { @MainActor in switchToApplication(sourceApp: raw) }
            }
            return true
        }
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, error in
            if let error {
                fputs("[IDEFocusSwitcher] 切回来源应用失败 (\(raw)): \(error.localizedDescription)\n", stderr)
            }
        }
        return true
    }

    /// WHY-NOT: 不能发完请求就算完：桌宠是不抢焦点的后台小窗，系统有时不理会它的切换请求，窗口仍被别的软件盖着。
    /// 所以回头看一眼，没到最前就再提一次；这期间你自己又切去了别处，就不打扰
    private static func confirmFrontmost(appURL: URL, report: (@MainActor (String) -> Void)?) {
        guard let bundleID = Bundle(url: appURL)?.bundleIdentifier else { return }
        let workspace = NSWorkspace.shared
        let before = workspace.frontmostApplication?.processIdentifier
        let isFront = { workspace.frontmostApplication?.bundleIdentifier == bundleID }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            if isFront() { report?("ok"); return }
            guard workspace.frontmostApplication?.processIdentifier == before else { report?("user_moved"); return }
            let target = workspace.runningApplications.first { $0.bundleIdentifier == bundleID }
            target?.unhide()
            target?.activate(options: [.activateAllWindows])
            try? await Task.sleep(for: .milliseconds(600))
            report?(isFront() ? "ok_retry" : "failed")
        }
    }

    private static func resolveApplicationURL(for identifier: String) -> URL? {
        let workspace = NSWorkspace.shared
        let selfPID = ProcessInfo.processInfo.processIdentifier

        // 1) 优先精确 Bundle ID（__CFBundleIdentifier 或受控白名单别名解析出的 Bundle ID）
        if let targetBundleID = IDEFocusIdentifierResolver.resolveBundleIdentifier(for: identifier) {
            if let running = workspace.runningApplications.first(where: {
                $0.processIdentifier != selfPID
                    && $0.bundleIdentifier?.caseInsensitiveCompare(targetBundleID) == .orderedSame
            }), let url = running.bundleURL {
                return url
            }
            if let url = workspace.urlForApplication(withBundleIdentifier: targetBundleID) {
                return url
            }
            return nil
        }

        // 2) 未命中 Bundle ID/白名单时，仅允许与运行中应用本地化名称精确相等（绝不做 .contains 模糊匹配）
        if let exactNamed = workspace.runningApplications.first(where: {
            $0.processIdentifier != selfPID
                && $0.localizedName?.caseInsensitiveCompare(identifier) == .orderedSame
        }), let url = exactNamed.bundleURL {
            return url
        }

        return nil
    }
}
