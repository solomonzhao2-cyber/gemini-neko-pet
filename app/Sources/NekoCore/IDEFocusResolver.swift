import Foundation

/// 来源应用（`__CFBundleIdentifier` / `TERM_PROGRAM`）精确解析器
/// WHY-NOT: 严禁对运行中的应用做 `.contains(...)` 模糊子串匹配，防止类似 `code`/`term` 的短标识切错无关窗口；
/// 仅放行显式 Bundle ID 与受控白名单别名，确保点击气泡/历史提醒切回原 IDE 的确定性。
public enum IDEFocusIdentifierResolver {
    /// 已知终端与 AI IDE 环境变量别名 -> 精确 Bundle ID 映射
    public static let knownAliasBundleIDs: [String: String] = [
        "antigravity": "com.google.antigravity",
        "apple_terminal": "com.apple.Terminal",
        "iterm.app": "com.googlecode.iterm2",
        "iterm2": "com.googlecode.iterm2",
        "vscode": "com.microsoft.VSCode",
        "cursor": "com.todesktop.230313mzl4w4u92",
        "windsurf": "com.exafunction.windsurf",
        "claude": "com.anthropic.claudefordesktop",
        "claudedesktop": "com.anthropic.claudefordesktop",
        "warpterminal": "dev.warp.Warp-Stable",
        "warp": "dev.warp.Warp-Stable",
        "ghostty": "com.mitchellh.ghostty",
        "wezterm": "com.github.wez.wezterm",
        "alacritty": "org.alacritty",
        "zed": "dev.zed.Zed",
        "xcode": "com.apple.dt.Xcode"
    ]

    /// 可读中文/品牌展示名（避免在气泡或历史提醒中裸露原始 Bundle ID）
    public static let friendlyDisplayNames: [String: String] = [
        "com.google.antigravity": "Antigravity",
        "com.google.antigravity-ide": "Antigravity",
        "antigravity": "Antigravity",
        "cn.trae.app": "Trae",
        "com.trae.app": "Trae",
        "com.tencent.codebuddy": "CodeBuddy",
        "com.tencent.codebuddycn": "CodeBuddy",
        "com.qoder.app": "Qoder",
        "com.qodercn.app": "Qoder",
        "com.microsoft.vscode": "VS Code",
        "vscode": "VS Code",
        "com.todesktop.230313mzl4w4u92": "Cursor",
        "cursor": "Cursor",
        "com.exafunction.windsurf": "Windsurf",
        "windsurf": "Windsurf",
        "com.anthropic.claudefordesktop": "Claude",
        "claude": "Claude",
        "claudedesktop": "Claude",
        "com.apple.terminal": "终端",
        "apple_terminal": "终端",
        "com.googlecode.iterm2": "iTerm2",
        "iterm.app": "iTerm2",
        "iterm2": "iTerm2",
        "dev.warp.warp-stable": "Warp",
        "warpterminal": "Warp",
        "warp": "Warp",
        "com.mitchellh.ghostty": "Ghostty",
        "ghostty": "Ghostty",
        "com.github.wez.wezterm": "WezTerm",
        "wezterm": "WezTerm",
        "org.alacritty": "Alacritty",
        "alacritty": "Alacritty",
        "dev.zed.zed": "Zed",
        "zed": "Zed",
        "com.apple.dt.xcode": "Xcode",
        "xcode": "Xcode"
    ]

    /// 判断字符串是否符合 macOS Bundle Identifier 基本结构（如 `com.google.antigravity`）
    public static func looksLikeBundleIdentifier(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" "), !trimmed.contains("/") else {
            return false
        }
        let segments = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count >= 2 else { return false }
        // 排除类似 "iTerm.app" 的包名；"cn.trae.app" 这样三段的是正经标识
        if segments.count == 2, segments[1].lowercased() == "app" {
            return false
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return segments.allSatisfy { segment in
            !segment.isEmpty && segment.unicodeScalars.allSatisfy { allowed.contains($0) }
        }
    }

    /// 优先解析精确 `__CFBundleIdentifier`，其次匹配受控别名白名单；拒绝模糊匹配
    public static func resolveBundleIdentifier(for rawIdentifier: String) -> String? {
        let trimmed = rawIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()

        // 1) 优先精确 Bundle ID（如 __CFBundleIdentifier 直接透传的 com.google.antigravity）
        if looksLikeBundleIdentifier(trimmed) {
            return trimmed
        }

        // 2) 受控白名单别名精确映射
        if let mapped = knownAliasBundleIDs[lower] {
            return mapped
        }

        return nil
    }

    /// 翻译为友好展示名；未知 Bundle ID 回退末段名称
    public static func friendlyDisplayName(for rawIdentifier: String) -> String {
        let trimmed = rawIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "原应用" }
        let lower = trimmed.lowercased()
        if let mapped = friendlyDisplayNames[lower] {
            return mapped
        }
        if looksLikeBundleIdentifier(trimmed), let last = trimmed.split(separator: ".").last {
            return String(last)
        }
        return trimmed
    }
}
