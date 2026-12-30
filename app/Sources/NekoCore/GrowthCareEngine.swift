import Foundation

/// 久坐计时与多部位点戳互动引擎（由 PetStateStore 统一协调）
struct GrowthCareEngine {
    var headpatCount: Int = 0
    var lastHeadpatAt: Date?
    var lastSedentaryResetAt: Date

    private static let headpatReplies: [String] = [
        "呜喵～再摸头耳朵要融化啦 ♥",
        "干嘛突然摸人家头啦…好吧给你摸一下喵～",
        "哈基米充能完毕！摸头可以加速写代码哦 ✦",
        "蹭蹭主人～今天的代码一定会一把过喵！",
        "呼噜呼噜…有你在旁边敲代码真安心喵 ♥"
    ]

    init(now: Date) {
        self.lastSedentaryResetAt = now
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
    }

    mutating func handlePoke(region: String, config: AppConfig, now: Date) -> PokeOutcome? {
        if let last = lastHeadpatAt, now.timeIntervalSince(last) < config.headpatCooldownSeconds {
            return nil
        }

        headpatCount += 1
        lastHeadpatAt = now

        let normalized = region.lowercased()
        let title: String
        let reply: String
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

        let voiceKey: VoicePhraseKey = (headpatCount % 2 == 1) ? .headpat1 : .headpat2
        let duration = min(3.8, config.bubbleDisplaySeconds)

        return PokeOutcome(
            title: title,
            reply: reply,
            voiceKey: voiceKey,
            soundCue: .headpat,
            bubbleDuration: duration
        )
    }
}
