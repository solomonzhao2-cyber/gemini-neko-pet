import CoreGraphics
import Foundation
import Testing
@testable import NekoCore

@Suite("Gemini 追玩具")
struct PetPlayfulChaseTests {
    private let size = CGSize(width: 180, height: 220)
    private let bounds = CGRect(x: 0, y: 0, width: 1400, height: 800)
    private let scale: CGFloat = 0.3

    /// 跑一段时间，返回经过的阶段（去重）和最后的位置
    private func run(_ chase: inout PetPlayfulChase, from start: CGPoint, toy: CGPoint, canJump: Bool = true, seconds: Double,
                     check: (PetPlayfulChase, CGPoint, CGPoint) -> Void = { _, _, _ in }) -> (phases: [PetPlayfulChase.Phase], end: CGPoint) {
        var at = start
        var phases: [PetPlayfulChase.Phase] = []
        for _ in 0..<Int(seconds * 30) {
            let next = chase.step(ground: at, toy: toy, size: size, bounds: bounds, scale: scale, canJump: canJump, dt: 1.0 / 30)
            check(chase, at, next)
            at = next
            if phases.last != chase.phase { phases.append(chase.phase) }
        }
        return (phases, at)
    }

    @Test func 远处的羽毛先准备再跑最后跳起接住() {
        var chase = PetPlayfulChase()
        let result = run(&chase, from: .zero, toy: CGPoint(x: 1000, y: 170), seconds: 4)
        #expect(Array(result.phases.prefix(5)) == [.watching, .ready, .running, .jumping, .caught])
    }

    @Test func 接住后举一会儿再继续玩() {
        var chase = PetPlayfulChase()
        var names: [String] = []
        _ = run(&chase, from: .zero, toy: CGPoint(x: 600, y: 170), seconds: 7) { c, _, _ in
            if c.isHolding, names.last != c.frameName { names.append(c.frameName) }
        }
        #expect(Array(names.prefix(5)) == ["grab", "land", "hold", "raise", "proud"])
    }

    @Test func 羽毛在身后时刹车转身() {
        var chase = PetPlayfulChase()
        let first = run(&chase, from: .zero, toy: CGPoint(x: 1300, y: 170), seconds: 1.4)
        #expect(chase.phase == .running)
        let second = run(&chase, from: first.end, toy: CGPoint(x: 60, y: 170), seconds: 1.2)
        #expect(Array(second.phases.prefix(4)) == [.running, .braking, .turning, .ready] || Array(second.phases.prefix(3)) == [.braking, .turning, .ready])
        #expect(chase.facingLeft)
    }

    @Test func 够不着时只在原地跳几下不会飞上去() {
        var chase = PetPlayfulChase()
        var jumps = 0
        var wasJumping = false
        _ = run(&chase, from: CGPoint(x: 400, y: 0), toy: CGPoint(x: 520, y: 780), seconds: 20) { c, _, next in
            #expect(next.y == 0)
            #expect(c.lift <= size.height * 0.42 + 0.01)
            if c.phase == .jumping, !wasJumping { jumps += 1 }
            wasJumping = c.phase == .jumping
            #expect(!c.isHolding)
        }
        #expect(jumps == PetPlayfulChase.maxVainHops)
    }

    @Test func 在半空开始玩会先落地() {
        var chase = PetPlayfulChase()
        let result = run(&chase, from: CGPoint(x: 300, y: 400), toy: CGPoint(x: 390, y: 700), seconds: 1)
        #expect(result.phases.first == .dropping)
        #expect(result.end.y == 0)
    }

    @Test func 跑步位移和步态对得上脚不打滑() {
        var chase = PetPlayfulChase()
        _ = run(&chase, from: .zero, toy: CGPoint(x: 1300, y: 170), seconds: 1.6) { c, old, new in
            guard c.phase == .running else { return }
            #expect(new.x - old.x <= PetPlayfulChase.stride * scale * 0.81)
        }
    }

    @Test func 毛线球跑到跟前就停不跳() {
        var chase = PetPlayfulChase()
        let result = run(&chase, from: .zero, toy: CGPoint(x: 900, y: 30), canJump: false, seconds: 5)
        #expect(!result.phases.contains(.jumping))
        #expect(abs(result.end.x + size.width / 2 - 900) < 60)
    }

    @Test func 羽毛有最高速度而且绳子不会变长() {
        var toy = FeatherToy(at: .zero)
        for _ in 0..<40 {
            let old = toy.hand
            toy.step(mouse: CGPoint(x: 5000, y: 300), dt: 1.0 / 30)
            #expect(hypot(toy.hand.x - old.x, toy.hand.y - old.y) <= FeatherToy.maxHandSpeed / 30 + 0.01)
            #expect(hypot(toy.tip.x - toy.hand.x, toy.tip.y - toy.hand.y) <= FeatherToy.stringLength + 0.01)
        }
        for _ in 0..<300 { toy.step(mouse: toy.hand, dt: 1.0 / 30) }
        #expect(abs(toy.swing) < 0.1)
    }

    @Test func 羽毛在头顶也接得住而且不会倒着飘() {
        var chase = PetPlayfulChase()
        let result = run(&chase, from: CGPoint(x: 500, y: 0), toy: CGPoint(x: 590, y: 170), seconds: 1.2)
        #expect(result.phases.contains(.caught))
        #expect(abs(result.end.x - 500) < 20)
    }

    @Test func 玩具在身边晃来晃去时不会来回抽着转身() {
        var chase = PetPlayfulChase()
        var turns = 0
        var wasLeft = false
        for i in 0..<90 {
            let toy = CGPoint(x: 590 + (i / 8 % 2 == 0 ? 40 : -40), y: 780)
            _ = chase.step(ground: CGPoint(x: 500, y: 0), toy: toy, size: size, bounds: bounds, scale: scale, canJump: true, dt: 1.0 / 30)
            if chase.facingLeft != wasLeft { turns += 1; wasLeft = chase.facingLeft }
        }
        #expect(turns <= 4)
    }

    @Test func 抱完球回来从站着开始不接着刹车() {
        var chase = PetPlayfulChase()
        _ = run(&chase, from: .zero, toy: CGPoint(x: 1300, y: 30), canJump: false, seconds: 1.2)
        #expect(chase.phase == .running)
        chase.rest()
        #expect(chase.phase == .watching)
        #expect(chase.frameName == "stand")
    }
}
