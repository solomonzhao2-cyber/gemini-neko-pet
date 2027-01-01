import AppKit
import Foundation
import Testing
@testable import NekoAssets
import NekoCore

@Suite("NekoAssets WebP 素材解码、穿透掩码与轻量头像缓存测试")
struct NekoAssetsTests {
    private static let requiredStates = [
        "idle", "blink", "working", "thinking", "celebrating", "apologizing",
        "waiting", "headpat", "sleepy", "dragged", "special", "special2", "special3",
        "moon", "swing", "ready", "leap", "catch"
    ]

    @Test("四角色全部 72 张 WebP 静态图可原生解码且生成有效 Alpha 穿透掩码")
    @MainActor
    func decodesAll72WebPImagesWithValidAlphaMasks() {
        let folders = ["gemini", "claude", "gpt", "deepseek"]
        var verifiedCount = 0
        for folder in folders {
            for state in Self.requiredStates {
                let image = PetAssetLoader.loadStageImage(folder: folder, stem: state)
                #expect(image != nil, "缺少或无法解码 \(folder)/\(state).webp")
                guard let image else { continue }

                var rect = NSRect(origin: .zero, size: image.size)
                let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
                #expect(cg != nil, "\(folder)/\(state).webp 缺少 CGImage 像素数据")
                if let cg {
                    #expect(cg.width == 540 && cg.height == 620, "\(folder)/\(state).webp 尺寸异常: \(cg.width)x\(cg.height)")
                }

                let mask = AlphaHitMask(from: image, size: 64, spriteInsetRatio: 0.05)
                #expect(mask.hasOpaquePixels, "\(folder)/\(state).webp 掩码为空")
                // 角色立绘居中，中心点必命中不透明区域，极端左上角透明留白必穿透
                #expect(mask.isHit(nx: 0.50, nyTopDown: 0.50, expandCells: 1), "\(folder)/\(state).webp 中心未命中")
                #expect(!mask.isHit(nx: 0.0, nyTopDown: 0.0, expandCells: 0), "\(folder)/\(state).webp 左上角透明区误命中")
                verifiedCount += 1
            }
        }
        #expect(verifiedCount == 72)
    }

    @Test("portraitImage 仅加载单张头像并缓存，绝不触发 18 帧精灵包解码")
    @MainActor
    func portraitImageDoesNotTriggerFullSpritePack() {
        let loader = PetAssetLoader()
        #expect(!loader.hasLoadedSpritePack)

        for persona in [PersonaVoice.neko, .lady, .dragon, .whale] {
            let first = loader.portraitImage(for: persona)
            let second = loader.portraitImage(for: persona)
            #expect(first != nil)
            #expect(first === second)
            #expect(!loader.hasLoadedSpritePack, "读取 \(persona) 头像不应加载完整精灵包")
        }

        // 显式加载精灵包后再释放缓存
        loader.litePersona = .neko
        let pack = loader.spritePack()
        #expect(loader.hasLoadedSpritePack)
        #expect(pack.nativePoses.count == 18)
        #expect(pack.mask(for: .idle)?.hasOpaquePixels == true)

        loader.releaseCache()
        #expect(!loader.hasLoadedSpritePack)
        // 释放整包缓存后头像依然可用且不回弹整包
        #expect(loader.portraitImage(for: .neko) != nil)
        #expect(!loader.hasLoadedSpritePack)
    }

    @Test("简洁模式换角色后，每个姿势都换成那个人自己的图")
    @MainActor
    func litePackFollowsPersona() {
        let loader = PetAssetLoader()
        for persona in [PersonaVoice.neko, .lady, .dragon, .whale, .neko] {
            loader.litePersona = persona
            let pack = loader.spritePack()
            let folder = PetAssetLoader.liteFolder(for: persona)
            #expect(pack.nativePoses.count == 18)
            for pose in pack.nativePoses {
                let own = PetAssetLoader.loadStageImage(folder: folder, stem: pose.rawValue)
                #expect(own != nil)
                #expect(pack.image(for: pose)?.tiffRepresentation == own?.tiffRepresentation, "\(folder)/\(pose.rawValue) 用错了图")
            }
        }
    }

    @Test("皮肤预览图与人影图仍可通过 PNG 回退路径正常加载")
    @MainActor
    func pngFallbackStillLoadsSkinsAndSilhouette() {
        for skin in ["gemini_daily", "claude_daily", "gpt_daily", "deepseek_daily"] {
            #expect(PetAssetLoader.loadStageImage(folder: "skins", stem: skin) != nil)
        }
        #expect(PetAssetLoader.loadStageImage(folder: "coming", stem: "silhouette") != nil)
    }

    @Test("追玩具专用图：前三角色一张不少，大肥鱼首期安全退回蹦跳兜底")
    @MainActor
    func chaseFramesAreComplete() {
        for (persona, count) in [(PersonaVoice.neko, 36), (.lady, 36), (.dragon, 31)] {
            #expect(PetAssetLoader.chaseFrames(for: persona).count == count)
            #expect(Set(PetAssetLoader.chaseFrameNames(for: persona)).count == count)
        }
        #expect(PetAssetLoader.chaseFrameNames(for: .whale).isEmpty)
        #expect(PetAssetLoader.chaseFrames(for: .whale).isEmpty)
        #expect(PersonaVoice.whale.makeToyChase() == nil)
        #expect(PetAssetLoader.sharedImage(stem: "toy_feather") != nil)
    }

    @Test("动画版散步与思考侧身序列帧完整且可后台预解码（含大肥鱼 27 张散步与 22 张低头思考）")
    @MainActor
    func strollAndThinkingFramesAreCompleteAndPredecoded() {
        for (persona, count) in [(PersonaVoice.neko, 21), (.lady, 27), (.dragon, 22), (.whale, 27)] {
            #expect(PetAssetLoader.strollFrameNames(for: persona).count == count)
            let decoded = PetAssetLoader.loadStrollCGImages(for: persona)
            #expect(decoded.count == count)
            for (name, cg) in decoded {
                #expect(cg.width == 540 && cg.height == 620, "\(persona)/chase/\(name).webp 尺寸异常: \(cg.width)x\(cg.height)")
            }
            let images = PetAssetLoader.strollFrames(for: persona)
            #expect(images.count == count)
        }

        // 大肥鱼已补齐 22 张侧身低头思考帧（pace00..19 + side + front）；其余角色过渡期返回空并走零轮询降级
        #expect(PetAssetLoader.hasThinkingPaceFrames(for: .whale))
        #expect(PetAssetLoader.thinkingPaceFrameNames(for: .whale).count == 22)
        let thinkDecoded = PetAssetLoader.loadThinkingPaceCGImages(for: .whale)
        #expect(thinkDecoded.count == 22)
        for (name, cg) in thinkDecoded {
            #expect(cg.width == 540 && cg.height == 620, "deepseek/think/\(name).webp 尺寸异常: \(cg.width)x\(cg.height)")
        }
        #expect(PetAssetLoader.thinkingPaceFrames(for: .whale).count == 22)
        for persona in [PersonaVoice.neko, .lady, .dragon] {
            #expect(!PetAssetLoader.hasThinkingPaceFrames(for: persona))
            #expect(PetAssetLoader.thinkingPaceFrameNames(for: persona).isEmpty)
            #expect(PetAssetLoader.loadThinkingPaceCGImages(for: persona).isEmpty)
        }
    }

    @Test("Claude 和 GPT 追玩具一路用到的图都在名单里，名单里也没有用不上的")
    @MainActor
    func chaseFramesMatchNames() {
        let size = CGSize(width: 180, height: 220), bounds = CGRect(x: 0, y: 0, width: 1400, height: 800)
        #expect(PersonaVoice.lady.makeToyChase() is PetStrollChase)
        #expect(PersonaVoice.dragon.makeToyChase() is PetGlideChase)
        #expect(PersonaVoice.neko.makeToyChase() is PetPlayfulChase)
        for persona in [PersonaVoice.lady, .dragon] {
        guard var chase = persona.makeToyChase() else {
            Issue.record("\(persona) 应提供专用追玩具状态机")
            continue
        }
        var at = CGPoint.zero
        var seen: Set<String> = []
        for i in 0..<900 {
            let toy = CGPoint(x: i < 450 ? 500 : 10, y: 90)
            at = chase.step(ground: at, toy: toy, size: size, bounds: bounds, scale: 0.3, canJump: true, dt: 1.0 / 30)
            seen.insert(chase.frameName)
        }
        #expect(seen == Set(PetAssetLoader.chaseFrameNames(for: persona)))
        }
    }

    @Test("大肥鱼 49 张侧身散步与低头思考帧像素对齐：零贴边、身高接地齐平且身体水平居中防翻转跳变")
    @MainActor
    func deepseekSideFramesPassPixelGeometryAndAlignmentGate() {
        let chase = PetAssetLoader.loadStrollCGImages(for: .whale)
        let think = PetAssetLoader.loadThinkingPaceCGImages(for: .whale)
        #expect(chase.count == 27)
        #expect(think.count == 22)

        func inspect(_ cg: CGImage, label: String, checkCenteredBody: Bool) {
            let w = cg.width
            let h = cg.height
            #expect(w == 540 && h == 620, "\(label) 尺寸异常")
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            let cs = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            guard let ctx = CGContext(
                data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: bitmapInfo
            ) else {
                Issue.record("\(label) 无法创建像素上下文")
                return
            }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

            let alphaThreshold: UInt8 = 12
            var minY = h
            var maxY = -1
            var headSumX = 0.0
            var headCount = 0
            var shoeSumX = 0.0
            var shoeCount = 0
            var borderLeak = false

            for y in 0..<h {
                for x in 0..<w {
                    let a = rgba[(y * w + x) * 4 + 3]
                    if a > alphaThreshold {
                        if x < 2 || x >= w - 2 || y < 2 || y >= h - 2 {
                            borderLeak = true
                        }
                        if y < minY { minY = y }
                        if y > maxY { maxY = y }
                        if y >= 50 && y < 250 {
                            headSumX += Double(x)
                            headCount += 1
                        }
                        if y >= 540 {
                            shoeSumX += Double(x)
                            shoeCount += 1
                        }
                    }
                }
            }

            #expect(!borderLeak, "\(label) 存在 2px 边界贴边像素")
            #expect(minY >= 12 && minY <= 24, "\(label) y_top 偏离基准身高 [12,24]: \(minY)")
            #expect(maxY >= 590 && maxY <= 599, "\(label) y_bot 偏离接地基线 [590,599]: \(maxY)")
            if checkCenteredBody {
                let headCX = headSumX / Double(max(1, headCount))
                let shoeCX = shoeSumX / Double(max(1, shoeCount))
                #expect(headCX >= 262.0 && headCX <= 278.0, "\(label) 头部水平质心偏移: \(headCX)")
                #expect(shoeCX >= 262.0 && shoeCX <= 278.0, "\(label) 鞋底水平质心偏移: \(shoeCX)")
            }
        }

        for (name, cg) in chase {
            inspect(cg, label: "deepseek/chase/\(name).webp", checkCenteredBody: name != "front")
        }
        for (name, cg) in think {
            inspect(cg, label: "deepseek/think/\(name).webp", checkCenteredBody: name != "front")
        }
    }

    @Test("hasCompleteSequence 缺失任一单帧返回 false，完整序列返回 true")
    func hasCompleteSequenceValidatesAllFrames() throws {
        let names = PetAssetLoader.thinkingPaceFrameNames(for: .whale)
        #expect(names.count == 22)
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("neko-seq-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        #expect(!PetAssetLoader.hasCompleteSequence(in: tmpDir, names: []))
        #expect(!PetAssetLoader.hasCompleteSequence(in: tmpDir, names: names))

        // 只写前 21 帧（缺最后一帧 front.webp）：必须判定不完整，杜绝 4Hz 后台解码风暴
        for name in names.dropLast() {
            FileManager.default.createFile(atPath: tmpDir.appendingPathComponent("\(name).webp").path, contents: Data([0x00]))
        }
        #expect(!PetAssetLoader.hasCompleteSequence(in: tmpDir, names: names))

        // 补齐最后一帧后通过
        FileManager.default.createFile(atPath: tmpDir.appendingPathComponent("\(names.last!).webp").path, contents: Data([0x00]))
        #expect(PetAssetLoader.hasCompleteSequence(in: tmpDir, names: names))
    }

    @Test("大肥鱼干饭四口收碗、6 段添饭/续碗/吃撑视频及四角色 16 段通用日常/惊醒视频完整非空")
    @MainActor
    func deepseekEatClipsAndAllCommonWakeClipsAreComplete() throws {
        let loader = PetAssetLoader()

        // 1) 四角色通用日常（伸懒腰/捧脸看你/哼小曲）+ 打盹惊醒 16 段小视频完整非空
        #expect(PetAssetLoader.commonAndWakeClipNames.count == 4)
        for persona in [PersonaVoice.neko, .lady, .dragon, .whale] {
            loader.litePersona = persona
            let pack = loader.spritePack()
            for pose in [PetSpritePose.stretch, .peek, .hum] {
                let url = pack.clip(for: pose)
                #expect(url != nil, "缺少 \(persona)/anim/\(pose.rawValue).mov")
                if let url {
                    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
                    #expect(size > 50_000, "\(persona)/\(url.lastPathComponent) 体积异常过小: \(size)")
                }
                // 静态简洁模式安全回退 .idle
                #expect(pack.image(for: pose) != nil)
            }
            let wakeURL = pack.extraClip(named: "wake_startle")
            #expect(wakeURL != nil, "缺少 \(persona)/anim/wake_startle.mov")
            if let wakeURL {
                let size = (try? FileManager.default.attributesOfItem(atPath: wakeURL.path)[.size] as? NSNumber)?.intValue ?? 0
                #expect(size > 30_000, "\(persona)/wake_startle.mov 体积异常过小: \(size)")
            }
        }

        // 2) 大肥鱼 4 口吃完收碗主视频 + 6 段木饭铲添饭/光速续碗/吃撑拒绝小视频完整非空
        loader.litePersona = .whale
        let whalePack = loader.spritePack()
        for pose in [PetSpritePose.special, .special2] {
            let url = whalePack.clip(for: pose)
            #expect(url != nil, "缺少 deepseek/anim/\(pose.rawValue).mov")
            if let url {
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
                #expect(size > 100_000, "\(url.lastPathComponent) 体积异常过小: \(size)")
            }
        }
        #expect(PetAssetLoader.whaleEatTransitionClipNames.count == 6)
        for clipName in PetAssetLoader.whaleEatTransitionClipNames {
            let url = whalePack.extraClip(named: clipName)
            #expect(url != nil, "缺少大肥鱼过场视频 deepseek/anim/\(clipName).mov")
            if let url {
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
                #expect(size > 50_000, "\(url.lastPathComponent) 体积异常过小: \(size)")
            }
        }

        // 3) 双子猫娘（Gemini）8 段小鱼干投喂过场、4 口啃光与吃撑拒绝小视频完整非空
        loader.litePersona = .neko
        let nekoPack = loader.spritePack()
        #expect(PetAssetLoader.nekoFishClipNames.count == 8)
        for clipName in PetAssetLoader.nekoFishClipNames {
            let url = nekoPack.extraClip(named: clipName)
            #expect(url != nil, "缺少双子猫娘小鱼干视频 gemini/anim/\(clipName).mov")
            if let url {
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
                #expect(size > 50_000, "\(url.lastPathComponent) 体积异常过小: \(size)")
            }
        }
    }
}
