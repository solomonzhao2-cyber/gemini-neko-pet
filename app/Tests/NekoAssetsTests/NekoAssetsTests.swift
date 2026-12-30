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

    @Test("三角色全部 54 张 WebP 静态图可原生解码且生成有效 Alpha 穿透掩码")
    @MainActor
    func decodesAll54WebPImagesWithValidAlphaMasks() {
        let folders = ["gemini", "claude", "gpt"]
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
        #expect(verifiedCount == 54)
    }

    @Test("portraitImage 仅加载单张头像并缓存，绝不触发 18 帧精灵包解码")
    @MainActor
    func portraitImageDoesNotTriggerFullSpritePack() {
        let loader = PetAssetLoader()
        #expect(!loader.hasLoadedSpritePack)

        for persona in [PersonaVoice.neko, .lady, .dragon] {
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
        for persona in [PersonaVoice.neko, .lady, .dragon, .neko] {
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
        for skin in ["gemini_daily", "claude_daily", "gpt_daily"] {
            #expect(PetAssetLoader.loadStageImage(folder: "skins", stem: skin) != nil)
        }
        #expect(PetAssetLoader.loadStageImage(folder: "coming", stem: "silhouette") != nil)
    }

    @Test("追玩具专用图：三个角色一张不少")
    @MainActor
    func chaseFramesAreComplete() {
        for (persona, count) in [(PersonaVoice.neko, 36), (.lady, 36), (.dragon, 31)] {
            #expect(PetAssetLoader.chaseFrames(for: persona).count == count)
            #expect(Set(PetAssetLoader.chaseFrameNames(for: persona)).count == count)
        }
        #expect(PetAssetLoader.sharedImage(stem: "toy_feather") != nil)
    }

    @Test("Claude 和 GPT 追玩具一路用到的图都在名单里，名单里也没有用不上的")
    @MainActor
    func chaseFramesMatchNames() {
        let size = CGSize(width: 180, height: 220), bounds = CGRect(x: 0, y: 0, width: 1400, height: 800)
        #expect(PersonaVoice.lady.makeToyChase() is PetStrollChase)
        #expect(PersonaVoice.dragon.makeToyChase() is PetGlideChase)
        #expect(PersonaVoice.neko.makeToyChase() is PetPlayfulChase)
        for persona in [PersonaVoice.lady, .dragon] {
        var chase = persona.makeToyChase()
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
}
