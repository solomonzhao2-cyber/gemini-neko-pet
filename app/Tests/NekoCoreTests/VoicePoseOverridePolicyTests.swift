import Foundation
import Testing
@testable import NekoCore

@Suite("语音联动与角色投喂姿势覆写裁决策略测试")
struct VoicePoseOverridePolicyTests {
    @Test("用户主动投喂抗后台工作态与陈年未读报错，但对审批等待（含摸头窗）与新报错立即让位")
    func userTreatSurvivesWorkingAndStaleErrorButYieldsToUrgentStates() {
        var policy = VoicePoseOverridePolicy()
        let t0: TimeInterval = 100.0

        // 1) 静态简洁模式下用户主动投喂（allowInStaticLite=true）成功生效，且 clearNonStatic 不误清
        let accepted = policy.trigger(
            .special,
            duration: 7.0,
            allowInStaticLite: true,
            isUserTreat: true,
            context: .init(now: t0, animatesChibi: false, basePose: .idle)
        )
        #expect(accepted)
        let clearedNonStatic = policy.clearNonStatic()
        #expect(!clearedNonStatic)
        let staticPose = policy.resolve(context: .init(now: t0 + 0.5, animatesChibi: false, basePose: .idle))
        #expect(staticPose == .special)

        // 2) 后台进入 .working、.thinking 或历史已衰减未读报错（basePose=.apologizing 但 hasFreshError=false）仍保留干饭姿势
        let workingPose = policy.resolve(context: .init(now: t0 + 1.0, animatesChibi: true, basePose: .working))
        #expect(workingPose == .special)
        let thinkingPose = policy.resolve(context: .init(now: t0 + 1.5, animatesChibi: true, basePose: .thinking))
        #expect(thinkingPose == .special)
        let staleErrorPose = policy.resolve(context: .init(now: t0 + 2.0, animatesChibi: true, basePose: .apologizing, hasFreshError: false))
        #expect(staleErrorPose == .special)

        // 3) 后台延迟到达的自动语音（isUserTreat=false）及 clear(force: false) 绝不能降级或清掉主动投喂
        let autoRejected = policy.trigger(
            .special3,
            duration: 6.5,
            allowInStaticLite: false,
            isUserTreat: false,
            context: .init(now: t0 + 2.5, animatesChibi: true, basePose: .celebrating)
        )
        #expect(!autoRejected)
        let softCleared = policy.clear(force: false)
        #expect(!softCleared)
        #expect(policy.current?.pose == .special)

        // 4) 坐具/玩具期间暂时隐身但不清空，收起后若未过期可恢复
        let seatHidden = policy.resolve(context: .init(now: t0 + 3.0, animatesChibi: true, hasSeat: true, basePose: .idle))
        #expect(seatHidden == nil)
        #expect(policy.current?.pose == .special)
        let toyHidden = policy.resolve(context: .init(now: t0 + 3.2, animatesChibi: true, hasToy: true, basePose: .idle))
        #expect(toyHidden == nil)
        let restoredAfterToy = policy.resolve(context: .init(now: t0 + 3.4, animatesChibi: true, basePose: .idle))
        #expect(restoredAfterToy == .special)

        // 5) 即使处于 1.35s 摸头窗（basePose == .headpat），只要快照真值 isWaiting=true 就必须立刻让位并清空
        let yieldedToWait = policy.resolve(context: .init(now: t0 + 4.0, animatesChibi: true, basePose: .headpat, isWaiting: true))
        #expect(yieldedToWait == nil)
        #expect(policy.current == nil)

        // 6) 新报错（hasFreshError=true）时直接拒绝 trigger，且触发后被新报错打断立即清空
        let rejectedOnErr = policy.trigger(
            .special2,
            duration: 7.0,
            allowInStaticLite: true,
            isUserTreat: true,
            context: .init(now: t0 + 5.0, animatesChibi: true, basePose: .idle, hasFreshError: true)
        )
        #expect(!rejectedOnErr)
        let acceptedLater = policy.trigger(
            .special2,
            duration: 7.0,
            allowInStaticLite: true,
            isUserTreat: true,
            context: .init(now: t0 + 6.0, animatesChibi: true, basePose: .idle)
        )
        #expect(acceptedLater)
        let yieldedToErr = policy.resolve(context: .init(now: t0 + 6.5, animatesChibi: true, basePose: .idle, hasFreshError: true))
        #expect(yieldedToErr == nil)
        #expect(policy.current == nil)
    }

    @Test("自动语音联动：ask_2 兼容审批等待与 Codex 审批报错，普通完成音不抢占等待与工作态")
    func autoVoicePolicyDistinguishesWaitingAndNormalClips() {
        var policy = VoicePoseOverridePolicy()
        let t0: TimeInterval = 200.0

        // 1) deepseek/ask_2.mp3（allowDuringWaiting=true）在普通审批与 Codex 审批（isWaiting=true && hasFreshError=true, basePose=.waiting）均正常播顶锅
        #expect(VoiceClipRotator.allowsMatchedPoseDuringWaiting(forVoiceRelativePath: "deepseek/ask_2.mp3"))
        #expect(!VoiceClipRotator.allowsMatchedPoseDuringWaiting(forVoiceRelativePath: "deepseek/done_1.mp3"))
        let askAccepted = policy.trigger(
            .special2,
            duration: 6.5,
            allowInStaticLite: false,
            isUserTreat: false,
            allowDuringWaiting: true,
            context: .init(now: t0, animatesChibi: true, basePose: .waiting, isWaiting: true, hasFreshError: true)
        )
        #expect(askAccepted)
        let askPose = policy.resolve(context: .init(now: t0 + 1.0, animatesChibi: true, basePose: .waiting, isWaiting: true, hasFreshError: true))
        #expect(askPose == .special2)

        // 切到静态简洁模式时 clearNonStatic 立即清掉非静态自动联动
        let clearedAuto = policy.clearNonStatic()
        #expect(clearedAuto)
        #expect(policy.current == nil)

        // ask_2 面对纯新报错（!isWaiting && hasFreshError）或工作态必须让位
        let askRejectedOnPureErr = policy.trigger(
            .special2,
            duration: 6.5,
            allowInStaticLite: false,
            isUserTreat: false,
            allowDuringWaiting: true,
            context: .init(now: t0 + 2.0, animatesChibi: true, basePose: .apologizing, isWaiting: false, hasFreshError: true)
        )
        #expect(!askRejectedOnPureErr)

        // 2) 普通完成音（done_1，allowDuringWaiting=false）在审批等待、工作态与新报错下均被即时拒写
        let doneRejectedOnWait = policy.trigger(
            .special,
            duration: 6.5,
            allowInStaticLite: false,
            isUserTreat: false,
            allowDuringWaiting: false,
            context: .init(now: t0 + 3.0, animatesChibi: true, basePose: .headpat, isWaiting: true)
        )
        #expect(!doneRejectedOnWait)
        let doneRejectedOnWork = policy.trigger(
            .special,
            duration: 6.5,
            allowInStaticLite: false,
            isUserTreat: false,
            allowDuringWaiting: false,
            context: .init(now: t0 + 3.0, animatesChibi: true, basePose: .working)
        )
        #expect(!doneRejectedOnWork)

        // 3) 正常完成态触发后，到期自动清空且 delayUntilExpiry 回到 .infinity
        let doneAccepted = policy.trigger(
            .special,
            duration: 4.0,
            allowInStaticLite: false,
            isUserTreat: false,
            context: .init(now: t0 + 4.0, animatesChibi: true, basePose: .celebrating)
        )
        #expect(doneAccepted)
        #expect(policy.delayUntilExpiry(now: t0 + 5.0) == 3.0)
        let expiredPose = policy.resolve(context: .init(now: t0 + 8.0, animatesChibi: true, basePose: .idle))
        #expect(expiredPose == nil)
        #expect(policy.delayUntilExpiry(now: t0 + 8.0) == .infinity)
    }

    @Test("挂起、拖拽与强制清理均原子失效覆写")
    func suspensionDraggingAndForceClearResetPolicy() {
        var policy = VoicePoseOverridePolicy()
        let t0: TimeInterval = 300.0
        let rejectedSuspended = policy.trigger(.special, allowInStaticLite: true, isUserTreat: true, context: .init(now: t0, animatesChibi: true, isSuspended: true))
        #expect(!rejectedSuspended)
        let accepted = policy.trigger(.special, allowInStaticLite: true, isUserTreat: true, context: .init(now: t0, animatesChibi: true))
        #expect(accepted)
        let clearedOnDrag = policy.resolve(context: .init(now: t0 + 1.0, animatesChibi: true, isDragging: true))
        #expect(clearedOnDrag == nil)
        #expect(policy.current == nil)

        let accepted2 = policy.trigger(.special, allowInStaticLite: true, isUserTreat: true, context: .init(now: t0 + 2.0, animatesChibi: true))
        #expect(accepted2)
        let forceCleared = policy.clear(force: true)
        #expect(forceCleared)
        #expect(policy.current == nil)
    }

    @Test("大肥鱼投喂过场选片、准点接棒 4 口不循环收碗、吃撑拒绝、连点重播与静态模式隔离")
    func whaleTreatIntroSelectionTransitionAndReplayToken() {
        // 1) 空手 / 正捧无锅碗 / 正顶锅端碗 × 升级与否 五类木饭铲添饭选片 + 吃撑动画全覆盖
        let serve = VoicePoseOverridePolicy.whaleTreatIntroClip(wasHoldingBowl: false, wasWearingPot: false, targetIsUpgraded: false)
        #expect(serve.clipName == "eat_serve" && serve.duration == 2.0)
        let servePot = VoicePoseOverridePolicy.whaleTreatIntroClip(wasHoldingBowl: false, wasWearingPot: false, targetIsUpgraded: true)
        #expect(servePot.clipName == "eat_serve_pot" && servePot.duration == 2.0)
        let refill = VoicePoseOverridePolicy.whaleTreatIntroClip(wasHoldingBowl: true, wasWearingPot: false, targetIsUpgraded: false)
        #expect(refill.clipName == "eat_refill" && refill.duration == 2.8)
        let upgrade = VoicePoseOverridePolicy.whaleTreatIntroClip(wasHoldingBowl: true, wasWearingPot: false, targetIsUpgraded: true)
        #expect(upgrade.clipName == "eat_refill_upgrade" && upgrade.duration == 2.9)
        let refillPot = VoicePoseOverridePolicy.whaleTreatIntroClip(wasHoldingBowl: true, wasWearingPot: true, targetIsUpgraded: true)
        #expect(refillPot.clipName == "eat_refill_pot" && refillPot.duration == 2.8)
        #expect(VoicePoseOverridePolicy.whaleTooFullClip == .init(clipName: "eat_full", duration: 3.6))
        #expect(VoicePoseOverridePolicy.whaleBowlFinishDuration == 8.6)

        var policy = VoicePoseOverridePolicy()
        let t0: TimeInterval = 500.0

        // 2) 动画版空手第 1 碗：过场期间返回 eat_serve，delayUntilExpiry 精准对准过场结束时刻，到点无缝落回 8.6s 不循环收碗
        let ok1 = policy.trigger(
            .special,
            duration: serve.duration + VoicePoseOverridePolicy.whaleBowlFinishDuration,
            allowInStaticLite: true,
            isUserTreat: true,
            introClipName: serve.clipName,
            introDuration: serve.duration,
            mainClipLoops: false,
            context: .init(now: t0, animatesChibi: true, basePose: .idle)
        )
        #expect(ok1)
        let midIntro = policy.resolveDetailed(context: .init(now: t0 + 0.6, animatesChibi: true, basePose: .idle))
        #expect(midIntro == .init(pose: .special, oneShotClipName: "eat_serve", mainClipLoops: false, playToken: 1))
        #expect(abs(policy.delayUntilExpiry(now: t0 + 0.6) - 1.4) < 0.001)

        // 到 2.0s 过场结束：自动切为 oneShotClipName == nil 且 mainClipLoops == false（播 8.6s 四口吃完收碗），delayUntilExpiry 转向总截止时刻
        let afterIntro = policy.resolveDetailed(context: .init(now: t0 + 2.0, animatesChibi: true, basePose: .idle))
        #expect(afterIntro == .init(pose: .special, oneShotClipName: nil, mainClipLoops: false, playToken: 1))
        #expect(abs(policy.delayUntilExpiry(now: t0 + 2.0) - 8.6) < 0.001)

        // 3) 慢吃途中点第 2 碗升级顶锅 -> 触发 eat_refill_upgrade 且 playToken 递增
        let ok2 = policy.trigger(
            .special2,
            duration: upgrade.duration + VoicePoseOverridePolicy.whaleBowlFinishDuration,
            allowInStaticLite: true,
            isUserTreat: true,
            introClipName: upgrade.clipName,
            introDuration: upgrade.duration,
            mainClipLoops: false,
            context: .init(now: t0 + 3.0, animatesChibi: true, basePose: .idle)
        )
        #expect(ok2)
        let res2 = policy.resolveDetailed(context: .init(now: t0 + 3.5, animatesChibi: true, basePose: .idle))
        #expect(res2 == .init(pose: .special2, oneShotClipName: "eat_refill_upgrade", mainClipLoops: false, playToken: 2))

        // 4) 第 3 碗 & 再次续碗：同名 eat_refill_pot 下 playToken 必须严格递增，驱动视频从头重播
        let ok3 = policy.trigger(
            .special2,
            duration: refillPot.duration + VoicePoseOverridePolicy.whaleBowlFinishDuration,
            allowInStaticLite: true,
            isUserTreat: true,
            introClipName: refillPot.clipName,
            introDuration: refillPot.duration,
            mainClipLoops: false,
            context: .init(now: t0 + 6.0, animatesChibi: true, basePose: .idle)
        )
        #expect(ok3)
        let res3 = policy.resolveDetailed(context: .init(now: t0 + 6.2, animatesChibi: true, basePose: .idle))
        #expect(res3 == .init(pose: .special2, oneShotClipName: "eat_refill_pot", mainClipLoops: false, playToken: 3))

        let ok4 = policy.trigger(
            .special2,
            duration: refillPot.duration + VoicePoseOverridePolicy.whaleBowlFinishDuration,
            allowInStaticLite: true,
            isUserTreat: true,
            introClipName: refillPot.clipName,
            introDuration: refillPot.duration,
            mainClipLoops: false,
            context: .init(now: t0 + 8.0, animatesChibi: true, basePose: .idle)
        )
        #expect(ok4)
        let res4 = policy.resolveDetailed(context: .init(now: t0 + 8.1, animatesChibi: true, basePose: .idle))
        #expect(res4 == .init(pose: .special2, oneShotClipName: "eat_refill_pot", mainClipLoops: false, playToken: 4))

        // 5) 过场播到一半突遇审批等待，必须立即让位清空
        let yielded = policy.resolveDetailed(context: .init(now: t0 + 8.3, animatesChibi: true, basePose: .headpat, isWaiting: true))
        #expect(yielded == nil)
        #expect(policy.current == nil)

        // 6) 静态简洁模式触发时绝不挂载过场小视频
        let okStatic = policy.trigger(
            .special,
            duration: 7.0,
            allowInStaticLite: true,
            isUserTreat: true,
            introClipName: serve.clipName,
            introDuration: serve.duration,
            context: .init(now: t0 + 11.0, animatesChibi: false, basePose: .idle)
        )
        #expect(okStatic)
        let resStatic = policy.resolveDetailed(context: .init(now: t0 + 11.1, animatesChibi: false, basePose: .idle))
        #expect(resStatic?.pose == .special && resStatic?.oneShotClipName == nil)
    }

    @Test("双子猫娘小鱼干过场选片、独立主视频接棒（不占用招牌动作）、连点重播令牌与吃撑拒绝")
    func nekoFishTreatIntroMainClipSelectionAndStaticIsolation() {
        let serve = VoicePoseOverridePolicy.nekoTreatIntroClip(wasHoldingFish: false, wasHoldingBigFish: false, targetIsUpgraded: false)
        #expect(serve == .init(clipName: "fish_serve", duration: 1.9))
        let serveBig = VoicePoseOverridePolicy.nekoTreatIntroClip(wasHoldingFish: false, wasHoldingBigFish: false, targetIsUpgraded: true)
        #expect(serveBig == .init(clipName: "fish_serve_big", duration: 2.0))
        let refill = VoicePoseOverridePolicy.nekoTreatIntroClip(wasHoldingFish: true, wasHoldingBigFish: false, targetIsUpgraded: false)
        #expect(refill == .init(clipName: "fish_refill", duration: 2.6))
        let upgrade = VoicePoseOverridePolicy.nekoTreatIntroClip(wasHoldingFish: true, wasHoldingBigFish: false, targetIsUpgraded: true)
        #expect(upgrade == .init(clipName: "fish_refill_upgrade", duration: 2.8))
        let refillBig = VoicePoseOverridePolicy.nekoTreatIntroClip(wasHoldingFish: true, wasHoldingBigFish: true, targetIsUpgraded: true)
        #expect(refillBig == .init(clipName: "fish_refill_big", duration: 2.6))
        #expect(VoicePoseOverridePolicy.nekoTooFullClip == .init(clipName: "fish_full", duration: 3.6))
        #expect(VoicePoseOverridePolicy.nekoMainFishClipName(isUpgraded: false) == "fish_eat")
        #expect(VoicePoseOverridePolicy.nekoMainFishClipName(isUpgraded: true) == "fish_eat_big")

        var policy = VoicePoseOverridePolicy()
        let t0: TimeInterval = 700.0
        let mainDur = VoicePoseOverridePolicy.nekoMainFishDuration(isUpgraded: false)
        let ok1 = policy.trigger(
            .celebrating,
            duration: serve.duration + mainDur,
            allowInStaticLite: true,
            isUserTreat: true,
            introClipName: serve.clipName,
            introDuration: serve.duration,
            mainClipName: VoicePoseOverridePolicy.nekoMainFishClipName(isUpgraded: false),
            mainClipLoops: false,
            context: .init(now: t0, animatesChibi: true, basePose: .idle)
        )
        #expect(ok1)
        // 过场阶段优先返回 fish_serve，同时携带 mainClipName
        let midIntro = policy.resolveDetailed(context: .init(now: t0 + 0.5, animatesChibi: true, basePose: .idle))
        #expect(midIntro == .init(pose: .celebrating, oneShotClipName: "fish_serve", mainClipName: "fish_eat", mainClipLoops: false, playToken: 1))
        // 过场结束无缝接棒 fish_eat（oneShotClipName 为 nil，由 mainClipName 接管单次播完不循环）
        let mainPhase = policy.resolveDetailed(context: .init(now: t0 + serve.duration, animatesChibi: true, basePose: .idle))
        #expect(mainPhase == .init(pose: .celebrating, oneShotClipName: nil, mainClipName: "fish_eat", mainClipLoops: false, playToken: 1))

        // 静态简洁模式不挂 introClipName 也不挂 mainClipName，安全回退静态 .celebrating
        let okStatic = policy.trigger(
            .celebrating,
            duration: 6.5,
            allowInStaticLite: true,
            isUserTreat: true,
            introClipName: serveBig.clipName,
            introDuration: serveBig.duration,
            mainClipName: "fish_eat_big",
            mainClipLoops: false,
            context: .init(now: t0 + 20.0, animatesChibi: false, basePose: .idle)
        )
        #expect(okStatic)
        let staticRes = policy.resolveDetailed(context: .init(now: t0 + 20.2, animatesChibi: false, basePose: .idle))
        #expect(staticRes?.pose == .celebrating && staticRes?.oneShotClipName == nil && staticRes?.mainClipName == nil)
    }
}
