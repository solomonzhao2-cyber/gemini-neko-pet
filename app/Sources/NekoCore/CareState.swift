import Foundation

/// 零食定义（纯正向轻养成消耗品，绝无饥饿掉血或负向惩罚）
public enum PetSnack: String, Codable, Sendable, Equatable, CaseIterable {
    case driedFish = "dried_fish"
    case starPudding = "star_pudding"
    case berryShake = "berry_shake"

    public var displayName: String {
        switch self {
        case .driedFish: return "酥脆小鱼干"
        case .starPudding: return "星尘焦糖布丁"
        case .berryShake: return "银河蓝莓奶昔"
        }
    }

    public var emoji: String {
        switch self {
        case .driedFish: return "🐟"
        case .starPudding: return "🍮"
        case .berryShake: return "🧋"
        }
    }

    public var coinCost: Int {
        switch self {
        case .driedFish: return 10
        case .starPudding: return 20
        case .berryShake: return 35
        }
    }

    public var intimacyGain: Int {
        switch self {
        case .driedFish: return 15
        case .starPudding: return 32
        case .berryShake: return 60
        }
    }

    public var growthXPGain: Int {
        switch self {
        case .driedFish: return 8
        case .starPudding: return 16
        case .berryShake: return 28
        }
    }

    public var reactionLine: String {
        switch self {
        case .driedFish: return "咔嚓咔嚓～小鱼干最香啦，谢谢主人投喂喵！"
        case .starPudding: return "唔哇～入口即化的星尘布丁！幸福值直接拉满喵 ♥"
        case .berryShake: return "吸溜～冰冰甜甜的蓝莓奶昔！今天效率翻倍喵 ✦"
        }
    }
}

/// 亲密度里程碑解锁的专属三引擎演出动作
public enum IntimacySpecialAction: String, Codable, Sendable, Equatable, CaseIterable, Identifiable {
    case spinCheer = "spin_cheer"
    case starDance = "star_dance"
    case auroraHalo = "aurora_halo"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .spinCheer: return "转圈欢呼"
        case .starDance: return "星光轻舞"
        case .auroraHalo: return "星穹极光环"
        }
    }

    public var emoji: String {
        switch self {
        case .spinCheer: return "🌀"
        case .starDance: return "💃"
        case .auroraHalo: return "🌌"
        }
    }

    public var requiredIntimacy: Int {
        switch self {
        case .spinCheer: return 50
        case .starDance: return 150
        case .auroraHalo: return 350
        }
    }

    public var durationSeconds: TimeInterval {
        switch self {
        case .spinCheer: return 2.5
        case .starDance: return 2.9
        case .auroraHalo: return 3.3
        }
    }

    public var bubbleTitle: String {
        switch self {
        case .spinCheer: return "元气转圈欢呼 ✦"
        case .starDance: return "星光轻舞演出 ♪"
        case .auroraHalo: return "星穹极光圣环 ★"
        }
    }

    public var bubbleBody: String {
        switch self {
        case .spinCheer: return "转个圈圈为主人加油打气！今天写代码也超顺利喵～"
        case .starDance: return "踏着星尘节拍跳一支专属小舞，送给最棒的主人喵 ♪"
        case .auroraHalo: return "星穹契约响应！极光光环展开，愿温柔星辉守护你一整天 ♥"
        }
    }
}

/// 亲密度里程碑称呼定义
public struct IntimacyMilestone: Sendable, Equatable {
    public let requiredIntimacy: Int
    public let title: String
    public let unlockAction: String?

    public static let all: [IntimacyMilestone] = [
        IntimacyMilestone(requiredIntimacy: 0, title: "星光小猫", unlockAction: nil),
        IntimacyMilestone(requiredIntimacy: 50, title: "贴身小助手", unlockAction: IntimacySpecialAction.spinCheer.rawValue),
        IntimacyMilestone(requiredIntimacy: 150, title: "首席架构猫娘", unlockAction: IntimacySpecialAction.starDance.rawValue),
        IntimacyMilestone(requiredIntimacy: 350, title: "星穹契约者", unlockAction: IntimacySpecialAction.auroraHalo.rawValue)
    ]
}

/// 纯正向轻养成状态（独立持久化到 care_state.json，不搬动 config.json 的 growthXP）
public struct CareState: Codable, Sendable, Equatable {
    public var stardustCoins: Int
    public var intimacy: Int
    public var totalTasksRewarded: Int
    public var totalFocusSessionsCompleted: Int
    public var totalSnacksFed: Int
    public var unlockedTitles: [String]
    public var selectedTitle: String
    public var unlockedActions: [String]
    /// 已通过星尘币兑换或亲密度里程碑解锁的 3D 换装配饰 ID 列表
    public var unlockedAccessories: [String]
    public var updatedAt: Date

    public init(
        stardustCoins: Int = 30,
        intimacy: Int = 0,
        totalTasksRewarded: Int = 0,
        totalFocusSessionsCompleted: Int = 0,
        totalSnacksFed: Int = 0,
        unlockedTitles: [String] = ["星光小猫"],
        selectedTitle: String = "星光小猫",
        unlockedActions: [String] = [],
        unlockedAccessories: [String] = [],
        updatedAt: Date = Date()
    ) {
        self.stardustCoins = max(0, stardustCoins)
        self.intimacy = max(0, intimacy)
        self.totalTasksRewarded = max(0, totalTasksRewarded)
        self.totalFocusSessionsCompleted = max(0, totalFocusSessionsCompleted)
        self.totalSnacksFed = max(0, totalSnacksFed)
        self.unlockedTitles = unlockedTitles.isEmpty ? ["星光小猫"] : unlockedTitles
        self.selectedTitle = self.unlockedTitles.contains(selectedTitle) ? selectedTitle : self.unlockedTitles[0]
        self.unlockedActions = unlockedActions
        self.unlockedAccessories = unlockedAccessories
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CareState.default
        self.stardustCoins = max(0, (try? c.decodeIfPresent(Int.self, forKey: .stardustCoins)) ?? d.stardustCoins)
        self.intimacy = max(0, (try? c.decodeIfPresent(Int.self, forKey: .intimacy)) ?? d.intimacy)
        self.totalTasksRewarded = max(0, (try? c.decodeIfPresent(Int.self, forKey: .totalTasksRewarded)) ?? d.totalTasksRewarded)
        self.totalFocusSessionsCompleted = max(0, (try? c.decodeIfPresent(Int.self, forKey: .totalFocusSessionsCompleted)) ?? d.totalFocusSessionsCompleted)
        self.totalSnacksFed = max(0, (try? c.decodeIfPresent(Int.self, forKey: .totalSnacksFed)) ?? d.totalSnacksFed)
        let titles = (try? c.decodeIfPresent([String].self, forKey: .unlockedTitles)) ?? d.unlockedTitles
        self.unlockedTitles = titles.isEmpty ? ["星光小猫"] : titles
        let sel = (try? c.decodeIfPresent(String.self, forKey: .selectedTitle)) ?? self.unlockedTitles[0]
        self.selectedTitle = self.unlockedTitles.contains(sel) ? sel : self.unlockedTitles[0]
        self.unlockedActions = (try? c.decodeIfPresent([String].self, forKey: .unlockedActions)) ?? d.unlockedActions
        self.unlockedAccessories = (try? c.decodeIfPresent([String].self, forKey: .unlockedAccessories)) ?? d.unlockedAccessories
        self.updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? d.updatedAt
    }

    public static let `default` = CareState()

    /// 亲密等级（每 50 点升 1 级，从 Lv.1 起步）
    public var intimacyLevel: Int {
        1 + intimacy / 50
    }

    public var summaryText: String {
        "✦ \(stardustCoins) 星尘币 · ♥ Lv.\(intimacyLevel)（\(selectedTitle)）"
    }

    /// 奖励星尘币与亲密度，自动检查解锁新称呼与新动作
    @discardableResult
    public mutating func applyReward(coins: Int, intimacyGain: Int, now: Date) -> [String] {
        stardustCoins += max(0, coins)
        intimacy += max(0, intimacyGain)
        updatedAt = now
        return evaluateMilestoneUnlocks()
    }

    /// 消费星尘币（余额不足返回 false，绝不出现负余额）
    @discardableResult
    public mutating func spendCoins(_ cost: Int, now: Date) -> Bool {
        let safeCost = max(0, cost)
        guard stardustCoins >= safeCost else { return false }
        stardustCoins -= safeCost
        updatedAt = now
        return true
    }

    /// 判断某 3D 换装配饰当前是否已可佩戴（免费、已购买或达到亲密度免币门槛）
    public func isAccessoryUnlocked(_ accessory: WardrobeAccessory) -> Bool {
        if accessory.isFreeByDefault || unlockedAccessories.contains(accessory.id) {
            return true
        }
        if let req = accessory.freeUnlockIntimacy, intimacy >= req {
            return true
        }
        return false
    }

    /// 检查并解锁亲密度里程碑称呼与动作，返回本次新解锁的称呼列表
    @discardableResult
    public mutating func evaluateMilestoneUnlocks() -> [String] {
        var newlyUnlocked: [String] = []
        for milestone in IntimacyMilestone.all where intimacy >= milestone.requiredIntimacy {
            if !unlockedTitles.contains(milestone.title) {
                unlockedTitles.append(milestone.title)
                selectedTitle = milestone.title
                newlyUnlocked.append(milestone.title)
            }
            if let action = milestone.unlockAction, !unlockedActions.contains(action) {
                unlockedActions.append(action)
            }
        }
        return newlyUnlocked
    }
}

/// 喂食结果
public enum FeedSnackResult: Sendable, Equatable {
    case fed(snack: PetSnack, newlyUnlockedTitles: [String], growthXPGain: Int)
    case insufficientCoins(required: Int, current: Int)
}

/// 独立原子写持久化 care_state.json（与 config.json 完全解耦）
public struct CareStateStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL = CareStateStore.defaultURL) {
        self.fileURL = fileURL
    }

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GeminiNekoPet/care_state.json")
    }

    public func load() -> CareState {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return .default
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            fputs("[CareStateStore] 读取 care_state.json I/O 失败，已回退默认状态: \(error.localizedDescription)\n", stderr)
            return .default
        }
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(CareState.self, from: data)
        } catch {
            AppConfigStore.backupCorruptFile(at: fileURL, maxBackups: 3)
            fputs("[CareStateStore] care_state.json 解析失败，已移至 .corrupt 备份并回退默认状态: \(error.localizedDescription)\n", stderr)
            return .default
        }
    }

    public func save(_ state: CareState) {
        let dir = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(state)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            fputs("[CareStateStore] 保存 care_state.json 失败: \(error.localizedDescription)\n", stderr)
        }
    }
}
