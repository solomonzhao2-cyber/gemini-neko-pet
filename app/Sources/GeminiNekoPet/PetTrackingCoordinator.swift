import AppKit
import NekoCore

/// 追踪与节能协调器：
/// 1) 原生像素穿透命中（ignoresMouseEvents）恒定 30Hz 不降频，绝不误穿透点击到下层 IDE；
/// 2) 跨进程 JS lookAt 独立按距离/15Hz 节流（光标远离 >480pt 居中回正后静默零 IPC）；
/// 3) 监听屏幕休眠与会话切换，系统休眠时立刻挂起 WebGL 渲染至 0fps。
@MainActor
final class PetTrackingCoordinator {
    static let trackingTickSeconds: TimeInterval = 1.0 / 30.0
    private static let lookAtActiveRadius: CGFloat = 480.0
    private static let liteNearDistance: CGFloat = 160.0

    private unowned let petPanel: NonActivatingPanel
    private let viewModel: PetViewModel
    private let live2DHostView: Live2DHostView
    private let spriteAnimator: SpriteAnimator
    private let motionController: PetMotionController
    private let voiceMouthProvider: () -> Double

    var webAlphaMask: AlphaHitMask?
    /// 锁定穿透态：开启后鼠标完全穿透桌宠，按住 ⌥ Option 临时破穿可拖拽或点击
    var interactionLocked: Bool = false
    /// 小房间阅读防遮挡：光标移入自动淡出至 0.14 并穿透看正文，按住 ⌥ Option 可临时破穿交互
    var readingDodgeEnabled: Bool = false
    /// 用户配置的基准透明度（离开避让时严格恢复此值，绝不硬写 1.0 抹掉设置）
    var baseOpacity: CGFloat = 1.0
    /// 是否处于治愈小房间模式（整窗矩形命中 + 悬停显隐底部 HUD + 禁用透明桌宠上半窗盲摸头）
    var isCozyRoomMode: Bool = false
    /// 3D 镜头旋转进行中：全程锁定 ignoresMouseEvents = false 防止旋转期间轮廓变化导致中途断拖
    var isOrbitingCamera: Bool = false
    var onContinuousPetting: (() -> Void)?

    private var trackingTimer: Timer?
    /// 简洁模式的动作导演；非 nil 即处于简洁模式，此时没有固定频率的计时器，每次按需定下一次
    private var liteDirector: LitePetDirector?
    /// 动画版刚开始放招牌动作
    var onSignatureMove: ((LitePose) -> Void)?
    private var isStarted = false
    private var liteLastMouse: NSPoint = .zero
    private var liteMouseMovedAt: Date = .distantPast
    private var tickCounter: Int = 0
    private var nativeIdleTickCounter: Int = 0
    private var lastSentLookX: Double = .nan
    private var lastSentLookY: Double = .nan
    private var lookAtCenteredWhenFar = false
    private var lastSentMouth: Double = -1.0
    /// 挂起原因集合：任一原因存在即挂起 WebGL 与追踪，集合清空才恢复（杜绝全屏/老板键/贴边收纳/遮挡互相踩踏）
    private var suspendReasons: Set<PetSuspendReason> = []
    private var appliedSuspended = false
    private var isReadingDodging = false
    private var dodgeMouseLeftAt: Date?
    private var lastAppliedPanelAlpha: CGFloat?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var windowOcclusionObserver: NSObjectProtocol?
    // 连续滑动轻抚摸头状态（仅在无按键按下且位于头部不透明区域内滑动时累积）
    private var lastHoverHeadPoint: NSPoint?
    private var headPettingStrokeAccum: CGFloat = 0.0
    private var lastHeadHoverMovedAt: Date = .distantPast

    init(
        petPanel: NonActivatingPanel,
        viewModel: PetViewModel,
        live2DHostView: Live2DHostView,
        spriteAnimator: SpriteAnimator,
        motionController: PetMotionController,
        voiceMouthProvider: @escaping () -> Double
    ) {
        self.petPanel = petPanel
        self.viewModel = viewModel
        self.live2DHostView = live2DHostView
        self.spriteAnimator = spriteAnimator
        self.motionController = motionController
        self.voiceMouthProvider = voiceMouthProvider
    }

    func start() {
        installPowerObservers()
        isStarted = true
        trackingTimer?.invalidate()
        guard liteDirector == nil else {
            stepLite()
            return
        }
        trackingTimer = Timer.scheduledTimer(withTimeInterval: Self.trackingTickSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.stepTracking()
            }
        }
    }

    func stop() {
        isStarted = false
        trackingTimer?.invalidate()
        trackingTimer = nil
        let center = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            center.removeObserver(token)
        }
        workspaceObservers.removeAll()
        if let occ = windowOcclusionObserver {
            NotificationCenter.default.removeObserver(occ)
            windowOcclusionObserver = nil
        }
    }

    private func installPowerObservers() {
        if windowOcclusionObserver == nil {
            windowOcclusionObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: petPanel,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    let visible = self.petPanel.occlusionState.contains(.visible)
                    self.setWindowOccluded(!visible)
                }
            }
        }
        guard workspaceObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        let suspendNames: [NSNotification.Name] = [
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification
        ]
        let resumeNames: [NSNotification.Name] = [
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification
        ]

        for name in suspendNames {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.setSystemPowerSuspended(true)
                }
            }
            workspaceObservers.append(token)
        }
        for name in resumeNames {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.setSystemPowerSuspended(false)
                }
            }
            workspaceObservers.append(token)
        }
    }

    /// 供窗口显隐/贴边状态机调用：按独立原因增删挂起集合，绝不互相覆盖
    func setSuspendReason(_ reason: PetSuspendReason, active: Bool) {
        let changed: Bool
        if active {
            changed = suspendReasons.insert(reason).inserted
        } else {
            changed = suspendReasons.remove(reason) != nil
        }
        guard changed else { return }
        syncEffectiveSuspension()
    }

    /// 兼容旧入口：转发至 `.userOrFullscreenHidden`
    func setExternallySuspended(_ suspended: Bool) {
        setSuspendReason(.userOrFullscreenHidden, active: suspended)
    }

    /// 同步用户透明度滑块变化：非阅读避让态立即应用到主窗，避让态仅更新基准值等离开后恢复
    func syncBaseOpacity(_ opacity: CGFloat) {
        let clamped = CGFloat(PetPositionGeometry.clampOpacity(Double(opacity)))
        baseOpacity = clamped
        if !isReadingDodging {
            lastAppliedPanelAlpha = clamped
            petPanel.alphaValue = clamped
        }
    }

    /// 关闭阅读防遮挡或切出小房间时立即复位避让态并恢复基准透明度
    func resetReadingDodgeIfNeeded() {
        isReadingDodging = false
        dodgeMouseLeftAt = nil
        applyTargetPanelAlpha(baseOpacity, animated: true)
    }

    private func setSystemPowerSuspended(_ suspended: Bool) {
        setSuspendReason(.systemPower, active: suspended)
    }

    private func setWindowOccluded(_ occluded: Bool) {
        setSuspendReason(.windowOccluded, active: occluded)
    }

    private func syncEffectiveSuspension() {
        let next = !suspendReasons.isEmpty
        guard appliedSuspended != next else { return }
        appliedSuspended = next
        if next {
            resetContinuousPettingStroke()
            isReadingDodging = false
            dodgeMouseLeftAt = nil
            if !petPanel.ignoresMouseEvents {
                petPanel.ignoresMouseEvents = true
            }
        } else {
            lastAppliedPanelAlpha = petPanel.alphaValue
        }
        live2DHostView.setPowerSuspended(next)
        kickLite()
    }

    private func applyTargetPanelAlpha(_ target: CGFloat, animated: Bool) {
        if let applied = lastAppliedPanelAlpha, abs(applied - target) < 0.005 {
            return
        }
        lastAppliedPanelAlpha = target
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                petPanel.animator().alphaValue = target
            }
        } else {
            petPanel.alphaValue = target
        }
    }

    /// 进出简洁模式：切换计时方式
    func setLiteMode(_ enabled: Bool) {
        guard (liteDirector != nil) != enabled else { return }
        liteDirector = enabled ? LitePetDirector(now: Date().timeIntervalSinceReferenceDate) : nil
        if isStarted { start() }
    }

    /// 状态变了（来提醒、被摸头、被拎起），马上更新一次，不等下次醒来
    func kickLite() {
        guard liteDirector != nil, isStarted else { return }
        stepLite()
    }

    private func stepLite() {
        trackingTimer?.invalidate()
        // 看不见时彻底停表，恢复可见由 syncEffectiveSuspension 再叫醒
        guard liteDirector != nil, !appliedSuspended else { return }

        let mouse = NSEvent.mouseLocation
        let frame = petPanel.frame
        // 命中判断里触发摸头会绕回来再调一次 stepLite，所以导演状态放在它后面取
        stepDesktopHitTest(mouse: mouse, frame: frame)
        guard var director = liteDirector else { return }

        let date = Date()
        let now = date.timeIntervalSinceReferenceDate
        let patted = viewModel.lastHeadpatDate.map { date.timeIntervalSince($0) < 1.35 } ?? false
        if !patted, viewModel.lastHeadpatDate != nil { viewModel.lastHeadpatDate = nil }
        if viewModel.activeSpecialAction != nil {
            viewModel.activeSpecialAction = nil
            viewModel.specialActionStartedAt = nil
        }
        director.playsSignature = viewModel.animatesChibi
        let pose = director.step(
            LiteInputs(snapshot: viewModel.snapshot, isDragged: motionController.isDraggingPet, isHeadpatted: patted),
            now: now,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        )
        liteDirector = director
        let next = SpriteRenderState(lite: pose)
        let signatureBegan = LitePose.signatures.contains(pose.pose) && next.pose != viewModel.renderState.pose
        if next != viewModel.renderState { viewModel.renderState = next }
        if signatureBegan { onSignatureMove?(pose.pose) }
        if patted { viewModel.fxClock = now }

        if mouse != liteLastMouse {
            liteLastMouse = mouse
            liteMouseMovedAt = date
        }
        // 鼠标靠近才勤快地看，免得点不中；离得远慢一些，人不在电脑前更慢
        let mouseDelay: TimeInterval
        if frame.insetBy(dx: -Self.liteNearDistance, dy: -Self.liteNearDistance).contains(mouse) {
            mouseDelay = date.timeIntervalSince(liteMouseMovedAt) < 2 ? 0.05 : 0.2
        } else {
            mouseDelay = date.timeIntervalSince(liteMouseMovedAt) < 5 ? 0.25 : 0.5
        }
        let delay = min(mouseDelay, director.delayUntilNextStep(now: now))
        trackingTimer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.stepLite() }
        }
        timer.tolerance = delay * 0.2
        RunLoop.main.add(timer, forMode: .common)
        trackingTimer = timer
    }

    private func stepTracking() {
        if appliedSuspended { return }
        tickCounter &+= 1

        let mouse = NSEvent.mouseLocation
        let frame = petPanel.frame

        // 1. 交互命中与小房间阅读防遮挡/悬停 HUD 统一裁决（单写入方，杜绝 ignoresMouseEvents 与 alpha 每帧打架）
        let optionOverrideHeld = NSEvent.modifierFlags.contains(.option)
        let mouseInsideFrame = frame.contains(mouse)
        if isCozyRoomMode {
            let now = Date()
            if mouseInsideFrame {
                dodgeMouseLeftAt = nil
            } else if isReadingDodging && dodgeMouseLeftAt == nil {
                dodgeMouseLeftAt = now
            }
            let outsideElapsed = dodgeMouseLeftAt.map { now.timeIntervalSince($0) } ?? 0.0
            let decision = RoomPanelInteractionEvaluator.evaluate(
                RoomPanelInteractionInput(
                    interactionLocked: interactionLocked,
                    readingDodgeEnabled: readingDodgeEnabled,
                    optionKeyHeld: optionOverrideHeld,
                    isDraggingOrOrbiting: motionController.isDraggingPet || isOrbitingCamera,
                    isMouseButtonDown: NSEvent.pressedMouseButtons != 0,
                    isMouseInsidePanel: mouseInsideFrame,
                    isMouseInHudStrip: mouse.y - frame.minY <= RoomPanelInteractionEvaluator.hudStripHeight,
                    isCurrentlyDodging: isReadingDodging,
                    mouseOutsideElapsedSec: outsideElapsed,
                    baseOpacity: Double(baseOpacity)
                )
            )
            isReadingDodging = decision.isDodging
            if !decision.isDodging {
                dodgeMouseLeftAt = nil
            }
            if viewModel.isRoomHudVisible != decision.showHud {
                viewModel.isRoomHudVisible = decision.showHud
            }
            if petPanel.ignoresMouseEvents != decision.ignoresMouseEvents {
                petPanel.ignoresMouseEvents = decision.ignoresMouseEvents
            }
            applyTargetPanelAlpha(CGFloat(decision.targetAlpha), animated: true)
            resetContinuousPettingStroke()
        } else {
            if viewModel.isRoomHudVisible {
                viewModel.isRoomHudVisible = false
            }
            if isReadingDodging {
                resetReadingDodgeIfNeeded()
            }

            stepDesktopHitTest(mouse: mouse, frame: frame)
        }

        if !isCozyRoomMode {
            if tickCounter % 3 == 0 {
                motionController.stepSittingTrack()
            }
            motionController.stepPhysics(dt: Self.trackingTickSeconds)
        }

        // 2. WebGL 视线与口型同步（按距离 + 15Hz 节流，降低跨进程 evaluateJavaScript 功耗）
        if viewModel.isLive2DActive {
            stepWebGLSync(mouse: mouse, frame: frame)
        } else {
            stepNativeSpriteMode()
        }
    }

    /// 透明桌宠的命中判断：点到她身上才接鼠标，点到空白处穿过去
    private func stepDesktopHitTest(mouse: NSPoint, frame: NSRect) {
        if motionController.isDraggingPet || isOrbitingCamera {
            if petPanel.ignoresMouseEvents {
                petPanel.ignoresMouseEvents = false
            }
            resetContinuousPettingStroke()
        } else if interactionLocked && !NSEvent.modifierFlags.contains(.option) {
            if !petPanel.ignoresMouseEvents {
                petPanel.ignoresMouseEvents = true
            }
            resetContinuousPettingStroke()
        } else if frame.contains(mouse) {
            if motionController.isEdgePeeking {
                motionController.exitEdgePeekIfNeeded()
            }
            let nx = Double((mouse.x - frame.minX) / max(1.0, frame.width))
            let nyTopDown = 1.0 - Double((mouse.y - frame.minY) / max(1.0, frame.height))
            let hit = isPointOpaqueOrBadge(nx: nx, nyTopDown: nyTopDown)
            if petPanel.ignoresMouseEvents == hit {
                petPanel.ignoresMouseEvents = !hit
            }
            evaluateContinuousHeadPetting(mouse: mouse, hit: hit, nyTopDown: nyTopDown)
        } else {
            if !petPanel.ignoresMouseEvents {
                petPanel.ignoresMouseEvents = true
            }
            resetContinuousPettingStroke()
        }
    }

    private func stepWebGLSync(mouse: NSPoint, frame: NSRect) {
        // 语音口型保持 30Hz 灵敏度，无语音时零 IPC
        let mouth = voiceMouthProvider()
        let normalizedMouth = mouth < 0.01 ? 0.0 : mouth
        if abs(normalizedMouth - lastSentMouth) > 0.015 || (normalizedMouth == 0.0 && lastSentMouth != 0.0) {
            lastSentMouth = normalizedMouth
            live2DHostView.setMouthOpen(normalizedMouth)
        }

        // 视线推送按 15Hz 节流；鼠标距离桌宠中心超过 480pt 时居中回正一次后静默停推
        guard tickCounter % 2 == 0 else { return }
        let dx = mouse.x - frame.midX
        let dy = mouse.y - frame.midY
        let distSq = dx * dx + dy * dy
        let maxDistSq = Self.lookAtActiveRadius * Self.lookAtActiveRadius

        if distSq > maxDistSq {
            if !lookAtCenteredWhenFar {
                lookAtCenteredWhenFar = true
                lastSentLookX = 0.5
                lastSentLookY = 0.42
                live2DHostView.lookAt(nx: 0.5, ny: 0.42)
            }
            return
        }

        lookAtCenteredWhenFar = false
        let relX = Double((mouse.x - frame.minX) / max(1.0, frame.width))
        let relY = 1.0 - Double((mouse.y - frame.minY) / max(1.0, frame.height))
        let clampedX = max(-1.8, min(2.8, relX))
        let clampedY = max(-1.2, min(2.2, relY))
        if !lastSentLookX.isFinite || abs(clampedX - lastSentLookX) > 0.014 || abs(clampedY - lastSentLookY) > 0.014 {
            lastSentLookX = clampedX
            lastSentLookY = clampedY
            live2DHostView.lookAt(nx: clampedX, ny: clampedY)
        }
    }

    private func stepNativeSpriteMode() {
        let mouth = voiceMouthProvider()
        spriteAnimator.setMouthAmplitude(mouth < 0.01 ? 0.0 : mouth)
        spriteAnimator.updateInputs(
            mood: viewModel.snapshot.mood,
            activity: viewModel.snapshot.effectivePose.visualActivity,
            isWalking: viewModel.isWalking,
            facingLeft: viewModel.facingLeft,
            hasUnreadOrBubble: viewModel.snapshot.hasUnreadAlert || viewModel.snapshot.bubble != nil
        )

        // WHY-NOT: 必须在 1.35s 窗口后清除 lastHeadpatDate，否则摸头一次后 needsHighFPS 永久为真导致 2D 模式常驻满 30fps。
        let headpatActive: Bool
        if let lastHeadpat = viewModel.lastHeadpatDate {
            let elapsed = Date().timeIntervalSince(lastHeadpat)
            if elapsed >= 0 && elapsed < 1.35 {
                headpatActive = true
            } else {
                viewModel.lastHeadpatDate = nil
                headpatActive = false
            }
        } else {
            headpatActive = false
        }

        let specialActionActive: Bool
        if let action = viewModel.activeSpecialAction,
           let started = viewModel.specialActionStartedAt {
            let elapsed = Date().timeIntervalSince(started)
            if elapsed >= 0 && elapsed < action.durationSeconds + 0.08 {
                specialActionActive = true
            } else {
                viewModel.activeSpecialAction = nil
                viewModel.specialActionStartedAt = nil
                specialActionActive = false
            }
        } else {
            specialActionActive = false
        }

        let needsHighFPS = spriteAnimator.prefersHighFrameRate
            || motionController.isFalling
            || viewModel.snapshot.hasUnreadAlert
            || headpatActive
            || specialActionActive

        if !needsHighFPS {
            nativeIdleTickCounter += 1
            if nativeIdleTickCounter % 3 != 0 {
                return
            }
        } else {
            nativeIdleTickCounter = 0
        }

        let now = Date().timeIntervalSinceReferenceDate
        let nextState = spriteAnimator.step(now: now)
        if nextState != viewModel.renderState {
            viewModel.renderState = nextState
        }
        if needsHighFPS || nextState.isSleepy || viewModel.snapshot.mood == .coding {
            viewModel.fxClock = now
        }
    }

    private func isPointOpaqueOrBadge(nx: Double, nyTopDown: Double) -> Bool {
        if viewModel.isOnUnreadBadge(nx: nx, nyTopDown: nyTopDown, size: petPanel.frame.size) {
            return true
        }

        if viewModel.isLive2DActive, let mask = webAlphaMask {
            return mask.isHit(nx: nx, nyTopDown: nyTopDown, expandCells: 1)
        }
        if let mask = viewModel.currentHitMask {
            let lookupX = (viewModel.renderState.facingScaleX < 0) ? (1.0 - nx) : nx
            return mask.isHit(nx: lookupX, nyTopDown: nyTopDown, expandCells: 1)
        }
        let dx = nx - 0.5
        let dy = nyTopDown - 0.5
        return (dx * dx + dy * dy) <= 0.16
    }

    private func resetContinuousPettingStroke() {
        lastHoverHeadPoint = nil
        headPettingStrokeAccum = 0.0
    }

    /// 连续滑动轻抚摸头：无鼠标按键按下时在头部不透明区域轻扫累积里程达到 105pt 即触发呼噜轻抚
    private func evaluateContinuousHeadPetting(mouse: NSPoint, hit: Bool, nyTopDown: Double) {
        guard hit,
              nyTopDown < 0.42,
              NSEvent.pressedMouseButtons == 0,
              !viewModel.snapshot.hasUnreadAlert else {
            resetContinuousPettingStroke()
            return
        }

        let now = Date()
        if now.timeIntervalSince(lastHeadHoverMovedAt) > 0.60 {
            headPettingStrokeAccum = 0.0
        }

        if let prev = lastHoverHeadPoint {
            let dx = mouse.x - prev.x
            let dy = mouse.y - prev.y
            let dist = hypot(dx, dy)
            // 过滤极慢抖动与瞬间划过，只计自然顺毛速度
            if dist >= 2.0 && dist <= 70.0 {
                headPettingStrokeAccum += dist
                lastHeadHoverMovedAt = now
                if viewModel.isLive2DActive && headPettingStrokeAccum > 35.0 {
                    live2DHostView.triggerPetting(intensity: min(1.0, Double(headPettingStrokeAccum) / 110.0))
                }
            }
        }
        lastHoverHeadPoint = mouse

        if headPettingStrokeAccum >= 105.0 {
            headPettingStrokeAccum = 0.0
            if viewModel.isLive2DActive {
                live2DHostView.triggerPetting(intensity: 1.0)
            }
            onContinuousPetting?()
        }
    }
}
