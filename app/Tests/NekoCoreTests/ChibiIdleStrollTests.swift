import CoreGraphics
import Foundation
import Testing
@testable import NekoCore

@Suite("动画版空闲小范围自主散步测试")
struct ChibiIdleStrollTests {
    private static let defaultBounds = CGRect(x: 0, y: 0, width: 1440, height: 900)

    private static func panelSize(for petScale: Double) -> CGSize {
        CGSize(width: (240 * petScale).rounded(), height: (276 * petScale).rounded())
    }

    @Test("四角色完整走完一轮散步：步态合法、不越界、全缩放档位顶部零裁剪")
    func allFourPersonasStrollCleanlyAcrossScales() {
        let scales = [0.70, 1.0, 1.35]
        let personas: [PersonaVoice] = [.neko, .lady, .dragon, .whale]

        for petScale in scales {
            let size = Self.panelSize(for: petScale)
            let maxAllowedLift = ChibiIdleStroll.maxLift(for: petScale)

            for persona in personas {
                var stroll = ChibiIdleStroll()
                let startOrigin = CGPoint(x: 600, y: 80)
                stroll.updateHome(midX: startOrigin.x + size.width / 2)

                let started = stroll.begin(
                    persona: persona,
                    origin: startOrigin,
                    size: size,
                    bounds: Self.defaultBounds,
                    petScale: petScale,
                    directionRoll: 0.8,
                    distanceRoll: 0.5
                )
                #expect(started, "\(persona) 在 scale=\(petScale) 应成功启动散步")
                #expect(stroll.isActive)

                var x = startOrigin.x
                var maxDisplacement: CGFloat = 0
                var seenFrames: Set<String> = []
                var finished = false
                var steps = 0

                while steps < 400 {
                    steps += 1
                    let res = stroll.step(
                        currentOriginX: x,
                        size: size,
                        bounds: Self.defaultBounds,
                        petScale: petScale,
                        dt: 1.0 / 30.0
                    )
                    x = res.originX
                    maxDisplacement = max(maxDisplacement, abs(x - startOrigin.x))
                    #expect(x >= Self.defaultBounds.minX - 0.5 && x <= Self.defaultBounds.maxX - size.width + 0.5)
                    #expect(res.offsetY <= 0.001 && res.offsetY >= -maxAllowedLift - 0.001, "\(persona) offsetY 越界: \(res.offsetY)")
                    #expect(res.scaleY <= 1.021, "\(persona) scaleY 过高有削头风险: \(res.scaleY)")
                    if let f = res.frameName { seenFrames.insert(f) }
                    if res.isFinished {
                        finished = true
                        #expect(res.offsetY == 0)
                        #expect(res.rotationDeg == 0)
                        break
                    }
                }

                #expect(finished, "\(persona) scale=\(petScale) 未能在限时内收步结束")
                #expect(!stroll.isActive)
                #expect(maxDisplacement >= 100, "\(persona) 实际移动距离过短: \(maxDisplacement)")
                if petScale == 1.0 {
                    let durationSec = Double(steps) / 30.0
                    #expect(durationSec >= 2.8, "\(persona) 1.0x 散步时长过短: \(durationSec)s")
                }

                switch persona {
                case .neko:
                    #expect(seenFrames.contains("front"))
                    #expect(seenFrames.contains { $0.hasPrefix("run") })
                case .lady:
                    #expect(seenFrames.contains("front"))
                    #expect(seenFrames.contains { $0.hasPrefix("walk") })
                case .dragon:
                    #expect(seenFrames.contains("open"))
                    #expect(seenFrames.contains("front"))
                    #expect(seenFrames.contains { $0.hasPrefix("glide") })
                case .whale:
                    #expect(seenFrames.contains("front"))
                    #expect(seenFrames.contains { $0.hasPrefix("walk") })
                }
            }
        }
    }

    @Test("连续多轮散步始终围绕 homeMidX ± 240pt 活动，绝不跑丢")
    func staysWithinHomeRadiusAcrossRounds() {
        let size = Self.panelSize(for: 1.0)
        var stroll = ChibiIdleStroll()
        var x: CGFloat = 700
        let homeMid = x + size.width / 2
        stroll.updateHome(midX: homeMid)

        for round in 0..<12 {
            let started = stroll.begin(
                persona: .neko,
                origin: CGPoint(x: x, y: 40),
                size: size,
                bounds: Self.defaultBounds,
                petScale: 1.0,
                directionRoll: round.isMultiple(of: 2) ? 0.1 : 0.9,
                distanceRoll: 0.9
            )
            #expect(started)
            var guardCount = 0
            while stroll.isActive && guardCount < 300 {
                guardCount += 1
                let res = stroll.step(currentOriginX: x, size: size, bounds: Self.defaultBounds, petScale: 1.0, dt: 1.0 / 30.0)
                x = res.originX
            }
            let midX = x + size.width / 2
            #expect(abs(midX - homeMid) <= ChibiIdleStroll.homeRadius + 1.0)
        }
    }

    @Test("超窄屏幕活动空间不足时拒绝启动散步，且 cancel 立即复位")
    func rejectsNarrowBoundsAndCancelsCleanly() {
        let size = Self.panelSize(for: 1.0)
        let narrow = CGRect(x: 0, y: 0, width: size.width + 40, height: 600)
        var stroll = ChibiIdleStroll()
        let ok = stroll.begin(persona: .lady, origin: CGPoint(x: 10, y: 20), size: size, bounds: narrow, petScale: 1.0)
        #expect(!ok)
        #expect(!stroll.isActive)

        // 宽屏启动后中途 cancel，立刻回到 idle
        let ok2 = stroll.begin(persona: .dragon, origin: CGPoint(x: 500, y: 20), size: size, bounds: Self.defaultBounds, petScale: 1.0)
        #expect(ok2)
        _ = stroll.step(currentOriginX: 500, size: size, bounds: Self.defaultBounds, petScale: 1.0, dt: 0.1)
        stroll.cancel()
        #expect(!stroll.isActive)
    }

    @Test("Claude 与大肥鱼宽屏散步必在 13 帧整步落脚点转入收步，绝不悬脚硬停")
    func claudeAndWhaleStopOnFullStrideBoundary() {
        let size = Self.panelSize(for: 1.0)
        for persona in [PersonaVoice.lady, .whale] {
            var stroll = ChibiIdleStroll()
            var x: CGFloat = 500
            stroll.updateHome(midX: x + size.width / 2)
            let started = stroll.begin(persona: persona, origin: CGPoint(x: x, y: 40), size: size, bounds: Self.defaultBounds, petScale: 1.0, directionRoll: 0.9, distanceRoll: 0.6)
            #expect(started)

            var lastWalkIdx: Int?
            var enteredTurn = false
            for _ in 0..<400 {
                let res = stroll.step(currentOriginX: x, size: size, bounds: Self.defaultBounds, petScale: 1.0, dt: 1.0 / 30.0)
                x = res.originX
                if let f = res.frameName, f.hasPrefix("walk"), let n = Int(f.dropFirst(4)) {
                    lastWalkIdx = n
                } else if res.frameName == "front" {
                    enteredTurn = true
                    break
                }
            }
            #expect(enteredTurn, "\(persona) 应切入 front 收步")
            // 即将跨过 13 帧边界（12->13 或 25->0）时落脚切 front，故最后一帧 walk 必在步尾（11..12 或 24..25）
            if let idx = lastWalkIdx {
                let mod = idx % 13
                #expect(mod == 11 || mod == 12, "\(persona) 最后一帧应落在整步末尾，实际 walk\(idx)")
            } else {
                Issue.record("\(persona) 未记录到走路帧")
            }
        }
    }

    @Test("AI 思考满 10 秒触发侧身低头慢踱：去程→side踩平静思→front转身→回程归位，并遵守 35s 单调时钟持久冷却")
    func thinkingPaceSideWalksPondersReturnsAndHonors35sCooldown() {
        let size = Self.panelSize(for: 1.0)
        var pace = ChibiThinkingPace()
        let startX: CGFloat = 600
        var x = startX
        var now: TimeInterval = 100.0

        // 非思考态高频调用 reset(now:) 绝不误刷冷却，不影响首次 10s 启动
        for i in 0..<10 {
            pace.reset(now: now + Double(i) * 0.5)
        }
        #expect(pace.cooldownUntil == nil)

        // 低频 0.25s 唤醒模拟思考等待 9.75s：不应提前动身
        for _ in 0..<39 {
            now += 0.25
            let ready = pace.tickWaiting(now: now, dt: 0.25)
            #expect(!ready)
        }
        // 第 40 次满 10.0s 准许启动侧身低头踱步
        now += 0.25
        let readyAt10 = pace.tickWaiting(now: now, dt: 0.25)
        #expect(readyAt10)
        let began = pace.begin(origin: CGPoint(x: x, y: 40), size: size, bounds: Self.defaultBounds, petScale: 1.0)
        #expect(began)
        #expect(pace.isActive)

        // 30fps 推进完整一轮：确认依次出现 paceXX、折返 side 静思、front 转身并精准回到起点
        var steps = 0
        var sawPace = false
        var sawSide = false
        var sawFront = false
        var maxDeviation: CGFloat = 0
        var finished = false
        let firstDirLeft = pace.facingLeft
        while steps < 300 {
            steps += 1
            now += 1.0 / 30.0
            let r = pace.step(currentOriginX: x, size: size, bounds: Self.defaultBounds, petScale: 1.0, now: now, dt: 1.0 / 30.0)
            x = r.originX
            maxDeviation = max(maxDeviation, abs(x - startX))
            if let f = r.frameName {
                if f.hasPrefix("pace") { sawPace = true }
                if f == "side" { sawSide = true }
                if f == "front" { sawFront = true }
            }
            if r.isFinished {
                finished = true
                break
            }
        }
        let duration = Double(steps) / 30.0
        #expect(finished)
        #expect(sawPace && sawSide && sawFront)
        #expect(duration >= 4.0 && duration <= 6.2, "侧身低头慢踱总时长应在 4.0~6.2s，实际 \(duration)s")
        #expect(maxDeviation >= 28 && maxDeviation <= 65, "思考踱步应紧致小范围，实际 \(maxDeviation)pt")
        #expect(abs(x - startX) <= 1.0, "回程应精准归位，实际偏移 \(x - startX)")
        #expect(pace.phase == .pondering)

        // 冷却 34.5s 内无论如何推进都不得再次触发
        let finishedAt = now
        while now < finishedAt + 34.5 {
            now += 0.25
            let ready = pace.tickWaiting(now: now, dt: 0.25)
            #expect(!ready)
        }
        // 满 35s 冷却后可立即启动下一轮，且优先反向起走
        now = finishedAt + ChibiThinkingPace.cooldownDuration + 0.1
        let readyAfterCooldown = pace.tickWaiting(now: now, dt: 0.25)
        #expect(readyAfterCooldown)
        let began2 = pace.begin(origin: CGPoint(x: x, y: 40), size: size, bounds: Self.defaultBounds, petScale: 1.0)
        #expect(began2)
        #expect(pace.facingLeft != firstDirLeft)

        // 中途被工具调用打断（.pacingOut 阶段）必须记入 35s 跨工具冷却，且无 35+10=45s 双重等待
        now += 0.5
        _ = pace.step(currentOriginX: x, size: size, bounds: Self.defaultBounds, petScale: 1.0, now: now, dt: 1.0 / 30.0)
        let interruptAt = now
        pace.reset(now: interruptAt)
        #expect(!pace.isActive)
        #expect((pace.cooldownUntil ?? 0) >= interruptAt + ChibiThinkingPace.cooldownDuration - 0.01)

        // 非活跃状态再次 reset 不刷新冷却
        let savedUntil = pace.cooldownUntil
        pace.reset(now: interruptAt + 5.0)
        #expect(pace.cooldownUntil == savedUntil)

        // 打断后 20s 回到思考态持续思考 14.5s（仍 < 35s 冷却）：保持安静
        now = interruptAt + 20.0
        for _ in 0..<58 {
            now += 0.25
            let ready = pace.tickWaiting(now: now, dt: 0.25)
            #expect(!ready)
        }
        // 到 interruptAt + 35.1s（已满 10s 思考且满 35s 冷却）立刻就绪
        now = interruptAt + ChibiThinkingPace.cooldownDuration + 0.1
        let readyAfterInterrupt = pace.tickWaiting(now: now, dt: 0.25)
        #expect(readyAfterInterrupt)

        pace.clearCooldown()
        #expect(pace.cooldownUntil == nil)
    }

    @Test("侧身思考踱步贴左右屏边启动零瞬移、不越界、全缩放归位且超窄屏安全拒绝")
    func thinkingPaceEdgesZeroTeleportAndRejectsNarrowBounds() {
        for petScale in [0.70, 1.0, 1.35] {
            let size = Self.panelSize(for: petScale)
            let minX = Self.defaultBounds.minX
            let maxX = Self.defaultBounds.maxX - size.width

            for startX in [maxX, minX, (minX + maxX) * 0.5] {
                var pace = ChibiThinkingPace()
                let started = pace.begin(origin: CGPoint(x: startX, y: 40), size: size, bounds: Self.defaultBounds, petScale: petScale)
                #expect(started, "scale=\(petScale) startX=\(startX) 应能自动朝开阔侧启动思考踱步")
                if startX == maxX { #expect(pace.facingLeft, "贴右墙必须朝左走") }
                if startX == minX { #expect(!pace.facingLeft, "贴左墙必须朝右走") }

                var x = startX
                var now: TimeInterval = 500.0
                for stepIdx in 0..<300 {
                    now += 1.0 / 30.0
                    let r = pace.step(currentOriginX: x, size: size, bounds: Self.defaultBounds, petScale: petScale, now: now, dt: 1.0 / 30.0)
                    if stepIdx == 0 {
                        #expect(abs(r.originX - startX) <= 4.0, "首帧零瞬移校验失败: \(r.originX - startX)")
                    }
                    x = r.originX
                    #expect(x >= minX - 0.5 && x <= maxX + 0.5)
                    if r.isFinished {
                        #expect(abs(x - startX) <= 1.0)
                        break
                    }
                }
                #expect(!pace.isActive)
            }
        }

        // 超窄屏拒绝动身
        let size = Self.panelSize(for: 1.0)
        let narrow = CGRect(x: 0, y: 0, width: size.width + 18, height: 600)
        var narrowPace = ChibiThinkingPace()
        let ok = narrowPace.begin(origin: CGPoint(x: 5, y: 40), size: size, bounds: narrow, petScale: 1.0)
        #expect(!ok)
        #expect(!narrowPace.isActive)
    }

    @Test("思考踱步各活跃阶段中途打断均写入 35s 冷却，7.5s 硬超时必收步，deferRetry 单调退避防 4Hz 风暴")
    func thinkingPaceMidPhaseInterruptsTimeoutAndBackoff() {
        let size = Self.panelSize(for: 1.0)
        let targetPhases: [ChibiThinkingPace.Phase] = [.midPonder, .turningMid, .pacingBack, .turningEnd]

        for targetPhase in targetPhases {
            var pace = ChibiThinkingPace()
            var x: CGFloat = 600
            var now: TimeInterval = 1000.0
            let started = pace.begin(origin: CGPoint(x: x, y: 40), size: size, bounds: Self.defaultBounds, petScale: 1.0)
            #expect(started)

            var reached = false
            for _ in 0..<240 {
                now += 1.0 / 30.0
                let r = pace.step(currentOriginX: x, size: size, bounds: Self.defaultBounds, petScale: 1.0, now: now, dt: 1.0 / 30.0)
                x = r.originX
                if pace.phase == targetPhase {
                    reached = true
                    break
                }
            }
            #expect(reached, "应能到达活跃阶段 \(targetPhase)")
            let interruptAt = now
            pace.reset(now: interruptAt)
            #expect(!pace.isActive)
            #expect((pace.cooldownUntil ?? 0) >= interruptAt + ChibiThinkingPace.cooldownDuration - 0.01)
        }

        // maxActiveDuration (7.5s) 硬超时兜底：即便原地传死 x 模拟卡住，超过 7.5s 也必切 .turningEnd 并在 0.16s 后结束进冷却
        var stuckPace = ChibiThinkingPace()
        var t: TimeInterval = 2000.0
        let stuckStarted = stuckPace.begin(origin: CGPoint(x: 600, y: 40), size: size, bounds: Self.defaultBounds, petScale: 1.0)
        #expect(stuckStarted)
        var forcedFinished = false
        for _ in 0..<260 {
            t += 1.0 / 30.0
            let r = stuckPace.step(currentOriginX: 600, size: size, bounds: Self.defaultBounds, petScale: 1.0, now: t, dt: 1.0 / 30.0)
            if r.isFinished {
                forcedFinished = true
                break
            }
        }
        #expect(forcedFinished)
        #expect(stuckPace.phase == .pondering)
        #expect((stuckPace.cooldownUntil ?? 0) >= t + ChibiThinkingPace.cooldownDuration - 0.05)

        // deferRetry 单调退避：5s 轻退避期间不重入，满 5s 恢复；35s 长退避不被后续 5s 缩短
        var retryPace = ChibiThinkingPace()
        var rt: TimeInterval = 3000.0
        for _ in 0..<40 {
            rt += 0.25
            _ = retryPace.tickWaiting(now: rt, dt: 0.25)
        }
        retryPace.deferRetry(now: rt, duration: ChibiThinkingPace.retryBackoffDuration)
        let beforeExpiry = retryPace.tickWaiting(now: rt + 4.5, dt: 0.25)
        #expect(!beforeExpiry)
        let afterExpiry = retryPace.tickWaiting(now: rt + 5.1, dt: 0.25)
        #expect(afterExpiry)

        retryPace.deferRetry(now: rt + 5.1, duration: ChibiThinkingPace.cooldownDuration)
        let longUntil = retryPace.cooldownUntil ?? 0
        retryPace.deferRetry(now: rt + 6.0, duration: ChibiThinkingPace.retryBackoffDuration)
        #expect((retryPace.cooldownUntil ?? 0) >= longUntil)
    }
}
