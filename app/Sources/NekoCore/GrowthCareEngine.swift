import Foundation

/// 成长经验、陪伴计时、久坐与多部位点戳互动引擎（由 PetStateStore 统一协调）
struct GrowthCareEngine {
    var growthXP: Int
    var headpatCount: Int = 0
    var lastHeadpatAt: Date?
    var lastSedentaryResetAt: Date
    var lastCompanionAwardAt: Date

    private static let headpatReplies: [String] = [
        "呜喵～再摸头耳朵要融化啦 ♥",
        "干嘛突然摸人家头啦…好吧给你摸一下喵～",
        "哈基米充能完毕！摸头可以加速写代码哦 ✦",
        "蹭蹭主人～今天的代码一定会一把过喵！",
        "呼噜呼噜…有你在旁边敲代码真安心喵 ♥"
    ]

    init(config: AppConfig, now: Date) {
        self.growthXP = max(0, config.growthXP)
        self.lastSedentaryResetAt = now
        self.lastCompanionAwardAt = now
    }

    mutating func syncConfig(_ newConfig: AppConfig) {
        self.growthXP = max(0, newConfig.growthXP)
    }

    func currentProgress(config: AppConfig) -> PetGrowthProgress {
        let natural = PetGrowthSelection.naturalStage(
            forXP: growthXP,
            maidenThreshold: config.maidenGrowthXPThreshold,
            matureThreshold: config.matureGrowthXPThreshold
        )
        let effective = config.growthSelection.resolvedStage(
            forXP: growthXP,
            maidenThreshold: config.maidenGrowthXPThreshold,
            matureThreshold: config.matureGrowthXPThreshold
        )
        let nextXP: Int?
        switch natural {
        case .kitten:
            nextXP = config.maidenGrowthXPThreshold
        case .maiden:
            nextXP = config.matureGrowthXPThreshold
        case .mature:
            nextXP = nil
        }
        return PetGrowthProgress(
            xp: growthXP,
            naturalStage: natural,
            effectiveStage: effective,
            nextStageXP: nextXP,
            selection: config.growthSelection
        )
    }

    /// 增加成长经验并检测是否触发跨阶段自然进化
    mutating func awardGrowthXP(_ delta: Int, config: AppConfig) -> (updatedXP: Int?, evolvedStage: PetGrowthStage?) {
        guard delta > 0 else { return (nil, nil) }
        let before = currentProgress(config: config)
        growthXP += delta
        let after = currentProgress(config: config)
        let evolved: PetGrowthStage? = (after.naturalStage > before.naturalStage && after.effectiveStage > before.effectiveStage)
            ? after.effectiveStage
            : nil
        return (growthXP, evolved)
    }

    mutating func evaluateCompanionTick(config: AppConfig, now: Date) -> (updatedXP: Int?, evolvedStage: PetGrowthStage?)? {
        let interval = max(30.0, config.companionTickSeconds)
        guard now.timeIntervalSince(lastCompanionAwardAt) >= interval else {
            return nil
        }
        let ticks = Int(now.timeIntervalSince(lastCompanionAwardAt) / interval)
        guard ticks > 0 else { return nil }
        lastCompanionAwardAt = lastCompanionAwardAt.addingTimeInterval(Double(ticks) * interval)
        return awardGrowthXP(ticks * config.xpPerCompanionTick, config: config)
    }

    func isSedentaryDue(config: AppConfig, now: Date) -> Bool {
        guard config.sedentaryReminderEnabled else { return false }
        let interval = max(60.0, config.sedentaryReminderIntervalSeconds)
        return now.timeIntervalSince(lastSedentaryResetAt) >= interval
    }

    mutating func resetSedentaryTimer(now: Date) {
        lastSedentaryResetAt = now
    }

    struct PokeOutcome {
        let title: String
        let reply: String
        let voiceKey: VoicePhraseKey
        let soundCue: SoundCue
        let bubbleDuration: TimeInterval
        let evolvedStage: PetGrowthStage?
        let updatedXP: Int?
    }

    mutating func handlePoke(region: String, config: AppConfig, now: Date) -> PokeOutcome? {
        if let last = lastHeadpatAt, now.timeIntervalSince(last) < config.headpatCooldownSeconds {
            return nil
        }

        headpatCount += 1
        lastHeadpatAt = now
        let growthResult = awardGrowthXP(config.xpPerHeadpat, config: config)

        let normalized = region.lowercased()
        var title: String
        var reply: String
        switch normalized {
        case "face":
            title = "捏捏脸蛋 ♥"
            reply = "呜哇～不要突然捏人家脸啦，会害羞的喵！"
        case "tail":
            title = "尾巴警告 ✦"
            reply = "呀！尾巴很敏感的，不许乱拽喵！！"
        case "body":
            title = "戳戳互动 ♪"
            reply = "干嘛一直戳人家呀～有新任务要交给猫娘了吗喵？"
        default:
            title = "摸头互动 ♥"
            reply = Self.headpatReplies[(headpatCount - 1) % Self.headpatReplies.count]
        }

        if let stage = growthResult.evolvedStage {
            title = stage.evolutionBubbleTitle
            reply = stage.evolutionBubbleBody
        }

        let voiceKey: VoicePhraseKey = (growthResult.evolvedStage != nil)
            ? .stopOk
            : ((headpatCount % 2 == 1) ? .headpat1 : .headpat2)
        let duration = min(growthResult.evolvedStage != nil ? 6.5 : 3.8, config.bubbleDisplaySeconds)

        return PokeOutcome(
            title: title,
            reply: reply,
            voiceKey: voiceKey,
            soundCue: growthResult.evolvedStage != nil ? .completion : .headpat,
            bubbleDuration: duration,
            evolvedStage: growthResult.evolvedStage,
            updatedXP: growthResult.updatedXP
        )
    }
}
