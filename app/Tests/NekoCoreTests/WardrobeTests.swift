import Foundation
import Testing
@testable import NekoCore

@Suite("Phase 3C：模块化换装存储、星尘币解锁与外置 GLB 扫描测试")
struct WardrobeTests {
    @Test("WardrobeState 逐字段兼容解码、非法槽位过滤、按模型独立记忆与 .corrupt 最多 3 份备份")
    func wardrobeStateCompatibilityAndCorruptBackup() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("neko-wardrobe-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("wardrobe_state.json")
        let store = WardrobeStore(fileURL: fileURL)

        // 1. 缺失字段、未知配色枚举、错配槽位 ID、越界偏移均安全回退不崩
        let partialJSON = """
        {
          "outfitsByModel": {
            "GeminiNeko.vrm": {
              "equippedBySlot": {
                "head": "mini_crown",
                "glasses": "cat_tail",
                "unknown_slot": "star_clip"
              },
              "colorTheme": "future_unknown_theme",
              "customGLB": {
                "relativePath": "ribbon.glb",
                "slot": "head",
                "transform": { "offsetY": 99.0, "scale": 0.01 }
              }
            }
          }
        }
        """
        try Data(partialJSON.utf8).write(to: fileURL)
        let loaded = store.load()
        let outfit = loaded.outfit(for: "GeminiNeko.vrm")
        #expect(outfit.equippedID(for: .head) == "mini_crown")
        // 跨槽误配的 cat_tail 被过滤
        #expect(outfit.equippedID(for: .glasses) == nil)
        #expect(outfit.colorTheme == .original)
        let glb = try #require(outfit.customGLB)
        #expect(glb.relativePath == "ribbon.glb")
        #expect(abs(glb.transform.offsetY - 0.35) < 0.001)
        #expect(abs(glb.transform.scale - 0.20) < 0.001)

        // 未配置过的新模型独立回退默认穿搭
        let other = loaded.outfit(for: "other.vrm")
        #expect(other == .default)

        // 2. 坏 JSON 自动备份最多 3 份
        for _ in 0..<4 {
            try Data("{broken wardrobe".utf8).write(to: fileURL)
            let fallback = store.load()
            #expect(fallback == .default)
        }
        let entries = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let corrupts = entries.filter { $0.hasPrefix("wardrobe_state.json.corrupt.") }
        #expect(corrupts.count == 3)
    }

    @Test("星尘币扣币解锁配饰、余额不足拦截、亲密度免币门槛与老版 care_state.json 兼容")
    func accessoryUnlockEconomyAndLegacyCareDecode() throws {
        // 1. 老版本 care_state.json 缺少 unlockedAccessories 不丢失既有星尘币与亲密度
        let legacyCare = """
        {
          "stardustCoins": 42,
          "intimacy": 88,
          "selectedTitle": "贴身小助手",
          "unlockedTitles": ["星光小猫", "贴身小助手"]
        }
        """
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let care = try dec.decode(CareState.self, from: Data(legacyCare.utf8))
        #expect(care.stardustCoins == 42)
        #expect(care.intimacy == 88)
        #expect(care.unlockedAccessories.isEmpty)

        // 2. 余额充足解锁 20 币蝴蝶结，余额不足拦截 35 币皇冠
        let store = PetStateStore(config: .default, careState: CareState(stardustCoins: 30, intimacy: 10))
        let bow = try #require(WardrobeAccessory.item(id: "ribbon_bow"))
        let crown = try #require(WardrobeAccessory.item(id: "mini_crown"))
        let wings = try #require(WardrobeAccessory.item(id: "star_wings"))

        let (r1, eff1) = store.unlockWardrobeAccessory(bow)
        #expect(r1 == .unlocked(accessory: bow, paidCoins: 20))
        #expect(eff1.snapshot.care.stardustCoins == 10)
        #expect(eff1.snapshot.care.isAccessoryUnlocked(bow) == true)

        // 重复解锁不重复扣币
        let (r2, eff2) = store.unlockWardrobeAccessory(bow)
        #expect(r2 == .alreadyUnlocked(accessory: bow))
        #expect(eff2.snapshot.care.stardustCoins == 10)

        // 余额不足拦截
        let (r3, eff3) = store.unlockWardrobeAccessory(crown)
        #expect(r3 == .insufficientCoins(required: 35, current: 10))
        #expect(eff3.snapshot.care.stardustCoins == 10)

        // 3. 达到亲密度门槛（100）免币解锁星尘小翼
        let highIntimacyStore = PetStateStore(config: .default, careState: CareState(stardustCoins: 0, intimacy: 120))
        #expect(highIntimacyStore.snapshot().care.isAccessoryUnlocked(wings) == true)
    }

    @Test("VRMModelCatalog 扫描 vrm/accessories/*.glb 并拦截符号链接目录逃逸")
    func customAccessoriesScanBlocksSymlinkEscape() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("neko-vrm-acc-\(UUID().uuidString)")
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("neko-outside-\(UUID().uuidString).glb")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }

        let catalog = VRMModelCatalog(rootURL: root)
        catalog.ensureDirectoriesExist()

        let goodFile = catalog.accessoriesDirectoryURL.appendingPathComponent("hat.glb")
        try Data([0x67, 0x6C, 0x54, 0x46]).write(to: goodFile)
        try Data([0x67, 0x6C, 0x54, 0x46]).write(to: outside)
        let escapeLink = catalog.accessoriesDirectoryURL.appendingPathComponent("escape.glb")
        try FileManager.default.createSymbolicLink(at: escapeLink, withDestinationURL: outside)

        let scanned = catalog.scanCustomAccessories()
        #expect(scanned == ["hat.glb"])
    }

    @Test("P9.1 星夜睡衣主题与蕾丝发箍/星月眼罩配饰编解码及桥接字典")
    func pajamaThemeAndThemedHeadpieces() throws {
        #expect(WardrobeColorTheme.allCases.contains(.pajama))
        #expect(WardrobeColorTheme.pajama.displayName == "星夜睡衣")
        #expect(WardrobeColorTheme.pajama.bridgePalette["id"] == "pajama")
        #expect(WardrobeAccessory.item(id: "maid_headband")?.slot == .head)
        #expect(WardrobeAccessory.item(id: "sleep_mask")?.slot == .head)

        var state = WardrobeState.default
        let outfit = ModelWardrobeOutfit(
            equippedBySlot: [
                WardrobeSlot.head.rawValue: "sleep_mask",
                WardrobeSlot.hips.rawValue: "cat_tail"
            ],
            colorTheme: .pajama
        )
        state.setOutfit(outfit, for: "gemini_maiden.vrm")
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(WardrobeState.self, from: data)
        #expect(decoded.outfit(for: "gemini_maiden.vrm").colorTheme == .pajama)
        #expect(decoded.outfit(for: "gemini_maiden.vrm").equippedID(for: .head) == "sleep_mask")
        let bridge = decoded.toBridgeJSONString(for: "gemini_maiden.vrm")
        #expect(bridge.contains("\"id\":\"pajama\""))
        #expect(bridge.contains("\"head\":\"sleep_mask\""))
    }
}
