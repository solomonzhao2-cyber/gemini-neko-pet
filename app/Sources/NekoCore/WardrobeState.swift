import Foundation

/// 3D VRM 标准骨骼挂点槽位（全挂在骨骼子节点下，绝不污染 avatarRoot 顶层计数）
public enum WardrobeSlot: String, Codable, Sendable, Equatable, CaseIterable, Identifiable {
    case head = "head"
    case glasses = "glasses"
    case neck = "neck"
    case hips = "hips"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .head: return "头饰"
        case .glasses: return "眼部"
        case .neck: return "颈胸"
        case .hips: return "背/尾"
        }
    }

    public var systemImage: String {
        switch self {
        case .head: return "crown.fill"
        case .glasses: return "eyeglasses"
        case .neck: return "sparkles"
        case .hips: return "wind"
        }
    }
}

/// 程序化 3D 配饰目录项（零外部版权风险、跨 VRM 0.x/1.0 通用）
public struct WardrobeAccessory: Sendable, Equatable, Identifiable {
    public let id: String
    public let slot: WardrobeSlot
    public let displayName: String
    public let emoji: String
    /// 兑换所需星尘币（0 表示默认免费开放）
    public let coinCost: Int
    /// 可选亲密度免费解锁门槛（达到后无需花币直接免费解锁）
    public let freeUnlockIntimacy: Int?

    public init(
        id: String,
        slot: WardrobeSlot,
        displayName: String,
        emoji: String,
        coinCost: Int = 0,
        freeUnlockIntimacy: Int? = nil
    ) {
        self.id = id
        self.slot = slot
        self.displayName = displayName
        self.emoji = emoji
        self.coinCost = max(0, coinCost)
        self.freeUnlockIntimacy = freeUnlockIntimacy
    }

    public var isFreeByDefault: Bool {
        coinCost == 0
    }

    public static let catalog: [WardrobeAccessory] = [
        // head 槽
        .init(id: "star_clip", slot: .head, displayName: "星光发夹", emoji: "✦", coinCost: 0),
        .init(id: "maid_headband", slot: .head, displayName: "蕾丝发箍", emoji: "🎀", coinCost: 0),
        .init(id: "sleep_mask", slot: .head, displayName: "星月眼罩", emoji: "🌙", coinCost: 0),
        .init(id: "angel_halo", slot: .head, displayName: "星穹光环", emoji: "😇", coinCost: 0),
        .init(id: "ribbon_bow", slot: .head, displayName: "星夜蝴蝶结", emoji: "🎀", coinCost: 20),
        .init(id: "mini_crown", slot: .head, displayName: "迷你皇冠", emoji: "👑", coinCost: 35),
        .init(id: "cat_headphones", slot: .head, displayName: "猫耳耳机", emoji: "🎧", coinCost: 45),
        // glasses 槽
        .init(id: "round_glasses", slot: .glasses, displayName: "金丝圆框镜", emoji: "👓", coinCost: 0),
        .init(id: "cyber_visor", slot: .glasses, displayName: "赛博护目镜", emoji: "🥽", coinCost: 30),
        // neck 槽
        .init(id: "bell_collar", slot: .neck, displayName: "星铃项圈", emoji: "🔔", coinCost: 0),
        .init(id: "star_bowtie", slot: .neck, displayName: "星辰领结", emoji: "🎗️", coinCost: 25),
        // hips 槽
        .init(id: "cat_tail", slot: .hips, displayName: "丝绒猫尾", emoji: "🐱", coinCost: 0),
        .init(id: "star_wings", slot: .hips, displayName: "星尘小翼", emoji: "🪽", coinCost: 50, freeUnlockIntimacy: 100)
    ]

    public static func items(in slot: WardrobeSlot) -> [WardrobeAccessory] {
        catalog.filter { $0.slot == slot }
    }

    public static func item(id: String) -> WardrobeAccessory? {
        catalog.first { $0.id == id }
    }
}

/// 3D VRM 专属安全氛围换色主题（仅作用于安全非皮肤/非眼白 MToon 轮廓边光、阴影色调与程序化配饰色）
public enum WardrobeColorTheme: String, Codable, Sendable, Equatable, CaseIterable, Identifiable {
    case original = "original"
    case sakura = "sakura"
    case mint = "mint"
    case maid = "maid"
    case aurora = "aurora"
    case pajama = "pajama"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .original: return "星夜蓝金"
        case .sakura: return "樱花甜品"
        case .mint: return "抹茶森女"
        case .maid: return "黑金哥特"
        case .aurora: return "冬日绯红"
        case .pajama: return "星夜睡衣"
        }
    }

    public var swatchHex: String {
        switch self {
        case .original: return "#3A378A"
        case .sakura: return "#E882AB"
        case .mint: return "#4C8C74"
        case .maid: return "#252336"
        case .aurora: return "#A82A43"
        case .pajama: return "#B49EE8"
        }
    }

    /// 导出给前端 MToon 安全染色与 8 通道真换肤引擎的配色字典
    public var bridgePalette: [String: String] {
        switch self {
        case .original:
            return [
                "id": rawValue,
                "rimHex": "#B8C8FF",
                "shadeHex": "#D8CEF2",
                "primaryHex": "#7A86FA",
                "accentHex": "#F6DB8E"
            ]
        case .sakura:
            return [
                "id": rawValue,
                "rimHex": "#FFB8D6",
                "shadeHex": "#F2BFD4",
                "primaryHex": "#E882AB",
                "accentHex": "#FFE8F2"
            ]
        case .mint:
            return [
                "id": rawValue,
                "rimHex": "#9FE8C8",
                "shadeHex": "#BDDED0",
                "primaryHex": "#4C8C74",
                "accentHex": "#E6FFF2"
            ]
        case .maid:
            return [
                "id": rawValue,
                "rimHex": "#E4D8FF",
                "shadeHex": "#6B6585",
                "primaryHex": "#252336",
                "accentHex": "#F6DB8E"
            ]
        case .aurora:
            return [
                "id": rawValue,
                "rimHex": "#FFB3C1",
                "shadeHex": "#E0A4B2",
                "primaryHex": "#A82A43",
                "accentHex": "#FFE8E0"
            ]
        case .pajama:
            return [
                "id": rawValue,
                "rimHex": "#DCD0FF",
                "shadeHex": "#D6C9F5",
                "primaryHex": "#B49EE8",
                "accentHex": "#FFF0B8"
            ]
        }
    }
}

/// 外置 .glb 自定义配饰偏移微调参数（手写逐字段 decodeIfPresent 容错）
public struct CustomGLBTransform: Codable, Sendable, Equatable {
    public var offsetX: Double
    public var offsetY: Double
    public var offsetZ: Double
    public var rotationYDeg: Double
    public var scale: Double

    public init(
        offsetX: Double = 0.0,
        offsetY: Double = 0.0,
        offsetZ: Double = 0.0,
        rotationYDeg: Double = 0.0,
        scale: Double = 1.0
    ) {
        self.offsetX = Self.clamp(offsetX, -0.35, 0.35)
        self.offsetY = Self.clamp(offsetY, -0.35, 0.35)
        self.offsetZ = Self.clamp(offsetZ, -0.35, 0.35)
        self.rotationYDeg = Self.clamp(rotationYDeg, -180.0, 180.0)
        self.scale = Self.clamp(scale, 0.20, 2.50)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.offsetX = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .offsetX)) ?? 0.0, -0.35, 0.35)
        self.offsetY = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .offsetY)) ?? 0.0, -0.35, 0.35)
        self.offsetZ = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .offsetZ)) ?? 0.0, -0.35, 0.35)
        self.rotationYDeg = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .rotationYDeg)) ?? 0.0, -180.0, 180.0)
        self.scale = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .scale)) ?? 1.0, 0.20, 2.50)
    }

    public static let `default` = CustomGLBTransform()

    private static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        guard v.isFinite else { return 0.0 }
        return max(lo, min(hi, v))
    }
}

/// 单模型挂载的外置本地 .glb 配饰描述
public struct CustomGLBAttachment: Codable, Sendable, Equatable {
    public var relativePath: String
    public var slot: WardrobeSlot
    public var transform: CustomGLBTransform

    public init(
        relativePath: String,
        slot: WardrobeSlot = .head,
        transform: CustomGLBTransform = .default
    ) {
        self.relativePath = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        self.slot = slot
        self.transform = transform
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let path = ((try? c.decodeIfPresent(String.self, forKey: .relativePath)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .relativePath, in: c, debugDescription: "外置配饰路径为空")
        }
        self.relativePath = path
        self.slot = (try? c.decodeIfPresent(WardrobeSlot.self, forKey: .slot)) ?? .head
        self.transform = (try? c.decodeIfPresent(CustomGLBTransform.self, forKey: .transform)) ?? .default
    }
}

/// 单个 VRM 模型的穿搭方案
public struct ModelWardrobeOutfit: Codable, Sendable, Equatable {
    public var equippedBySlot: [String: String]
    public var colorTheme: WardrobeColorTheme
    public var customGLB: CustomGLBAttachment?

    public init(
        equippedBySlot: [String: String] = [
            WardrobeSlot.head.rawValue: "star_clip",
            WardrobeSlot.hips.rawValue: "cat_tail"
        ],
        colorTheme: WardrobeColorTheme = .original,
        customGLB: CustomGLBAttachment? = nil
    ) {
        self.equippedBySlot = Self.sanitizeSlots(equippedBySlot)
        self.colorTheme = colorTheme
        self.customGLB = customGLB
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ModelWardrobeOutfit.default
        let rawMap = (try? c.decodeIfPresent([String: String].self, forKey: .equippedBySlot)) ?? d.equippedBySlot
        self.equippedBySlot = Self.sanitizeSlots(rawMap)
        self.colorTheme = (try? c.decodeIfPresent(WardrobeColorTheme.self, forKey: .colorTheme)) ?? d.colorTheme
        self.customGLB = try? c.decodeIfPresent(CustomGLBAttachment.self, forKey: .customGLB)
    }

    public static let `default` = ModelWardrobeOutfit()

    public func equippedID(for slot: WardrobeSlot) -> String? {
        equippedBySlot[slot.rawValue]
    }

    public mutating func toggleAccessory(_ accessory: WardrobeAccessory) {
        if equippedBySlot[accessory.slot.rawValue] == accessory.id {
            equippedBySlot.removeValue(forKey: accessory.slot.rawValue)
        } else {
            equippedBySlot[accessory.slot.rawValue] = accessory.id
        }
    }

    public mutating func clearSlot(_ slot: WardrobeSlot) {
        equippedBySlot.removeValue(forKey: slot.rawValue)
    }

    private static func sanitizeSlots(_ map: [String: String]) -> [String: String] {
        var clean: [String: String] = [:]
        for (slotKey, accID) in map {
            guard let slot = WardrobeSlot(rawValue: slotKey),
                  let item = WardrobeAccessory.item(id: accID),
                  item.slot == slot else {
                continue
            }
            clean[slot.rawValue] = item.id
        }
        return clean
    }
}

/// 全局换装持久化状态（按 modelId 独立记忆每套模型的穿搭与外置 .glb 偏移）
public struct WardrobeState: Codable, Sendable, Equatable {
    public static let fallbackModelKey = "__default__"

    public var outfitsByModel: [String: ModelWardrobeOutfit]

    public init(outfitsByModel: [String: ModelWardrobeOutfit] = [:]) {
        self.outfitsByModel = outfitsByModel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.outfitsByModel = (try? c.decodeIfPresent([String: ModelWardrobeOutfit].self, forKey: .outfitsByModel)) ?? [:]
    }

    public static let `default` = WardrobeState()

    public static func normalizedModelKey(_ modelId: String?) -> String {
        let trimmed = (modelId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallbackModelKey : trimmed
    }

    public func outfit(for modelId: String?) -> ModelWardrobeOutfit {
        let key = Self.normalizedModelKey(modelId)
        return outfitsByModel[key] ?? outfitsByModel[Self.fallbackModelKey] ?? .default
    }

    public mutating func setOutfit(_ outfit: ModelWardrobeOutfit, for modelId: String?) {
        let key = Self.normalizedModelKey(modelId)
        outfitsByModel[key] = outfit
    }

    public mutating func resetOutfit(for modelId: String?) {
        let key = Self.normalizedModelKey(modelId)
        outfitsByModel[key] = .default
    }

    /// 导出传给 `window.nekoBridge.setWardrobe(...)` 的紧凑 JSON
    public func toBridgeJSONString(for modelId: String?) -> String {
        let outfit = self.outfit(for: modelId)
        var payload: [String: Any] = [
            "slots": outfit.equippedBySlot,
            "colorTheme": outfit.colorTheme.bridgePalette
        ]
        if let custom = outfit.customGLB, !custom.relativePath.isEmpty {
            let encoded = custom.relativePath
                .split(separator: "/")
                .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
                .joined(separator: "/")
            payload["customGLB"] = [
                "url": "neko-live2d://vrmlocal/accessories/\(encoded)",
                "relativePath": custom.relativePath,
                "slot": custom.slot.rawValue,
                "offsetX": custom.transform.offsetX,
                "offsetY": custom.transform.offsetY,
                "offsetZ": custom.transform.offsetZ,
                "rotationYDeg": custom.transform.rotationYDeg,
                "scale": custom.transform.scale
            ]
        } else {
            payload["customGLB"] = NSNull()
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }
}

/// 兑换解锁配饰的结果
public enum UnlockAccessoryResult: Sendable, Equatable {
    case unlocked(accessory: WardrobeAccessory, paidCoins: Int)
    case alreadyUnlocked(accessory: WardrobeAccessory)
    case insufficientCoins(required: Int, current: Int)
}
