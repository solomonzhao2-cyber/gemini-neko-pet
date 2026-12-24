import Foundation

/// Gemini 猫娘三阶成长形态（Q 版 → 元气 → 星辰）
public enum PetGrowthStage: String, Codable, Sendable, Equatable, CaseIterable, Comparable {
    case kitten = "loli" // 旧存档里的写法，改了会读不出老用户的进度
    case maiden
    case mature

    public var order: Int {
        switch self {
        case .kitten: return 0
        case .maiden: return 1
        case .mature: return 2
        }
    }

    public var displayName: String {
        switch self {
        case .kitten: return "Lv.1 Q 版"
        case .maiden: return "Lv.2 元气"
        case .mature: return "Lv.3 星辰"
        }
    }

    public var shortLabel: String {
        switch self {
        case .kitten: return "Q 版"
        case .maiden: return "元气"
        case .mature: return "星辰"
        }
    }

    /// 立绘所在的文件夹名
    public var assetFolder: String {
        self == .kitten ? "kitten" : rawValue
    }

    /// 对应形态的推荐悬浮窗尺寸（pt），按真实身高梯次逐步长大
    public var windowWidth: Double {
        switch self {
        case .kitten: return 216
        case .maiden: return 256
        case .mature: return 296
        }
    }

    public var windowHeight: Double {
        switch self {
        case .kitten: return 248
        case .maiden: return 314
        case .mature: return 380
        }
    }

    public var evolutionBubbleTitle: String {
        switch self {
        case .kitten: return "初始形态 ✦"
        case .maiden: return "成长进化 · 元气形态 ✦"
        case .mature: return "完全体觉醒 · 星辰形态 ★"
        }
    }

    public var evolutionBubbleBody: String {
        switch self {
        case .kitten:
            return "小猫娘报到喵～一起努力写代码长大吧！"
        case .maiden:
            return "哇咿～托主人的福，人家从 Q 版长成元气形态啦喵！"
        case .mature:
            return "星辉汇聚，完全体星辰形态觉醒～今后也由我优雅地守护主人吧 ♥"
        }
    }

    public static func < (lhs: PetGrowthStage, rhs: PetGrowthStage) -> Bool {
        lhs.order < rhs.order
    }
}

/// 成长形态选择策略（默认自动随经验进化，也支持菜单栏随时手动锁定任一形态体验）
public enum PetGrowthSelection: String, Codable, Sendable, Equatable, CaseIterable {
    case auto
    case kitten = "loli" // 旧存档里的写法，改了会读不出老用户的进度
    case maiden
    case mature

    public var displayName: String {
        switch self {
        case .auto: return "自动成长（随陪伴与任务进化）"
        case .kitten: return "手动形态：Lv.1 Q 版（小）"
        case .maiden: return "手动形态：Lv.2 元气（中）"
        case .mature: return "手动形态：Lv.3 星辰（大）"
        }
    }

    public func resolvedStage(forXP xp: Int, maidenThreshold: Int, matureThreshold: Int) -> PetGrowthStage {
        switch self {
        case .auto:
            return Self.naturalStage(forXP: xp, maidenThreshold: maidenThreshold, matureThreshold: matureThreshold)
        case .kitten:
            return .kitten
        case .maiden:
            return .maiden
        case .mature:
            return .mature
        }
    }

    public static func naturalStage(forXP xp: Int, maidenThreshold: Int, matureThreshold: Int) -> PetGrowthStage {
        let safeMaiden = max(1, maidenThreshold)
        let safeMature = max(safeMaiden + 1, matureThreshold)
        if xp >= safeMature {
            return .mature
        } else if xp >= safeMaiden {
            return .maiden
        } else {
            return .kitten
        }
    }
}

/// 只读成长进度快照
public struct PetGrowthProgress: Sendable, Equatable {
    public let xp: Int
    public let naturalStage: PetGrowthStage
    public let effectiveStage: PetGrowthStage
    public let nextStageXP: Int?
    public let selection: PetGrowthSelection

    public init(
        xp: Int = 0,
        naturalStage: PetGrowthStage = .kitten,
        effectiveStage: PetGrowthStage = .kitten,
        nextStageXP: Int? = 100,
        selection: PetGrowthSelection = .auto
    ) {
        self.xp = xp
        self.naturalStage = naturalStage
        self.effectiveStage = effectiveStage
        self.nextStageXP = nextStageXP
        self.selection = selection
    }

    public var summaryText: String {
        if let next = nextStageXP {
            return "\(effectiveStage.displayName) · 成长值 \(xp)/\(next)"
        }
        return "\(effectiveStage.displayName) · 成长值 \(xp) (MAX)"
    }
}
