import AppKit
import CoreGraphics
import Foundation
import NekoCore

/// 全屏应用自动隐藏兜底监视器（配合撤除 .fullScreenAuxiliary 的 0ms 原生全屏策略）：
/// - 2 秒低频巡检桌宠所在屏（按 petPanel.frame 几何匹配，不依赖隐藏态可能失效的 panel.screen）；
/// - 校验菜单栏层 + 连续 2 次命中防抖，规避最大化 IDE / 切 Space 过渡期误隐藏。
@MainActor
final class FullscreenMonitor {
    private static let pollIntervalSeconds: TimeInterval = 2.0

    private let petFrameProvider: () -> NSRect
    private let onFullscreenStateChanged: (Bool) -> Void

    private var enabled = false
    private var tracker = FullscreenDebounceTracker(requiredConsecutiveHits: 2)
    private var pollTimer: Timer?
    private var pendingEventCheck: DispatchWorkItem?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var appObservers: [NSObjectProtocol] = []

    init(
        petFrameProvider: @escaping () -> NSRect,
        onFullscreenStateChanged: @escaping (Bool) -> Void
    ) {
        self.petFrameProvider = petFrameProvider
        self.onFullscreenStateChanged = onFullscreenStateChanged
    }

    func setEnabled(_ newEnabled: Bool) {
        guard enabled != newEnabled else { return }
        enabled = newEnabled
        if enabled {
            tracker.reset()
            installObservers()
            startTimer()
            scheduleImmediateCheck(delay: 0.25)
        } else {
            stop()
            onFullscreenStateChanged(false)
        }
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        pendingEventCheck?.cancel()
        pendingEventCheck = nil
        removeObservers()
        tracker.reset()
    }

    private func startTimer() {
        pollTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: Self.pollIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.evaluateNow()
            }
        }
        timer.tolerance = 0.5
        pollTimer = timer
    }

    private func installObservers() {
        guard workspaceObservers.isEmpty && appObservers.isEmpty else { return }
        let wsCenter = NSWorkspace.shared.notificationCenter
        let wsNames: [NSNotification.Name] = [
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didActivateApplicationNotification
        ]
        for name in wsNames {
            let token = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.scheduleImmediateCheck(delay: 0.35)
                }
            }
            workspaceObservers.append(token)
        }

        let screenToken = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleImmediateCheck(delay: 0.35)
            }
        }
        appObservers.append(screenToken)
    }

    private func removeObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            wsCenter.removeObserver(token)
        }
        workspaceObservers.removeAll()
        for token in appObservers {
            NotificationCenter.default.removeObserver(token)
        }
        appObservers.removeAll()
    }

    private func scheduleImmediateCheck(delay: TimeInterval) {
        guard enabled else { return }
        pendingEventCheck?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.evaluateNow()
        }
        pendingEventCheck = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func evaluateNow() {
        guard enabled else { return }
        let screens = NSScreen.screens.map(\.frame)
        guard let targetScreen = FullscreenDetectionLogic.resolveTargetScreenFrame(
            petFrame: petFrameProvider(),
            screens: screens
        ) else {
            return
        }

        let samples = captureOnScreenWindows()
        let detected = FullscreenDetectionLogic.isScreenCoveredByFullscreen(
            screenFrame: targetScreen,
            windows: samples
        )
        let before = tracker.isFullscreenActive
        let after = tracker.ingest(detectedFullscreen: detected)
        if before != after {
            onFullscreenStateChanged(after)
        }
    }

    private func captureOnScreenWindows() -> [FullscreenWindowSample] {
        guard let rawList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let myPID = ProcessInfo.processInfo.processIdentifier
        let primaryHeight = NSScreen.screens.first?.frame.height ?? CGDisplayBounds(CGMainDisplayID()).height

        var samples: [FullscreenWindowSample] = []
        samples.reserveCapacity(rawList.count)
        var bundleIDCache: [pid_t: String] = [:]

        for info in rawList {
            guard let layer = info[kCGWindowLayer as String] as? Int else { continue }
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != myPID else { continue }
            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1.0
            guard alpha > 0.1 else { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict),
                  cgRect.width > 1.0, cgRect.height > 1.0 else {
                continue
            }
            let owner = (info[kCGWindowOwnerName as String] as? String) ?? ""
            let bundleID: String?
            if let cached = bundleIDCache[pid] {
                bundleID = cached.isEmpty ? nil : cached
            } else {
                let resolved = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
                bundleIDCache[pid] = resolved
                bundleID = resolved.isEmpty ? nil : resolved
            }
            let nsRect = ScreenCoordinateConverter.cgRectToNSRect(cgRect, primaryScreenHeight: primaryHeight)
            samples.append(FullscreenWindowSample(
                layer: layer,
                ownerName: owner,
                bundleIdentifier: bundleID,
                nsFrame: nsRect,
                isCapturable: (info[kCGWindowSharingState as String] as? Int ?? 1) != 0,
                isFrontmostApp: pid == frontmostPID
            ))
        }
        return samples
    }
}
