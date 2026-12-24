import AppKit
import Carbon.HIToolbox
import Foundation
import NekoCore

/// Carbon 全局热键注册状态（显式区分禁用、生效与冲突告警，绝不静默吞错）
enum HotKeyRegistrationStatus: Equatable, Sendable {
    case disabled
    case registered(displayString: String)
    case conflict(displayString: String, osStatus: Int32)

    var isConflict: Bool {
        if case .conflict = self { return true }
        return false
    }

    var statusText: String {
        switch self {
        case .disabled:
            return "已关闭"
        case .registered(let display):
            return "已生效 · \(display)"
        case .conflict(let display, let code):
            return "热键冲突（\(display)，错误码 \(code)），已被其他应用占用"
        }
    }
}

/// 基于 Carbon HIToolbox 的全局老板键管理器（无需 macOS 辅助功能 / 输入监控权限）
@MainActor
final class GlobalHotKeyManager {
    fileprivate nonisolated static let hotKeySignature: OSType = 0x4E454B4F // 'NEKO'
    fileprivate nonisolated static let hotKeyID: UInt32 = 1

    var onHotKeyPressed: (() -> Void)?
    private(set) var status: HotKeyRegistrationStatus = .disabled

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?

    /// 注册或更新全局老板键；支持无 ⌘ 组合（如 ⌃⌥H / ⌥⇧H），冲突时返回 .conflict 告警
    @discardableResult
    func register(enabled: Bool, shortcut: BossKeyShortcut) -> HotKeyRegistrationStatus {
        unregisterHotKeyOnly()

        guard enabled else {
            status = .disabled
            return status
        }

        guard shortcut.isValid else {
            status = .conflict(displayString: shortcut.displayString, osStatus: OSStatus(paramErr))
            fputs("[GlobalHotKey] 拒绝注册非法老板键: \(shortcut.displayString)\n", stderr)
            return status
        }

        guard ensureEventHandlerInstalled() else {
            status = .conflict(displayString: shortcut.displayString, osStatus: -1)
            return status
        }

        let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.hotKeyID)
        var newRef: EventHotKeyRef?
        let osStatus = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &newRef
        )

        if osStatus == noErr, let validRef = newRef {
            self.hotKeyRef = validRef
            status = .registered(displayString: shortcut.displayString)
            fputs("[GlobalHotKey] 已注册全局老板键: \(shortcut.displayString)\n", stderr)
        } else {
            self.hotKeyRef = nil
            status = .conflict(displayString: shortcut.displayString, osStatus: osStatus)
            fputs("[GlobalHotKey] 注册全局老板键冲突 \(shortcut.displayString) (OSStatus=\(osStatus))\n", stderr)
        }
        return status
    }

    func teardown() {
        unregisterHotKeyOnly()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
        status = .disabled
    }

    /// 将 Carbon 修饰键位掩码转换为 AppKit NSEvent.ModifierFlags，用于菜单栏快捷徽标展示
    static func nsModifierFlags(for carbonModifiers: UInt32) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if (carbonModifiers & BossKeyShortcut.controlMask) != 0 { flags.insert(.control) }
        if (carbonModifiers & BossKeyShortcut.optionMask) != 0 { flags.insert(.option) }
        if (carbonModifiers & BossKeyShortcut.shiftMask) != 0 { flags.insert(.shift) }
        if (carbonModifiers & BossKeyShortcut.commandMask) != 0 { flags.insert(.command) }
        return flags
    }

    private func unregisterHotKeyOnly() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
    }

    private func ensureEventHandlerInstalled() -> Bool {
        if eventHandlerRef != nil { return true }
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        var handler: EventHandlerRef?
        let err = InstallEventHandler(
            GetApplicationEventTarget(),
            nekoCarbonHotKeyCallback,
            1,
            &eventSpec,
            userData,
            &handler
        )
        if err == noErr, let handler {
            self.eventHandlerRef = handler
            return true
        }
        fputs("[GlobalHotKey] 安装 Carbon EventHandler 失败 (OSStatus=\(err))\n", stderr)
        return false
    }

    fileprivate func handleCarbonHotKeyTrigger() {
        onHotKeyPressed?()
    }
}

private func nekoCarbonHotKeyCallback(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let err = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard err == noErr,
          hotKeyID.signature == GlobalHotKeyManager.hotKeySignature,
          hotKeyID.id == GlobalHotKeyManager.hotKeyID else {
        return OSStatus(eventNotHandledErr)
    }

    let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
    Task { @MainActor in
        manager.handleCarbonHotKeyTrigger()
    }
    return noErr
}
