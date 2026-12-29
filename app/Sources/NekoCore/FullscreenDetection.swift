import CoreGraphics
import Foundation

/// 用于全屏判定的纯数据窗口样本（与 CoreGraphics 解耦，便于无头单测）
public struct FullscreenWindowSample: Sendable, Equatable {
    public let layer: Int
    public let ownerName: String
    public let bundleIdentifier: String?
    public let nsFrame: CGRect
    /// 窗口允许被录屏、共享拍到；共享软件自己画的边框通常设成不可拍
    public let isCapturable: Bool
    /// 窗口属于当前正在用的软件
    public let isFrontmostApp: Bool

    public init(
        layer: Int,
        ownerName: String,
        bundleIdentifier: String? = nil,
        nsFrame: CGRect,
        isCapturable: Bool = true,
        isFrontmostApp: Bool = true
    ) {
        self.layer = layer
        self.ownerName = ownerName
        self.bundleIdentifier = bundleIdentifier
        self.nsFrame = nsFrame
        self.isCapturable = isCapturable
        self.isFrontmostApp = isFrontmostApp
    }
}

/// 桌面全屏 / 无边框伪全屏纯逻辑判定器
/// WHY-NOT: 严禁使用 `petPanel.screen` 查找桌宠所在屏（隐藏态 `orderOut` 后 `panel.screen` 可能为空或陈旧），
/// 必须按 `petPanel.frame` 与所有屏幕的几何交集匹配所在屏，并结合菜单栏层判定防止最大化 IDE 误触发隐藏。
public enum FullscreenDetectionLogic {
    /// macOS 主菜单栏层级（CGWindowLevelForKey(.mainMenuWindow) == 24）
    public static let mainMenuWindowLayer: Int = 24

    // WHY-NOT: 非英文 macOS（如中文）下 kCGWindowOwnerName 会返回本地化名称（如 Dock -> "程序坞"），
    // 必须优先按语言无关的 bundleIdentifier（小写比较）过滤系统壳进程，防止 layer=20 整屏 Dock 永久触发全屏隐藏。
    private static let ignoredBundleIdentifiers: Set<String> = [
        "com.apple.dock",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.systemuiserver",
        "com.apple.wallpaper.agent",
        "com.apple.windowmanager",
        "com.apple.spotlight",
        "com.apple.loginwindow",
        "com.apple.screensaver.engine"
    ]

    private static let ignoredOwners: Set<String> = [
        "Window Server",
        "Dock",
        "程序坞",
        "Control Center",
        "控制中心",
        "Notification Center",
        "通知中心",
        "SystemUIServer",
        "Wallpaper",
        "墙纸",
        "WindowManager",
        "Spotlight",
        "聚焦"
    ]

    // WHY-NOT: 共享桌面时，通话软件会盖一层整屏透明边框，当成全屏会把桌宠反复藏起来，对方就看不到了。
    // 按前缀匹配，辅助进程（如 us.zoom.CptHost）也算；通话时用户要给对方看桌宠，所以这些软件一律不触发隐藏。
    private static let callAppBundlePrefixes: [String] = [
        "net.whatsapp.", "us.zoom.", "com.tencent.xinwechat", "com.tencent.meeting", "com.tencent.qq",
        "com.tencent.weworkmac", "com.apple.facetime", "com.microsoft.teams", "com.alibaba.dingtalk",
        "com.electron.lark", "com.bytedance.lark", "com.bytedance.feishu", "com.hnc.discord",
        "com.tinyspeck.slackmacgap", "com.skype.", "com.cisco.webex", "com.webex."
    ]

    /// 按桌宠矩形匹配其所在的目标显示器（优先最大交集面积，无交集时取中心点最近屏）
    public static func resolveTargetScreenFrame(petFrame: CGRect, screens: [CGRect]) -> CGRect? {
        guard !screens.isEmpty else { return nil }
        if screens.count == 1 { return screens[0] }

        var bestScreen: CGRect?
        var bestArea: CGFloat = 0
        for screen in screens {
            let intersection = screen.intersection(petFrame)
            if !intersection.isNull && !intersection.isEmpty {
                let area = intersection.width * intersection.height
                if area > bestArea {
                    bestArea = area
                    bestScreen = screen
                }
            }
        }
        if let bestScreen {
            return bestScreen
        }

        let petCenter = CGPoint(x: petFrame.midX, y: petFrame.midY)
        return screens.min { lhs, rhs in
            let dL = hypot(lhs.midX - petCenter.x, lhs.midY - petCenter.y)
            let dR = hypot(rhs.midX - petCenter.x, rhs.midY - petCenter.y)
            return dL < dR
        }
    }

    /// 判定目标屏幕是否处于全屏或无边框伪全屏覆盖状态
    public static func isScreenCoveredByFullscreen(
        screenFrame: CGRect,
        windows: [FullscreenWindowSample]
    ) -> Bool {
        let screenArea = screenFrame.width * screenFrame.height
        guard screenArea > 1.0 else { return false }

        // 1. 校验目标屏顶部是否存在可见系统菜单栏（含刘海屏高度容差）
        let hasVisibleMenuBar = windows.contains { win in
            guard win.layer == mainMenuWindowLayer else { return false }
            let inter = screenFrame.intersection(win.nsFrame)
            guard !inter.isNull && !inter.isEmpty else { return false }
            let coversWidth = inter.width >= screenFrame.width * 0.5
            let touchesTop = win.nsFrame.maxY >= screenFrame.maxY - 6.0
            let isMenuBarHeight = win.nsFrame.height >= 16.0 && win.nsFrame.height <= 64.0
            return coversWidth && touchesTop && isMenuBarHeight
        }

        // 2. 扫描覆盖整屏的第三方全屏窗口
        for win in windows {
            if isIgnoredSystemWindow(win) { continue }
            // 排除桌面壁纸/底层负层级窗口与超高系统锁屏遮罩
            guard win.layer >= 0 && win.layer <= 1000 else { continue }
            guard coversEntireScreen(win.nsFrame, screenFrame: screenFrame, screenArea: screenArea) else {
                continue
            }

            // 情形 A：高层级无边框全屏（如某些全屏游戏/视频覆盖层，layer > 0 且非菜单栏自身）
            // 共享、录屏工具的透明边框也在高层级：拍不到的、或不是正在用的软件的，都不算全屏
            if win.layer > 0 && win.layer != mainMenuWindowLayer && win.isCapturable && win.isFrontmostApp {
                return true
            }

            // 情形 B：标准层全屏或无边框伪全屏（必须无可见菜单栏，防止最大化非全屏 IDE/浏览器误判）
            if win.layer == 0 && !hasVisibleMenuBar {
                return true
            }
        }

        return false
    }

    private static func isIgnoredSystemWindow(_ win: FullscreenWindowSample) -> Bool {
        if let bundleID = win.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !bundleID.isEmpty,
           ignoredBundleIdentifiers.contains(bundleID)
               || callAppBundlePrefixes.contains(where: { bundleID.hasPrefix($0) }) {
            return true
        }
        return ignoredOwners.contains(win.ownerName)
    }

    private static func coversEntireScreen(
        _ winFrame: CGRect,
        screenFrame: CGRect,
        screenArea: CGFloat
    ) -> Bool {
        guard winFrame.width >= screenFrame.width - 2.0,
              winFrame.height >= screenFrame.height - 2.0 else {
            return false
        }
        let inter = screenFrame.intersection(winFrame)
        guard !inter.isNull && !inter.isEmpty else { return false }
        let ratio = (inter.width * inter.height) / screenArea
        return ratio >= 0.98
    }
}

/// 全屏检测防抖状态机：要求连续命中 `requiredConsecutiveHits` 次（默认 2 次）才进入隐藏，避免瞬时切窗抖动
public struct FullscreenDebounceTracker: Sendable, Equatable {
    public let requiredConsecutiveHits: Int
    public private(set) var consecutiveHits: Int = 0
    public private(set) var isFullscreenActive: Bool = false

    public init(requiredConsecutiveHits: Int = 2) {
        self.requiredConsecutiveHits = max(1, requiredConsecutiveHits)
    }

    /// 喂入一次采样结果，返回防抖后的稳定全屏状态
    @discardableResult
    public mutating func ingest(detectedFullscreen: Bool) -> Bool {
        if detectedFullscreen {
            consecutiveHits += 1
            if consecutiveHits >= requiredConsecutiveHits {
                isFullscreenActive = true
            }
        } else {
            consecutiveHits = 0
            isFullscreenActive = false
        }
        return isFullscreenActive
    }

    public mutating func reset() {
        consecutiveHits = 0
        isFullscreenActive = false
    }
}
