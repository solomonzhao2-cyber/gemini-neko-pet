import AppKit
import ApplicationServices

/// 可选 BongoCat 节拍敲键监听器（默认关闭，零开销）
/// WHY-NOT: 严格遵守隐私红线：
/// 1) 仅采集匿名时间戳节拍脉冲，绝不读取 NSEvent.characters / charactersIgnoringModifiers / keyCode；
/// 2) 开启前先用 AXIsProcessTrusted() 校验权限，未授权时返回 false 由上层温和提示，绝不死循环弹窗。
@MainActor
final class TypingPulseMonitor {
    private static let minPulseIntervalSeconds: TimeInterval = 0.10 // 最高 10Hz 节流

    private var monitorToken: Any?
    private var lastPulseAt: Date = .distantPast
    var onTypingPulse: (() -> Void)?

    var isRunning: Bool {
        monitorToken != nil
    }

    static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// 打开系统设置「隐私与安全性 -> 辅助功能」页面供用户手动授权
    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 尝试启动匿名节拍监听；若未授予辅助功能权限则拒绝启动并返回 false
    @discardableResult
    func startIfAuthorized() -> Bool {
        guard Self.isAccessibilityTrusted else {
            stop()
            return false
        }
        guard monitorToken == nil else { return true }

        monitorToken = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
            // 故意忽略 event 参数本身，绝不触碰按键字符或键码，仅发匿名节拍脉冲
            Task { @MainActor in
                self?.emitThrottledPulse()
            }
        }
        return monitorToken != nil
    }

    func stop() {
        if let token = monitorToken {
            NSEvent.removeMonitor(token)
            monitorToken = nil
        }
    }

    private func emitThrottledPulse() {
        let now = Date()
        guard now.timeIntervalSince(lastPulseAt) >= Self.minPulseIntervalSeconds else {
            return
        }
        lastPulseAt = now
        onTypingPulse?()
    }
}
