import CoreGraphics
import Foundation
import Testing
@testable import NekoCore

@Suite("Claude 追玩具")
struct PetStrollChaseTests {
    private let size = CGSize(width: 180, height: 220)
    private let bounds = CGRect(x: 0, y: 0, width: 1400, height: 800)
    private let scale: CGFloat = 0.3
    /// 羽毛垂在她指尖的高度
    private let handHeight: CGFloat = 100

    private func run(_ chase: inout PetStrollChase, from start: CGPoint, toy: CGPoint, canJump: Bool = true, seconds: Double,
                     check: (PetStrollChase, CGPoint, CGPoint) -> Void = { _, _, _ in }) -> (phases: [PetStrollChase.Phase], end: CGPoint) {
        var at = start
        var phases: [PetStrollChase.Phase] = []
        for _ in 0..<Int(seconds * 30) {
            let next = chase.step(ground: at, toy: toy, size: size, bounds: bounds, scale: scale, canJump: canJump, dt: 1.0 / 30)
            check(chase, at, next)
            at = next
            if phases.last != chase.phase { phases.append(chase.phase) }
        }
        return (phases, at)
    }

    @Test func 走过去轻点一下等荡回来再拈住() {
        var chase = PetStrollChase()
        var pushes = 0
        let result = run(&chase, from: .zero, toy: CGPoint(x: 500, y: handHeight), seconds: 12) { c, _, _ in
            if let push = c.featherPush { pushes += 1; #expect(push.dx > 0) }
        }
        #expect(Array(result.phases.prefix(7)) == [.watching, .walking, .watching, .tapping, .waiting, .taking, .caught])
        #expect(pushes >= 1)
    }

    @Test func 拈住后夹进书里再抱着书() {
        var chase = PetStrollChase()
        var names: [String] = []
        _ = run(&chase, from: .zero, toy: CGPoint(x: 160, y: handHeight), seconds: 6) { c, _, _ in
            if c.isHolding, names.last != c.frameName { names.append(c.frameName) }
        }
        #expect(names == ["take", "bring", "tuck", "bookmark", "bookmark_blink", "bookmark"])
    }

    @Test func 走路位移和步态对得上而且只在两脚踩实时停() {
        var chase = PetStrollChase()
        var last = ""
        var wasWalking = false
        _ = run(&chase, from: .zero, toy: CGPoint(x: 900, y: 700), seconds: 14) { c, old, new in
            if c.phase == .walking {
                #expect(new.x - old.x <= PetStrollChase.stride * scale * PetStrollChase.fastRate + 0.01)
                last = c.frameName
            } else if wasWalking {
                #expect(["walk11", "walk12", "walk24", "walk25"].contains(last))
            }
            wasWalking = c.phase == .walking
        }
        #expect(chase.phase == .watching)
    }

    @Test func 停下来时指尖离羽毛不超过半步() {
        for x in stride(from: CGFloat(300), through: 900, by: 37) {
            var chase = PetStrollChase()
            let end = run(&chase, from: .zero, toy: CGPoint(x: x, y: 700), seconds: 14).end
            let finger = end.x + size.width / 2 + PetStrollChase.finger.x * scale
            #expect(abs(finger - x) <= PetStrollChase.stride * scale * PetStrollChase.stepFrames / 2 + 0.5)
        }
    }

    @Test func 够不着时站着看不跳也不飞() {
        var chase = PetStrollChase()
        _ = run(&chase, from: CGPoint(x: 400, y: 0), toy: CGPoint(x: 540, y: 780), seconds: 15) { c, _, next in
            #expect(next.y == 0)
            #expect(c.lift == 0)
            #expect(!c.isHolding)
        }
    }

    @Test func 羽毛到身后先停稳再转身() {
        var chase = PetStrollChase()
        let first = run(&chase, from: .zero, toy: CGPoint(x: 1300, y: handHeight), seconds: 2)
        #expect(chase.phase == .walking)
        let second = run(&chase, from: first.end, toy: CGPoint(x: 20, y: handHeight), seconds: 3)
        #expect(Array(second.phases.prefix(4)) == [.walking, .watching, .turning, .watching])
        #expect(chase.facingLeft)
    }

    @Test func 玩具在屏幕边上时不会原地踏步() {
        var chase = PetStrollChase()
        var frames = 0
        var wasWalking = false
        _ = run(&chase, from: CGPoint(x: 1150, y: 0), toy: CGPoint(x: 1398, y: 700), seconds: 10) { c, old, new in
            #expect(new.x <= bounds.maxX - size.width)
            // 刚迈步那一帧还没动，之后每帧都得真往前走
            if c.phase == .walking {
                if wasWalking { #expect(new.x > old.x) }
                frames += 1
            }
            wasWalking = c.phase == .walking
        }
        #expect(frames < 120)
        #expect(chase.phase == .watching)
    }

    @Test func 毛线球走到跟前就停() {
        var chase = PetStrollChase()
        let result = run(&chase, from: .zero, toy: CGPoint(x: 700, y: 30), canJump: false, seconds: 12)
        #expect(!result.phases.contains(.tapping))
        #expect(abs(result.end.x + size.width / 2 - 700) < 40)
    }

    @Test func 在半空开始玩会先落地() {
        var chase = PetStrollChase()
        let result = run(&chase, from: CGPoint(x: 300, y: 400), toy: CGPoint(x: 460, y: 700), seconds: 1)
        #expect(result.phases.first == .dropping)
        #expect(result.end.y == 0)
    }

    @Test func 羽毛被点会荡开() {
        var toy = FeatherToy(at: CGPoint(x: 100, y: 300))
        for _ in 0..<60 { toy.step(mouse: CGPoint(x: 100, y: 300), dt: 1.0 / 30) }
        let before = toy.tip.x
        toy.push(CGVector(dx: 420, dy: 70))
        for _ in 0..<4 { toy.step(mouse: CGPoint(x: 100, y: 300), dt: 1.0 / 30) }
        #expect(toy.tip.x - before > 15)
    }
}
