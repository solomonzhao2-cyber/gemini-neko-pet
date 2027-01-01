import CoreGraphics
import Foundation
import Testing
@testable import NekoCore

@Suite("桌面玩具（2D 蹦跳追逐与毛线球物理）测试")
struct PetToyPhysicsTests {
    @Test("2D 追玩具：能追到、不出屏幕、到了就停稳落地")
    func hopChaseArrivesAndSettles() {
        let bounds = CGRect(x: 24, y: 24, width: 1392, height: 852)
        let size = CGSize(width: 176, height: 202)
        var chase = ChibiHopChase()
        var origin = CGPoint(x: 100, y: 24)
        var peak: CGFloat = 0
        for _ in 0..<600 {
            origin = chase.step(origin: origin, desired: CGPoint(x: 5000, y: 5000), size: size, bounds: bounds, dt: 1.0 / 30.0)
            peak = max(peak, chase.lift)
            #expect(origin.x >= bounds.minX && origin.x + size.width <= bounds.maxX)
            #expect(origin.y >= bounds.minY && origin.y + size.height <= bounds.maxY)
        }
        #expect(hypot(bounds.maxX - size.width - origin.x, bounds.maxY - size.height - origin.y) <= ChibiHopChase.stopDistance)
        #expect(peak > 20)
        #expect(!chase.isMoving)
        #expect(chase.lift == 0)
    }

    @Test("2D 追玩具：蹲着蓄力和落地时脚不滑，腾空才往前走，朝向对得上")
    func hopChaseOnlyTravelsInTheAir() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 176, height: 202)
        var chase = ChibiHopChase()
        var origin = CGPoint(x: 1000, y: 0)
        var airborneFrames = 0
        for _ in 0..<60 {
            let next = chase.step(origin: origin, desired: CGPoint(x: 100, y: 0), size: size, bounds: bounds, dt: 1.0 / 60.0)
            if chase.pose == .leap { airborneFrames += 1 }
            if chase.pose == .ready, chase.lift == 0, hypot(next.x - origin.x, next.y - origin.y) > 8 { Issue.record("脚在地上滑") }
            origin = next
        }
        #expect(airborneFrames > 20)
        #expect(origin.x < 850)
        #expect(chase.facingLeft)
    }

    @Test("2D 追玩具：目标只在身边小幅晃动时不动身")
    func hopChaseIgnoresJitter() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        var chase = ChibiHopChase()
        let origin = CGPoint(x: 400, y: 300)
        for i in 0..<60 {
            let desired = CGPoint(x: 400 + (i % 2 == 0 ? 40.0 : -40.0), y: 300)
            #expect(chase.step(origin: origin, desired: desired, size: CGSize(width: 176, height: 202), bounds: bounds, dt: 1.0 / 30.0) == origin)
        }
        #expect(chase.lift == 0)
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

    @Test("球捏在手里举到她身前也能被抢走")
    func heldYarnBallCanBeTaken() {
        let pet = CGRect(x: 500, y: 40, width: 170, height: 210)
        func ball(_ x: CGFloat, _ y: CGFloat, held: Bool, cooldown: Double = 0) -> YarnBallState {
            YarnBallState(position: CGPoint(x: x, y: y), isGrabbedByUser: held, swatCooldownRemaining: cooldown)
        }
        // 脚边、胸前、脸前都算
        for y: CGFloat in [42, 120, 230] {
            #expect(YarnBallPhysics.canCatch(state: ball(560, y, held: true), petFrame: pet))
        }
        // 刚拿起来、离得远、举过头顶都抢不到
        #expect(!YarnBallPhysics.canCatch(state: ball(560, 120, held: true, cooldown: 0.3), petFrame: pet))
        #expect(!YarnBallPhysics.canCatch(state: ball(760, 120, held: true), petFrame: pet))
        #expect(!YarnBallPhysics.canCatch(state: ball(585, 300, held: true), petFrame: pet))
        // 没捏着的球照旧
        #expect(YarnBallPhysics.canCatch(state: ball(560, 82, held: false), petFrame: pet))
        #expect(!YarnBallPhysics.canCatch(state: ball(560, 230, held: false), petFrame: pet))
    }

    @Test("三个角色都会走到捏着不动的球跟前并够得着")
    func everyoneReachesHeldBall() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 170, height: 210)
        for persona in [PersonaVoice.neko, .lady, .dragon] {
            for x: CGFloat in [40, 300, 640, 700, 760, 1100, 1400] {
                guard var chase = persona.makeToyChase() else {
                    Issue.record("\(persona) 应提供专用追玩具状态机")
                    continue
                }
                var at = CGPoint(x: 615, y: 8)
                var ball = YarnBallState(position: CGPoint(x: x, y: 130), isGrabbedByUser: true, swatCooldownRemaining: YarnBallPhysics.pickUpGraceSeconds)
                var isCaught = false
                for _ in 0..<(30 * 20) where !isCaught {
                    ball = YarnBallPhysics.step(state: ball, visibleFrame: visible, dt: 1.0 / 30)
                    at = chase.step(ground: at, toy: ball.position, size: size, bounds: visible.insetBy(dx: 8, dy: 8), scale: 0.28, canJump: false, dt: 1.0 / 30)
                    isCaught = YarnBallPhysics.canCatch(state: ball, petFrame: CGRect(origin: at, size: size))
                }
                #expect(isCaught, "\(persona) 够不到 x=\(x)")
            }
        }
        // 大肥鱼（.whale）首期走 ChibiHopChase 兜底，同样应能蹦跳够到毛线球
        #expect(PersonaVoice.whale.makeToyChase() == nil)
        for x: CGFloat in [40, 700, 1400] {
            var hop = ChibiHopChase()
            var at = CGPoint(x: 615, y: 8)
            var ball = YarnBallState(position: CGPoint(x: x, y: 130), isGrabbedByUser: true, swatCooldownRemaining: YarnBallPhysics.pickUpGraceSeconds)
            var isCaught = false
            let bounds = visible.insetBy(dx: 8, dy: 8)
            for _ in 0..<(30 * 20) where !isCaught {
                ball = YarnBallPhysics.step(state: ball, visibleFrame: visible, dt: 1.0 / 30)
                let desired = CGPoint(x: ball.position.x - size.width * 0.5, y: bounds.minY)
                at = hop.step(origin: at, desired: desired, size: size, bounds: bounds, dt: 1.0 / 30)
                isCaught = YarnBallPhysics.canCatch(state: ball, petFrame: CGRect(origin: CGPoint(x: at.x, y: at.y + hop.lift), size: size))
            }
            #expect(isCaught, "大肥鱼 ChibiHopChase 够不到 x=\(x)")
        }
    }
}
