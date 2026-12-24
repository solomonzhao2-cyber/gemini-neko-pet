import Foundation

/// 轻量日常待办分类（克制三类，零多级目录负担）
public enum TodoCategory: String, Codable, Sendable, Equatable, CaseIterable, Identifiable {
    case today = "today"
    case coding = "coding"
    case personal = "personal"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .today: return "今天"
        case .coding: return "编码"
        case .personal: return "生活"
        }
    }

    public var systemImage: String {
        switch self {
        case .today: return "sun.max.fill"
        case .coding: return "chevron.left.forwardslash.chevron.right"
        case .personal: return "heart.fill"
        }
    }
}

/// 单条日常待办模型（手写逐字段 decodeIfPresent 容错，杜绝未来扩字段导致旧待办丢失）
public struct TodoItem: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var title: String
    public var category: TodoCategory
    public var isPriority: Bool
    public var isCompleted: Bool
    /// 终身单次发奖锁：防反复勾选→取消刷星尘币/亲密/XP；取消勾选不回收（零惩罚）
    public var rewardClaimed: Bool
    public var remindAt: Date?
    public var reminderFired: Bool
    public let createdAt: Date
    public var completedAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        category: TodoCategory = .today,
        isPriority: Bool = false,
        isCompleted: Bool = false,
        rewardClaimed: Bool = false,
        remindAt: Date? = nil,
        reminderFired: Bool = false,
        createdAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.title = Self.normalizeTitle(title)
        self.category = category
        self.isPriority = isPriority
        self.isCompleted = isCompleted
        self.rewardClaimed = rewardClaimed
        self.remindAt = remindAt
        self.reminderFired = reminderFired
        self.createdAt = createdAt
        self.completedAt = isCompleted ? (completedAt ?? createdAt) : nil
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawTitle = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        let cleanTitle = Self.normalizeTitle(rawTitle)
        guard !cleanTitle.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .title, in: c, debugDescription: "待办标题为空")
        }
        self.id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        self.title = cleanTitle
        self.category = (try? c.decodeIfPresent(TodoCategory.self, forKey: .category)) ?? .today
        self.isPriority = (try? c.decodeIfPresent(Bool.self, forKey: .isPriority)) ?? false
        self.isCompleted = (try? c.decodeIfPresent(Bool.self, forKey: .isCompleted)) ?? false
        self.rewardClaimed = (try? c.decodeIfPresent(Bool.self, forKey: .rewardClaimed)) ?? self.isCompleted
        self.remindAt = try? c.decodeIfPresent(Date.self, forKey: .remindAt)
        self.reminderFired = (try? c.decodeIfPresent(Bool.self, forKey: .reminderFired)) ?? false
        self.createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
        let decodedCompletedAt = try? c.decodeIfPresent(Date.self, forKey: .completedAt)
        self.completedAt = self.isCompleted ? (decodedCompletedAt ?? self.createdAt) : nil
    }

    public static func normalizeTitle(_ raw: String) -> String {
        let trimmed = raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= 120 { return trimmed }
        return String(trimmed.prefix(120))
    }
}

/// 待办勾选切换结果
public struct TodoToggleOutcome: Sendable, Equatable {
    public let item: TodoItem
    public let becameCompleted: Bool
    /// 是否符合经济发奖条件（首次完成且未超每日上限）
    public let shouldGrantEconomyReward: Bool
    /// 是否达到当日发奖上限（仅 becameCompleted && !item.rewardClaimed 前为 true 时触发提示）
    public let hitDailyRewardCap: Bool
    public let dailyRewardsUsed: Int
    public let dailyRewardLimit: Int
}

/// 待办轻提醒触发结果（合并防休眠风暴）
public enum TodoReminderTrigger: Sendable, Equatable {
    case none
    case single(TodoItem)
    case mergedSummary([TodoItem])
}

/// 单条元素容错包装：数组中个别坏条目跳过而不拖垮整份 todos.json
struct FailableTodoElement: Decodable {
    let value: TodoItem?

    init(from decoder: Decoder) throws {
        self.value = try? TodoItem(from: decoder)
    }
}

/// 待办整体持久化状态（含当日发奖计数，防反复建删空待办刷星尘币）
public struct TodoState: Codable, Sendable, Equatable {
    public static let defaultDailyRewardLimit: Int = 8
    public static let defaultMaxCompletedRetained: Int = 50
    public static let defaultMaxCompletedAgeDays: Int = 7
    public static let defaultStaleReminderSeconds: TimeInterval = 30 * 60

    public var items: [TodoItem]
    public var lastRewardDayKey: String
    public var dailyRewardCount: Int

    public init(
        items: [TodoItem] = [],
        lastRewardDayKey: String = "",
        dailyRewardCount: Int = 0
    ) {
        self.items = items
        self.lastRewardDayKey = lastRewardDayKey
        self.dailyRewardCount = max(0, dailyRewardCount)
    }

    public init(from decoder: Decoder) throws {
        // 兼容直接存储为纯数组或完整信封对象，并对数组按元素逐条容错解码
        if let container = try? decoder.container(keyedBy: CodingKeys.self) {
            let rawElements = (try? container.decodeIfPresent([FailableTodoElement].self, forKey: .items)) ?? []
            self.items = rawElements.compactMap(\.value)
            self.lastRewardDayKey = (try? container.decodeIfPresent(String.self, forKey: .lastRewardDayKey)) ?? ""
            self.dailyRewardCount = max(0, (try? container.decodeIfPresent(Int.self, forKey: .dailyRewardCount)) ?? 0)
        } else {
            let single = try decoder.singleValueContainer()
            let rawElements = try single.decode([FailableTodoElement].self)
            self.items = rawElements.compactMap(\.value)
            self.lastRewardDayKey = ""
            self.dailyRewardCount = 0
        }
    }

    public static let empty = TodoState()

    /// 当前未完成条目（重要优先，再按创建时间倒序；次日温和顺延无逾期惩罚）
    public var activeItems: [TodoItem] {
        items
            .filter { !$0.isCompleted }
            .sorted { lhs, rhs in
                if lhs.isPriority != rhs.isPriority { return lhs.isPriority }
                return lhs.createdAt > rhs.createdAt
            }
    }

    public var pendingCount: Int {
        items.reduce(0) { $0 + ($1.isCompleted ? 0 : 1) }
    }

    /// 今日已完成条目（按完成时间倒序，供可折叠区域清爽展示）
    public func completedTodayItems(now: Date = Date(), calendar: Calendar = .current) -> [TodoItem] {
        items
            .filter { item in
                guard item.isCompleted else { return false }
                let date = item.completedAt ?? item.createdAt
                return calendar.isDate(date, inSameDayAs: now)
            }
            .sorted { ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt) }
    }

    public func rewardsUsedToday(now: Date = Date(), calendar: Calendar = .current) -> Int {
        let key = Self.dayKey(for: now, calendar: calendar)
        return lastRewardDayKey == key ? dailyRewardCount : 0
    }

    @discardableResult
    public mutating func addItem(
        title: String,
        category: TodoCategory = .today,
        isPriority: Bool = false,
        remindAt: Date? = nil,
        now: Date = Date()
    ) -> TodoItem? {
        let clean = TodoItem.normalizeTitle(title)
        guard !clean.isEmpty else { return nil }
        let item = TodoItem(
            title: clean,
            category: category,
            isPriority: isPriority,
            isCompleted: false,
            rewardClaimed: false,
            remindAt: remindAt,
            reminderFired: false,
            createdAt: now,
            completedAt: nil
        )
        items.insert(item, at: 0)
        return item
    }

    @discardableResult
    public mutating func toggleCompleted(
        id: UUID,
        now: Date = Date(),
        dailyRewardLimit: Int = TodoState.defaultDailyRewardLimit,
        calendar: Calendar = .current
    ) -> TodoToggleOutcome? {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return nil }
        let todayKey = Self.dayKey(for: now, calendar: calendar)
        if lastRewardDayKey != todayKey {
            lastRewardDayKey = todayKey
            dailyRewardCount = 0
        }

        var item = items[idx]
        if item.isCompleted {
            // 取消勾选：零惩罚，不回收已发奖励，也不重置 rewardClaimed 防再刷
            item.isCompleted = false
            item.completedAt = nil
            items[idx] = item
            return TodoToggleOutcome(
                item: item,
                becameCompleted: false,
                shouldGrantEconomyReward: false,
                hitDailyRewardCap: false,
                dailyRewardsUsed: dailyRewardCount,
                dailyRewardLimit: dailyRewardLimit
            )
        } else {
            item.isCompleted = true
            item.completedAt = now
            // 已完成项屏蔽后续轻提醒
            if item.remindAt != nil {
                item.reminderFired = true
            }
            var grantEconomy = false
            var hitCap = false
            if !item.rewardClaimed {
                if dailyRewardCount < max(1, dailyRewardLimit) {
                    item.rewardClaimed = true
                    dailyRewardCount += 1
                    grantEconomy = true
                } else {
                    // 达当日上限后仍标记此条已领过防隔天补刷，但照常播庆祝反馈
                    item.rewardClaimed = true
                    hitCap = true
                }
            }
            items[idx] = item
            pruneOldCompleted(now: now, calendar: calendar)
            return TodoToggleOutcome(
                item: item,
                becameCompleted: true,
                shouldGrantEconomyReward: grantEconomy,
                hitDailyRewardCap: hitCap,
                dailyRewardsUsed: dailyRewardCount,
                dailyRewardLimit: dailyRewardLimit
            )
        }
    }

    @discardableResult
    public mutating func togglePriority(id: UUID) -> TodoItem? {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return nil }
        items[idx].isPriority.toggle()
        return items[idx]
    }

    /// 修改或清除定时提醒（修改时间后自动重置 reminderFired = false）
    @discardableResult
    public mutating func updateReminder(id: UUID, remindAt: Date?) -> TodoItem? {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return nil }
        items[idx].remindAt = remindAt
        items[idx].reminderFired = false
        return items[idx]
    }

    @discardableResult
    public mutating func deleteItem(id: UUID) -> TodoItem? {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return nil }
        return items.remove(at: idx)
    }

    /// 评估到期轻提醒：已完成跳过；合盖休眠/重启导致多条或超 30 分钟旧提醒合并为单条摘要防轰炸
    public mutating func evaluateDueReminders(
        now: Date = Date(),
        staleMergeThresholdSeconds: TimeInterval = TodoState.defaultStaleReminderSeconds
    ) -> TodoReminderTrigger {
        var dueIndices: [Int] = []
        for idx in items.indices {
            let item = items[idx]
            guard !item.isCompleted, !item.reminderFired, let due = item.remindAt else { continue }
            if due <= now {
                dueIndices.append(idx)
            }
        }
        guard !dueIndices.isEmpty else { return .none }

        var firedItems: [TodoItem] = []
        var hasStaleItem = false
        for idx in dueIndices {
            items[idx].reminderFired = true
            let item = items[idx]
            firedItems.append(item)
            if let due = item.remindAt, now.timeIntervalSince(due) > staleMergeThresholdSeconds {
                hasStaleItem = true
            }
        }
        firedItems.sort { ($0.remindAt ?? $0.createdAt) < ($1.remindAt ?? $1.createdAt) }

        if firedItems.count > 1 || hasStaleItem {
            return .mergedSummary(firedItems)
        }
        return .single(firedItems[0])
    }

    /// 已完成条目滚动裁剪：保留最近 7 天且最多 50 条，防止 todos.json 长期膨胀
    public mutating func pruneOldCompleted(
        now: Date = Date(),
        maxDays: Int = TodoState.defaultMaxCompletedRetained > 0 ? TodoState.defaultMaxCompletedAgeDays : 7,
        maxCount: Int = TodoState.defaultMaxCompletedRetained,
        calendar: Calendar = .current
    ) {
        let cutoff = calendar.date(byAdding: .day, value: -max(1, maxDays), to: now) ?? now.addingTimeInterval(-7 * 86400)
        let active = items.filter { !$0.isCompleted }
        let completed = items
            .filter { item in
                guard item.isCompleted else { return false }
                let ref = item.completedAt ?? item.createdAt
                return ref >= cutoff
            }
            .sorted { ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt) }
            .prefix(max(1, maxCount))
        items = active + completed
    }

    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
    }
}
