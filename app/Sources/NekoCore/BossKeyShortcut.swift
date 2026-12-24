import Foundation

/// 双源显隐状态机（纯逻辑层，供窗口控制器与单测共享）：
/// - `isHiddenByUser`：用户通过菜单栏或全局老板键主动隐藏；
/// - `isHiddenByFullscreen`：检测到全屏应用/视频/投屏时自动隐藏；
/// - 只要任一源为真，桌宠即处于实际隐藏态（暂停追踪/漫游/玩具/WebGL 并拦截气泡）。
public struct PetVisibilityState: Sendable, Equatable {
    public private(set) var isHiddenByUser: Bool
    public private(set) var isHiddenByFullscreen: Bool

    public init(isHiddenByUser: Bool = false, isHiddenByFullscreen: Bool = false) {
        self.isHiddenByUser = isHiddenByUser
        self.isHiddenByFullscreen = isHiddenByFullscreen
    }

    public var isEffectivelyHidden: Bool {
        isHiddenByUser || isHiddenByFullscreen
    }

    /// 切换用户手动隐藏状态；返回实际显隐状态（`isEffectivelyHidden`）是否发生变化
    @discardableResult
    public mutating func toggleUserHidden() -> Bool {
        setUserHidden(!isHiddenByUser)
    }

    /// 设置用户手动隐藏状态；返回 `isEffectivelyHidden` 是否发生变化
    @discardableResult
    public mutating func setUserHidden(_ hidden: Bool) -> Bool {
        let before = isEffectivelyHidden
        isHiddenByUser = hidden
        return before != isEffectivelyHidden
    }

    /// 设置全屏自动隐藏状态；返回 `isEffectivelyHidden` 是否发生变化
    @discardableResult
    public mutating func setFullscreenHidden(_ hidden: Bool) -> Bool {
        let before = isEffectivelyHidden
        isHiddenByFullscreen = hidden
        return before != isEffectivelyHidden
    }

    /// 用户主动唤醒（如二次双击启动或菜单栏发起互动）：仅解除用户手动隐藏，不强行破坏全屏勿扰
    @discardableResult
    public mutating func wakeFromUser() -> Bool {
        setUserHidden(false)
    }
}

/// 平台无关的 Carbon 全局老板键组合描述（不依赖 Carbon 模块以保持 NekoCore 纯净）
public struct BossKeyShortcut: Codable, Sendable, Equatable, Hashable {
    // Carbon Events.h 标准修饰键掩码常量
    public static let commandMask: UInt32 = 0x0100   // cmdKey
    public static let shiftMask: UInt32 = 0x0200     // shiftKey
    public static let optionMask: UInt32 = 0x0800    // optionKey
    public static let controlMask: UInt32 = 0x1000   // controlKey
    public static let supportedModifierMask: UInt32 = commandMask | shiftMask | optionMask | controlMask

    // 常用 macOS ANSI 虚拟键码（kVK_ANSI_*）
    public static let keyCodeH: UInt32 = 4
    public static let keyCodeP: UInt32 = 35
    public static let keyCodeN: UInt32 = 45
    public static let keyCodeM: UInt32 = 46

    public var keyCode: UInt32
    public var carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers & Self.supportedModifierMask
    }

    /// 默认老板键：⌃⌥⌘H（严禁默认 ⌘⇧H 避免与 IDE 全局替换冲突）
    public static let `default` = BossKeyShortcut(
        keyCode: keyCodeH,
        carbonModifiers: controlMask | optionMask | commandMask
    )

    /// 预置安全快捷键列表（含无 ⌘ 组合，方便与终端/IDE 避让）
    public static let presets: [BossKeyShortcut] = [
        .default,
        BossKeyShortcut(keyCode: keyCodeH, carbonModifiers: controlMask | optionMask),
        BossKeyShortcut(keyCode: keyCodeH, carbonModifiers: optionMask | shiftMask),
        BossKeyShortcut(keyCode: keyCodeP, carbonModifiers: controlMask | optionMask | commandMask),
        BossKeyShortcut(keyCode: keyCodeN, carbonModifiers: controlMask | optionMask)
    ]

    /// 校验是否为合法全局热键（必须至少包含一个修饰键，且键码在有效硬件范围）
    public var isValid: Bool {
        let masked = carbonModifiers & Self.supportedModifierMask
        return masked != 0 && keyCode <= 0x7E
    }

    /// 标识已知与 macOS 系统或主流 IDE 高频冲突的组合（例如 ⌘H 隐藏应用、⌘⇧H 全局替换）
    public var isHighConflictCombo: Bool {
        let masked = carbonModifiers & Self.supportedModifierMask
        if keyCode == Self.keyCodeH && (masked == Self.commandMask || masked == (Self.commandMask | Self.shiftMask)) {
            return true
        }
        return false
    }

    /// 供菜单与设置 UI 展示的快捷键文本（如 ⌃⌥⌘H、⌃⌥H）
    public var displayString: String {
        var result = ""
        if (carbonModifiers & Self.controlMask) != 0 { result.append("⌃") }
        if (carbonModifiers & Self.optionMask) != 0 { result.append("⌥") }
        if (carbonModifiers & Self.shiftMask) != 0 { result.append("⇧") }
        if (carbonModifiers & Self.commandMask) != 0 { result.append("⌘") }
        result.append(Self.keyDisplayName(for: keyCode))
        return result
    }

    /// 供 NSMenuItem.keyEquivalent 使用的小写键符
    public var menuKeyEquivalent: String {
        Self.keyDisplayName(for: keyCode).lowercased()
    }

    private static func keyDisplayName(for keyCode: UInt32) -> String {
        switch keyCode {
        case 0: return "A"
        case 1: return "S"
        case 2: return "D"
        case 3: return "F"
        case 4: return "H"
        case 5: return "G"
        case 6: return "Z"
        case 7: return "X"
        case 8: return "C"
        case 9: return "V"
        case 11: return "B"
        case 12: return "Q"
        case 13: return "W"
        case 14: return "E"
        case 15: return "R"
        case 16: return "Y"
        case 17: return "T"
        case 31: return "O"
        case 32: return "U"
        case 34: return "I"
        case 35: return "P"
        case 37: return "L"
        case 38: return "J"
        case 40: return "K"
        case 45: return "N"
        case 46: return "M"
        default: return "Key\(keyCode)"
        }
    }
}
