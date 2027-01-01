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
        let wait = LitePetDirector.signatureWait
        let dur = LitePetDirector.signatureDuration

        var quiet = LitePetDirector(now: 0, blinkGap: 500)
        _ = quiet.step(LiteInputs(), now: 0)
        #expect(quiet.step(LiteInputs(), now: wait + 2).pose == .idle)

        var d = LitePetDirector(now: 0, blinkGap: 500)
        d.playsSignature = true
        #expect(d.step(LiteInputs(), now: 0).pose == .idle)
        #expect(d.delayUntilNextStep(now: 0) <= wait)
        let t1 = wait + 1
        #expect(d.step(LiteInputs(), now: t1).pose == .special)
        #expect(d.delayUntilNextStep(now: t1) <= dur)
        let t1End = t1 + dur + 0.1
        #expect(d.step(LiteInputs(), now: t1End).pose == .idle)
        let t2 = t1End + wait + 0.1
        #expect(d.step(LiteInputs(), now: t2).pose == .special2)
        #expect(d.step(LiteInputs(), now: t2 + 0.8).pose == .special2)
        #expect(d.step(LiteInputs(mood: .coding), now: t2 + 1.8).pose == .working)
        let tResume = t2 + 2.8
        #expect(d.step(LiteInputs(), now: tResume).pose == .idle)
        let tReduce = tResume + wait + 1
        #expect(d.step(LiteInputs(), now: tReduce, reduceMotion: true).pose == .idle)
        // 减弱动态效果期间不得出现 30Hz 空转
        #expect(d.delayUntilNextStep(now: tReduce) > 1.0)
        let tRestart = tReduce + 1
        #expect(d.step(LiteInputs(), now: tRestart).pose == .idle)
        let t3 = tRestart + wait + 1
        #expect(d.step(LiteInputs(), now: t3).pose == .special3)
        let t3End = t3 + dur + 0.1
        #expect(d.step(LiteInputs(), now: t3End).pose == .idle)
        #expect(d.step(LiteInputs(), now: t3End + wait + 0.1).pose == .special)
    }

    @Test("方案 A：动画版未读完成释放回待机且满 180s 不触发 30Hz 空转；简洁模式继续保持庆祝")
    func releasesCelebratingUnreadOnlyInAnimatedModeWithoutBusySpin() {
        let unreadDone = LiteInputs(mood: .idle, unreadMood: .celebrating, unreadCount: 1)

        // 简洁模式仍保持庆祝姿势
        var lite = LitePetDirector(now: 0, blinkGap: 500)
        #expect(lite.step(unreadDone, now: 1).pose == .celebrating)

        // 动画版允许释放未读完成回待机，且不打盹、不触发 30Hz 死循环
        var chibi = LitePetDirector(now: 0, blinkGap: 500)
        chibi.playsSignature = true
        chibi.releasesCelebratingUnread = true
        #expect(chibi.step(unreadDone, now: 1).pose == .idle)
        #expect(chibi.step(unreadDone, now: 250).pose == .special)
        #expect(chibi.step(unreadDone, now: 256.5).pose == .idle)
        #expect(chibi.delayUntilNextStep(now: 256.5) > 1.0)

        // 出错未读在动画版里依然死锁道歉姿势
        let unreadError = LiteInputs(mood: .idle, unreadMood: .apologizing, unreadCount: 1)
        #expect(chibi.step(unreadError, now: 257).pose == .apologizing)
    }

    @Test("混合未读（先报错后完成或存在失败会话）严格按优先级锁住道歉姿势")
    func mixedUnreadPrioritizesApologizingOverCelebrating() {
        let t0 = Date(timeIntervalSince1970: 1000)
        let errAlert = AlertHistoryItem(
            id: UUID(),
            title: "报错",
            body: "失败了",
            mood: .apologizing,
            createdAt: t0
        )
        let doneAlert = AlertHistoryItem(
            id: UUID(),
            title: "完成",
            body: "跑通了",
            mood: .celebrating,
            createdAt: t0.addingTimeInterval(5)
        )
        let snap = PetSnapshot(
            mood: .idle,
            activeSessionCount: 0,
            bubble: nil,
            unreadCount: 2,
            recentAlerts: [doneAlert, errAlert],
            unreadAlertIDs: [errAlert.id, doneAlert.id],
            conversations: [],
            lastUpdatedAt: t0.addingTimeInterval(30)
        )
        let inputs = LiteInputs(snapshot: snap, isDragged: false, isHeadpatted: false)
        #expect(inputs.unreadMood == .apologizing)

        var chibi = LitePetDirector(now: 0, blinkGap: 500)
        chibi.releasesCelebratingUnread = true
        #expect(chibi.step(inputs, now: 1).pose == .apologizing)

        // 即使清空了最近提醒列表，只要 conversations 仍存在 .failed 会话依然锁道歉
        let failedConv = ConversationSummary(
            id: "conv-err",
            name: "测试对话",
            agent: nil,
            sourceApp: nil,
            phase: .failed,
            since: t0
        )
        let snapOnlyFailedConv = PetSnapshot(
            mood: .idle,
            activeSessionCount: 0,
            bubble: nil,
            unreadCount: 1,
            recentAlerts: [],
            unreadAlertIDs: [],
            conversations: [failedConv],
            lastUpdatedAt: t0.addingTimeInterval(30)
        )
        #expect(LiteInputs(snapshot: snapOnlyFailedConv, isDragged: false, isHeadpatted: false).unreadMood == .apologizing)
    }

    @Test("动画版 35s 招牌动作（6s 单轮）与散步交替进行，散步中不被眨眼和 180s 打盹拦腰打断")
    func alternatesSignatureAndStrollAndProtectsActiveStroll() {
        let wait = LitePetDirector.signatureWait
        let dur = LitePetDirector.signatureDuration
        var d = LitePetDirector(now: 0, blinkGap: 5)
        d.playsSignature = true
        d.allowsIdleStroll = true

        // 1) 空闲满 wait -> 先放第 1 个招牌动作（单轮 6s）
        #expect(d.step(LiteInputs(), now: 0).pose == .idle)
        let tSig1 = wait + 0.1
        #expect(d.step(LiteInputs(), now: tSig1).pose == .special)
        // 2) 6s 播完回待机
        let tSig1End = tSig1 + dur + 0.1
        #expect(d.step(LiteInputs(), now: tSig1End).pose == .idle)
        // 3) 再空闲满 wait -> 轮到散步脉冲
        let strollFrame = d.step(LiteInputs(), now: tSig1End + wait + 0.1)
        #expect(strollFrame.pose == .idle)
        #expect(strollFrame.wantsStroll == true)

        // 4) 散步进行中跨过眨眼和 180s 门槛，依然保持 .idle 不打断
        let midStroll = d.step(LiteInputs(), now: 185, isStrolling: true)
        #expect(midStroll.pose == .idle)
        #expect(!midStroll.wantsStroll)
        #expect(d.delayUntilNextStep(now: 185, isStrolling: true) == LitePetDirector.animationInterval)

        // 5) 散步结束后自动刷新活跃时刻，不会立刻秒睡，再过 wait 轮到第 2 个招牌动作
        #expect(d.step(LiteInputs(), now: 186, isStrolling: false).pose == .idle)
        #expect(d.step(LiteInputs(), now: 186 + wait + 0.2, isStrolling: false).pose == .special2)

        // 6) resetIdleState 清零空闲节拍，挂起恢复后不会立刻触发动作
        d.resetIdleState(now: 300)
        #expect(d.step(LiteInputs(), now: 300.1).pose == .idle)
        #expect(d.step(LiteInputs(), now: 300.1 + wait * 0.6).pose == .idle)

        // 7) 招牌动作播到一半被 AI 打断后，下一次空闲 wait 仍能正常轮到散步（不再永远卡死在招牌上）
        let tSig3 = 300.1 + wait + 0.2
        #expect(d.step(LiteInputs(), now: tSig3).pose == .special3)
        #expect(d.step(LiteInputs(mood: .coding), now: tSig3 + 2).pose == .working)
        let tAfterWork = tSig3 + 3
        #expect(d.step(LiteInputs(), now: tAfterWork).pose == .idle)
        let afterInterrupt = d.step(LiteInputs(), now: tAfterWork + wait + 0.2)
        #expect(afterInterrupt.pose == .idle)
        #expect(afterInterrupt.wantsStroll == true)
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

    @Test("按角色性格差异化打盹门槛与加权防连播空闲随机（含 3 个通用日常、小打盹与 8.6s 四口吃光）")
    func personaDifferentiatedSleepAndWeightedNonRepeatingIdleActions() {
        // 1) 四角色长时打盹门槛递增：大肥鱼(105s) < GPT(140s) < 猫娘(180s) < 大小姐(240s)
        #expect(PersonaVoice.whale.idleRhythmProfile.sleepAfterSeconds == 105)
        #expect(PersonaVoice.dragon.idleRhythmProfile.sleepAfterSeconds == 140)
        #expect(PersonaVoice.neko.idleRhythmProfile.sleepAfterSeconds == 180)
        #expect(PersonaVoice.lady.idleRhythmProfile.sleepAfterSeconds == 240)

        var whale = LitePetDirector(now: 0, blinkGap: 500, persona: .whale)
        var lady = LitePetDirector(now: 0, blinkGap: 500, persona: .lady)
        _ = whale.step(LiteInputs(), now: 1)
        _ = lady.step(LiteInputs(), now: 1)
        #expect(whale.step(LiteInputs(), now: 110).pose == .sleepy)
        #expect(lady.step(LiteInputs(), now: 110).pose == .idle)
        #expect(lady.step(LiteInputs(), now: 245).pose == .sleepy)

        // 2) 大肥鱼空闲小动作：通用动作占 5s、小打盹占 6s、吃大米饭完整 8.6s，且绝不连续重复同一动作
        var d = LitePetDirector(now: 0, blinkGap: 500, persona: .whale)
        d.playsSignature = true
        _ = d.step(LiteInputs(), now: 0)
        // randomUnit=0.0 命中第一个通用动作 .stretch（持续 5s）
        let t1 = LitePetDirector.signatureWait + 0.1
        let f1 = d.step(LiteInputs(), now: t1, randomUnit: 0.0)
        #expect(f1.pose == .stretch)
        #expect(d.step(LiteInputs(), now: t1 + 4.5).pose == .stretch)
        #expect(d.step(LiteInputs(), now: t1 + 5.2).pose == .idle)

        // 下一轮即便仍传 randomUnit=0.0，因过滤刚播过的 .stretch，必切到 .peek（防连播）
        let t2 = t1 + 5.2 + LitePetDirector.signatureWait + 0.1
        let f2 = d.step(LiteInputs(), now: t2, randomUnit: 0.0)
        #expect(f2.pose == .peek)
        #expect(d.step(LiteInputs(), now: t2 + 5.2).pose == .idle)

        // 唤醒一次重置 105s 长睡计时，再过 35s 传高位 randomUnit 命中大肥鱼 .special（4 口吃完收碗，持续满 8.6s）
        let tWake = t2 + 6.0
        _ = d.step(LiteInputs(mood: .thinking), now: tWake)
        _ = d.step(LiteInputs(), now: tWake + 0.5)
        let t3 = tWake + 0.5 + LitePetDirector.signatureWait + 0.1
        let f3 = d.step(LiteInputs(), now: t3, randomUnit: 0.94)
        #expect(f3.pose == .special)
        #expect(d.step(LiteInputs(), now: t3 + 8.0).pose == .special)
        #expect(d.step(LiteInputs(), now: t3 + 8.8).pose == .idle)

        // 3) 有未读提醒时随机池严格屏蔽 .sleepy 小打盹
        var unreadDirector = LitePetDirector(now: 0, blinkGap: 500, persona: .whale)
        unreadDirector.playsSignature = true
        unreadDirector.releasesCelebratingUnread = true
        let unreadDone = LiteInputs(mood: .idle, unreadMood: .celebrating, unreadCount: 1)
        _ = unreadDirector.step(unreadDone, now: 0)
        for sample in stride(from: 0.0, through: 0.95, by: 0.05) {
            var probe = unreadDirector
            let picked = probe.step(unreadDone, now: LitePetDirector.signatureWait + 1, randomUnit: sample).pose
            #expect(picked != .sleepy, "有未读提醒时不应抽中小打盹")
        }
    }

    @Test("打盹时被通知/干活/摸头叫醒触发惊醒脉冲；自然小盹醒来、拖拽或减弱动态不触发")
    func wakeStartleTriggersOnlyOnExternalWakeupFromSleep() {
        var d = LitePetDirector(now: 0, blinkGap: 500, persona: .whale)
        _ = d.step(LiteInputs(), now: 0)
        // 满 105s 睡着
        #expect(d.step(LiteInputs(), now: 110).pose == .sleepy)
        // 新通知到来叫醒 -> 触发惊醒脉冲 wantsWakeStartle = true
        let woke = d.step(LiteInputs(mood: .celebrating, unreadMood: .celebrating, unreadCount: 1), now: 111)
        #expect(woke.pose == .celebrating)
        #expect(woke.wantsWakeStartle == true)
        // 紧接着下一拍不再重复惊醒
        let next = d.step(LiteInputs(mood: .celebrating, unreadMood: .celebrating, unreadCount: 1), now: 111.2)
        #expect(next.wantsWakeStartle == false)

        // 被拎起拖拽时不触发惊醒
        var dDrag = LitePetDirector(now: 0, blinkGap: 500, persona: .whale)
        _ = dDrag.step(LiteInputs(), now: 0)
        #expect(dDrag.step(LiteInputs(), now: 110).pose == .sleepy)
        let dragged = dDrag.step(LiteInputs(isDragged: true), now: 111)
        #expect(dragged.pose == .dragged && dragged.wantsWakeStartle == false)

        // 开启减弱动态效果时不触发惊醒
        var dReduce = LitePetDirector(now: 0, blinkGap: 500, persona: .whale)
        _ = dReduce.step(LiteInputs(), now: 0)
        #expect(dReduce.step(LiteInputs(), now: 110, reduceMotion: true).pose == .sleepy)
        let wokeReduced = dReduce.step(LiteInputs(mood: .coding), now: 111, reduceMotion: true)
        #expect(wokeReduced.pose == .working && wokeReduced.wantsWakeStartle == false)

        // 6s 偷眯小打盹自然结束回 .idle 时不触发惊醒
        var dNap = LitePetDirector(now: 0, blinkGap: 500, persona: .whale)
        dNap.playsSignature = true
        _ = dNap.step(LiteInputs(), now: 0)
        let tNap = LitePetDirector.signatureWait + 0.1
        let napStart = dNap.step(LiteInputs(), now: tNap, randomUnit: 0.70)
        #expect(napStart.pose == .sleepy)
        let napNaturalEnd = dNap.step(LiteInputs(), now: tNap + LitePetDirector.signatureDuration + 0.2)
        #expect(napNaturalEnd.pose == .idle && napNaturalEnd.wantsWakeStartle == false)
    }
}
