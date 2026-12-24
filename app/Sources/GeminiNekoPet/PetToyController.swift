import AppKit
import NekoCore
import SwiftUI

/// 桌面主动召唤小玩具模式（默认彻底关闭零后台开销）
enum PetToyMode: Equatable {
    case none
    case laserPointer
    case yarnBall

    var displayName: String {
        switch self {
        case .none: return "收起玩具"
        case .laserPointer: return "星光逗猫棒"
        case .yarnBall: return "弹跳毛线球"
        }
    }
}

/// 轻量玩具画布绘制与毛线球直拖视图（仅在玩具激活期间挂载渲染）
private final class PetToyCanvasView: NSView {
    var mode: PetToyMode = .none
    var laserTrail: [NSPoint] = []
    var ballPosition: NSPoint = .zero
    var ballRotation: CGFloat = 0
    var ballFloorYLocal: CGFloat = 42.0
    var isBallGrabbed: Bool = false

    var onBallDragBegan: ((NSPoint) -> Void)?
    var onBallDragMoved: ((NSPoint) -> Void)?
    var onBallDragEnded: ((CGVector) -> Void)?

    private var dragTracker = PetDragVelocityTracker()
    private var draggingBall = false

    override var isFlipped: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        guard mode == .yarnBall else { return }
        let local = convert(event.locationInWindow, from: nil)
        let dist = hypot(local.x - ballPosition.x, local.y - ballPosition.y)
        guard dist <= YarnBallPhysics.radius + 18.0 else { return }
        draggingBall = true
        let screenPt = NSEvent.mouseLocation
        dragTracker.reset()
        _ = dragTracker.record(point: screenPt, at: CACurrentMediaTime())
        onBallDragBegan?(screenPt)
    }

    override func mouseDragged(with event: NSEvent) {
        guard draggingBall else { return }
        let screenPt = NSEvent.mouseLocation
        _ = dragTracker.record(point: screenPt, at: CACurrentMediaTime())
        onBallDragMoved?(screenPt)
    }

    override func mouseUp(with event: NSEvent) {
        guard draggingBall else { return }
        draggingBall = false
        let vel = dragTracker.releaseVelocity(at: CACurrentMediaTime(), maxSpeed: 1050.0)
        dragTracker.reset()
        onBallDragEnded?(vel)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill()

        switch mode {
        case .none:
            return
        case .laserPointer:
            drawLaserTrail()
        case .yarnBall:
            drawYarnBall()
        }
    }

    private func drawLaserTrail() {
        guard !laserTrail.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 柔和星尘丝带拖尾
        if laserTrail.count >= 2 {
            for i in 1..<laserTrail.count {
                let ratio = CGFloat(i) / CGFloat(laserTrail.count)
                ctx.saveGState()
                ctx.setStrokeColor(NSColor(calibratedRed: 1.0, green: 0.45, blue: 0.80, alpha: ratio * 0.42).cgColor)
                ctx.setLineWidth(2.0 + ratio * 5.0)
                ctx.setLineCap(.round)
                ctx.beginPath()
                ctx.move(to: laserTrail[i - 1])
                ctx.addLine(to: laserTrail[i])
                ctx.strokePath()
                ctx.restoreGState()
            }
        }

        if let tip = laserTrail.last {
            ctx.saveGState()
            // 外层星辉光晕
            let haloRadius: CGFloat = 16.0
            let colors = [
                NSColor(calibratedRed: 1.0, green: 0.56, blue: 0.86, alpha: 0.55).cgColor,
                NSColor(calibratedRed: 1.0, green: 0.42, blue: 0.78, alpha: 0.0).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
                ctx.drawRadialGradient(
                    grad,
                    startCenter: tip,
                    startRadius: 1.0,
                    endCenter: tip,
                    endRadius: haloRadius,
                    options: []
                )
            }

            // 精致四角星芒
            ctx.translateBy(x: tip.x, y: tip.y)
            ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.96, blue: 0.99, alpha: 0.96).cgColor)
            let star = CGMutablePath()
            let outerR: CGFloat = 9.5
            let innerR: CGFloat = 2.6
            for i in 0..<8 {
                let angle = CGFloat(i) * (.pi / 4.0)
                let r = (i % 2 == 0) ? outerR : innerR
                let pt = CGPoint(x: cos(angle) * r, y: sin(angle) * r)
                if i == 0 { star.move(to: pt) } else { star.addLine(to: pt) }
            }
            star.closeSubpath()
            ctx.addPath(star)
            ctx.fillPath()
            ctx.restoreGState()
        }
    }

    private func drawYarnBall() {
        let r = YarnBallPhysics.radius
        let center = ballPosition
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. 地面接触投影（随球体离地高度自然缩放与淡化，增强 3D 空间贴地感）
        let heightAboveFloor = max(0.0, center.y - ballFloorYLocal)
        let shadowFactor = max(0.22, 1.0 - heightAboveFloor / 360.0)
        let shadowW = r * 2.05 * shadowFactor
        let shadowH = r * 0.52 * shadowFactor
        let shadowRect = CGRect(
            x: center.x - shadowW * 0.5,
            y: ballFloorYLocal - r - shadowH * 0.35,
            width: shadowW,
            height: shadowH
        )
        ctx.saveGState()
        ctx.setFillColor(NSColor(calibratedRed: 0.08, green: 0.05, blue: 0.14, alpha: 0.34 * shadowFactor).cgColor)
        ctx.fillEllipse(in: shadowRect)
        ctx.restoreGState()

        // 2. 立体毛线球本体（径向高光 + 暗部体积感）
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)

        let ballRect = CGRect(x: -r, y: -r, width: r * 2, height: r * 2)
        ctx.addEllipse(in: ballRect)
        ctx.clip()

        let sphereColors = [
            NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.90, alpha: 0.98).cgColor,
            NSColor(calibratedRed: 0.94, green: 0.46, blue: 0.74, alpha: 0.98).cgColor,
            NSColor(calibratedRed: 0.62, green: 0.24, blue: 0.50, alpha: 0.98).cgColor
        ] as CFArray
        if let sphereGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: sphereColors, locations: [0.0, 0.58, 1.0]) {
            ctx.drawRadialGradient(
                sphereGrad,
                startCenter: CGPoint(x: -r * 0.32, y: r * 0.34),
                startRadius: r * 0.08,
                endCenter: CGPoint(x: 0, y: 0),
                endRadius: r * 1.08,
                options: [.drawsAfterEndLocation]
            )
        }

        // 3. 随滚动真实旋转的多层交叉缠绕毛线纹
        ctx.rotate(by: ballRotation)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(NSColor(calibratedRed: 1.0, green: 0.90, blue: 0.96, alpha: 0.76).cgColor)
        ctx.setLineWidth(1.9)
        for offset in stride(from: -0.72, through: 0.72, by: 0.36) {
            ctx.beginPath()
            ctx.move(to: CGPoint(x: -r * 0.95, y: r * CGFloat(offset)))
            ctx.addQuadCurve(
                to: CGPoint(x: r * 0.95, y: -r * CGFloat(offset) * 0.55),
                control: CGPoint(x: 0, y: r * CGFloat(offset) * 0.85 + 4.5)
            )
            ctx.strokePath()
        }
        ctx.setStrokeColor(NSColor(calibratedRed: 0.78, green: 0.32, blue: 0.60, alpha: 0.55).cgColor)
        ctx.setLineWidth(1.4)
        for offset in stride(from: -0.55, through: 0.55, by: 0.55) {
            ctx.beginPath()
            ctx.move(to: CGPoint(x: r * CGFloat(offset), y: -r * 0.95))
            ctx.addQuadCurve(
                to: CGPoint(x: -r * CGFloat(offset) * 0.6, y: r * 0.95),
                control: CGPoint(x: r * CGFloat(offset) * 0.8 - 4.0, y: 0)
            )
            ctx.strokePath()
        }
        ctx.restoreGState()

        // 4. 外沿星辉轮廓（被鼠标抓住时微微加亮提示可甩出）
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.setStrokeColor(
            isBallGrabbed
                ? NSColor(calibratedRed: 1.0, green: 0.97, blue: 0.78, alpha: 0.96).cgColor
                : NSColor(calibratedRed: 1.0, green: 0.92, blue: 0.96, alpha: 0.62).cgColor
        )
        ctx.setLineWidth(isBallGrabbed ? 2.2 : 1.2)
        ctx.strokeEllipse(in: ballRect)
        ctx.restoreGState()
    }
}

/// 主动召唤桌面小玩具控制器（星光逗猫棒 / 真实物理可拖甩毛线球）
/// 平时完全不创建定时器也不显示透明覆盖窗，零后台 CPU/GPU 开销；激活后 30Hz 轻量驱动，60 秒无互动自动收起。
@MainActor
final class PetToyController {
    private static let tickSeconds: TimeInterval = 1.0 / 30.0
    private static let autoStopSeconds: TimeInterval = 60.0

    private(set) var mode: PetToyMode = .none
    private var overlayPanel: NonActivatingPanel?
    private var canvasView: PetToyCanvasView?
    private var tickTimer: Timer?
    private var activeScreenFrame: NSRect = .zero
    private var lastActivityAt: Date = Date()
    private var lastCatchRewardAt: Date = .distantPast
    private var lastLaserPos: NSPoint = .zero

    // 毛线球真实物理状态（屏幕坐标）
    private var ballState = YarnBallState(position: .zero)

    /// 每帧通知猫娘当前玩具位置与类型（isYarnBall: true 表示毛线球，false 表示逗猫棒）
    var onStepChaseTarget: ((NSPoint, Bool, TimeInterval) -> Void)?
    /// 猫娘靠近毛线球触发伸爪拍飞时的演出回调（传入 facingLeft）
    var onPawSwat: ((Bool) -> Void)?
    var onToyCaught: ((String) -> Void)?
    var onModeChanged: ((PetToyMode) -> Void)?

    func start(mode newMode: PetToyMode, near petFrame: NSRect) {
        if newMode == .none {
            stop()
            return
        }
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(petFrame) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }

        mode = newMode
        activeScreenFrame = visible
        lastActivityAt = Date()
        lastCatchRewardAt = .distantPast

        ensureOverlayPanel(frame: visible)
        canvasView?.mode = newMode
        canvasView?.laserTrail.removeAll()
        canvasView?.ballFloorYLocal = 24.0 + YarnBallPhysics.radius

        if newMode == .yarnBall {
            let dirX: CGFloat = (petFrame.midX > visible.midX) ? -1.0 : 1.0
            let startPos = CGPoint(
                x: max(visible.minX + 48, min(visible.maxX - 48, petFrame.midX + dirX * 140)),
                y: min(visible.maxY - 64, petFrame.minY + 180)
            )
            ballState = YarnBallState(
                position: startPos,
                velocity: CGVector(dx: dirX * 220, dy: 180),
                rotationRad: 0,
                isGrabbedByUser: false,
                swatCooldownRemaining: 0.45
            )
        } else {
            lastLaserPos = NSEvent.mouseLocation
            overlayPanel?.ignoresMouseEvents = true
        }

        overlayPanel?.orderFrontRegardless()
        startTimer()
        onModeChanged?(newMode)
    }

    func stop() {
        let wasActive = (mode != .none)
        mode = .none
        tickTimer?.invalidate()
        tickTimer = nil
        ballState.isGrabbedByUser = false
        canvasView?.mode = .none
        canvasView?.laserTrail.removeAll()
        overlayPanel?.ignoresMouseEvents = true
        overlayPanel?.orderOut(nil)
        overlayPanel = nil
        canvasView = nil
        if wasActive {
            onModeChanged?(.none)
        }
    }

    /// 由 PetMotionController 在每帧告知桌宠当前位置，判定是否扑中逗猫棒或伸爪拍飞毛线球
    func evaluateCatch(petFrame: NSRect) {
        guard mode != .none else { return }
        let now = Date()
        let petCatchPoint = NSPoint(x: petFrame.midX, y: petFrame.minY + petFrame.height * PetLaserPlayEngine.catchPointHeightRatio)

        switch mode {
        case .none:
            return
        case .laserPointer:
            let dist = hypot(lastLaserPos.x - petCatchPoint.x, lastLaserPos.y - petCatchPoint.y)
            if dist < 54.0, now.timeIntervalSince(lastCatchRewardAt) >= 3.2 {
                lastCatchRewardAt = now
                lastActivityAt = now
                onToyCaught?("星光逗猫棒")
            }
        case .yarnBall:
            guard !ballState.isGrabbedByUser else { return }
            let dx = abs(ballState.position.x - petFrame.midX)
            let dy = abs(ballState.position.y - (petFrame.minY + 46.0))
            // 猫娘跑近地面附近的毛线球：停步伸爪拍飞（含 1.35s 冷却防鬼畜连击）
            if dx < 72.0 && dy < 88.0 {
                let swat = YarnBallPhysics.applyPawSwat(
                    state: ballState,
                    petCenterX: petFrame.midX,
                    visibleFrame: activeScreenFrame,
                    randomFactor: Double.random(in: 0.15...0.90)
                )
                if swat.didSwat {
                    ballState = swat.state
                    lastActivityAt = now
                    onPawSwat?(swat.facingLeft)
                    if now.timeIntervalSince(lastCatchRewardAt) >= 3.2 {
                        lastCatchRewardAt = now
                        onToyCaught?("毛线球")
                    }
                }
            }
        }
    }

    private func ensureOverlayPanel(frame: NSRect) {
        if let panel = overlayPanel {
            panel.setFrame(frame, display: true)
            return
        }
        let panel = NonActivatingPanel(contentRect: frame)
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        let canvas = PetToyCanvasView(frame: NSRect(origin: .zero, size: frame.size))
        canvas.autoresizingMask = [.width, .height]
        canvas.onBallDragBegan = { [weak self] screenPt in
            guard let self else { return }
            self.ballState.isGrabbedByUser = true
            self.ballState.position = screenPt
            self.ballState.velocity = .zero
            self.lastActivityAt = Date()
        }
        canvas.onBallDragMoved = { [weak self] screenPt in
            guard let self else { return }
            self.ballState.position = screenPt
            self.lastActivityAt = Date()
        }
        canvas.onBallDragEnded = { [weak self] vel in
            guard let self else { return }
            self.ballState.isGrabbedByUser = false
            self.ballState.velocity = vel
            self.ballState.swatCooldownRemaining = 0.25
            self.lastActivityAt = Date()
        }
        panel.contentView = canvas
        overlayPanel = panel
        canvasView = canvas
    }

    private func startTimer() {
        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: Self.tickSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.step()
            }
        }
    }

    private func step() {
        guard mode != .none, let canvas = canvasView else { return }
        if Date().timeIntervalSince(lastActivityAt) >= Self.autoStopSeconds {
            stop()
            return
        }

        switch mode {
        case .none:
            return
        case .laserPointer:
            overlayPanel?.ignoresMouseEvents = true
            let mouse = NSEvent.mouseLocation
            if hypot(mouse.x - lastLaserPos.x, mouse.y - lastLaserPos.y) > 4.0 {
                lastActivityAt = Date()
            }
            lastLaserPos = mouse
            let local = NSPoint(x: mouse.x - activeScreenFrame.minX, y: mouse.y - activeScreenFrame.minY)
            canvas.laserTrail.append(local)
            if canvas.laserTrail.count > 12 {
                canvas.laserTrail.removeFirst()
            }
            canvas.needsDisplay = true
            onStepChaseTarget?(mouse, false, Self.tickSeconds)

        case .yarnBall:
            // 自愈防护：若拖拽毛线球中途因系统切换焦点丢失 mouseUp，检测到鼠标按键已释放立即自动放球，防止阻塞桌面点击
            if ballState.isGrabbedByUser && NSEvent.pressedMouseButtons == 0 {
                ballState.isGrabbedByUser = false
                ballState.swatCooldownRemaining = 0.25
            }
            ballState = YarnBallPhysics.step(
                state: ballState,
                visibleFrame: activeScreenFrame,
                floorOffset: 24.0,
                dt: Self.tickSeconds
            )

            // 动态像素级交互开关：仅鼠标悬停毛线球附近或拖拽中才接管点击，其余 99% 桌面完全穿透
            let mouse = NSEvent.mouseLocation
            let mouseNearBall = hypot(mouse.x - ballState.position.x, mouse.y - ballState.position.y) <= (YarnBallPhysics.radius + 16.0)
            let wantMouseCapture = ballState.isGrabbedByUser || mouseNearBall
            if overlayPanel?.ignoresMouseEvents == wantMouseCapture {
                overlayPanel?.ignoresMouseEvents = !wantMouseCapture
            }

            canvas.ballPosition = NSPoint(
                x: ballState.position.x - activeScreenFrame.minX,
                y: ballState.position.y - activeScreenFrame.minY
            )
            canvas.ballRotation = ballState.rotationRad
            canvas.isBallGrabbed = ballState.isGrabbedByUser
            canvas.needsDisplay = true
            onStepChaseTarget?(ballState.position, true, Self.tickSeconds)
        }
    }
}
