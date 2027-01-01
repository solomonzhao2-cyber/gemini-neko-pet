import AppKit
import NekoAssets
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
    private var lastStrollTickAt: TimeInterval?
    private var lastThinkingPaceTickAt: TimeInterval?
    private var voicePosePolicy = VoicePoseOverridePolicy()
    /// 打盹被通知/干活/摸头叫醒时的 0.90s 惊醒过场截止时刻与重播令牌
    private var wakeStartleUntil: TimeInterval?
    private var wakeStartleToken: UInt64 = 0
    /// 递增令牌：确保大肥鱼每次自动触发 4 口吃光收碗都能从第 0 帧满碗起播
    private var signaturePlayToken: UInt64 = 0
    private var isSteppingLite = false
    private var needsRestepLite = false
    /// 动画版刚开始放招牌动作
    var onSignatureMove: ((LitePose) -> Void)?
    private var isStarted = false
    private var liteLastMouse: NSPoint = .zero
    private var liteMouseMovedAt: Date = .distantPast
    private var tickCounter: Int = 0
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
        motionController: PetMotionController,
        voiceMouthProvider: @escaping () -> Double
    ) {
        self.petPanel = petPanel
        self.viewModel = viewModel
        self.live2DHostView = live2DHostView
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
        let timer = Timer.scheduledTimer(withTimeInterval: Self.trackingTickSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.stepTracking()
            }
        }
        timer.tolerance = 0.005
        trackingTimer = timer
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
            motionController.cancelIdleStroll()
            motionController.clearThinkingPaceCooldown()
            lastStrollTickAt = nil
            lastThinkingPaceTickAt = nil
            _ = voicePosePolicy.clear(force: true)
            resetLiteIdleState()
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
        if !enabled {
            motionController.cancelIdleStroll()
            motionController.clearThinkingPaceCooldown()
            lastStrollTickAt = nil
            lastThinkingPaceTickAt = nil
            _ = voicePosePolicy.clear(force: true)
        }
        guard (liteDirector != nil) != enabled else { return }
        liteDirector = enabled ? LitePetDirector(now: Date().timeIntervalSinceReferenceDate) : nil
        if isStarted { start() }
    }

    /// 切角色、切动画版/简洁模式或挂起恢复时重置空闲节拍，防止立刻起跑或播旧动作
    func resetLiteIdleState() {
        wakeStartleUntil = nil
        liteDirector?.resetIdleState(now: Date().timeIntervalSinceReferenceDate)
    }

    /// 检测此刻大肥鱼在 2D 动画版画面上是否正捧着碗（含自己偷吃、刚加完饭或顶锅干饭），用于决定是否触发「光速炫完旧碗 → 接新满碗」
    func currentWhaleBowlState() -> (holding: Bool, wearingPot: Bool) {
        guard liteDirector != nil,
              viewModel.animatesChibi,
              !appliedSuspended,
              !motionController.isDraggingPet,
              viewModel.activeSeat == .none,
              motionController.toyChaseState == nil,
              !viewModel.isHuggingToy,
              viewModel.renderState.chaseFrame == nil else {
            return (false, false)
        }
        switch viewModel.renderState.pose {
        case .special:
            return (true, false)
        case .special2:
            return (true, true)
        default:
            return (false, false)
        }
    }

    /// 检测此刻双子猫娘在 2D 动画版画面上是否正啃着小鱼干（含接鱼干/续投/啃普通鱼干/抱大鱼干）
    func currentNekoFishState() -> (holding: Bool, holdingBigFish: Bool) {
        guard liteDirector != nil,
              viewModel.animatesChibi,
              !appliedSuspended,
              !motionController.isDraggingPet,
              viewModel.activeSeat == .none,
              motionController.toyChaseState == nil,
              !viewModel.isHuggingToy,
              viewModel.renderState.chaseFrame == nil,
              let clip = viewModel.renderState.oneShotClipName else {
            return (false, false)
        }
        switch clip {
        case "fish_serve", "fish_refill", "fish_eat":
            return (true, false)
        case "fish_serve_big", "fish_refill_upgrade", "fish_refill_big", "fish_eat_big":
            return (true, true)
        default:
            return (false, false)
        }
    }

    /// 报信语音联动或用户主动投喂时临时切到对应招牌姿势；主动投喂不被后台普通工作态/完成音反杀，对审批与新报错立刻让位
    func triggerVoicePoseOverride(
        _ pose: LitePose,
        duration: TimeInterval = 7.0,
        allowInStaticLite: Bool = false,
        isUserTreat: Bool = false,
        allowDuringWaiting: Bool = false,
        introClipName: String? = nil,
        introDuration: TimeInterval = 0,
        mainClipName: String? = nil,
        mainClipLoops: Bool = true
    ) {
        guard liteDirector != nil else { return }
        let now = Date().timeIntervalSinceReferenceDate
        let snap = viewModel.snapshot
        let basePose: LitePose = {
            if motionController.isDraggingPet { return .dragged }
            if snap.isWaitingForUser { return .waiting }
            if snap.mood == .coding { return .working }
            if snap.mood == .apologizing { return .apologizing }
            if snap.hasBlockingErrorOrWaitingForAutonomy { return .apologizing }
            return .idle
        }()
        let ctx = VoicePoseOverridePolicy.Context(
            now: now,
            animatesChibi: viewModel.animatesChibi,
            isSuspended: appliedSuspended,
            isDragging: motionController.isDraggingPet,
            hasSeat: viewModel.activeSeat != .none,
            hasToy: motionController.toyChaseState != nil || viewModel.isHuggingToy,
            basePose: basePose,
            isWaiting: snap.isWaitingForUser,
            hasFreshError: snap.hasFreshError
        )
        guard voicePosePolicy.trigger(
            pose,
            duration: duration,
            allowInStaticLite: allowInStaticLite,
            isUserTreat: isUserTreat,
            allowDuringWaiting: allowDuringWaiting,
            introClipName: introClipName,
            introDuration: introDuration,
            mainClipName: mainClipName,
            mainClipLoops: mainClipLoops,
            context: ctx
        ) else {
            return
        }
        wakeStartleUntil = nil
        motionController.cancelIdleStroll()
        lastStrollTickAt = nil
        lastThinkingPaceTickAt = nil
        kickLite()
    }

    func clearVoicePoseOverride(force: Bool = false) {
        if voicePosePolicy.clear(force: force) {
            kickLite()
        }
    }

    /// 退出动画版切静态简洁模式时，仅清掉动画版自动联动，保留用户主动点的静态投喂展示
    func clearNonStaticVoicePoseOverride() {
        if voicePosePolicy.clearNonStatic() {
            kickLite()
        }
    }

    /// 状态变了（来提醒、被摸头、被拎起），马上更新一次，不等下次醒来
    func kickLite() {
        guard liteDirector != nil, isStarted else { return }
        stepLite()
    }

    private func stepLite() {
        if isSteppingLite {
            needsRestepLite = true
            return
        }
        isSteppingLite = true
        defer { isSteppingLite = false }
        repeat {
            needsRestepLite = false
            performStepLite()
        } while needsRestepLite && liteDirector != nil && !appliedSuspended
    }

    private func performStepLite() {
        trackingTimer?.invalidate()
        // 看不见时彻底停表，恢复可见由 syncEffectiveSuspension 再叫醒
        guard liteDirector != nil, !appliedSuspended else { return }

        let mouse = NSEvent.mouseLocation
        let frame = petPanel.frame
        // 命中判断里触发摸头会绕回来再调一次 stepLite，由 isSteppingLite 合并成下一次循环
        stepDesktopHitTest(mouse: mouse, frame: frame)
        guard var director = liteDirector else { return }

        let date = Date()
        let now = date.timeIntervalSinceReferenceDate
        let patted = viewModel.lastHeadpatDate.map { date.timeIntervalSince($0) < 1.35 } ?? false
        if !patted, viewModel.lastHeadpatDate != nil { viewModel.lastHeadpatDate = nil }
        let seat = viewModel.activeSeat
        let hasToy = motionController.toyChaseState != nil || viewModel.isHuggingToy
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        director.persona = motionController.config.personaVoice
        director.playsSignature = viewModel.animatesChibi && seat == .none && !hasToy
        director.releasesCelebratingUnread = viewModel.animatesChibi
        director.allowsIdleStroll = viewModel.animatesChibi
            && seat == .none
            && !hasToy
            && !interactionLocked
            && viewModel.snapshot.bubble == nil

        let pose = director.step(
            LiteInputs(snapshot: viewModel.snapshot, isDragged: motionController.isDraggingPet, isHeadpatted: patted),
            now: now,
            reduceMotion: reduceMotion,
            isStrolling: motionController.isIdleStrolling
        )
        liteDirector = director

        if pose.wantsWakeStartle, viewModel.animatesChibi, !reduceMotion, seat == .none, !hasToy {
            wakeStartleUntil = now + 0.90
            wakeStartleToken &+= 1
        }
        if let end = wakeStartleUntil,
           now >= end || !viewModel.animatesChibi || reduceMotion || motionController.isDraggingPet || seat != .none || hasToy {
            wakeStartleUntil = nil
        }

        let monoNow = ProcessInfo.processInfo.systemUptime
        let activeVoice = voicePosePolicy.resolveDetailed(
            context: VoicePoseOverridePolicy.Context(
                now: now,
                animatesChibi: viewModel.animatesChibi,
                isSuspended: appliedSuspended,
                isDragging: motionController.isDraggingPet,
                hasSeat: seat != .none,
                hasToy: hasToy,
                basePose: pose.pose,
                isWaiting: viewModel.snapshot.isWaitingForUser,
                hasFreshError: viewModel.snapshot.hasFreshError
            )
        )
        let activeVoicePose = activeVoice?.pose
        let canContinueStroll = pose.pose == .idle
            && activeVoicePose == nil
            && director.allowsIdleStroll
            && !reduceMotion
            && !motionController.isDraggingPet
            && !patted
        let canThinkingPace = viewModel.animatesChibi
            && pose.pose == .thinking
            && activeVoicePose == nil
            && seat == .none
            && !hasToy
            && !interactionLocked
            && viewModel.snapshot.bubble == nil
            && !viewModel.snapshot.hasBlockingErrorOrWaitingForAutonomy
            && !reduceMotion
            && !motionController.isDraggingPet
            && !patted
            && PetAssetLoader.hasThinkingPaceFrames(for: motionController.config.personaVoice)
        if !canThinkingPace {
            motionController.resetThinkingPace(now: monoNow)
            lastThinkingPaceTickAt = nil
        }
        if !canContinueStroll || activeVoicePose != nil {
            if !canThinkingPace {
                motionController.cancelIdleStroll(now: monoNow)
            } else if motionController.isIdleStrolling || motionController.isLoadingIdleStrollFrames {
                // 切入思考踱步时只取消空闲散步及其异步预解码，不重置思考计时或思考冷却
                motionController.cancelIdleStrollOnly()
            }
            lastStrollTickAt = nil
        } else if pose.wantsStroll && !motionController.isIdleStrolling {
            _ = motionController.beginIdleStroll()
        }

        var isActivelyThinkingPacing = false
        if canThinkingPace {
            let paceDt: TimeInterval?
            if let prev = lastThinkingPaceTickAt {
                let elapsed = monoNow - prev
                paceDt = elapsed >= 0.004 ? elapsed : nil
            } else {
                paceDt = 0.016
            }
            if let dt = paceDt {
                lastThinkingPaceTickAt = monoNow
                isActivelyThinkingPacing = motionController.stepThinkingPace(now: monoNow, dt: dt)
            } else {
                isActivelyThinkingPacing = motionController.isThinkingPacing
            }
        }

        if canContinueStroll && activeVoicePose == nil && motionController.isIdleStrolling {
            let stepDt: TimeInterval?
            if let prev = lastStrollTickAt {
                let elapsed = now - prev
                stepDt = elapsed >= 0.004 ? elapsed : nil
            } else {
                stepDt = LitePetDirector.animationInterval
            }
            if let dt = stepDt {
                lastStrollTickAt = now
                if !motionController.stepIdleStroll(dt: dt) {
                    lastStrollTickAt = nil
                    needsRestepLite = true
                }
            }
        } else if !isActivelyThinkingPacing {
            var displayPose = pose
            if let matched = activeVoice {
                displayPose.pose = matched.pose
                // 端碗/顶锅/抱尾巴期间压掉通知弹跳，避免 -16pt 上蹦把大肥鱼不锈钢锅顶削出画框
                displayPose.offsetY = 0
                displayPose.scaleX = 1
                displayPose.scaleY = 1
            }
            var next = SpriteRenderState(lite: displayPose)
            if let matched = activeVoice {
                let effectiveClip = matched.oneShotClipName ?? matched.mainClipName
                next.oneShotClipName = effectiveClip
                next.clipPlayToken = matched.playToken
                next.clipLoops = (effectiveClip == nil) ? matched.mainClipLoops : false
            } else if let wakeEnd = wakeStartleUntil, now < wakeEnd {
                // 打盹被通知/干活/摸头叫醒：先播 0.90s 惊醒小动作再无缝落回目标表情
                next.oneShotClipName = "wake_startle"
                next.clipPlayToken = wakeStartleToken
                next.clipLoops = false
                next.offsetY = 0
                next.scaleX = 1
                next.scaleY = 1
            }
            // 坐着、玩着时：平常和干活照旧坐着玩；完成、出错、等确认、被拎起来才换姿势
            let isRelaxed = [LitePose.idle, .blink, .sleepy, .working, .thinking].contains(pose.pose)
            if viewModel.isHuggingToy, isRelaxed || pose.pose == .celebrating || pose.pose == .headpat {
                next = SpriteRenderState(pose: .hug)
            } else if motionController.isHoldingFeather, isRelaxed || pose.pose == .headpat, let chase = motionController.toyChaseState {
                // 抓到时的开心反应会带出摸头图，别让它盖住她手里的羽毛
                next = chase
            } else if isRelaxed, seat != .none {
                next = SpriteRenderState(pose: seat == .crescentMoon ? .moon : .swing)
            } else if isRelaxed, let chase = motionController.toyChaseState {
                next = chase
            }
            // 仅空闲导演主动触发的招牌动作才走 onSignatureMove；报信语音联动切出的姿势绝不反向套娃
            let signatureBegan = activeVoicePose == nil && LitePose.signatures.contains(pose.pose) && next.pose != viewModel.renderState.pose
            // 大肥鱼空闲自动触发吃米饭（special / special2）也强制单次播完 4 口收碗，杜绝无限续杯
            if activeVoicePose == nil,
               next.oneShotClipName == nil,
               motionController.config.personaVoice == .whale,
               (next.pose == .special || next.pose == .special2) {
                if signatureBegan { signaturePlayToken &+= 1 }
                next.clipLoops = false
                next.clipPlayToken = signaturePlayToken
            }
            if next != viewModel.renderState { viewModel.renderState = next }
            if signatureBegan { onSignatureMove?(pose.pose) }
        }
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
        let fastTick = motionController.isIdleStrolling || isActivelyThinkingPacing || motionController.isThinkingPacing
        let thinkingPollDelay: TimeInterval = canThinkingPace ? 0.25 : .infinity
        let overrideDelay = voicePosePolicy.delayUntilExpiry(now: now)
        let wakeDelay: TimeInterval = wakeStartleUntil.map { max(LitePetDirector.animationInterval, $0 - now) } ?? .infinity
        let delay = fastTick
            ? LitePetDirector.animationInterval
            : min(mouseDelay, min(thinkingPollDelay, min(wakeDelay, min(overrideDelay, director.delayUntilNextStep(now: now, isStrolling: false)))))
        trackingTimer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.stepLite() }
        }
        timer.tolerance = fastTick ? 0.004 : delay * 0.2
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
