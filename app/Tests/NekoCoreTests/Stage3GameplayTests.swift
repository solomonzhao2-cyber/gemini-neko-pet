import CoreGraphics
import Foundation
import Testing
@testable import NekoCore

@Suite("阶段 3 核心玩法：正交 PetActivity、坐标换算与来源应用透传")
struct Stage3GameplayTests {

    @Test("正交 PetActivity 合成矩阵：窗沿坐姿叠加 Hook 情绪不丢坐姿，dragged 压制全局")
    func orthogonalActivityMatrixAndSittingPersistence() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let store = PetStateStore(config: .default, now: t0)

        // 1) 坐到窗口顶边后，Hook 触发 celebrating 不打断坐姿下半身
        _ = store.setWindowSitting(true, now: t0)
        let stopEffect = store.handle(
            PetEvent(kind: .stop, conversationId: "s-1", status: "ok", sourceApp: "com.google.antigravity", timestamp: t0.addingTimeInterval(1))
        )
        #expect(stopEffect.snapshot.mood == .celebrating)
        #expect(stopEffect.snapshot.activity == .sitting)
        #expect(stopEffect.snapshot.effectivePose.visualActivity == .sitting)
        #expect(stopEffect.snapshot.effectivePose.preserveSittingLowerBody == true)
        #expect(stopEffect.snapshot.effectivePose.upperBodyMood == .celebrating)
        #expect(stopEffect.snapshot.effectivePose.allowWandering == false)
        #expect(stopEffect.bubble?.sourceApp == "com.google.antigravity")
        #expect(stopEffect.snapshot.lastSourceApp == "com.google.antigravity")

        // 2) 坐姿期间连续轻抚：短暂进入 petting（1.8s），到期后自动回落回 sitting
        _ = store.acknowledgeAlerts(now: t0.addingTimeInterval(2))
        let petEffect = store.triggerContinuousPetting(now: t0.addingTimeInterval(3))
        #expect(petEffect.debounced == false)
        #expect(petEffect.snapshot.activity == .petting)
        #expect(petEffect.snapshot.effectivePose.visualActivity == .petting)

        let afterExpire = store.expireTransientActivityIfNeeded(now: t0.addingTimeInterval(6))
        #expect(afterExpire.activity == .sitting)

        // 3) 若在 petting 期间突然来了报错告警（apologizing），视觉表情立即让位给报错提醒
        _ = store.triggerContinuousPetting(now: t0.addingTimeInterval(10))
        let errEffect = store.handle(
            PetEvent(kind: .stop, conversationId: "s-err", status: "error", timestamp: t0.addingTimeInterval(10.5))
        )
        #expect(errEffect.snapshot.mood == .apologizing)
        #expect(errEffect.snapshot.effectivePose.visualActivity == .none)
        #expect(errEffect.snapshot.effectivePose.upperBodyMood == .apologizing)

        // 4) 拖拽拎起全局压制并清除坐姿
        let draggedSnap = store.setDragged(true, now: t0.addingTimeInterval(11))
        #expect(draggedSnap.activity == .dragged)
        #expect(draggedSnap.effectivePose.visualActivity == .dragged)
        #expect(draggedSnap.effectivePose.preserveSittingLowerBody == false)
        let releaseSnap = store.setDragged(false, now: t0.addingTimeInterval(12))
        #expect(releaseSnap.activity == .none)
    }

    @Test("多屏 CG/NS 坐标换算精度与窗口顶边吸附边界判定")
    func multiScreenCoordinateConversionAndWindowSnap() {
        // 主屏高 1080，CG 下某窗口在 (200, 120, 800, 600) -> NS 下 origin.y = 1080 - 120 - 600 = 360，顶边 maxY = 960
        let nsRect = ScreenCoordinateConverter.cgRectToNSRect(
            CGRect(x: 200, y: 120, width: 800, height: 600),
            primaryScreenHeight: 1080
        )
        #expect(nsRect == CGRect(x: 200, y: 360, width: 800, height: 600))

        // 上方扩展副屏（CG 下 y 为负值 -700，高 500）-> NS 下 origin.y = 1080 - (-700) - 500 = 1280
        let upperDisplayRect = ScreenCoordinateConverter.cgRectToNSRect(
            CGRect(x: 100, y: -700, width: 600, height: 500),
            primaryScreenHeight: 1080
        )
        #expect(upperDisplayRect == CGRect(x: 100, y: 1280, width: 600, height: 500))

        // 桌宠松手在窗口顶边附近（minY = 950，与 960 - 14 = 946 差 4pt <= 32pt）应吸附到 946
        let nearPet = CGRect(x: 420, y: 950, width: 220, height: 260)
        let snappedY = ScreenCoordinateConverter.snapTopEdgeOriginY(
            petFrame: nearPet,
            windowNSFrame: nsRect,
            verticalTolerance: 32,
            sitEmbedOffset: 14
        )
        #expect(snappedY == 946)

        // 桌宠在窗口水平范围外不应吸附
        let farLeftPet = CGRect(x: -40, y: 946, width: 220, height: 260)
        #expect(ScreenCoordinateConverter.snapTopEdgeOriginY(petFrame: farLeftPet, windowNSFrame: nsRect) == nil)
    }

    @Test("PetEvent 来源应用 Header 透传与配置新增字段向后兼容")
    func sourceAppHeaderDecodingAndStage3ConfigCompatibility() throws {
        let raw = Data(#"{"hookEventName":"Stop","conversationId":"c-src","terminationReason":"NO_TOOL_CALL"}"#.utf8)
        let ev = try PetEvent.decode(from: raw, sourceApp: "com.microsoft.VSCode")
        #expect(ev.sourceApp == "com.microsoft.VSCode")

        // 老版本 config.json 含已废弃字段时自动静默忽略并保留有效配置
        let legacy = Data(#"{"growthXP": 180, "growthSelection": "loli", "pomodoroFocusMinutes": 30, "bongoCatTypingEnabled": true, "personaInjectionEnabled": true, "petScale": 1.12}"#.utf8)
        let cfg = try JSONDecoder().decode(AppConfig.self, from: legacy)
        #expect(abs(cfg.petScale - 1.12) < 0.001)
        #expect(cfg.windowSittingEnabled == true)
        #expect(cfg.edgePeekingEnabled == true)
        #expect(cfg.quickChatEnabled == false)
    }

    @Test("坏配置文件解码失败时原子备份且最多保留 3 份")
    func corruptConfigBackupAndPrune() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-corrupt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("config.json")
        let configStore = AppConfigStore(fileURL: configURL)

        // 连续制造 5 次损坏 JSON，应安全回退默认且同目录最多保留 3 份 .corrupt 备份
        for i in 0..<5 {
            try Data("{bad json \(i)".utf8).write(to: configURL)
            let loaded = configStore.load()
            #expect(loaded == .default)
            #expect(!FileManager.default.fileExists(atPath: configURL.path))
        }
        let entries = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let configBackups = entries.filter { $0.hasPrefix("config.json.corrupt.") }
        #expect(configBackups.count == 3)
    }

    @Test("贴顶最大化窗口放行坐姿并自动防裁头夹逼，真全屏窗口仍排除")
    func maximizedWindowSittingClampAndFullscreenExclusion() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // 菜单栏 30pt，Dock 50pt -> 可见区域 y=50...870
        let visible = CGRect(x: 0, y: 50, width: 1440, height: 820)

        // 1) 真全屏窗口覆盖整屏与菜单栏 -> 必须排除
        let fullscreenWin = CGRect(x: 0, y: 0, width: 1440, height: 900)
        #expect(ScreenCoordinateConverter.isFullscreenCoveringWindow(fullscreenWin, onScreenFrame: screen) == true)

        // 2) 贴顶最大化 IDE 窗口（顶边贴菜单栏下沿 y=870）-> 不应被误判为全屏
        let maximizedIDE = CGRect(x: 0, y: 50, width: 1440, height: 820)
        #expect(ScreenCoordinateConverter.isFullscreenCoveringWindow(maximizedIDE, onScreenFrame: screen) == false)

        // 3) 坐姿目标 Y 自动下压至 visibleFrame.maxY - petHeight - 4 = 870 - 260 - 4 = 606，确保头部绝不出屏
        let originY = ScreenCoordinateConverter.sittingOriginY(
            for: maximizedIDE,
            petHeight: 260,
            visibleFrame: visible,
            sitEmbedOffset: 16
        )
        #expect(originY == 606)
        #expect(originY + 260 <= visible.maxY)

        // 4) 拖到最大化窗口顶部安全区附近松手可正常吸附
        let nearTopPet = CGRect(x: 500, y: 595, width: 220, height: 260)
        let snapped = ScreenCoordinateConverter.snapTopEdgeOriginY(
            petFrame: nearTopPet,
            windowNSFrame: maximizedIDE,
            visibleFrame: visible,
            verticalTolerance: 34,
            sitEmbedOffset: 16
        )
        #expect(snapped == 606)

        // 5) 但窗口顶上没有净空：松手后不应坐住，而是掉回桌面；留出上半身高度才算能坐
        #expect(ScreenCoordinateConverter.hasSitHeadroom(above: maximizedIDE, petHeight: 260, visibleFrame: visible, sitEmbedOffset: 91) == false)
        let roomyWindow = CGRect(x: 100, y: 100, width: 900, height: 870 - 100 - 177)
        #expect(ScreenCoordinateConverter.hasSitHeadroom(above: roomyWindow, petHeight: 260, visibleFrame: visible, sitEmbedOffset: 91) == true)
        let tightWindow = roomyWindow.offsetBy(dx: 0, dy: 1)
        #expect(ScreenCoordinateConverter.hasSitHeadroom(above: tightWindow, petHeight: 260, visibleFrame: visible, sitEmbedOffset: 91) == false)
    }
}
