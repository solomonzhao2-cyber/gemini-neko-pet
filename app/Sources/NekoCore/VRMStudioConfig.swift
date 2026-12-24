import Foundation

/// 3D 影棚预设方案（5 套精选氛围 + 手动调参自动切入 custom）
public enum VRMStudioLightingPreset: String, Codable, Sendable, Equatable, CaseIterable, Identifiable {
    case studio = "studio"
    case morning = "morning"
    case cyber = "cyber"
    case sunset = "sunset"
    case nightEyeCare = "night_eye_care"
    case custom = "custom"

    public var id: String { rawValue }

    /// 供界面展示与一键切换的 5 套静态预设（不含 custom）
    public static let selectablePresets: [VRMStudioLightingPreset] = [
        .studio, .morning, .cyber, .sunset, .nightEyeCare
    ]

    public var displayName: String {
        switch self {
        case .studio: return "星夜剧场"
        case .morning: return "日系晨光"
        case .cyber: return "赛博霓虹"
        case .sunset: return "黄昏落日"
        case .nightEyeCare: return "深夜护眼"
        case .custom: return "自定义"
        }
    }

    public var systemImage: String {
        switch self {
        case .studio: return "sparkles"
        case .morning: return "sun.max.fill"
        case .cyber: return "bolt.fill"
        case .sunset: return "sunset.fill"
        case .nightEyeCare: return "moon.stars.fill"
        case .custom: return "slider.horizontal.3"
        }
    }
}

/// 3D 影棚轮廓光快捷色板项
public struct VRMStudioRimColorOption: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let hex: String

    public init(id: String, name: String, hex: String) {
        self.id = id
        self.name = name
        self.hex = hex
    }

    public static let palette: [VRMStudioRimColorOption] = [
        .init(id: "starblue", name: "星蓝紫", hex: "#B8C8FF"),
        .init(id: "sakura", name: "樱花粉", hex: "#FF9EE0"),
        .init(id: "gold", name: "暖金色", hex: "#FFD28A"),
        .init(id: "cyan", name: "冰青色", hex: "#7CEBFF"),
        .init(id: "softwhite", name: "柔月白", hex: "#EBF0FF")
    ]
}

/// 3D VRM 影棚配置：镜头球面视角、360° 可旋转主光与四点布光参数
/// 严格手写逐字段 decodeIfPresent 容错，杜绝未来新增字段触发老配置解码失败或清零 growthXP。
public struct VRMStudioConfig: Codable, Sendable, Equatable {
    public static let minCameraYawDeg: Double = -180.0
    public static let maxCameraYawDeg: Double = 180.0
    public static let minCameraPitchDeg: Double = -18.0
    public static let maxCameraPitchDeg: Double = 32.0
    public static let minCameraZoom: Double = 0.65
    public static let maxCameraZoom: Double = 1.35
    /// 桌面「看脸」用的焦距：半身，再近会看出模型细节粗糙
    public static let closeUpZoom: Double = 0.75
    public static let minLightElevationDeg: Double = -15.0
    public static let maxLightElevationDeg: Double = 75.0
    public static let minKeyLightIntensity: Double = 0.40
    public static let maxKeyLightIntensity: Double = 2.20
    public static let minFillLightIntensity: Double = 0.0
    public static let maxFillLightIntensity: Double = 1.20
    public static let minRimLightIntensity: Double = 0.0
    public static let maxRimLightIntensity: Double = 1.80
    public static let minHemiIntensity: Double = 0.10
    public static let maxHemiIntensity: Double = 1.40

    public var cameraYawDeg: Double
    public var cameraPitchDeg: Double
    public var cameraZoom: Double
    public var lightingPreset: VRMStudioLightingPreset
    public var keyLightAzimuthDeg: Double
    public var keyLightElevationDeg: Double
    public var keyLightIntensity: Double
    public var keyLightHex: String
    public var fillLightIntensity: Double
    public var fillLightHex: String
    public var rimLightIntensity: Double
    public var rimLightHex: String
    public var hemiSkyHex: String
    public var hemiGroundHex: String
    public var hemiIntensity: Double
    /// 默认 true：相对相机打光（转到侧/背面不黑脸）；关闭则锁定世界坐标系打光
    public var cameraRelativeLighting: Bool
    /// 独立系统明暗跟随开关（浅色桌面自动切日系晨光，深色桌面自动切星夜剧场）
    public var autoFollowSystemAppearance: Bool

    public init(
        cameraYawDeg: Double = 0.0,
        cameraPitchDeg: Double = 0.0,
        cameraZoom: Double = 1.0,
        lightingPreset: VRMStudioLightingPreset = .studio,
        keyLightAzimuthDeg: Double = 26.0,
        keyLightElevationDeg: Double = 28.0,
        keyLightIntensity: Double = 1.02,
        keyLightHex: String = "#FFF6EE",
        fillLightIntensity: Double = 0.28,
        fillLightHex: String = "#E4DCFF",
        rimLightIntensity: Double = 0.52,
        rimLightHex: String = "#B8C8FF",
        hemiSkyHex: String = "#F2F5FF",
        hemiGroundHex: String = "#CFC2EB",
        hemiIntensity: Double = 0.46,
        cameraRelativeLighting: Bool = true,
        autoFollowSystemAppearance: Bool = false
    ) {
        self.cameraYawDeg = Self.normalizeSignedYaw(cameraYawDeg)
        self.cameraPitchDeg = Self.clamp(cameraPitchDeg, Self.minCameraPitchDeg, Self.maxCameraPitchDeg)
        self.cameraZoom = Self.clamp(cameraZoom, Self.minCameraZoom, Self.maxCameraZoom)
        self.lightingPreset = lightingPreset
        self.keyLightAzimuthDeg = Self.normalizeAzimuth(keyLightAzimuthDeg)
        self.keyLightElevationDeg = Self.clamp(keyLightElevationDeg, Self.minLightElevationDeg, Self.maxLightElevationDeg)
        self.keyLightIntensity = Self.clamp(keyLightIntensity, Self.minKeyLightIntensity, Self.maxKeyLightIntensity)
        self.keyLightHex = Self.sanitizeHex(keyLightHex, fallback: "#FFFCF6")
        self.fillLightIntensity = Self.clamp(fillLightIntensity, Self.minFillLightIntensity, Self.maxFillLightIntensity)
        self.fillLightHex = Self.sanitizeHex(fillLightHex, fallback: "#E2DCFF")
        self.rimLightIntensity = Self.clamp(rimLightIntensity, Self.minRimLightIntensity, Self.maxRimLightIntensity)
        self.rimLightHex = Self.sanitizeHex(rimLightHex, fallback: "#B8C8FF")
        self.hemiSkyHex = Self.sanitizeHex(hemiSkyHex, fallback: "#F6F8FF")
        self.hemiGroundHex = Self.sanitizeHex(hemiGroundHex, fallback: "#D8CEF2")
        self.hemiIntensity = Self.clamp(hemiIntensity, Self.minHemiIntensity, Self.maxHemiIntensity)
        self.cameraRelativeLighting = cameraRelativeLighting
        self.autoFollowSystemAppearance = autoFollowSystemAppearance
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = VRMStudioConfig.default
        self.cameraYawDeg = Self.normalizeSignedYaw((try? c.decodeIfPresent(Double.self, forKey: .cameraYawDeg)) ?? d.cameraYawDeg)
        self.cameraPitchDeg = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .cameraPitchDeg)) ?? d.cameraPitchDeg, Self.minCameraPitchDeg, Self.maxCameraPitchDeg)
        self.cameraZoom = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .cameraZoom)) ?? d.cameraZoom, Self.minCameraZoom, Self.maxCameraZoom)
        self.lightingPreset = (try? c.decodeIfPresent(VRMStudioLightingPreset.self, forKey: .lightingPreset)) ?? d.lightingPreset
        self.keyLightAzimuthDeg = Self.normalizeAzimuth((try? c.decodeIfPresent(Double.self, forKey: .keyLightAzimuthDeg)) ?? d.keyLightAzimuthDeg)
        self.keyLightElevationDeg = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .keyLightElevationDeg)) ?? d.keyLightElevationDeg, Self.minLightElevationDeg, Self.maxLightElevationDeg)
        self.keyLightIntensity = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .keyLightIntensity)) ?? d.keyLightIntensity, Self.minKeyLightIntensity, Self.maxKeyLightIntensity)
        self.keyLightHex = Self.sanitizeHex((try? c.decodeIfPresent(String.self, forKey: .keyLightHex)) ?? d.keyLightHex, fallback: d.keyLightHex)
        self.fillLightIntensity = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .fillLightIntensity)) ?? d.fillLightIntensity, Self.minFillLightIntensity, Self.maxFillLightIntensity)
        self.fillLightHex = Self.sanitizeHex((try? c.decodeIfPresent(String.self, forKey: .fillLightHex)) ?? d.fillLightHex, fallback: d.fillLightHex)
        self.rimLightIntensity = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .rimLightIntensity)) ?? d.rimLightIntensity, Self.minRimLightIntensity, Self.maxRimLightIntensity)
        self.rimLightHex = Self.sanitizeHex((try? c.decodeIfPresent(String.self, forKey: .rimLightHex)) ?? d.rimLightHex, fallback: d.rimLightHex)
        self.hemiSkyHex = Self.sanitizeHex((try? c.decodeIfPresent(String.self, forKey: .hemiSkyHex)) ?? d.hemiSkyHex, fallback: d.hemiSkyHex)
        self.hemiGroundHex = Self.sanitizeHex((try? c.decodeIfPresent(String.self, forKey: .hemiGroundHex)) ?? d.hemiGroundHex, fallback: d.hemiGroundHex)
        self.hemiIntensity = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .hemiIntensity)) ?? d.hemiIntensity, Self.minHemiIntensity, Self.maxHemiIntensity)
        self.cameraRelativeLighting = (try? c.decodeIfPresent(Bool.self, forKey: .cameraRelativeLighting)) ?? d.cameraRelativeLighting
        self.autoFollowSystemAppearance = (try? c.decodeIfPresent(Bool.self, forKey: .autoFollowSystemAppearance)) ?? d.autoFollowSystemAppearance
    }

    public static let `default` = VRMStudioConfig()

    /// 镜头是否偏离默认正面
    public var hasCustomCamera: Bool {
        abs(cameraYawDeg) > 0.5 || abs(cameraPitchDeg) > 0.5 || abs(cameraZoom - 1.0) > 0.005
    }

    /// 仅恢复默认正面镜头，保留当前打光方案
    public func resettingCamera() -> VRMStudioConfig {
        var next = self
        next.cameraYawDeg = 0.0
        next.cameraPitchDeg = 0.0
        next.cameraZoom = 1.0
        return next
    }

    /// 镜头是否已推近
    public var isCloseUp: Bool { cameraZoom < 0.9 }

    /// 「看脸」与正常大小互切，只动焦距
    public func togglingCloseUp() -> VRMStudioConfig {
        var next = self
        next.cameraZoom = isCloseUp ? 1.0 : Self.closeUpZoom
        return next
    }

    /// 增量旋转镜头（水平 360° 环绕，俯仰夹紧）
    public func orbiting(deltaYawDeg: Double, deltaPitchDeg: Double) -> VRMStudioConfig {
        var next = self
        next.cameraYawDeg = Self.normalizeSignedYaw(cameraYawDeg + deltaYawDeg)
        next.cameraPitchDeg = Self.clamp(cameraPitchDeg + deltaPitchDeg, Self.minCameraPitchDeg, Self.maxCameraPitchDeg)
        return next
    }

    /// 增量推拉焦距（delta < 0 拉近大头照，delta > 0 拉远全身）
    public func zooming(delta: Double) -> VRMStudioConfig {
        var next = self
        next.cameraZoom = Self.clamp(cameraZoom + delta, Self.minCameraZoom, Self.maxCameraZoom)
        return next
    }

    /// 应用精选影棚预设（覆写四点布光参数，保留相机视角与坐标系开关）
    public func applyingPreset(_ preset: VRMStudioLightingPreset) -> VRMStudioConfig {
        var next = self
        switch preset {
        case .studio:
            next.lightingPreset = .studio
            next.keyLightAzimuthDeg = 26.0
            next.keyLightElevationDeg = 28.0
            next.keyLightIntensity = 1.02
            next.keyLightHex = "#FFF6EE"
            next.fillLightIntensity = 0.28
            next.fillLightHex = "#E4DCFF"
            next.rimLightIntensity = 0.52
            next.rimLightHex = "#B8C8FF"
            next.hemiSkyHex = "#F2F5FF"
            next.hemiGroundHex = "#CFC2EB"
            next.hemiIntensity = 0.46
        case .morning:
            next.lightingPreset = .morning
            next.keyLightAzimuthDeg = 32.0
            next.keyLightElevationDeg = 52.0
            next.keyLightIntensity = 1.62
            next.keyLightHex = "#FFF3DA"
            next.fillLightIntensity = 0.56
            next.fillLightHex = "#DCEEFF"
            next.rimLightIntensity = 0.55
            next.rimLightHex = "#FFF1C4"
            next.hemiSkyHex = "#F2FAFF"
            next.hemiGroundHex = "#E7DFD2"
            next.hemiIntensity = 0.78
        case .cyber:
            next.lightingPreset = .cyber
            next.keyLightAzimuthDeg = 320.0
            next.keyLightElevationDeg = 22.0
            next.keyLightIntensity = 1.32
            next.keyLightHex = "#C2F5FF"
            next.fillLightIntensity = 0.50
            next.fillLightHex = "#E0B8FF"
            next.rimLightIntensity = 1.38
            next.rimLightHex = "#FF6CE2"
            next.hemiSkyHex = "#B8E6FF"
            next.hemiGroundHex = "#5A3888"
            next.hemiIntensity = 0.54
        case .sunset:
            next.lightingPreset = .sunset
            next.keyLightAzimuthDeg = 68.0
            next.keyLightElevationDeg = 14.0
            next.keyLightIntensity = 1.55
            next.keyLightHex = "#FFC994"
            next.fillLightIntensity = 0.42
            next.fillLightHex = "#D6B8E8"
            next.rimLightIntensity = 1.05
            next.rimLightHex = "#FF9E6D"
            next.hemiSkyHex = "#FFE3C4"
            next.hemiGroundHex = "#8C688A"
            next.hemiIntensity = 0.56
        case .nightEyeCare:
            next.lightingPreset = .nightEyeCare
            next.keyLightAzimuthDeg = 12.0
            next.keyLightElevationDeg = 42.0
            next.keyLightIntensity = 0.96
            next.keyLightHex = "#E6EDFF"
            next.fillLightIntensity = 0.34
            next.fillLightHex = "#BCC8EB"
            next.rimLightIntensity = 0.48
            next.rimLightHex = "#9AB4FF"
            next.hemiSkyHex = "#CFDDF5"
            next.hemiGroundHex = "#6D7496"
            next.hemiIntensity = 0.46
        case .custom:
            next.lightingPreset = .custom
        }
        return next
    }

    /// 结合「跟随系统明暗」解析实际发送给渲染器的有效参数（不篡改用户持久化的自定义值）
    public func resolvedForRendering(isSystemDark: Bool) -> VRMStudioConfig {
        guard autoFollowSystemAppearance else { return self }
        return applyingPreset(isSystemDark ? .studio : .morning)
    }

    /// 序列化为传给 `window.nekoBridge.setStudioParams(...)` 的安全 JSON 字面量
    public func toBridgeJSONString(isSystemDark: Bool) -> String {
        let eff = resolvedForRendering(isSystemDark: isSystemDark)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(eff),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    public static func clamp(_ value: Double, _ lo: Double, _ hi: Double) -> Double {
        guard value.isFinite else { return lo }
        return max(lo, min(hi, value))
    }

    /// 水平方位角归一至 [0, 360)
    public static func normalizeAzimuth(_ deg: Double) -> Double {
        guard deg.isFinite else { return 0.0 }
        var r = deg.truncatingRemainder(dividingBy: 360.0)
        if r < 0 { r += 360.0 }
        return r == 360.0 ? 0.0 : r
    }

    /// 水平视角归一至 [-180, 180]
    public static func normalizeSignedYaw(_ deg: Double) -> Double {
        guard deg.isFinite else { return 0.0 }
        var r = (deg + 180.0).truncatingRemainder(dividingBy: 360.0)
        if r < 0 { r += 360.0 }
        return r - 180.0
    }

    /// 校验 `#RRGGBB` 十六进制颜色，非法值回退默认色
    public static func sanitizeHex(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let body = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard body.count == 6,
              body.unicodeScalars.allSatisfy({
                  ($0.value >= 48 && $0.value <= 57) || ($0.value >= 65 && $0.value <= 70)
              }) else {
            return fallback
        }
        return "#\(body)"
    }
}
