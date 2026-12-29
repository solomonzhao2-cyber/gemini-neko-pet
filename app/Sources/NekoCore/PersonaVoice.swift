import Foundation

/// 当前角色的说话口吻。台词原稿都按猫娘写，其他角色在出口处换一种说法。
public enum PersonaVoice: Sendable, Equatable {
    case neko
    /// 橘发大小姐（Claude 娘）：沉稳、客气，不说「喵」
    case lady
    /// 白发龙角的 GPT 娘：安静温和、慢半拍，有龙尾，但不是猫
    case dragon

    public static let ladyModelFilename = "claude_lady.vrm"
    public static let dragonModelFilename = "gpt_bailong.vrm"
    /// 换手、修穿模之前的旧模型；还在用它的人口吻不能变回猫娘
    public static let oldLadyModelFilename = "claude_tripo.vrm"

    /// 菜单、聊天窗口里怎么称呼她
    public var callName: String {
        switch self {
        case .neko: return "猫娘"
        case .lady: return "Claude 娘"
        case .dragon: return "GPT 娘"
        }
    }

    /// 动画版放招牌动作时说的话，跟着动作走
    /// - Parameter pose: Gemini 娘：玩尾巴、挠头、洗脸；Claude 娘：看书、喝茶、理花饰；GPT 娘：摸尾巴、打哈欠、看龙珠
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
        default:
            return []
        }
    }

    /// - Parameter quotesAgent: 内容可能引用了 AI 的原话，只去口癖，不改其他用词
    public func adapt(_ text: String, quotesAgent: Bool = false) -> String {
        guard self != .neko else { return text }
        var result = text
        for (from, to) in self == .dragon ? Self.dragonPhrases : Self.phrases { result = result.replacingOccurrences(of: from, with: to) }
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
        ("好舒服喵～解锁", "很舒服。解锁"),
        ("喵哈哈好开心～", "真开心。"),
        ("猫娘陪你拿下它", "我陪你拿下它"),
        ("猫娘会在旁边安静陪跑", "我会在旁边安静陪着"),
        ("快看看猫娘戴上好不好看喵", "快看看我戴上好不好看"),
        ("咔嚓咔嚓～小鱼干最香啦，谢谢主人投喂喵！", "小鱼干？味道意外地不错，谢谢你。"),
        ("唔哇～入口即化", "入口即化"),
        ("吸溜～冰冰甜甜", "冰冰甜甜"),
        ("照照猫耳梳妆镜，今天的双马尾和发卡也很蓬松可爱喵", "照照镜子，今天的头发和蝴蝶结也很整齐"),
        ("梳妆镜小臭美", "整理仪容"),
        ("小猫娘报到喵～一起努力写代码长大吧！", "初次见面，请多关照。一起努力写代码吧！"),
        ("哇咿～托主人的福，人家从 Q 版长成元气形态啦喵！", "托你的福，我长大了一些。"),
        ("呜呜出错啦", "出错了"),
        ("猫娘轻聊", "Claude 娘轻聊"),
        ("主人快来看", "你快来看")
    ]

    private static let dragonPhrases: [(String, String)] = [
        ("呜喵～再摸头耳朵要融化啦", "嗯…小心我的角，别碰疼你的手"),
        ("干嘛突然摸人家头啦…好吧给你摸一下喵～", "要摸头吗？…嗯，可以。"),
        ("哈基米充能完毕！摸头可以加速写代码哦", "暖暖的，好像不那么困了。接着写吧"),
        ("蹭蹭主人～今天的代码一定会一把过喵！", "慢慢来，今天的代码会一次跑通的。"),
        ("呼噜呼噜…有你在旁边敲代码真安心喵", "听着你敲键盘，很安心"),
        ("呜哇～不要突然捏人家脸啦，会害羞的喵！", "唔…脸会红的，轻一点。"),
        ("呀！尾巴很敏感的，不许乱拽喵！！", "尾巴…不可以拽，鳞片会翘起来的。"),
        ("干嘛一直戳人家呀～有新任务要交给猫娘了吗喵？", "嗯？我在听。有新任务要交给我吗？"),
        ("呼噜呼噜～轻轻顺毛好舒服喵", "嗯…这样梳头发，快要睡着了"),
        ("好舒服喵～解锁", "很舒服。解锁"),
        ("喵哈哈好开心～", "很开心。"),
        ("猫娘陪你拿下它", "我陪你慢慢拿下它"),
        ("猫娘会在旁边安静陪跑", "我会在旁边安静陪着"),
        ("快看看猫娘戴上好不好看喵", "帮我看看，戴着好看吗"),
        ("咔嚓咔嚓～小鱼干最香啦，谢谢主人投喂喵！", "小鱼干…脆脆的，很好吃。谢谢你。"),
        ("唔哇～入口即化", "入口即化"),
        ("吸溜～冰冰甜甜", "冰冰甜甜"),
        ("照照猫耳梳妆镜，今天的双马尾和发卡也很蓬松可爱喵", "照照镜子，今天的头发和绳结都很整齐"),
        ("梳妆镜小臭美", "整理头发"),
        ("小猫娘报到喵～一起努力写代码长大吧！", "你好，我来了。以后一起慢慢写代码吧。"),
        ("哇咿～托主人的福，人家从 Q 版长成元气形态啦喵！", "托你的福，我长大了一点。"),
        ("呜呜出错啦", "出错了"),
        ("猫娘轻聊", "GPT 娘轻聊"),
        ("主人快来看", "你快来看")
    ]
}

public extension AppConfig {
    var personaVoice: PersonaVoice {
        guard let model = selectedVRMModel else { return .neko }
        let filename = (model as NSString).lastPathComponent
        switch filename {
        case PersonaVoice.ladyModelFilename, PersonaVoice.oldLadyModelFilename: return .lady
        case PersonaVoice.dragonModelFilename: return .dragon
        default: return .neko
        }
    }

    /// 动画版：三个人都播各自的 Q 版动画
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
