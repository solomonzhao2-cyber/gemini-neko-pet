import AppKit
import Foundation
import NekoCore

/// 原生 2D 精灵动画帧枚举（Lv.1 Q 版全套 14 帧已齐备；其余阶段按优雅回退链无缝兼容）
enum PetSpritePose: String, CaseIterable, Hashable, Sendable {
    case idle = "idle"
    case blinkHalf = "blink_half"
    case blink = "blink"
    case talkSmall = "talk_small"
    case talkOpen = "talk"
    case headpat = "headpat"
    case thinking = "thinking"
    case coding1 = "working"
    case coding2 = "coding_2"
    case celebrating = "celebrating"
    case apologizing = "apologizing"
    case walk1 = "walk_1"
    case walk2 = "walk_2"
    case dragged = "dragged"
    case sleepy = "sleepy"

    /// 缺失帧时的优先回退顺序，确保 Lv.2/Lv.3 尚未铺满全帧时也 100% 流畅不崩
    var fallbackChain: [PetSpritePose] {
        switch self {
        case .idle: return []
        case .blinkHalf: return [.blink, .idle]
        case .blink: return [.idle]
        case .talkSmall: return [.talkOpen, .idle]
        case .talkOpen: return [.idle]
        case .headpat: return [.blink, .celebrating, .idle]
        case .thinking: return [.coding1, .idle]
        case .coding1: return [.idle]
        case .coding2: return [.coding1, .idle]
        case .celebrating: return [.idle]
        case .apologizing: return [.idle]
        case .walk1: return [.walk2, .idle]
        case .walk2: return [.walk1, .idle]
        case .dragged: return [.apologizing, .idle]
        case .sleepy: return [.blink, .idle]
        }
    }
}

/// 单个成长阶段的完整 2D 精灵包（含预计算的逐帧 64×64 Alpha 穿透掩码）
struct StageSpritePack {
    let stage: PetGrowthStage
    let frames: [PetSpritePose: NSImage]
    let masks: [PetSpritePose: AlphaHitMask]
    /// 实际存在于磁盘的原始姿势集合（用于判断是否拥有真正的双帧迈步/敲键盘等）
    let nativePoses: Set<PetSpritePose>

    func image(for pose: PetSpritePose) -> NSImage? {
        if let direct = frames[pose] { return direct }
        for fallback in pose.fallbackChain {
            if let img = frames[fallback] { return img }
        }
        return frames[.idle]
    }

    func mask(for pose: PetSpritePose) -> AlphaHitMask? {
        if let direct = masks[pose] { return direct }
        for fallback in pose.fallbackChain {
            if let m = masks[fallback] { return m }
        }
        return masks[.idle]
    }

    func hasNative(_ pose: PetSpritePose) -> Bool {
        nativePoses.contains(pose)
    }
}

/// 猫娘多阶段多帧透明精灵加载器（按当前活跃成长阶段按需加载并释放非活跃阶段，守住超省内存底线）
@MainActor
final class PetAssetLoader {
    private var loadedStage: PetGrowthStage?
    private var activePack: StageSpritePack?
    private var legacyCache: [PetMood: NSImage] = [:]

    init() {
        preloadLegacyFallback()
    }

    /// 获取指定阶段的完整精灵包；切换阶段时释放旧阶段位图缓存，避免三阶 40+ 帧常驻吃内存
    func spritePack(for stage: PetGrowthStage) -> StageSpritePack {
        if loadedStage == stage, let pack = activePack {
            return pack
        }
        let pack = buildPack(for: stage)
        loadedStage = stage
        activePack = pack
        return pack
    }

    /// 兼容接口：返回单张默认立绘
    func image(for stage: PetGrowthStage, mood: PetMood) -> NSImage? {
        let pack = spritePack(for: stage)
        let pose: PetSpritePose
        switch mood {
        case .idle: pose = .idle
        case .thinking: pose = .thinking
        case .coding: pose = .coding1
        case .celebrating: pose = .celebrating
        case .apologizing: pose = .apologizing
        }
        return pack.image(for: pose) ?? legacyCache[mood] ?? legacyCache[.idle]
    }

    private func buildPack(for stage: PetGrowthStage) -> StageSpritePack {
        var frames: [PetSpritePose: NSImage] = [:]
        var masks: [PetSpritePose: AlphaHitMask] = [:]
        var nativePoses = Set<PetSpritePose>()

        for pose in PetSpritePose.allCases {
            if let img = loadStageImage(stage: stage, stem: pose.rawValue) {
                frames[pose] = img
                masks[pose] = AlphaHitMask(from: img, size: 64, spriteInsetRatio: 0.05)
                nativePoses.insert(pose)
            }
        }

        // 若某阶段目录缺失，用旧版 assets/neko/ 兜底保证绝不白屏
        if frames.isEmpty {
            let legacyMapping: [(PetSpritePose, PetMood)] = [
                (.idle, .idle),
                (.thinking, .thinking),
                (.coding1, .coding),
                (.celebrating, .celebrating),
                (.apologizing, .apologizing)
            ]
            for (pose, mood) in legacyMapping {
                if let img = legacyCache[mood] ?? legacyCache[.idle] {
                    frames[pose] = img
                    masks[pose] = AlphaHitMask(from: img, size: 64, spriteInsetRatio: 0.05)
                }
            }
        }

        return StageSpritePack(
            stage: stage,
            frames: frames,
            masks: masks,
            nativePoses: nativePoses
        )
    }

    private func preloadLegacyFallback() {
        for mood in [PetMood.idle, .thinking, .coding, .celebrating, .apologizing] {
            if let img = loadLegacyImage(for: mood) {
                legacyCache[mood] = img
            }
        }
    }

    private func loadStageImage(stage: PetGrowthStage, stem: String) -> NSImage? {
        let relPath = "\(stage.assetFolder)/\(stem).png"
        for dir in candidateDirectories(subpath: "neko_v2") {
            let fileURL = dir.appendingPathComponent(relPath)
            if FileManager.default.fileExists(atPath: fileURL.path),
               let image = NSImage(contentsOf: fileURL) {
                return image
            }
        }
        return nil
    }

    private func loadLegacyImage(for mood: PetMood) -> NSImage? {
        let filename = "\(mood.rawValue).png"
        for dir in candidateDirectories(subpath: "neko") {
            let fileURL = dir.appendingPathComponent(filename)
            if FileManager.default.fileExists(atPath: fileURL.path),
               let image = NSImage(contentsOf: fileURL) {
                return image
            }
        }
        return nil
    }

    private func candidateDirectories(subpath: String) -> [URL] {
        var dirs: [URL] = []
        if let resourceURL = Bundle.main.resourceURL {
            dirs.append(resourceURL.appendingPathComponent(subpath, isDirectory: true))
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        dirs.append(cwd.appendingPathComponent("assets/\(subpath)", isDirectory: true))
        dirs.append(cwd.deletingLastPathComponent().appendingPathComponent("assets/\(subpath)", isDirectory: true))

        if let execURL = Bundle.main.executableURL {
            var cursor = execURL.deletingLastPathComponent()
            for _ in 0..<5 {
                dirs.append(cursor.appendingPathComponent("assets/\(subpath)", isDirectory: true))
                cursor = cursor.deletingLastPathComponent()
            }
        }
        return dirs
    }
}
