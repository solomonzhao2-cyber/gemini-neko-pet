import AppKit
import NekoCore

/// 不抢焦点的透明悬浮 Panel 基类
/// WHY-NOT: 必须在 init 时传入 .nonactivatingPanel，且严禁在切 Space 时手动重置坐标，
/// 否则 macOS 全屏 Space 跟随会异常或抢夺当前输入焦点。
final class NonActivatingPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .statusBar
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
    }

    /// 动态增删 `.fullScreenAuxiliary`：
    /// 开启全屏自动隐藏时撤除该标志，让 macOS 原生全屏 Space 0ms 自动避让不遮挡；关闭时恢复允许覆盖全屏。
    func setAllowFullscreenOverlay(_ allowed: Bool) {
        let target: NSWindow.CollectionBehavior = allowed
            ? [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            : [.canJoinAllSpaces, .ignoresCycle]
        if collectionBehavior != target {
            collectionBehavior = target
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 顶层透明原生事件接管层：盖在 WKWebView 与 SwiftUI 之上，100% 接管拖拽/点戳/防吞首击；
/// 像素级点击穿透由 PetWindowController 结合 AlphaHitMask 与 panel.ignoresMouseEvents 驱动。
final class PetInteractiveOverlayView: NSView {
    /// 单击回调：返回窗口内归一化坐标 (nx: 0...1 左到右, nyTopDown: 0...1 上到下)
    var onTap: ((Double, Double) -> Void)?
    /// 双击摸头回调
    var onDoubleTap: ((Double, Double) -> Void)?
    /// 拖拽移动回调：传入基于水平移动速度计算的拎起倾斜角（弧度）
    var onDragMoved: ((Double) -> Void)?
    /// 拖拽松手回调：传出基于滑动窗口采样的松手速度向量（pt/s）
    var onDragEnded: ((CGVector) -> Void)?
    /// 右键唤出角色旁磨砂快捷互动面板回调
    var onRightClick: (() -> Void)?
    /// 是否处于 3D VRM 可旋转态（2D/Live2D 态自动禁用，避免误劫持交互）
    var isOrbitInteractionAvailable: Bool = false
    /// 是否处于治愈小房间模式（手势分工：左键拖拽固定移窗，右键拖拽或 ⌃+左键微调视角）
    var isCozyRoomMode: Bool = false
    /// 3D 影棚观察模式：开启时免按 ⌃ Control 直接左键拖拽旋转与滚轮推拉
    var isStudioObserveMode: Bool = false
    /// 3D 镜头旋转生命周期回调（水平/垂直像素增量）
    var onOrbitDragBegan: (() -> Void)?
    var onOrbitDragMoved: ((Double, Double) -> Void)?
    var onOrbitDragEnded: (() -> Void)?
    /// 3D 镜头滚轮缩放增量回调（负值拉近、正值拉远）
    var onOrbitScrollZoom: ((Double) -> Void)?

    private var dragStartScreenPoint: NSPoint?
    private var lastScreenPoint: NSPoint?
    private var windowStartOrigin: NSPoint?
    private var didDrag = false
    private var isOrbitingSession = false
    private var rightDragStartScreenPoint: NSPoint?
    private var rightLastScreenPoint: NSPoint?
    private var didRightDrag = false
    private var dragVelocityTracker = PetDragVelocityTracker()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func rightMouseDown(with event: NSEvent) {
        if isCozyRoomMode && isOrbitInteractionAvailable {
            let pt = NSEvent.mouseLocation
            rightDragStartScreenPoint = pt
            rightLastScreenPoint = pt
            didRightDrag = false
            return
        }
        onRightClick?()
    }

    override func rightMouseDragged(with event: NSEvent) {
        guard isCozyRoomMode, isOrbitInteractionAvailable,
              let start = rightDragStartScreenPoint else {
            return
        }
        let cur = NSEvent.mouseLocation
        if !didRightDrag && hypot(cur.x - start.x, cur.y - start.y) > 5.0 {
            didRightDrag = true
            onOrbitDragBegan?()
        }
        if didRightDrag {
            let stepDx = cur.x - (rightLastScreenPoint?.x ?? cur.x)
            let stepDy = cur.y - (rightLastScreenPoint?.y ?? cur.y)
            rightLastScreenPoint = cur
            if abs(stepDx) > 0.1 || abs(stepDy) > 0.1 {
                onOrbitDragMoved?(Double(stepDx), Double(stepDy))
            }
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        guard isCozyRoomMode, isOrbitInteractionAvailable else { return }
        let wasRightDrag = didRightDrag
        rightDragStartScreenPoint = nil
        rightLastScreenPoint = nil
        didRightDrag = false
        if wasRightDrag {
            onOrbitDragEnded?()
        } else {
            onRightClick?()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let screenPoint = NSEvent.mouseLocation
        dragStartScreenPoint = screenPoint
        lastScreenPoint = screenPoint
        windowStartOrigin = window.frame.origin
        didDrag = false
        dragVelocityTracker.reset()
        _ = dragVelocityTracker.record(point: screenPoint, at: CACurrentMediaTime())
        // 严格避让 ⌥ Option（已用于锁定穿透态临时破穿移动窗口）；仅在 3D 模式下由观察模式或 ⌃ Control 触发旋转
        let controlOrbit = event.modifierFlags.contains(.control) && !event.modifierFlags.contains(.option)
        if isOrbitInteractionAvailable && (isStudioObserveMode || controlOrbit) {
            isOrbitingSession = true
            onOrbitDragBegan?()
        } else {
            isOrbitingSession = false
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window,
              let startScreen = dragStartScreenPoint,
              let startOrigin = windowStartOrigin else {
            return
        }
        let currentScreen = NSEvent.mouseLocation
        if isOrbitingSession {
            let stepDx = currentScreen.x - (lastScreenPoint?.x ?? currentScreen.x)
            let stepDy = currentScreen.y - (lastScreenPoint?.y ?? currentScreen.y)
            lastScreenPoint = currentScreen
            if abs(stepDx) > 0.1 || abs(stepDy) > 0.1 {
                didDrag = true
                onOrbitDragMoved?(Double(stepDx), Double(stepDy))
            }
            return
        }
        let dx = currentScreen.x - startScreen.x
        let dy = currentScreen.y - startScreen.y
        if hypot(dx, dy) > 5.0 {
            didDrag = true
        }
        if didDrag {
            lastScreenPoint = currentScreen
            window.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
            let tilt = dragVelocityTracker.record(point: currentScreen, at: CACurrentMediaTime())
            onDragMoved?(tilt)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let wasOrbiting = isOrbitingSession
        let wasDragging = didDrag
        dragStartScreenPoint = nil
        lastScreenPoint = nil
        windowStartOrigin = nil
        didDrag = false
        isOrbitingSession = false

        if wasOrbiting {
            onOrbitDragEnded?()
            return
        }

        if wasDragging {
            let velocity = dragVelocityTracker.releaseVelocity(at: CACurrentMediaTime(), maxSpeed: 1300.0)
            dragVelocityTracker.reset()
            onDragEnded?(velocity)
            return
        }

        let local = convert(event.locationInWindow, from: nil)
        let nx = max(0.0, min(1.0, Double(local.x / max(1.0, bounds.width))))
        let nyTopDown = max(0.0, min(1.0, 1.0 - Double(local.y / max(1.0, bounds.height))))

        if event.clickCount >= 2 {
            onDoubleTap?(nx, nyTopDown)
        } else {
            onTap?(nx, nyTopDown)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        // 小房间模式下支持直接滚轮推拉景别（全景客厅 ↔ 特写看脸）；透明桌宠仍需观察模式或 ⌃ 防止误缩放
        guard isOrbitInteractionAvailable,
              (isCozyRoomMode || isStudioObserveMode || event.modifierFlags.contains(.control)) else {
            super.scrollWheel(with: event)
            return
        }
        let rawY = Double(event.scrollingDeltaY)
        guard abs(rawY) > 0.01 else { return }
        let factor = event.hasPreciseScrollingDeltas ? 0.0028 : 0.024
        onOrbitScrollZoom?(-rawY * factor)
    }
}

/// 气泡子 Panel 点击容器：点击气泡直接收起
final class BubbleInteractiveContainerView: NSView {
    var onTap: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        onTap?()
    }
}
