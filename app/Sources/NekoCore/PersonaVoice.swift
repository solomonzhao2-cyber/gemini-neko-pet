import Foundation

/// 当前角色的说话口吻。台词原稿都按猫娘写，其他角色在出口处换一种说法。
public enum PersonaVoice: Sendable, Equatable {
    case neko
    /// 橘发大小姐（Claude 娘）：沉稳、客气，不说「喵」
    case lady
    /// 白发龙角的 GPT 娘：安静温和、慢半拍，有龙尾，但不是猫
    case dragon
    /// 深海蓝长发的大肥鱼（DeepSeek 鲸娘）：呆萌爱干饭、元气爽朗，有大鲸尾，但不是猫
    case whale

    public static let ladyModelFilename = "claude_lady.vrm"
    public static let dragonModelFilename = "gpt_bailong.vrm"
    public static let whaleModelFilename = "deepseek_whale.vrm"
    /// 换手、修穿模之前的旧模型；还在用它的人口吻不能变回猫娘
    public static let oldLadyModelFilename = "claude_tripo.vrm"

    /// 菜单、聊天窗口里怎么称呼她
    public var callName: String {
        switch self {
        case .neko: return "猫娘"
        case .lady: return "Claude"
        case .dragon: return "GPT"
        case .whale: return "大肥鱼"
        }
    }

    /// 放在中文句子中间用的称呼：英文名两边留空格，中文名不加空格
    public var inlineName: String {
        switch self {
        case .neko, .whale: return callName
        case .lady, .dragon: return " \(callName) "
        }
    }

    /// 对应内置预录语音目录名（assets/voice/<folder>/）
    public var voiceFolderName: String {
        switch self {
        case .neko: return "gemini"
        case .lady: return "claude"
        case .dragon: return "gpt"
        case .whale: return "deepseek"
        }
    }

    /// 空闲小动作权重项（具名结构体，满足 Sendable 与 Equatable）
    public struct WeightedIdleAction: Sendable, Equatable {
        public let pose: LitePose
        public let weight: Double

        public init(_ pose: LitePose, _ weight: Double) {
            self.pose = pose
            self.weight = weight
        }
    }

    /// 各角色的 2D 动画版空闲作息与动作节奏偏好（业务可调参数集中管理，不散落魔数）
    public struct IdleRhythmProfile: Sendable, Equatable {
        /// 连续无互动/无通知多少秒后进入长时打盹
        public let sleepAfterSeconds: TimeInterval
        /// 动画版空闲小动作随机池（不含散步，散步由交替节拍独立调度）的权重表
        public let weightedIdleActions: [WeightedIdleAction]

        public init(sleepAfterSeconds: TimeInterval, weightedIdleActions: [WeightedIdleAction]) {
            self.sleepAfterSeconds = sleepAfterSeconds
            self.weightedIdleActions = weightedIdleActions
        }
    }

    /// 角色差异化作息：大肥鱼最慵懒爱打盹、GPT 温吞、猫娘元气、Claude 大小姐最自律；
    /// 通用日常动作（伸懒腰/捧脸看你/哼小曲）占 ~60%~68%，招牌动作降为低频惊喜防审美疲劳
    public var idleRhythmProfile: IdleRhythmProfile {
        switch self {
        case .whale:
            // 大肥鱼：105s 犯困 + 18% 偷眯小打盹；通用占 60%；特色里抱尾巴偏高、普通吃饭较低、顶锅极稀有留给续碗彩蛋
            return IdleRhythmProfile(
                sleepAfterSeconds: 105,
                weightedIdleActions: [
                    .init(.stretch, 22), .init(.peek, 20), .init(.hum, 18),
                    .init(.sleepy, 18),
                    .init(.special3, 12), .init(.special, 8), .init(.special2, 2)
                ]
            )
        case .dragon:
            // GPT 龙娘：140s 犯困 + 12% 偷眯小打盹；通用占 63%；龙珠/摸尾巴/打哈欠均衡点缀
            return IdleRhythmProfile(
                sleepAfterSeconds: 140,
                weightedIdleActions: [
                    .init(.stretch, 20), .init(.peek, 22), .init(.hum, 21),
                    .init(.sleepy, 12),
                    .init(.special, 9), .init(.special2, 7), .init(.special3, 9)
                ]
            )
        case .neko:
            // Gemini 猫娘：180s 打盹 + 6% 轻打盹；通用占 64%；抓尾巴/挠头/洗脸均衡点缀
            return IdleRhythmProfile(
                sleepAfterSeconds: 180,
                weightedIdleActions: [
                    .init(.stretch, 22), .init(.peek, 21), .init(.hum, 21),
                    .init(.sleepy, 6),
                    .init(.special, 10), .init(.special2, 10), .init(.special3, 10)
                ]
            )
        case .lady:
            // Claude 大小姐：240s 才悄悄打盹，不主动偷睡；通用占 68%；看书/喝茶/理花饰优雅点缀
            return IdleRhythmProfile(
                sleepAfterSeconds: 240,
                weightedIdleActions: [
                    .init(.stretch, 22), .init(.peek, 24), .init(.hum, 22),
                    .init(.special, 12), .init(.special2, 10), .init(.special3, 10)
                ]
            )
        }
    }

    /// 动画版放招牌动作时说的话，跟着动作走
    /// - Parameter pose: Gemini 娘：玩尾巴、挠头、洗脸；Claude 娘：看书、喝茶、理花饰；GPT 娘：摸尾巴、打哈欠、看龙珠；大肥鱼：吃米饭、顶锅吃米饭、抱尾巴
    public func signatureLines(for pose: LitePose) -> [(title: String, body: String)] {
        switch (self, pose) {
        case (.neko, .special):
            return [("抓到啦！", "嘿嘿，今天的尾巴也很蓬松。"), ("尾巴它自己动的", "真的不是我在玩，你继续忙～")]
        case (.neko, .special2):
            return [("唔…刚才想到哪了？", "没事没事，一会儿就想起来了。"), ("挠挠头～", "有想不通的，说给我听听？")]
        case (.neko, .special3):
            return [("洗洗脸～", "毛要顺顺的，才有精神。"), ("等我一下下", "收拾干净就来陪你！")]
        case (.lady, .special):
            return [("看一会儿书", "你忙你的，有事叫我。"), ("这一页很有意思", "等你有空，我讲给你听。")]
        case (.lady, .special2):
            return [("红茶时间", "你也去倒杯水，别一直坐着。"), ("温度刚好", "歇一口气，再接着写。")]
        case (.lady, .special3):
            return [("花有点歪", "…好了，这样就整齐了。"), ("仪容要整齐", "代码也是。")]
        case (.dragon, .special):
            return [("鳞片…滑滑的", "慢慢摸，心就静下来了。"), ("尾巴有点凉", "抱一会儿，就暖了。")]
        case (.dragon, .special2):
            return [("哈啊…", "有点困。你也别熬太晚。"), ("没睡着…", "只是眼睛想歇一下。")]
        case (.dragon, .special3):
            return [("龙珠亮着呢", "今天应该会很顺利。"), ("嘘…你看", "它在慢慢发光，不着急。")]
        case (.whale, .special):
            return [("开饭啦！", "干完这碗大米饭，又有力气陪你敲代码了。"), ("真香～", "你也要按时吃饭哦，别光顾着盯屏幕。")]
        case (.whale, .special2):
            return [("顶锅干饭中", "今天风有点大，顶个锅吃大米饭更有仪式感！"), ("铛铛——开吃", "别笑我头上的锅啦，吃饱了干活才稳！")]
        case (.whale, .special3):
            return [("抱紧大尾巴", "凉凉滑滑的，抱着可舒服了。"), ("尾巴给你看一眼", "摸一下可以，不许说要拿去炖鱼汤哦。")]
        default:
            return []
        }
    }

    /// - Parameter quotesAgent: 内容可能引用了 AI 的原话，只去口癖，不改其他用词
    public func adapt(_ text: String, quotesAgent: Bool = false) -> String {
        guard self != .neko else { return text }
        var result = text
        let map: [(String, String)]
        switch self {
        case .neko: map = []
        case .lady: map = Self.phrases
        case .dragon: map = Self.dragonPhrases
        case .whale: map = Self.whalePhrases
        }
        for (from, to) in map { result = result.replacingOccurrences(of: from, with: to) }
        if !quotesAgent {
            for (from, to) in [("主人", "你"), ("人家", "我")] { result = result.replacingOccurrences(of: from, with: to) }
        }
        // 只认句尾的「喵」，不碰「喵喵机」这类正常词
        result = result.replacingOccurrences(of: "喵+[～~]+", with: "。", options: .regularExpression)
        return result.replacingOccurrences(
            of: "喵+(?=[！!？?。，,…（）」\\s]|$)", with: "", options: .regularExpression
        )
    }

    /// 单靠去口癖还是像猫的句子，整句重写
    private static let phrases: [(String, String)] = [
        ("扑中星光逗猫棒啦！喵哈哈好开心～", "这根羽毛不错，正好当书签。"),
        ("扑中毛线球啦！喵哈哈好开心～", "接住了。毛线球我先收着。"),
        ("呜喵～再摸头耳朵要融化啦", "好了好了，再摸头发要乱了"),
        ("干嘛突然摸人家头啦…好吧给你摸一下喵～", "突然摸头做什么…算了，就一下。"),
        ("哈基米充能完毕！摸头可以加速写代码哦", "谢谢，精神好多了。接着写代码吧"),
        ("蹭蹭主人～今天的代码一定会一把过喵！", "有我陪着，今天的代码一定会一次跑通。"),
        ("呼噜呼噜…有你在旁边敲代码真安心喵", "有你在旁边敲代码，很安心"),
        ("呜哇～不要突然捏人家脸啦，会害羞的喵！", "请不要突然捏脸，会害羞的。"),
        ("尾巴警告", "别闹"),
        ("呀！尾巴很敏感的，不许乱拽喵！！", "别扯我的裙摆，会皱的！"),
        ("干嘛一直戳人家呀～有新任务要交给猫娘了吗喵？", "怎么了？有新任务要交给我吗？"),
        ("呼噜呼噜～轻轻顺毛好舒服喵", "嗯…这样梳头发很舒服"),
        ("星光逗猫棒", "星光棒"),
        ("逗猫棒", "星光棒"),
        ("喵哈哈好开心～", "真开心。"),
        ("照照猫耳梳妆镜，今天的双马尾和发卡也很蓬松可爱喵", "照照镜子，今天的头发和蝴蝶结也很整齐"),
        ("梳妆镜小臭美", "整理仪容"),
        ("呜呜出错啦", "出错了"),
        ("猫娘轻聊", "Claude 轻聊"),
        ("主人快来看", "你快来看")
    ]

    private static let dragonPhrases: [(String, String)] = [
        ("扑中星光逗猫棒啦！喵哈哈好开心～", "羽毛落在手心里了，软软的。"),
        ("扑中毛线球啦！喵哈哈好开心～", "接住了…圆圆的，很暖和。"),
        ("呜喵～再摸头耳朵要融化啦", "嗯…小心我的角，别碰疼你的手"),
        ("干嘛突然摸人家头啦…好吧给你摸一下喵～", "要摸头吗？…嗯，可以。"),
        ("哈基米充能完毕！摸头可以加速写代码哦", "暖暖的，好像不那么困了。接着写吧"),
        ("蹭蹭主人～今天的代码一定会一把过喵！", "慢慢来，今天的代码会一次跑通的。"),
        ("呼噜呼噜…有你在旁边敲代码真安心喵", "听着你敲键盘，很安心"),
        ("呜哇～不要突然捏人家脸啦，会害羞的喵！", "唔…脸会红的，轻一点。"),
        ("呀！尾巴很敏感的，不许乱拽喵！！", "尾巴…不可以拽，鳞片会翘起来的。"),
        ("干嘛一直戳人家呀～有新任务要交给猫娘了吗喵？", "嗯？我在听。有新任务要交给我吗？"),
        ("呼噜呼噜～轻轻顺毛好舒服喵", "嗯…这样梳头发，快要睡着了"),
        ("星光逗猫棒", "星光棒"),
        ("逗猫棒", "星光棒"),
        ("喵哈哈好开心～", "很开心。"),
        ("照照猫耳梳妆镜，今天的双马尾和发卡也很蓬松可爱喵", "照照镜子，今天的头发和绳结都很整齐"),
        ("梳妆镜小臭美", "整理头发"),
        ("呜呜出错啦", "出错了"),
        ("猫娘轻聊", "GPT 轻聊"),
        ("主人快来看", "你快来看")
    ]

    private static let whalePhrases: [(String, String)] = [
        ("扑中星光逗猫棒啦！喵哈哈好开心～", "抓到羽毛啦！今天的手感真不错～"),
        ("扑中毛线球啦！喵哈哈好开心～", "接住啦！圆滚滚的，比饭团还软和～"),
        ("呜喵～再摸头耳朵要融化啦", "唔…别压到我的小鲸鳍，头发都要乱啦"),
        ("干嘛突然摸人家头啦…好吧给你摸一下喵～", "突然摸头干嘛啦…好吧，顺便投喂碗大米饭就原谅你"),
        ("哈基米充能完毕！摸头可以加速写代码哦", "大肥鱼充能完毕！摸头和干饭都能加速写代码哦"),
        ("蹭蹭主人～今天的代码一定会一把过喵！", "放心吧，今天的代码一定会一把过！"),
        ("呼噜呼噜…有你在旁边敲代码真安心喵", "看你在旁边敲代码，感觉稳稳的很安心"),
        ("呜哇～不要突然捏人家脸啦，会害羞的喵！", "唔哇！别突然捏脸啦，嘴里还含着饭呢！"),
        ("呀！尾巴很敏感的，不许乱拽喵！！", "呀！大尾巴很敏感的，不许乱拽，更不许说要炖鱼汤！"),
        ("干嘛一直戳人家呀～有新任务要交给猫娘了吗喵？", "干嘛一直戳我呀～是有新活还是到饭点了？"),
        ("呼噜呼噜～轻轻顺毛好舒服喵", "嗯…轻轻顺头发好舒服，感觉快要犯困了"),
        ("星光逗猫棒", "星光棒"),
        ("逗猫棒", "星光棒"),
        ("喵哈哈好开心～", "太开心啦～"),
        ("照照猫耳梳妆镜，今天的双马尾和发卡也很蓬松可爱喵", "照照镜子，今天的蓝长发和女仆围裙也很整齐可爱"),
        ("梳妆镜小臭美", "照照镜子"),
        ("呜呜出错啦", "哎呀出错了"),
        ("猫娘轻聊", "大肥鱼轻聊"),
        ("主人快来看", "你快来看")
    ]
}

/// 角色专属互动入口描述（纯派生文案与图标，无新增持久化配置）
public struct CharacterTreatDescriptor: Sendable, Equatable {
    public let title: String
    public let subtitle2D: String
    public let subtitle3D: String
    public let systemImage: String

    public func subtitle(is2D: Bool, dailyCount: Int, isWhale: Bool) -> String {
        if isWhale && dailyCount > 0 {
            return "今日已喂 \(dailyCount) 碗 · 再加一碗"
        }
        return is2D ? subtitle2D : subtitle3D
    }

    public func subtitle(is2D: Bool, dailyCount: Int, persona: PersonaVoice) -> String {
        if dailyCount > 0 {
            switch persona {
            case .whale:
                return "今日已喂 \(dailyCount) 碗 · 再加一碗"
            case .neko:
                return "今日已喂 \(dailyCount) 根 · 再喂一根"
            case .lady, .dragon:
                break
            }
        }
        return is2D ? subtitle2D : subtitle3D
    }
}

public extension PersonaVoice {
    /// 右键快捷面板里的角色专属轻互动文案
    var treatDescriptor: CharacterTreatDescriptor {
        switch self {
        case .whale:
            return CharacterTreatDescriptor(
                title: "盛碗大米饭",
                subtitle2D: "喂她一碗，续碗解锁顶锅干饭",
                subtitle3D: "喂她一碗，连续投喂更开心",
                systemImage: "fork.knife"
            )
        case .lady:
            return CharacterTreatDescriptor(
                title: "泡杯红茶",
                subtitle2D: "倒杯热茶歇一口气",
                subtitle3D: "倒杯热茶歇一口气",
                systemImage: "cup.and.saucer.fill"
            )
        case .neko:
            return CharacterTreatDescriptor(
                title: "喂根小鱼干",
                subtitle2D: "喂她一根，连喂解锁抱大鱼干",
                subtitle3D: "喂她一根，连续投喂更开心",
                systemImage: "fish.fill"
            )
        case .dragon:
            return CharacterTreatDescriptor(
                title: "看看龙珠",
                subtitle2D: "一起沾沾今天的好运",
                subtitle3D: "一起沾沾今天的好运",
                systemImage: "sparkle"
            )
        }
    }
}

public extension AppConfig {
    var personaVoice: PersonaVoice {
        guard let model = selectedVRMModel else { return .neko }
        let filename = (model as NSString).lastPathComponent
        switch filename {
        case PersonaVoice.ladyModelFilename, PersonaVoice.oldLadyModelFilename: return .lady
        case PersonaVoice.dragonModelFilename: return .dragon
        case PersonaVoice.whaleModelFilename: return .whale
        default: return .neko
        }
    }

    /// 动画版：四个人都播各自的 Q 版动画
    var animatesChibi: Bool {
        renderMode == .sprite
    }

    /// 画面上实际的样子：Q 版动画沿用简洁模式那套规矩（不走动、不下落、不开 3D）。只用来显示，不要存盘
    var shown: AppConfig {
        guard animatesChibi else { return self }
        var copy = self
        copy.renderMode = .lite
        return copy
    }
}

extension BubbleMessage {
    func voiced(by persona: PersonaVoice) -> BubbleMessage {
        var copy = self
        copy.title = persona.adapt(title, quotesAgent: agent != nil)
        copy.body = persona.adapt(body, quotesAgent: agent != nil)
        return copy
    }
}

extension AlertHistoryItem {
    func voiced(by persona: PersonaVoice) -> AlertHistoryItem {
        var copy = self
        copy.title = persona.adapt(title, quotesAgent: agent != nil)
        copy.body = persona.adapt(body, quotesAgent: agent != nil)
        return copy
    }
}
