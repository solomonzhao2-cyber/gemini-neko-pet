import Foundation
import Testing
@testable import NekoCore

@Suite("简洁模式")
struct LitePetDirectorTests {
    @Test("没事时站着不动，下次醒来至少隔几秒")
    func idleIsStill() {
        var d = LitePetDirector(now: 0, blinkGap: 7)
        let frame = d.step(LiteInputs(), now: 0.1)
        #expect(frame == LitePetDirector.Frame())
        #expect(d.delayUntilNextStep(now: 0.1) > 5)
    }

    @Test("眨一下眼就睁开")
    func blinksOnce() {
        var d = LitePetDirector(now: 0, blinkGap: 7)
        #expect(d.step(LiteInputs(), now: 7.01).pose == .blink)
        #expect(d.delayUntilNextStep(now: 7.01) < 0.2)
        #expect(d.step(LiteInputs(), now: 7.2, blinkGap: 6).pose == .idle)
        #expect(d.delayUntilNextStep(now: 7.2) > 5)
    }

    @Test("新提醒蹦几下，然后停住")
    func hopsOnNewAlert() {
        var d = LitePetDirector(now: 0)
        let alert = LiteInputs(mood: .celebrating, unreadMood: .celebrating, unreadCount: 1)
        _ = d.step(alert, now: 1)
        let mid = d.step(alert, now: 1.2)
        #expect(mid.pose == .celebrating && mid.offsetY < -5)
        #expect(d.delayUntilNextStep(now: 1.2) == LitePetDirector.animationInterval)
        #expect(d.step(alert, now: 2.3).offsetY == 0)
        #expect(d.delayUntilNextStep(now: 2.3) == .infinity)
        // 又来一条，再蹦一次
        var second = alert
        second.unreadCount = 2
        _ = d.step(second, now: 5)
        #expect(d.step(second, now: 5.2).offsetY < -5)
    }

    @Test("减弱动态效果时只换姿势")
    func respectsReduceMotion() {
        var d = LitePetDirector(now: 0)
        let alert = LiteInputs(mood: .celebrating, unreadCount: 1)
        _ = d.step(alert, now: 1, reduceMotion: true)
        #expect(d.step(alert, now: 1.2, reduceMotion: true) == LitePetDirector.Frame(pose: .celebrating))
    }

    @Test("等你确认排在干活前面，被拎起来最优先")
    func posePriority() {
        var d = LitePetDirector(now: 0)
        #expect(d.step(LiteInputs(mood: .coding), now: 1).pose == .working)
        #expect(d.step(LiteInputs(mood: .coding, needsYou: true), now: 2).pose == .waiting)
        #expect(d.step(LiteInputs(mood: .coding, needsYou: true, isDragged: true), now: 3).pose == .dragged)
    }

    @Test("没看的坏消息一直摆着，看过才恢复")
    func holdsUnreadPose() {
        var d = LitePetDirector(now: 0)
        #expect(d.step(LiteInputs(unreadMood: .apologizing, unreadCount: 1), now: 1).pose == .apologizing)
        #expect(d.step(LiteInputs(unreadMood: .apologizing, unreadCount: 1), now: 900).pose == .apologizing)
        #expect(d.step(LiteInputs(), now: 901).pose == .idle)
    }

    @Test("久了没事就打盹，一有动静就醒")
    func dozesOff() {
        var d = LitePetDirector(now: 0, blinkGap: 500)
        _ = d.step(LiteInputs(), now: 1)
        #expect(d.step(LiteInputs(), now: 181).pose == .sleepy)
        #expect(d.delayUntilNextStep(now: 181) == .infinity)
        #expect(d.step(LiteInputs(mood: .thinking), now: 182).pose == .thinking)
        #expect(d.step(LiteInputs(), now: 183).pose == .idle)
    }

    @Test("动画版站着没事会放招牌动作，来活马上停；简洁模式不放")
    func playsSignatureMove() {
        var quiet = LitePetDirector(now: 0, blinkGap: 500)
        _ = quiet.step(LiteInputs(), now: 0)
        #expect(quiet.step(LiteInputs(), now: 41).pose == .idle)

        var d = LitePetDirector(now: 0, blinkGap: 500)
        d.playsSignature = true
        #expect(d.step(LiteInputs(), now: 0).pose == .idle)
        #expect(d.delayUntilNextStep(now: 0) <= 40)
        #expect(d.step(LiteInputs(), now: 41).pose == .special)
        #expect(d.delayUntilNextStep(now: 41) <= 11)
        #expect(d.step(LiteInputs(), now: 53).pose == .idle)
        #expect(d.step(LiteInputs(), now: 93).pose == .special2)
        #expect(d.step(LiteInputs(), now: 94).pose == .special2)
        #expect(d.step(LiteInputs(mood: .coding), now: 95).pose == .working)
        #expect(d.step(LiteInputs(), now: 96).pose == .idle)
        #expect(d.step(LiteInputs(), now: 137, reduceMotion: true).pose == .idle)
        #expect(d.step(LiteInputs(), now: 138).pose == .special3)
        #expect(d.step(LiteInputs(), now: 149).pose == .idle)
        #expect(d.step(LiteInputs(), now: 189).pose == .special)
    }

    @Test("设置页试播打盹时，简洁模式与动画版立即显示打盹姿势")
    func previewsSleepyEvenWithUnread() {
        var d = LitePetDirector(now: 0, blinkGap: 500)
        let snap = PetStateStore(config: .default).preview(.sleepy, now: Date()).snapshot
        #expect(snap.previewSleepy == true)
        let inputs = LiteInputs(snapshot: snap, isDragged: false, isHeadpatted: false)
        #expect(d.step(inputs, now: 1).pose == .sleepy)
        // 即便存在未读提醒，主动试播打盹也能看到打盹姿势
        let withUnread = LiteInputs(unreadMood: .celebrating, unreadCount: 1, previewSleepy: true)
        #expect(d.step(withUnread, now: 2).pose == .sleepy)
    }

    @Test("旧版程序读到新模式名字也不会读坏配置")
    func modeRoundTrips() throws {
        var c = AppConfig.default
        c.renderMode = .lite
        let back = try JSONDecoder().decode(AppConfig.self, from: JSONEncoder().encode(c))
        #expect(back.renderMode == .lite)
    }
}
