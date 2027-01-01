import Foundation
import Testing
@testable import NekoCore

@Suite("角色口吻")
struct PersonaVoiceTests {
    private var ladyConfig: AppConfig {
        var c = AppConfig.default
        c.renderMode = .vrm
        c.selectedVRMModel = PersonaVoice.ladyModelFilename
        return c
    }

    private var dragonConfig: AppConfig {
        var c = ladyConfig
        c.selectedVRMModel = PersonaVoice.dragonModelFilename
        return c
    }

    private var whaleConfig: AppConfig {
        var c = ladyConfig
        c.selectedVRMModel = PersonaVoice.whaleModelFilename
        return c
    }

    @Test("选了大肥鱼，3D、动画版、简洁模式与语音接口都切到鲸娘口吻和名字")
    func whaleFollowsModel() {
        #expect(whaleConfig.personaVoice == .whale)
        #expect(PersonaVoice.whale.callName == "大肥鱼")
        #expect(PersonaVoice.whale.inlineName == "大肥鱼")
        #expect(PersonaVoice.whale.voiceFolderName == "deepseek")
        #expect(PersonaVoice.whale.makeToyChase() == nil)
        var c = whaleConfig
        c.renderMode = .lite
        #expect(c.personaVoice == .whale)
        c.renderMode = .sprite
        #expect(c.personaVoice == .whale)
        #expect(c.animatesChibi)
        #expect(c.shown.personaVoice == .whale)
        let prompt = QuickChatPromptBuilder.buildSystemPrompt(persona: .whale, localContext: nil)
        #expect(prompt.contains("「大肥鱼」"))
        #expect(!prompt.contains("「Claude」"))
        #expect(!prompt.contains("「GPT」"))
        #expect(PersonaVoice.whale.adapt("猫娘轻聊") == "大肥鱼轻聊")
    }

    @Test("选了 GPT 娘，3D 和简洁模式都用她的口吻和名字")
    func dragonFollowsModel() {
        #expect(dragonConfig.personaVoice == .dragon)
        #expect(PersonaVoice.dragon.callName == "GPT")
        #expect(PersonaVoice.dragon.inlineName == " GPT ")
        #expect(PersonaVoice.neko.inlineName == "猫娘")
        var c = dragonConfig
        c.renderMode = .lite
        #expect(c.personaVoice == .dragon)
        c.renderMode = .sprite
        #expect(c.personaVoice == .dragon)
        let prompt = QuickChatPromptBuilder.buildSystemPrompt(persona: .dragon, localContext: nil)
        #expect(prompt.contains("「GPT」"))
        #expect(!prompt.contains("「Claude」"))
    }

    @Test func oldLadyModelKeepsLadyVoice() {
        var c = AppConfig()
        c.renderMode = .vrm
        c.selectedVRMModel = PersonaVoice.oldLadyModelFilename
        #expect(c.personaVoice == .lady)
        c.selectedVRMModel = "gemini_tripo.vrm"
        #expect(c.personaVoice == .neko)
    }

    @Test("和服只是皮肤，说话还是 Gemini 娘")
    func kimonoKeepsGeminiVoice() {
        var c = ladyConfig
        c.selectedVRMModel = VRMModelCatalog.kimonoModelFilename
        #expect(c.personaVoice == .neko)
    }

    @Test("选了 Claude 娘，3D 和简洁模式都换口吻")
    func personaFollowsModel() {
        #expect(AppConfig.default.personaVoice == .neko)
        #expect(ladyConfig.personaVoice == .lady)
        var c = ladyConfig
        c.selectedVRMModel = "gemini_tripo.vrm"
        #expect(c.personaVoice == .neko)
        c = ladyConfig
        c.renderMode = .sprite
        #expect(c.personaVoice == .lady)
        c.renderMode = .lite
        #expect(c.personaVoice == .lady)
    }

    @Test("选动画版时三个人都播自己的 Q 版动画，选 3D 就是真 3D；旧的 Live2D 存档换到 3D")
    func chibiOnlyWhenChosen() throws {
        var c = dragonConfig
        c.displayMode = .desktopFloat
        c.renderMode = .vrm
        #expect(!c.animatesChibi)
        #expect(c.shown == c)
        c.renderMode = .sprite
        #expect(c.animatesChibi)
        #expect(c.shown.renderMode == .lite)
        #expect(c.shown.personaVoice == .dragon)
        c.renderMode = .lite
        #expect(!c.animatesChibi)
        var lady = ladyConfig
        lady.renderMode = .sprite
        #expect(lady.animatesChibi)
        #expect(lady.shown.renderMode == .lite)
        #expect(lady.shown.personaVoice == .lady)
        var gemini = AppConfig.default
        gemini.renderMode = .sprite
        #expect(gemini.animatesChibi)
        #expect(gemini.shown.personaVoice == .neko)
        #expect(try JSONDecoder().decode(RenderMode.self, from: Data(#""auto""#.utf8)) == .vrm)
    }

    @Test("招牌动作的台词各说各的，非猫娘角色不带猫味")
    func signatureLinesFitPersona() {
        for v in [PersonaVoice.neko, .lady, .dragon, .whale] {
            for pose in LitePose.signatures {
                let lines = v.signatureLines(for: pose)
                #expect(!lines.isEmpty)
                for line in lines where v != .neko {
                    #expect(!(line.title + line.body).contains("喵"))
                    #expect(v.adapt(line.body) == line.body)
                    if v == .lady { #expect(!(line.title + line.body).contains("尾巴")) }
                }
            }
            #expect(v.signatureLines(for: .idle).isEmpty)
        }
    }

    @Test("去掉句尾口癖，正常词不动")
    func stripsCatchphrase() {
        let v = PersonaVoice.lady
        #expect(v.adapt("Codex 正在等待你的权限确认喵～") == "Codex 正在等待你的权限确认。")
        #expect(v.adapt("任务完成啦，主人快来看喵！") == "任务完成啦，你快来看！")
        #expect(v.adapt("买喵喵机打印纸") == "买喵喵机打印纸")
        #expect(PersonaVoice.neko.adapt("快来看喵～") == "快来看喵～")
    }

    @Test("AI 原话里的用词不改")
    func keepsAgentWording() {
        #expect(PersonaVoice.lady.adapt("给猫娘的尾巴加了动画，主人公也改好了", quotesAgent: true) == "给猫娘的尾巴加了动画，主人公也改好了")
        // 我们自己写的默认提醒语也带着来源，「主人」要换掉
        #expect(PersonaVoice.dragon.adapt("任务完成啦，主人快来看喵！", quotesAgent: true) == "任务完成啦，你快来看！")
    }

    @Test("摸头、捏脸、顺毛、抓玩具的气泡都没有猫娘口吻", arguments: [PersonaVoice.lady, .dragon, .whale])
    func interactionLinesHaveNoCatTalk(persona: PersonaVoice) {
        let cfg: AppConfig
        switch persona {
        case .lady: cfg = ladyConfig
        case .dragon: cfg = dragonConfig
        case .whale: cfg = whaleConfig
        case .neko: cfg = .default
        }
        let store = PetStateStore(config: cfg)
        var lines: [String] = []
        var now = Date()
        for region in ["head", "head", "head", "head", "head", "face", "tail", "body"] {
            now += 60
            _ = store.handlePoke(region: region, now: now)
            if let b = store.snapshot(now: now).bubble { lines += [b.title, b.body] }
        }
        #expect(lines.count == 16)
        now += 60
        if let petB = store.triggerContinuousPetting(now: now).snapshot.bubble { lines += [petB.title, petB.body] }
        now += 60
        if let toyB = store.rewardToyCatch(toyName: "逗猫棒", now: now).snapshot.bubble { lines += [toyB.title, toyB.body] }
        for line in lines {
            for word in ["喵", "猫", "主人", "人家", "呼噜", "哈基米"] { #expect(!line.contains(word), "\(line)") }
            // Claude 娘没有尾巴，GPT 娘有龙尾
            if persona == .lady { #expect(!line.contains("尾巴"), "\(line)") }
        }
    }
}
