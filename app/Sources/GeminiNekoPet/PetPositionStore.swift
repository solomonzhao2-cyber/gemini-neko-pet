import AppKit
import CoreGraphics
import Foundation
import NekoCore

/// 基于 Display UUID 与 UserDefaults 的多屏位置记忆存储（独立于 config.json，仅在着陆稳定后写盘）
@MainActor
final class PetPositionStore {
    private static let defaultsKey = "GeminiNekoPet.savedWindowPosition.v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> SavedPetPosition? {
        guard let data = defaults.data(forKey: Self.defaultsKey) else { return nil }
        return try? JSONDecoder().decode(SavedPetPosition.self, from: data)
    }

    func save(petFrame: NSRect, edgeMargin: CGFloat) {
        guard let screen = Self.screenContaining(petFrame: petFrame) else { return }
        let uuid = Self.displayUUID(for: screen)
        let saved = PetPositionGeometry.encodePosition(
            petFrame: petFrame,
            visibleFrame: screen.visibleFrame,
            displayUUID: uuid,
            edgeMargin: edgeMargin
        )
        if let data = try? JSONEncoder().encode(saved) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }

    /// 按记忆的 Display UUID 找回对应屏幕（外接屏拔出时回退到当前光标屏或主屏）
    func resolveSavedOrigin(petSize: NSSize, edgeMargin: CGFloat) -> NSPoint? {
        guard let saved = load() else { return nil }
        let targetScreen = Self.screen(forDisplayUUID: saved.displayUUID)
            ?? Self.screenContainingMouse()
            ?? NSScreen.screens.first
        guard let targetScreen else { return nil }
        return PetPositionGeometry.resolveOrigin(
            saved: saved,
            visibleFrame: targetScreen.visibleFrame,
            petSize: petSize,
            edgeMargin: edgeMargin
        )
    }

    /// 优先按 petPanel.frame 最大交集面积匹配屏幕（绝不依赖隐藏态可能失效或误指的 NSScreen.main / panel.screen）
    static func screenContaining(petFrame: NSRect) -> NSScreen? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }
        if screens.count == 1 { return screens[0] }

        var bestScreen: NSScreen?
        var bestArea: CGFloat = 0
        for screen in screens {
            let inter = screen.frame.intersection(petFrame)
            if !inter.isNull && !inter.isEmpty {
                let area = inter.width * inter.height
                if area > bestArea {
                    bestArea = area
                    bestScreen = screen
                }
            }
        }
        if let bestScreen { return bestScreen }

        let center = NSPoint(x: petFrame.midX, y: petFrame.midY)
        return screens.min { lhs, rhs in
            let dL = hypot(lhs.frame.midX - center.x, lhs.frame.midY - center.y)
            let dR = hypot(rhs.frame.midX - center.x, rhs.frame.midY - center.y)
            return dL < dR
        }
    }

    static func screenContainingMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) }
    }

    static func screen(forDisplayUUID uuid: String) -> NSScreen? {
        NSScreen.screens.first { displayUUID(for: $0) == uuid }
    }

    static func displayUUID(for screen: NSScreen) -> String {
        guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return "screen-fallback-\(Int(screen.frame.origin.x))x\(Int(screen.frame.origin.y))"
        }
        let displayID = CGDirectDisplayID(num.uint32Value)
        if let cfUUID = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
           let str = CFUUIDCreateString(nil, cfUUID) as String? {
            return str
        }
        return "display-\(displayID)"
    }
}
