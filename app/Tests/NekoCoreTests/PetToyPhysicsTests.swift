import CoreGraphics
import Foundation
import Testing
@testable import NekoCore

@Suite("切片 3 猫系玩具重做（潜行扑击与真实物理毛线球）测试")
struct PetToyPhysicsTests {
    @Test("逗猫棒高悬 10 秒（300 帧）零垂直起飞，全程保持地面跟随或伏低潜行紧盯")
    func highLaserPointerNeverTriggersVerticalRocketJump() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let feel = PetLocomotionFeelConfig.default // maxPounceHeight = 200
        var petFrame = CGRect(x: 600, y: 24, width: 180, height: 220)
        var pounceRequests = 0
        var sawCrouchStalk = false

        // 激光点高悬在 y=650（远高于 catchY + 200），并在水平方向缓缓晃动 10 秒
        for frame in 0..<300 {
            let t = Double(frame) / 30.0
            let target = CGPoint(x: 690.0 + sin(t * 1.6) * 90.0, y: 650.0)
            let action = PetLaserPlayEngine.evaluate(
                petFrame: petFrame,
                target: target,
                visibleFrame: visible,
                edgeMargin: 24,
                feel: feel,
                pounceCooldownRemaining: 0,
                dt: 1.0 / 30.0
            )
            switch action {
            case .requestPounce:
                pounceRequests += 1
            case .moveGround(_, let nextX, _, _):
                petFrame.origin.x = nextX
            case .crouchStalk:
                sawCrouchStalk = true
            case .holdIdle:
                break
            }
        }

        #expect(pounceRequests == 0)
        #expect(sawCrouchStalk == true)
        #expect(petFrame.minY == 24)
    }

    @Test("逗猫棒降入合理高度（<= 200pt）时触发带前摇的斜向前扑")
    func reachableLaserPointerTriggersAngledPounce() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let feel = PetLocomotionFeelConfig.default
        let petFrame = CGRect(x: 600, y: 24, width: 180, height: 220)
        let catchY = petFrame.minY + petFrame.height * PetLaserPlayEngine.catchPointHeightRatio
        let target = CGPoint(x: petFrame.midX + 110, y: catchY + 135)

        let action = PetLaserPlayEngine.evaluate(
            petFrame: petFrame,
            target: target,
            visibleFrame: visible,
            edgeMargin: 24,
            feel: feel,
            pounceCooldownRemaining: 0,
            dt: 1.0 / 30.0
        )

        switch action {
        case .requestPounce(let dx, let rise):
            #expect(dx > 50 && dx < 120)
            #expect(rise > 120 && rise <= CGFloat(feel.maxPounceHeight) + 20)
        default:
            Issue.record("合理高度内应触发斜扑，实际: \(action)")
        }
    }

    @Test("毛线球真实摩擦滚动动能单调衰减并完全滚停，绝不低速随机抽风加速")
    func yarnBallDecaysMonotonicallyAndSettlesWithoutRandomSpike() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let floorY = visible.minY + 24.0 + YarnBallPhysics.radius
        var ball = YarnBallState(
            position: CGPoint(x: 400, y: floorY),
            velocity: CGVector(dx: 160, dy: 0)
        )

        var prevSpeed = abs(ball.velocity.dx)
        for _ in 0..<240 {
            ball = YarnBallPhysics.step(state: ball, visibleFrame: visible, floorOffset: 24.0, dt: 1.0 / 30.0)
            let curSpeed = abs(ball.velocity.dx)
            #expect(curSpeed <= prevSpeed + 0.001)
            prevSpeed = curSpeed
        }
        #expect(ball.isSettled == true)
        #expect(ball.velocity.dx == 0)
        #expect(ball.velocity.dy == 0)
    }

    @Test("猫娘靠近毛线球伸爪拍飞产生斜上弧线且遵守冷却防连拍")
    func yarnBallPawSwatAppliesArcAndRespectsCooldown() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let floorY = visible.minY + 24.0 + YarnBallPhysics.radius
        let settled = YarnBallState(position: CGPoint(x: 720, y: floorY), velocity: .zero)

        let first = YarnBallPhysics.applyPawSwat(state: settled, petCenterX: 680, visibleFrame: visible, randomFactor: 0.5)
        #expect(first.didSwat == true)
        #expect(first.state.velocity.dx > 200)
        #expect(first.state.velocity.dy > 250)
        #expect(first.state.swatCooldownRemaining > 1.0)

        // 冷却未结束前不可重复连拍
        let second = YarnBallPhysics.applyPawSwat(state: first.state, petCenterX: 680, visibleFrame: visible, randomFactor: 0.5)
        #expect(second.didSwat == false)
    }
}
