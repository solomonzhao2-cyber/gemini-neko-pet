import AppKit
import Foundation
import ImageIO
import NekoCore

/// 原生 2D 精灵动画帧枚举（每个角色 18 帧静态图 + 15 段循环小视频，缺帧按回退链无缝兼容）
public enum PetSpritePose: String, CaseIterable, Hashable, Sendable {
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
    /// 等你确认
    case waiting = "waiting"
    /// 各人的三个招牌动作
    case special = "special"
    case special2 = "special2"
    case special3 = "special3"
    /// 全角色通用的 3 个日常小动作（仅动画版播 .mov，静态简洁模式安全回退 .idle）
    case stretch = "common_stretch"
    case peek = "common_peek"
    case hum = "common_hum"
    /// 坐月亮、荡秋千
    case moon = "moon"
    case swing = "swing"
    /// 追玩具：蹲下蓄力、跃起；抱住毛线球
    case ready = "ready"
    case leap = "leap"
    case hug = "catch"

    /// 缺失帧时的优先回退顺序
    public var fallbackChain: [PetSpritePose] {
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
        case .waiting: return [.thinking, .idle]
        case .moon: return [.sleepy, .idle]
        case .hug: return [.celebrating, .idle]
        case .special, .special2, .special3, .stretch, .peek, .hum, .swing, .ready, .leap: return [.idle]
        }
    }
}

/// 单个角色的完整 2D 精灵包（含预计算的逐帧 64×64 Alpha 穿透掩码）
public struct StageSpritePack {
    public let frames: [PetSpritePose: NSImage]
    public let masks: [PetSpritePose: AlphaHitMask]
    /// 实际存在于磁盘的原始姿势集合
    public let nativePoses: Set<PetSpritePose>
    /// 会动的版本（带透明的循环小视频），没有就是空的
    public var clips: [PetSpritePose: URL] = [:]
    /// 角色专属的额外一次性过场小视频（按文件名索引，例如大肥鱼接碗 / 光速扒光续碗）
    public var extraClips: [String: URL] = [:]

    public init(
        frames: [PetSpritePose: NSImage],
        masks: [PetSpritePose: AlphaHitMask],
        nativePoses: Set<PetSpritePose>,
        clips: [PetSpritePose: URL] = [:],
        extraClips: [String: URL] = [:]
    ) {
        self.frames = frames
        self.masks = masks
        self.nativePoses = nativePoses
        self.clips = clips
        self.extraClips = extraClips
    }

    public func image(for pose: PetSpritePose) -> NSImage? {
        if let direct = frames[pose] { return direct }
        for fallback in pose.fallbackChain {
            if let img = frames[fallback] { return img }
        }
        return frames[.idle]
    }

    public func mask(for pose: PetSpritePose) -> AlphaHitMask? {
        if let direct = masks[pose] { return direct }
        for fallback in pose.fallbackChain {
            if let m = masks[fallback] { return m }
        }
        return masks[.idle]
    }

    public func clip(for pose: PetSpritePose) -> URL? {
        // 待着那段自己会眨眼
        clips[pose == .blink ? .idle : pose]
    }

    public func extraClip(named name: String) -> URL? {
        extraClips[name]
    }

    public func hasNative(_ pose: PetSpritePose) -> Bool {
        nativePoses.contains(pose)
    }
}

/// 猫娘多角色 Q 版透明精灵加载器（按当前活跃角色按需加载并释放非活跃缓存，守住省内存底线）
@MainActor
public final class PetAssetLoader {
    /// 3D 正常运行期间占位空精灵包（避免无谓解码 18 张图片 + AlphaHitMask 常驻主进程内存）
    public static let emptyPack = StageSpritePack(frames: [:], masks: [:], nativePoses: [], clips: [:])

    /// 用哪个角色的 Q 版图；nil 时默认回退 gemini
    public var litePersona: PersonaVoice?
    private var loadedFolder: String?
    private var activePack: StageSpritePack?
    /// 独立轻量头像缓存（仅缓存单张 idle 图，绝不拉起整套 18 帧精灵包与 AlphaHitMask）
    private var portraitCache: [PersonaVoice: NSImage] = [:]
    /// 按角色缓存思考侧身序列帧存在性探测结果（每角色最多探盘一次，杜绝过渡期前三角色 4Hz 刷盘）
    private static var thinkingPaceAvailabilityCache: [PersonaVoice: Bool] = [:]

    /// 当前是否已加载整套 2D 精灵包（供单测核验 3D 态头像调用零整包加载）
    public var hasLoadedSpritePack: Bool { activePack != nil }

    public init() {}

    nonisolated public static func liteFolder(for persona: PersonaVoice) -> String {
        switch persona {
        case .neko: return "gemini"
        case .lady: return "claude"
        case .dragon: return "gpt"
        case .whale: return "deepseek"
        }
    }

    /// 获取当前角色的完整精灵包；切换角色时释放旧位图缓存，避免多角色常驻吃内存
    public func spritePack() -> StageSpritePack {
        let folder = litePersona.map(Self.liteFolder) ?? "gemini"
        if loadedFolder == folder, let pack = activePack {
            return pack
        }
        let pack = buildPack(folder: folder)
        loadedFolder = folder
        activePack = pack
        return pack
    }

    /// 释放 2D 位图缓存（3D 正常运行期无需常驻 18 张图片 + AlphaHitMask）
    public func releaseCache() {
        loadedFolder = nil
        activePack = nil
    }

    /// 仅加载并缓存当前角色的单张头像（idle），避免偏好设置/轻聊打开时把 18 张 Q 版图与穿透掩码全部解码进内存
    public func portraitImage(for persona: PersonaVoice) -> NSImage? {
        if let cached = portraitCache[persona] {
            return cached
        }
        let image = Self.loadStageImage(folder: Self.liteFolder(for: persona), stem: PetSpritePose.idle.rawValue)
        if let image {
            portraitCache[persona] = image
        }
        return image
    }

    /// 大肥鱼 2D 动画版投喂过场与吃撑拒绝小视频清单（位于 deepseek/anim/<name>.mov）
    nonisolated public static let whaleEatTransitionClipNames: [String] = [
        "eat_serve",
        "eat_serve_pot",
        "eat_refill",
        "eat_refill_upgrade",
        "eat_refill_pot",
        "eat_full"
    ]

    /// 双子猫娘（Gemini）2D 动画版小鱼干投喂过场、4 口啃光与吃撑拒绝小视频清单（位于 gemini/anim/<name>.mov）
    nonisolated public static let nekoFishClipNames: [String] = [
        "fish_serve",
        "fish_serve_big",
        "fish_refill",
        "fish_refill_upgrade",
        "fish_refill_big",
        "fish_eat",
        "fish_eat_big",
        "fish_full"
    ]

    /// 四角色通用日常小动作与打盹惊醒小视频清单（位于 <who>/anim/<name>.mov）
    nonisolated public static let commonAndWakeClipNames: [String] = [
        "common_stretch",
        "common_peek",
        "common_hum",
        "wake_startle"
    ]

    private func buildPack(folder: String) -> StageSpritePack {
        var frames: [PetSpritePose: NSImage] = [:]
        var masks: [PetSpritePose: AlphaHitMask] = [:]
        var nativePoses = Set<PetSpritePose>()
        var clips: [PetSpritePose: URL] = [:]

        for pose in PetSpritePose.allCases {
            if let img = Self.loadStageImage(folder: folder, stem: pose.rawValue) {
                frames[pose] = img
                masks[pose] = AlphaHitMask(from: img, size: 64, spriteInsetRatio: 0.05)
                nativePoses.insert(pose)
            }
            clips[pose] = Self.stageFileURL(folder: folder, name: "anim/\(pose.rawValue).mov")
        }

        var extraClips: [String: URL] = [:]
        if let animDir = Self.resolveAnimDirectory(folder: folder),
           let items = try? FileManager.default.contentsOfDirectory(
               at: animDir,
               includingPropertiesForKeys: nil,
               options: [.skipsHiddenFiles]
           ) {
            for url in items where url.pathExtension.lowercased() == "mov" {
                extraClips[url.deletingPathExtension().lastPathComponent] = url
            }
        }

        return StageSpritePack(
            frames: frames,
            masks: masks,
            nativePoses: nativePoses,
            clips: clips,
            extraClips: extraClips
        )
    }

    private static func resolveAnimDirectory(folder: String) -> URL? {
        candidateDirectories(subpath: "neko_v2")
            .map { $0.appendingPathComponent("\(folder)/anim", isDirectory: true) }
            .first { dir in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir) && isDir.boolValue
            }
    }

    /// 追玩具专用图的名字：一圈跑步或走路，加各个姿势
    public static func chaseFrameNames(for persona: PersonaVoice) -> [String] {
        switch persona {
        case .neko:
            return (0..<20).map { String(format: "run%02d", $0) } + [
                "stand", "stand_blink", "half", "ready", "up", "leap", "leap_high", "fall", "grab", "land", "hold", "raise", "proud", "proud_blink", "brake", "front"
            ]
        case .lady:
            return (0..<26).map { String(format: "walk%02d", $0) } + [
                "side", "side_blink", "front", "half", "touch", "take", "bring", "tuck", "bookmark", "bookmark_blink"
            ]
        case .dragon:
            return (0..<20).map { String(format: "glide%02d", $0) } + [
                "side", "side_blink", "open", "front", "reach", "settle0", "settle1", "settle2", "settle3", "hold", "hold_blink"
            ]
        case .whale:
            // deepseek/chase/ 当前仅含侧身散步帧（walk00..25 + front），不含抓羽毛交互帧，追玩具继续安全退回 ChibiHopChase
            return []
        }
    }

    /// 追玩具专用图；这个角色没有或缺了任何一张都返回空的，退回老的蹦跳
    public static func chaseFrames(for persona: PersonaVoice) -> [String: NSImage] {
        var frames: [String: NSImage] = [:]
        for name in chaseFrameNames(for: persona) {
            guard let url = stageFileURL(folder: liteFolder(for: persona), name: "chase/\(name).webp"), let image = NSImage(contentsOf: url) else { return [:] }
            frames[name] = image
        }
        return frames
    }

    /// 动画版空闲小范围散步所需的轻量移动帧名（不含抓羽毛/炫耀等玩具专用帧）
    nonisolated public static func strollFrameNames(for persona: PersonaVoice) -> [String] {
        switch persona {
        case .neko:
            return (0..<20).map { String(format: "run%02d", $0) } + ["front"]
        case .lady:
            return (0..<26).map { String(format: "walk%02d", $0) } + ["front"]
        case .dragon:
            return (0..<20).map { String(format: "glide%02d", $0) } + ["open", "front"]
        case .whale:
            return (0..<26).map { String(format: "walk%02d", $0) } + ["front"]
        }
    }

    /// 动画版 AI 思考侧身低头慢踱所需的序列帧名（未补齐的角色返回空数组，过渡期原地安静播 thinking.mov）
    nonisolated public static func thinkingPaceFrameNames(for persona: PersonaVoice) -> [String] {
        switch persona {
        case .whale:
            return (0..<20).map { String(format: "pace%02d", $0) } + ["side", "front"]
        case .neko, .lady, .dragon:
            return []
        }
    }

    /// 校验指定目录内是否完整存在全部序列帧 .webp（纯文件存在性校验，可供单测注入临时目录验证缺帧拦截）
    nonisolated public static func hasCompleteSequence(in directory: URL, names: [String]) -> Bool {
        guard !names.isEmpty else { return false }
        let fm = FileManager.default
        return names.allSatisfy { fm.fileExists(atPath: directory.appendingPathComponent("\($0).webp").path) }
    }

    /// 查询该角色磁盘上是否具备完整侧身低头思考序列帧（与 loadThinkingPaceCGImages 同源定位唯一目录并全量校验 22 帧，结果按角色缓存在内存）
    public static func hasThinkingPaceFrames(for persona: PersonaVoice) -> Bool {
        if let cached = thinkingPaceAvailabilityCache[persona] {
            return cached
        }
        let names = thinkingPaceFrameNames(for: persona)
        guard let first = names.first,
              let seqDir = resolveSequenceDirectory(folder: liteFolder(for: persona), subdir: "think", firstFrame: first) else {
            thinkingPaceAvailabilityCache[persona] = false
            return false
        }
        let complete = hasCompleteSequence(in: seqDir, names: names)
        thinkingPaceAvailabilityCache[persona] = complete
        return complete
    }

    /// 后台线程安全预解码散步帧（单次定位 chase 目录并强制解码为 Sendable CGImage，消除主线程 200ms 首帧解码抖动）
    nonisolated public static func loadStrollCGImages(for persona: PersonaVoice) -> [String: CGImage] {
        loadSequenceCGImages(folder: liteFolder(for: persona), subdir: "chase", names: strollFrameNames(for: persona))
    }

    /// 后台线程安全预解码思考低头慢踱帧（单次定位 think 目录并强制解码为 Sendable CGImage）
    nonisolated public static func loadThinkingPaceCGImages(for persona: PersonaVoice) -> [String: CGImage] {
        loadSequenceCGImages(folder: liteFolder(for: persona), subdir: "think", names: thinkingPaceFrameNames(for: persona))
    }

    nonisolated private static func resolveSequenceDirectory(folder: String, subdir: String, firstFrame: String) -> URL? {
        candidateDirectories(subpath: "neko_v2")
            .map { $0.appendingPathComponent("\(folder)/\(subdir)", isDirectory: true) }
            .first(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("\(firstFrame).webp").path) })
    }

    nonisolated private static func loadSequenceCGImages(folder: String, subdir: String, names: [String]) -> [String: CGImage] {
        guard let first = names.first,
              let seqDir = resolveSequenceDirectory(folder: folder, subdir: subdir, firstFrame: first) else {
            return [:]
        }

        let decodeOptions: CFDictionary = [
            kCGImageSourceShouldCache: true,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary

        var images: [String: CGImage] = [:]
        images.reserveCapacity(names.count)
        for name in names {
            let url = seqDir.appendingPathComponent("\(name).webp")
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateImageAtIndex(src, 0, decodeOptions) else {
                return [:]
            }
            images[name] = cg
        }
        return images
    }

    /// 动画版空闲散步移动帧（供同步路径与单测调用）
    public static func strollFrames(for persona: PersonaVoice) -> [String: NSImage] {
        wrapCGImages(loadStrollCGImages(for: persona))
    }

    /// 动画版思考侧身低头慢踱帧（供同步路径与单测调用）
    public static func thinkingPaceFrames(for persona: PersonaVoice) -> [String: NSImage] {
        wrapCGImages(loadThinkingPaceCGImages(for: persona))
    }

    private static func wrapCGImages(_ raw: [String: CGImage]) -> [String: NSImage] {
        guard !raw.isEmpty else { return [:] }
        var frames: [String: NSImage] = [:]
        frames.reserveCapacity(raw.count)
        for (name, cg) in raw {
            frames[name] = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        return frames
    }

    /// 不分角色的图，直接放在 neko_v2 下面
    public static func sharedImage(stem: String) -> NSImage? {
        stageFileURL(folder: ".", name: "\(stem).webp").flatMap { NSImage(contentsOf: $0) }
    }

    /// 优先读取高压缩 WebP，若不存在则回退 PNG（兼容皮肤预览图与未压缩自定义素材）
    public static func loadStageImage(folder: String, stem: String) -> NSImage? {
        let url = stageFileURL(folder: folder, name: "\(stem).webp")
            ?? stageFileURL(folder: folder, name: "\(stem).png")
        return url.flatMap { NSImage(contentsOf: $0) }
    }

    private static func stageFileURL(folder: String, name: String) -> URL? {
        candidateDirectories(subpath: "neko_v2")
            .map { $0.appendingPathComponent("\(folder)/\(name)") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    nonisolated private static func candidateDirectories(subpath: String) -> [URL] {
        var dirs: [URL] = []
        if let resourceURL = Bundle.main.resourceURL {
            dirs.append(resourceURL.appendingPathComponent(subpath, isDirectory: true))
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        dirs.append(cwd.appendingPathComponent("assets/\(subpath)", isDirectory: true))
        dirs.append(cwd.deletingLastPathComponent().appendingPathComponent("assets/\(subpath)", isDirectory: true))

        if let execURL = Bundle.main.executableURL {
            var cursor = execURL.deletingLastPathComponent()
            for _ in 0..<10 {
                dirs.append(cursor.appendingPathComponent("assets/\(subpath)", isDirectory: true))
                cursor = cursor.deletingLastPathComponent()
            }
        }
        return dirs
    }
}
