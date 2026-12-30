import CoreGraphics
import Foundation
import Testing
@testable import NekoCore

@Suite("切片 1 运动状态机与三段式起跳/坐姿闭环测试")
struct PetLocomotionTests {
    @Test("PetLocomotionFeelConfig 构造夹紧且 JSON 读档仅保留开关、其余隐藏数值回落默认")
    func feelConfigBackwardCompatibleDecodeAndClamp() throws {
        // 1) 直接构造仍按安全边界夹紧
        let direct = PetLocomotionFeelConfig(
            walkSpeed: 999.0,
            jumpAnticipationSeconds: 0.01,
            maxPounceHeight: 999.0,
            autonomyEnabled: false
        )
        #expect(direct.walkSpeed == 160.0)
        #expect(direct.jumpAnticipationSeconds == 0.10)
        #expect(direct.maxPounceHeight == 280.0)
        #expect(direct.autonomyEnabled == false)

        // 2) 老 JSON 读档仅保留 autonomyEnabled 与 pocketFurnitureEnabled，其余已下线手感滑块数值回落默认
        let raw = """
        {
          "walkSpeed": 155.0,
          "jogSpeed": 310.0,
          "jumpAnticipationSeconds": 0.24,
          "maxPounceHeight": 270.0,
          "autonomyFrequencyScale": 1.6,
          "autonomyEnabled": false,
          "pocketFurnitureEnabled": false
        }
        """
        let decoded = try JSONDecoder().decode(PetLocomotionFeelConfig.self, from: Data(raw.utf8))
        #expect(decoded.autonomyEnabled == false)
        #expect(decoded.pocketFurnitureEnabled == false)
        #expect(decoded.walkSpeed == PetLocomotionFeelConfig.default.walkSpeed)
        #expect(decoded.jogSpeed == PetLocomotionFeelConfig.default.jogSpeed)
        #expect(decoded.jumpAnticipationSeconds == PetLocomotionFeelConfig.default.jumpAnticipationSeconds)
        #expect(decoded.maxPounceHeight == PetLocomotionFeelConfig.default.maxPounceHeight)
        #expect(decoded.autonomyFrequencyScale == PetLocomotionFeelConfig.default.autonomyFrequencyScale)
        #expect(decoded.throwMaxSpeed == 900.0)

        // 嵌入 AppConfig 老 JSON 无 locomotionFeel 且含废弃 growthXP 字段时无损回退默认并保留有效字段
        let legacyAppConfig = """
        {
          "configVersion": 2,
          "growthXP": 1234,
          "petScale": 1.22
        }
        """
        let appDecoded = try JSONDecoder().decode(AppConfig.self, from: Data(legacyAppConfig.utf8))
        #expect(abs(appDecoded.petScale - 1.22) < 0.001)
        #expect(appDecoded.locomotionFeel == .default)
    }

    @Test("三段跳严格遵守前摇(jumpAnticipation) -> 升空 -> 下落 -> 落地缓冲 -> idle，绝不零前摇直接起飞")
    func threeStageJumpEnforcesAnticipationAndLandingRecovery() {
        let feel = PetLocomotionFeelConfig.default
        var fsm = PetLocomotionMachine(feel: feel)

        let accepted = fsm.requestJump(horizontalDelta: 120, desiredRise: 140)
        #expect(accepted == true)
        #expect(fsm.state == .jumpAnticipation)
        #expect(fsm.velocity == .zero)

        // 前摇期间（以正常 30Hz 帧步长推进，未满 0.16s）必须保持 jumpAnticipation 且不可原地离地
        for _ in 0..<3 {
            let midStep = fsm.step(dt: 0.04, isGrounded: true)
            #expect(midStep.didLaunchJump == false)
            #expect(fsm.state == .jumpAnticipation)
            #expect(fsm.velocity.dy == 0)
        }

        // 满 0.16s 后正式起跳进入 jumpAscend，且垂直初速严格受 maxPounceHeight 约束
        let launchStep = fsm.step(dt: 0.05, isGrounded: true)
        #expect(launchStep.didLaunchJump == true)
        #expect(fsm.state == .jumpAscend)
        #expect(fsm.velocity.dy > 0)
        #expect(fsm.velocity.dx > 0)

        // 模拟完整飞行抛物线直至下落触地
        var sawFall = false
        var sawLand = false
        var height: CGFloat = 0.0
        var maxHeight: CGFloat = 0.0
        for _ in 0..<80 {
            let dt: TimeInterval = 1.0 / 30.0
            let grounded = height <= 0.1 && fsm.velocity.dy <= 0
            let out = fsm.step(dt: dt, isGrounded: grounded)
            if fsm.state.isAirborne {
                height = max(0.0, height + fsm.velocity.dy * CGFloat(dt))
                maxHeight = max(maxHeight, height)
            }
            if fsm.state == .jumpFall { sawFall = true }
            if fsm.state == .jumpLand {
                sawLand = true
                #expect(out.landingImpactIntensity >= 0.0)
                break
            }
        }
        #expect(sawFall == true)
        #expect(sawLand == true)
        #expect(maxHeight <= CGFloat(feel.maxPounceHeight) + 25.0)

        // 落地缓冲（0.22s，以正常帧步长推进）结束后自动回归 idle
        for _ in 0..<3 {
            _ = fsm.step(dt: 0.04, isGrounded: true)
        }
        #expect(fsm.state == .jumpLand)
        for _ in 0..<4 {
            _ = fsm.step(dt: 0.04, isGrounded: true)
        }
        #expect(fsm.state == .idle)
    }

    @Test("高度超限请求被 maxPounceHeight 夹紧，杜绝原地垂直火箭发射")
    func jumpVelocityClampedByMaxPounceHeight() {
        let feel = PetLocomotionFeelConfig(maxPounceHeight: 200.0, gravity: 1650.0)
        let vel = PetLocomotionMachine.computeJumpVelocity(horizontalDelta: 0, desiredRise: 750.0, feel: feel)
        let maxExpectedVy = sqrt(2.0 * CGFloat(feel.gravity) * CGFloat(feel.maxPounceHeight))
        #expect(abs(vel.dy - maxExpectedVy) < 1.0)
        #expect(vel.dy < 900.0)
    }

    @Test("步态速度比归一化防滑步与坐姿三段过渡闭环")
    func groundSpeedRatioAndSittingThreeStageTransitions() {
        var fsm = PetLocomotionMachine(feel: .default)
        fsm.setGroundMove(gait: .walk, facingLeft: true, actualSpeed: 95.0)
        #expect(fsm.state == .walk)
        #expect(fsm.facingLeft == true)
        #expect(abs(fsm.speedRatio - 1.0) < 0.01)

        // 极端速度夹紧在 [0.65, 1.55]
        fsm.setGroundMove(gait: .jog, facingLeft: false, actualSpeed: 900.0)
        #expect(fsm.state == .jog)
        #expect(fsm.speedRatio == 1.55)

        // 坐姿三段：sitEnter -> sitIdle -> sitExit -> jumpFall
        fsm.beginSitTransition()
        #expect(fsm.state == .sitEnter)
        for _ in 0..<20 {
            _ = fsm.step(dt: 0.03, isGrounded: false)
        }
        #expect(fsm.state == .sitIdle)

        fsm.beginSitExit(dropAfterExit: true)
        #expect(fsm.state == .sitExit)
        var exited = false
        for _ in 0..<20 {
            let out = fsm.step(dt: 0.03, isGrounded: false)
            if out.didCompleteSitExit {
                exited = true
                break
            }
        }
        #expect(exited == true)
        #expect(fsm.state == .jumpFall)
    }

    @Test("状态打断优先级：dragged 最高，AI 工作态打断散步/潜行/前摇但不破坏坐姿与拖拽")
    func interruptionPriorityRespectsDragAndWorkMood() {
        var fsm = PetLocomotionMachine(feel: .default)

        // AI 工作态立即打断散步与起跳前摇
        fsm.setGroundMove(gait: .walk, facingLeft: false, actualSpeed: 95.0)
        #expect(fsm.interruptForWorkMood(.coding) == true)
        #expect(fsm.state == .idle)

        _ = fsm.requestJump(horizontalDelta: 60, desiredRise: 120)
        #expect(fsm.state == .jumpAnticipation)
        #expect(fsm.interruptForWorkMood(.thinking) == true)
        #expect(fsm.state == .idle)

        // 坐姿时 AI 工作态不打断下半身坐姿
        fsm.beginSitTransition()
        #expect(fsm.interruptForWorkMood(.celebrating) == false)
        #expect(fsm.state == .sitEnter)

        // 拖拽随时打断坐姿且工作态无法打断拖拽
        fsm.setDragged(true)
        #expect(fsm.state == .dragged)
        #expect(fsm.interruptForWorkMood(.apologizing) == false)
        #expect(fsm.state == .dragged)

        fsm.setDragged(false)
        #expect(fsm.state == .idle)
    }

    @Test("P5 原地伸懒腰与口袋沙发坐/躺状态闭环及 AI 工作态瞬时收起")
    func stretchAndPocketSofaLoungeLifecycleAndWorkInterrupt() {
        var fsm = PetLocomotionMachine(feel: .default)

        // 1) 原地伸懒腰 3.2s 后自动回归 idle
        #expect(fsm.beginStretch() == true)
        #expect(fsm.state == .stretch)
        for _ in 0..<70 {
            _ = fsm.step(dt: 0.05, isGrounded: true)
        }
        #expect(fsm.state == .idle)

        // 2) 弹出沙发坐下 -> 歪靠打盹 -> 优雅起身（经 sitExit -> idle，不下落）
        #expect(fsm.beginLoungeSit() == true)
        #expect(fsm.state == .loungeSit)
        #expect(fsm.state.isLoungeState == true)
        #expect(fsm.beginLoungeNap() == true)
        #expect(fsm.state == .loungeNap)
        #expect(fsm.exitLounge() == true)
        #expect(fsm.state == .sitExit)
        for _ in 0..<15 {
            _ = fsm.step(dt: 0.03, isGrounded: true)
        }
        #expect(fsm.state == .idle)

        // 3) 沙发坐/躺或伸懒腰期间收到 AI 工作态信号 -> 100% 立即收起回归 idle
        #expect(fsm.beginLoungeNap() == true)
        #expect(fsm.interruptForWorkMood(.coding) == true)
        #expect(fsm.state == .idle)

        #expect(fsm.beginStretch() == true)
        #expect(fsm.interruptForWorkMood(.thinking) == true)
        #expect(fsm.state == .idle)
    }
}
