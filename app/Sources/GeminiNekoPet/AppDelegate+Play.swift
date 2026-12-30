import AppKit
import NekoCore

/// 3D 灯光氛围与系统明暗跟随动作响应
extension AppDelegate {
    /// 监听 macOS 系统深浅外观切换（不读取已锁 .darkAqua 的浮窗，直接观察 NSApp.effectiveAppearance）
    func setupAppearanceObserver() {
        appearanceObservation?.invalidate()
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in
                let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                self?.windowController?.setSystemAppearance(isDark: isDark)
            }
        }
    }

    func handleCommitVRMStudio(_ studio: VRMStudioConfig) {
        settingsWindowController?.syncLiveStudioDraft(studio)
        mutateConfig { $0.vrmStudio = studio }
    }
}
