import AppKit
import CoreGraphics
import NekoCore

/// 桌面窗口顶边坐姿追踪器
/// WHY-NOT:
/// 1) 必须监听 NSWorkspace.activeSpaceDidChangeNotification，切 Space 期间冻结吸附与掉落判定，避免误判目标窗口消失导致摔落；
/// 2) 坐标换算必须使用主屏高度（NSScreen.screens.first），严禁假设单屏或使用当前副屏高度；
/// 3) 目标窗口从 onScreen 列表消失时须用全量窗口列表二次确认，防瞬时重绘抖动误摔落。
@MainActor
final class WindowSittingTracker {
    struct WindowCandidate {
        let windowNumber: CGWindowID
        let ownerName: String
        let nsFrame: NSRect
    }

    enum AttachedPollResult {
        case frozen
        case attached(nsFrame: NSRect, ownerName: String)
        case detached
    }

    private(set) var attachedWindowNumber: CGWindowID?
    private(set) var attachedOwnerName: String?
    private var attachedRelativeCenterRatio: CGFloat = 0.5
    private var spaceFreezeUntil: Date = .distantPast
    private var missingConsecutiveChecks: Int = 0
    private var spaceObserver: NSObjectProtocol?

    init() {
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                // 切 Space 过渡期内冻结 0.95s，绝不触发误摔落
                self?.spaceFreezeUntil = Date().addingTimeInterval(0.95)
                self?.missingConsecutiveChecks = 0
            }
        }
    }

    func stop() {
        if let token = spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
            spaceObserver = nil
        }
        detach()
    }

    var isAttached: Bool {
        attachedWindowNumber != nil
    }

    func detach() {
        attachedWindowNumber = nil
        attachedOwnerName = nil
        missingConsecutiveChecks = 0
    }

    /// 松手时查找脚底附近可坐的可见窗口顶边（按 Z 序排除被更靠前窗口遮挡的顶边）
    func findSnapCandidate(for petFrame: NSRect, sitEmbedOffset: CGFloat = 16.0) -> (candidate: WindowCandidate, targetOriginY: CGFloat)? {
        guard Date() >= spaceFreezeUntil else { return nil }
        let snapshot = queryOrderedScreenWindows()
        var frontOccluders: [CGRect] = []

        for entry in snapshot {
            if let win = entry.snappable {
                let visibleFrame = visibleFrameForWindow(win.nsFrame)
                // WHY-NOT: 占满屏幕的窗口顶上没地方坐，松手吸附会把她压到窗口中间悬空坐着；此时应当直接掉下去
                let hasHeadroom = visibleFrame.map {
                    ScreenCoordinateConverter.hasSitHeadroom(
                        above: win.nsFrame, petHeight: petFrame.height, visibleFrame: $0, sitEmbedOffset: sitEmbedOffset
                    )
                } ?? true
                if hasHeadroom, let targetY = ScreenCoordinateConverter.snapTopEdgeOriginY(
                    petFrame: petFrame,
                    windowNSFrame: win.nsFrame,
                    visibleFrame: visibleFrame,
                    verticalTolerance: 34.0,
                    sitEmbedOffset: sitEmbedOffset
                ), WindowTopEdgeVisibility.isTopEdgePointVisible(
                    x: petFrame.midX,
                    windowFrame: win.nsFrame,
                    occludedBy: frontOccluders,
                    halfMargin: 16.0
                ) {
                    return (win, targetY)
                }
            }
            frontOccluders.append(entry.nsFrame)
        }
        return nil
    }

    /// 获取当前屏幕全部“顶边真正可见（未被更靠前窗口遮挡）”的应用窗口平台；
    /// 优先返回上方留有净空的窗口；若 allowTopEdgeFallback=true 且无净空窗口时，自动兜底返回未被遮挡的贴顶窗口
    func visibleWindowPlatforms(
        petHeight: CGFloat,
        petWidth: CGFloat = 140.0,
        sitEmbedOffset: CGFloat = 16.0,
        allowTopEdgeFallback: Bool = false
    ) -> [PetWindowPlatform] {
        guard Date() >= spaceFreezeUntil else { return [] }
        let snapshot = queryOrderedScreenWindows()
        let minVisibleSpan = max(64.0, petWidth * 0.55)
        var frontOccluders: [CGRect] = []
        var preferred: [PetWindowPlatform] = []
        var fallback: [PetWindowPlatform] = []

        for entry in snapshot {
            defer { frontOccluders.append(entry.nsFrame) }
            guard let win = entry.snappable else { continue }
            // 核心 Z 序遮挡裁剪：前面任何窗口（含贴顶/全屏大窗）盖住该窗口顶边，绝不允许坐到后面看不见的平台上
            guard let visibleSpan = WindowTopEdgeVisibility.bestVisibleSpan(
                of: win.nsFrame,
                occludedBy: frontOccluders,
                minWidth: minVisibleSpan
            ) else {
                continue
            }

            let originY: CGFloat
            var hasHeadroom = true
            if let visible = visibleFrameForWindow(win.nsFrame) {
                hasHeadroom = ScreenCoordinateConverter.hasSitHeadroom(
                    above: win.nsFrame, petHeight: petHeight, visibleFrame: visible, sitEmbedOffset: sitEmbedOffset
                )
                originY = ScreenCoordinateConverter.sittingOriginY(
                    for: win.nsFrame,
                    petHeight: petHeight,
                    visibleFrame: visible,
                    sitEmbedOffset: sitEmbedOffset
                )
            } else {
                originY = win.nsFrame.maxY - sitEmbedOffset
            }
            let platform = PetWindowPlatform(
                windowNumber: win.windowNumber,
                ownerName: win.ownerName,
                nsFrame: win.nsFrame,
                sitOriginY: originY,
                visibleMinX: visibleSpan.lowerBound,
                visibleMaxX: visibleSpan.upperBound
            )
            if hasHeadroom {
                preferred.append(platform)
            } else {
                fallback.append(platform)
            }
        }
        if !preferred.isEmpty {
            return preferred
        }
        return allowTopEdgeFallback ? fallback : []
    }

    /// 通过纯值平台直接绑定到指定窗口
    func attach(toPlatform platform: PetWindowPlatform, petMidX: CGFloat) {
        let candidate = WindowCandidate(
            windowNumber: platform.windowNumber,
            ownerName: platform.ownerName,
            nsFrame: platform.nsFrame
        )
        attach(to: candidate, petMidX: petMidX)
    }

    /// 绑定到指定窗口，记录猫娘相对窗口宽度的水平落点比例
    func attach(to candidate: WindowCandidate, petMidX: CGFloat) {
        attachedWindowNumber = candidate.windowNumber
        attachedOwnerName = candidate.ownerName
        missingConsecutiveChecks = 0
        let width = max(1.0, candidate.nsFrame.width)
        let ratio = (petMidX - candidate.nsFrame.minX) / width
        attachedRelativeCenterRatio = max(0.12, min(0.88, ratio))
    }

    /// 按绑定比例计算桌宠应保持的脚底 origin（贴顶最大化窗口自动下压至可见区顶沿内防裁头）
    func targetPetOrigin(for windowNSFrame: NSRect, petSize: NSSize, sitEmbedOffset: CGFloat = 16.0) -> NSPoint {
        let targetMidX = windowNSFrame.minX + windowNSFrame.width * attachedRelativeCenterRatio
        let clampedX = max(
            windowNSFrame.minX + 8.0,
            min(targetMidX - petSize.width * 0.5, windowNSFrame.maxX - petSize.width - 8.0)
        )
        let originY: CGFloat
        if let visible = visibleFrameForWindow(windowNSFrame) {
            originY = ScreenCoordinateConverter.sittingOriginY(
                for: windowNSFrame,
                petHeight: petSize.height,
                visibleFrame: visible,
                sitEmbedOffset: sitEmbedOffset
            )
        } else {
            originY = windowNSFrame.maxY - sitEmbedOffset
        }
        return NSPoint(x: clampedX, y: originY)
    }

    /// 按目标窗口几何交集匹配所在屏的 visibleFrame（避免依赖 NSScreen.main）
    func visibleFrameForWindow(_ windowNSFrame: NSRect) -> NSRect? {
        if let best = NSScreen.screens.max(by: { lhs, rhs in
            let a = lhs.frame.intersection(windowNSFrame)
            let b = rhs.frame.intersection(windowNSFrame)
            let areaA = a.isNull ? 0 : a.width * a.height
            let areaB = b.isNull ? 0 : b.width * b.height
            return areaA < areaB
        }), !best.frame.intersection(windowNSFrame).isNull {
            return best.visibleFrame
        }
        return (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
    }

    /// 巡检已吸附窗口最新位置（切 Space 冻结 + 前方窗口遮挡检测 + 全量列表二次确认防抖）
    func pollAttachedWindow() -> AttachedPollResult {
        guard let targetId = attachedWindowNumber else {
            return .detached
        }
        if Date() < spaceFreezeUntil {
            return .frozen
        }

        let ordered = queryOrderedScreenWindows()
        var frontOccluders: [CGRect] = []
        var foundWin: WindowCandidate?
        for entry in ordered {
            if let win = entry.snappable, win.windowNumber == targetId {
                foundWin = win
                break
            }
            frontOccluders.append(entry.nsFrame)
        }

        if let found = foundWin {
            let sitMidX = found.nsFrame.minX + found.nsFrame.width * attachedRelativeCenterRatio
            let stillVisible = WindowTopEdgeVisibility.isTopEdgePointVisible(
                x: sitMidX,
                windowFrame: found.nsFrame,
                occludedBy: frontOccluders,
                halfMargin: 12.0
            )
            if stillVisible {
                missingConsecutiveChecks = 0
                return .attached(nsFrame: found.nsFrame, ownerName: found.ownerName)
            }
            // 所坐窗沿已被更靠前窗口遮挡：连续 3 帧确认后自然脱离，绝不悬空坐在被盖住的平台上
            missingConsecutiveChecks += 1
            if missingConsecutiveChecks < 3 {
                return .frozen
            }
            detach()
            return .detached
        }

        // 二次全量确认：确认窗口是真的关闭/最小化/不在屏幕，还是瞬时切换抖动
        let stillExistsInAllList = windowExistsInAllList(windowNumber: targetId)
        missingConsecutiveChecks += 1
        let requiredMisses = stillExistsInAllList ? 3 : 2
        if missingConsecutiveChecks < requiredMisses {
            return .frozen
        }

        detach()
        return .detached
    }

    private struct OrderedScreenWindow {
        let nsFrame: NSRect
        /// 非空表示可作为坐姿平台；nil 表示仅作为遮挡物（如全屏应用或较小的浮窗）
        let snappable: WindowCandidate?
    }

    private var primaryScreenHeight: CGFloat {
        // AppKit 中 NSScreen.screens.first 恒为主显示器（菜单栏所在屏，CG 原点参考基准）
        if let primary = NSScreen.screens.first {
            return primary.frame.height
        }
        return CGDisplayBounds(CGMainDisplayID()).height
    }

    private func queryOrderedScreenWindows() -> [OrderedScreenWindow] {
        guard let rawList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let myPID = ProcessInfo.processInfo.processIdentifier
        let primaryH = primaryScreenHeight
        let screenFrames = NSScreen.screens.map(\.frame)
        var results: [OrderedScreenWindow] = []

        for info in rawList {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != myPID else { continue }
            guard let num = info[kCGWindowNumber as String] as? CGWindowID else { continue }
            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1.0
            guard alpha > 0.1 else { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            guard cgRect.width >= 120, cgRect.height >= 80 else { continue }

            let owner = (info[kCGWindowOwnerName as String] as? String) ?? "App"
            let ignoredOwners: Set<String> = [
                "Dock", "Window Server", "Control Center", "Notification Center", "SystemUIServer",
                "程序坞", "控制中心", "通知中心", "墙纸", "聚焦",
                // 输入法透明候选/占位窗口（layer=0, alpha=1.0 但肉眼不可见，绝不可作为平台或遮挡物）
                "微信输入法", "WeType", "搜狗输入法", "SogouInput", "百度输入法", "BaiduInput",
                "鼠须管", "Squirrel", "Rime", "简体拼音", "SCIM", "TextInputMenuAgent", "TextInputSwitcher"
            ]
            if ignoredOwners.contains(owner) {
                continue
            }

            let nsRect = ScreenCoordinateConverter.cgRectToNSRect(cgRect, primaryScreenHeight: primaryH)
            // 排除位于其他 Space 或完全在当前屏幕外的离屏窗口（例如 x = -1399）
            let intersectsVisibleScreen = screenFrames.contains { s in
                let inter = s.intersection(nsRect)
                return !inter.isNull && inter.width >= 80 && inter.height >= 60
            }
            if !intersectsVisibleScreen {
                continue
            }
            // 全屏窗口虽不能坐，但必须保留为遮挡物以屏蔽其背后的所有窗口！
            let isFullscreenApp = screenFrames.contains { s in
                ScreenCoordinateConverter.isFullscreenCoveringWindow(nsRect, onScreenFrame: s)
            }
            let canSnap = !isFullscreenApp && cgRect.width >= 260 && cgRect.height >= 160
            let candidate = canSnap ? WindowCandidate(windowNumber: num, ownerName: owner, nsFrame: nsRect) : nil
            results.append(OrderedScreenWindow(nsFrame: nsRect, snappable: candidate))
        }
        return results
    }

    private func windowExistsInAllList(windowNumber: CGWindowID) -> Bool {
        guard let rawList = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        for info in rawList {
            if let num = info[kCGWindowNumber as String] as? CGWindowID, num == windowNumber {
                return true
            }
        }
        return false
    }
}
