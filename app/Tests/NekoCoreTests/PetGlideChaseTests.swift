import CoreGraphics
import Foundation
import Testing
@testable import NekoCore

@Suite("GPT 追玩具")
struct PetGlideChaseTests {
    private let size = CGSize(width: 180, height: 220)
    private let bounds = CGRect(x: 0, y: 0, width: 1400, height: 800)
    private let scale: CGFloat = 0.3

    private func run(_ chase: inout PetGlideChase, from start: CGPoint, toy: CGPoint, canJump: Bool = true, seconds: Double,
                     check: (PetGlideChase, CGPoint, CGPoint) -> Void = { _, _, _ in }) -> (phases: [PetGlideChase.Phase], end: CGPoint) {
        var at = start
        var phases: [PetGlideChase.Phase] = []
        for _ in 0..<Int(seconds * 30) {
            let next = chase.step(ground: at, toy: toy, size: size, bounds: bounds, scale: scale, canJump: canJump, dt: 1.0 / 30)
            check(chase, at, next)
            at = next
            if phases.last != chase.phase { phases.append(chase.phase) }
        }
        return (phases, at)
    }

    @Test func 展翅滑过去落地后双手接住() {
        var chase = PetGlideChase()
        let result = run(&chase, from: .zero, toy: CGPoint(x: 800, y: 82), seconds: 8) { c, old, new in
            #expect(new.x >= old.x)
            #expect(new.x - old.x <= PetGlideChase.topSpeed * scale / 30 + 0.01)
            #expect(c.lift >= 0 && c.lift <= PetGlideChase.hover * scale + 0.01)
            if c.isHolding { #expect(c.lift == 0) }
        }
        #expect(Array(result.phases.prefix(8)) == [.watching, .lifting, .gliding, .landing, .watching, .receiving, .settling, .caught])
        #expect(abs(result.end.x + size.width / 2 + PetGlideChase.palm.x * scale - 800) < 6)
    }

    @Test func 羽毛到身后时在空中转身() {
        var chase = PetGlideChase()
        let first = run(&chase, from: .zero, toy: CGPoint(x: 1300, y: 82), seconds: 1.5)
        #expect(chase.phase == .gliding)
        let second = run(&chase, from: first.end, toy: CGPoint(x: 30, y: 82), seconds: 1)
        #expect(Array(second.phases.prefix(2)) == [.turning, .gliding])
        #expect(chase.facingLeft)
    }

    @Test func 够不着时落地站着看不会飞上去() {
        var chase = PetGlideChase()
        _ = run(&chase, from: .zero, toy: CGPoint(x: 700, y: 780), seconds: 12) { c, _, next in
            #expect(next.y == 0)
            #expect(!c.isHolding)
        }
        #expect(chase.phase == .watching)
        #expect(chase.lift == 0)
    }

    @Test func 玩具在屏幕边上时不会反复起落() {
        var chase = PetGlideChase()
        var lifts = 0
        var last = PetGlideChase.Phase.watching
        _ = run(&chase, from: CGPoint(x: 900, y: 0), toy: CGPoint(x: 1398, y: 700), seconds: 12) { c, _, new in
            #expect(new.x <= bounds.maxX - size.width)
            if c.phase == .lifting, last != .lifting { lifts += 1 }
            last = c.phase
        }
        #expect(lifts == 1)
        #expect(chase.phase == .watching)
    }

    @Test func 玩具在身边晃来晃去时不会来回抽着转身() {
        var chase = PetGlideChase()
        var turns = 0
        var wasLeft = false
        var at = CGPoint(x: 500, y: 0)
        for i in 0..<90 {
            let toy = CGPoint(x: 590 + (i / 8 % 2 == 0 ? 40 : -40), y: 780)
            at = chase.step(ground: at, toy: toy, size: size, bounds: bounds, scale: scale, canJump: true, dt: 1.0 / 30)
            if chase.facingLeft != wasLeft { turns += 1; wasLeft = chase.facingLeft }
        }
        #expect(turns <= 3)
    }

    @Test func 毛线球滑到跟前就停() {
        var chase = PetGlideChase()
        let result = run(&chase, from: .zero, toy: CGPoint(x: 700, y: 30), canJump: false, seconds: 8)
        #expect(!result.phases.contains(.receiving))
        #expect(abs(result.end.x + size.width / 2 - 700) < 45)
    }

    @Test func 在半空开始玩会先飘到地上() {
        var chase = PetGlideChase()
        let result = run(&chase, from: CGPoint(x: 300, y: 300), toy: CGPoint(x: 410, y: 700), seconds: 1.5)
        #expect(result.phases.first == .dropping)
        #expect(result.end.y == 0)
    }
}
