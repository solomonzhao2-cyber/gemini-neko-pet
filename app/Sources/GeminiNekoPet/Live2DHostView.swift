import AppKit
import Foundation
import NekoCore
import WebKit

/// 弱引用消息代理壳，避免 WKUserContentController 强引用宿主导致内存泄漏
private final class WeakScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(target: WKScriptMessageHandler) {
        self.target = target
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

/// 透明 WebGL 承载视图（单 WebGL 上下文隔离：按模式加载 Three.js VRM 页或 PixiJS 页，切换时彻底销毁旧 WebView 防双 GL 翻倍功耗）
@MainActor
final class Live2DHostView: NSView, WKScriptMessageHandler, WKNavigationDelegate {
    var onModelReady: ((Live2DModelDescriptor) -> Void)?
    var onModelFailed: ((String) -> Void)?
    var onVRMReady: ((VRMModelDescriptor, String, Int) -> Void)?
    var onVRMFailed: ((String) -> Void)?
    var onAlphaMaskUpdated: ((AlphaHitMask) -> Void)?
    var onPokeResult: ((String, [String]) -> Void)?
    var onRoomInteract: ((String) -> Void)?
    var onAccessoryLoadFailed: ((String) -> Void)?

    private enum WebPageKind: Equatable {
        case pixi
        case vrm
    }

    private enum RenderTarget {
        case live2D(Live2DModelDescriptor)
        case vrm(model: VRMModelDescriptor, chibiHead: Bool, showStarClip: Bool, qualityMode: VRMQualityMode)
    }

    private let localLive2DRoot: URL
    private let localVRMRoot: URL
    private let appWebRoot: URL?
    private let nekoEvolutionRoot: URL?
    private let vrmWebRoot: URL?

    private var webView: WKWebView?
    private var currentPageKind: WebPageKind?
    private var isPageReady = false
    private var isEngineActive = false
    private var pendingTarget: RenderTarget?
    private var activeTarget: RenderTarget?
    private var roomRevealWorkItem: DispatchWorkItem?
    private var pendingVRMURL: String?
    private var pendingLive2DURL: String?
    private var pendingFacingLeft = false
    private var lastMood: PetMood = .idle
    private var lastWalking = false
    private var lastLocomotionState: PetLocomotionState = .idle
    private var lastLocomotionSpeedRatio: Double = 0.0
    private var lastAerialSeat: PetAerialSeatKind = .none
    private var lastFlightVelX: Double = 0.0
    private var lastFlightVelY: Double = 0.0
    private var lastSleepy = false
    private var lastStudioJSON: String?
    private var lastWardrobeJSON: String?
    private var lastDisplayMode: PetDisplayMode = .cozyRoom
    private var lastRoomSnapshotJSON: String?
    private var isPowerSuspendedDesired = false
    private var loadTimeoutWorkItem: DispatchWorkItem?
    private var webProcessRecoveryCount = 0
    private var lastRuntimeErrorLogAt: TimeInterval = 0

    init(frame frameRect: NSRect, localLive2DRoot: URL, localVRMRoot: URL) {
        self.localLive2DRoot = localLive2DRoot
        self.localVRMRoot = localVRMRoot
        self.appWebRoot = Self.locateBundledSubdir(name: "live2d_web", sentinel: "index.html")
        self.nekoEvolutionRoot = Self.locateBundledSubdir(name: "neko_v2", sentinel: "kitten/idle.png")
        self.vrmWebRoot = Self.locateBundledSubdir(name: "vrm_web", sentinel: "index.html")
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 彻底禁用 WebView 自身命中测试，让顶层原生透明 NSView 100% 接管拖拽/点戳/防吞首击
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func loadVRM(
        model: VRMModelDescriptor,
        facingLeft: Bool,
        chibiHead: Bool,
        showStarClip: Bool,
        qualityMode: VRMQualityMode = .balanced
    ) {
        self.pendingFacingLeft = facingLeft
        self.pendingTarget = .vrm(
            model: model,
            chibiHead: chibiHead,
            showStarClip: showStarClip,
            qualityMode: qualityMode
        )
        ensureWebViewInitialized(for: .vrm, forceReloadPage: false)

        if isPageReady {
            dispatchPendingTarget()
        }
    }

    func reloadPageAndVRM(
        model: VRMModelDescriptor,
        facingLeft: Bool,
        chibiHead: Bool,
        showStarClip: Bool,
        qualityMode: VRMQualityMode = .balanced
    ) {
        self.pendingFacingLeft = facingLeft
        self.pendingTarget = .vrm(
            model: model,
            chibiHead: chibiHead,
            showStarClip: showStarClip,
            qualityMode: qualityMode
        )
        ensureWebViewInitialized(for: .vrm, forceReloadPage: true)
    }

    func setVRMChibiHeadScale(_ enabled: Bool) {
        guard currentPageKind == .vrm, isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.setChibiHeadScale(\(enabled ? "true" : "false"));")
    }

    func setVRMShowStarClip(_ enabled: Bool) {
        guard currentPageKind == .vrm, isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.setShowStarClip(\(enabled ? "true" : "false"));")
    }

    func setVRMQualityMode(_ mode: VRMQualityMode) {
        guard currentPageKind == .vrm, isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.setQualityMode && window.nekoBridge.setQualityMode('\(mode.rawValue)');")
    }

    /// 缓存并下发 3D 影棚参数 JSON（切三阶成长形态、换画质或 WebGL 上下文重建后自动重放）
    func setVRMStudioParamsJSON(_ json: String) {
        lastStudioJSON = json
        guard currentPageKind == .vrm, isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.setStudioParams && window.nekoBridge.setStudioParams(\(json));")
    }

    /// 缓存并下发 3D 换装穿搭 JSON（切模型/画质/上下文重建自动重放）
    func setVRMWardrobeJSON(_ json: String) {
        lastWardrobeJSON = json
        guard currentPageKind == .vrm, isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.setWardrobe && window.nekoBridge.setWardrobe(\(json));")
    }

    /// 缓存并下发展示模式（cozy_room / desktop_float），重载或切模自动重放
    func setDisplayMode(_ mode: PetDisplayMode) {
        lastDisplayMode = mode
        guard currentPageKind == .vrm, isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.setDisplayMode && window.nekoBridge.setDisplayMode('\(mode.rawValue)');")
    }

    /// 缓存并下发小房间唯一权威幂等快照 JSON（含 seq 与时间戳，零停帧死锁）
    func setRoomSnapshotJSON(_ json: String) {
        lastRoomSnapshotJSON = json
        guard currentPageKind == .vrm, isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.setRoomSnapshot && window.nekoBridge.setRoomSnapshot(\(json));")
    }

    /// 小房间模式视角微调增量（限定 ±28° 防止看到剖面墙体背面）
    func roomOrbitDelta(dx: Double, dy: Double) {
        guard currentPageKind == .vrm, isPageReady, isEngineActive else { return }
        evalJS(String(format: "window.nekoBridge && window.nekoBridge.roomOrbitDelta && window.nekoBridge.roomOrbitDelta(%.3f, %.3f);", dx, dy))
    }

    /// 小房间模式鼠标滚轮无级景别推拉（全景客厅 ↔ 特写看脸）
    func roomZoomDelta(_ delta: Double) {
        guard currentPageKind == .vrm, isPageReady, isEngineActive else { return }
        evalJS(String(format: "window.nekoBridge && window.nekoBridge.roomZoomDelta && window.nekoBridge.roomZoomDelta(%.4f);", delta))
    }

    /// 小房间「看脸」：推近到半身并跟住头部
    func setRoomCloseUp(_ on: Bool) {
        guard currentPageKind == .vrm, isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.setRoomCloseUp && window.nekoBridge.setRoomCloseUp(\(on));")
    }

    /// 小房间精准 3D 点击命中路由（命中角色走 pokeResult，命中家具走 roomInteract，墙面静默）
    func roomTap(nx: Double, nyTopDown: Double) {
        guard currentPageKind == .vrm, isPageReady, isEngineActive else { return }
        evalJS(String(format: "window.nekoBridge && window.nekoBridge.roomTap && window.nekoBridge.roomTap(%.3f, %.3f);", nx, nyTopDown))
    }

    func setPowerSuspended(_ suspended: Bool) {
        isPowerSuspendedDesired = suspended
        guard isPageReady else { return }
        evalJS("window.nekoBridge && window.nekoBridge.setPowerSuspended && window.nekoBridge.setPowerSuspended(\(suspended ? "true" : "false"));")
    }

    func load(model: Live2DModelDescriptor, facingLeft: Bool) {
        self.pendingTarget = .live2D(model)
        self.pendingFacingLeft = facingLeft
        ensureWebViewInitialized(for: .pixi, forceReloadPage: false)

        if isPageReady {
            dispatchPendingTarget()
        }
    }

    func reloadPageAndModel(model: Live2DModelDescriptor, facingLeft: Bool) {
        self.pendingTarget = .live2D(model)
        self.pendingFacingLeft = facingLeft
        ensureWebViewInitialized(for: .pixi, forceReloadPage: true)
    }

    /// 卸载 WebView 彻底释放 WebKit 渲染进程与 GL 上下文内存
    func unload() {
        roomRevealWorkItem?.cancel()
        roomRevealWorkItem = nil
        cancelLoadTimeout()
        pendingTarget = nil
        activeTarget = nil
        pendingVRMURL = nil
        pendingLive2DURL = nil
        currentPageKind = nil
        isPageReady = false
        isEngineActive = false
        if let wv = webView {
            wv.configuration.userContentController.removeScriptMessageHandler(forName: "nekoLive2D")
            wv.removeFromSuperview()
            webView = nil
        }
    }

    func setMood(_ mood: PetMood) {
        lastMood = mood
        guard isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.setMood('\(mood.rawValue)');")
    }

    func setFacingLeft(_ facingLeft: Bool) {
        pendingFacingLeft = facingLeft
        guard isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.setFacingLeft(\(facingLeft ? "true" : "false"));")
    }

    func setWalking(_ isWalking: Bool) {
        guard lastWalking != isWalking else { return }
        lastWalking = isWalking
        guard isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.setWalking(\(isWalking ? "true" : "false"));")
    }

    func setLocomotion(_ state: PetLocomotionState, speedRatio: Double = 0.0) {
        let clampedRatio = speedRatio.isFinite ? max(0.0, min(2.0, speedRatio)) : 0.0
        let stateChanged = lastLocomotionState != state
        let ratioChanged = abs(lastLocomotionSpeedRatio - clampedRatio) >= 0.06
        guard stateChanged || ratioChanged else { return }
        lastLocomotionState = state
        lastLocomotionSpeedRatio = clampedRatio
        let walkingNow = state.isGroundLocomotion
        lastWalking = walkingNow
        guard isPageReady, isEngineActive else { return }
        if currentPageKind == .vrm {
            evalJS(String(format: "window.nekoBridge && window.nekoBridge.setLocomotion && window.nekoBridge.setLocomotion('%@', %.3f);", state.rawValue, clampedRatio))
        } else {
            evalJS("window.nekoBridge && window.nekoBridge.setWalking(\(walkingNow ? "true" : "false"));")
        }
    }

    /// 同步实时御风飞行归一化速度向量 (-1...1)，驱动 3D 主动掌控方向的倾斜推进与悬停回正
    func setFlightVelocity(vx: Double, vy: Double) {
        let cx = vx.isFinite ? max(-1.0, min(1.0, vx)) : 0.0
        let cy = vy.isFinite ? max(-1.0, min(1.0, vy)) : 0.0
        let isZero = abs(cx) < 0.01 && abs(cy) < 0.01
        let wasZero = abs(lastFlightVelX) < 0.01 && abs(lastFlightVelY) < 0.01
        guard (isZero != wasZero) || abs(cx - lastFlightVelX) >= 0.04 || abs(cy - lastFlightVelY) >= 0.04 else {
            return
        }
        lastFlightVelX = isZero ? 0.0 : cx
        lastFlightVelY = isZero ? 0.0 : cy
        guard currentPageKind == .vrm, isPageReady, isEngineActive else { return }
        evalJS(String(format: "window.nekoBridge && window.nekoBridge.setFlightVelocity && window.nekoBridge.setFlightVelocity(%.3f, %.3f);", lastFlightVelX, lastFlightVelY))
    }

    /// 同步空中幻化坐具类型（none / crescentMoon / starSwing）
    func setAerialSeat(_ seat: PetAerialSeatKind) {
        guard lastAerialSeat != seat else { return }
        lastAerialSeat = seat
        guard currentPageKind == .vrm, isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.setAerialSeat && window.nekoBridge.setAerialSeat('\(seat.rawValue)');")
    }

    func triggerEvolutionEffect() {
        guard isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.triggerEvolutionEffect();")
    }

    func playSpecialAction(_ action: IntimacySpecialAction) {
        guard isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.playSpecialAction && window.nekoBridge.playSpecialAction('\(action.rawValue)');")
    }

    func lookAt(nx: Double, ny: Double) {
        guard isPageReady, isEngineActive else { return }
        let sx = String(format: "%.3f", nx)
        let sy = String(format: "%.3f", ny)
        evalJS("window.nekoBridge && window.nekoBridge.lookAt(\(sx), \(sy));")
    }

    func setMouthOpen(_ level: Double) {
        guard isPageReady, isEngineActive else { return }
        let clamped = max(0.0, min(1.0, level))
        evalJS(String(format: "window.nekoBridge && window.nekoBridge.setMouthOpen(%.3f);", clamped))
    }

    func setGrabState(isGrabbed: Bool, tiltRad: Double) {
        guard isPageReady, isEngineActive else { return }
        evalJS(String(format: "window.nekoBridge && window.nekoBridge.setGrabState(%@, %.3f);", isGrabbed ? "true" : "false", tiltRad))
    }

    func poke(nx: Double, nyTopDown: Double) {
        guard isPageReady, isEngineActive else { return }
        evalJS(String(format: "window.nekoBridge && window.nekoBridge.poke(%.3f, %.3f);", nx, nyTopDown))
    }

    func playVRMAAnimation(filename: String) {
        guard isPageReady, isEngineActive, currentPageKind == .vrm else { return }
        let escaped = filename
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
        evalJS("window.nekoBridge && window.nekoBridge.playVRMA && window.nekoBridge.playVRMA('\(escaped)');")
    }

    func setSleepy(_ sleepy: Bool) {
        lastSleepy = sleepy
        guard isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.setSleepy && window.nekoBridge.setSleepy(\(sleepy ? "true" : "false"));")
    }

    /// 开始自由落体（松手 / 坐处消失）：3D 模型播放惊慌下落，触地后接摔地反应
    func beginVRMFreeFall() {
        guard isPageReady, isEngineActive, currentPageKind == .vrm else { return }
        evalJS("window.nekoBridge && window.nekoBridge.setFreeFall && window.nekoBridge.setFreeFall(true);")
    }

    func triggerVRMLandingImpact(_ intensity: Double) {
        guard isPageReady, isEngineActive, currentPageKind == .vrm else { return }
        let clamped = max(0.2, min(1.0, intensity))
        evalJS(String(format: "window.nekoBridge && window.nekoBridge.triggerLandingImpact && window.nekoBridge.triggerLandingImpact(%.3f);", clamped))
    }

    func setActivity(_ activity: PetActivity) {
        guard isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.setActivity && window.nekoBridge.setActivity('\(activity.rawValue)');")
    }

    func triggerPetting(intensity: Double = 0.92) {
        guard isPageReady, isEngineActive else { return }
        let clamped = max(0.3, min(1.0, intensity))
        evalJS(String(format: "window.nekoBridge && window.nekoBridge.triggerPetting && window.nekoBridge.triggerPetting(%.3f);", clamped))
    }

    func playChatEmotion(_ emotion: QuickChatEmotion, duration: TimeInterval) {
        guard isPageReady, isEngineActive else { return }
        evalJS(String(format: "window.nekoBridge && window.nekoBridge.playChatEmotion && window.nekoBridge.playChatEmotion('\(emotion.rawValue)', %.2f);", duration))
    }

    func triggerTypingPulse() {
        guard isPageReady, isEngineActive else { return }
        evalJS("window.nekoBridge && window.nekoBridge.triggerTypingPulse && window.nekoBridge.triggerTypingPulse();")
    }

    private func ensureWebViewInitialized(for kind: WebPageKind, forceReloadPage: Bool) {
        // WHY-NOT: 严禁在同一 WebView 同时保留 Pixi 与 Three.js 两个 WebGL 上下文，否则内存与 GPU 功耗翻倍；
        // 切换引擎类型时先彻底销毁旧 WebView，确保全局永远只有一个 WebGL 上下文。
        if currentPageKind != nil && currentPageKind != kind {
            let savedPending = pendingTarget
            let savedFacing = pendingFacingLeft
            unload()
            pendingTarget = savedPending
            pendingFacingLeft = savedFacing
        }

        if kind == .pixi && appWebRoot == nil {
            onModelFailed?("缺少离线 live2d_web 前端资源目录")
            return
        }
        if kind == .vrm && vrmWebRoot == nil {
            onVRMFailed?("缺少离线 vrm_web 前端资源目录")
            return
        }

        let targetURLString: String
        switch kind {
        case .pixi:
            targetURLString = forceReloadPage
                ? "neko-live2d://app/index.html?ts=\(Int(Date().timeIntervalSince1970))"
                : "neko-live2d://app/index.html"
        case .vrm:
            targetURLString = forceReloadPage
                ? "neko-live2d://vrmapp/index.html?ts=\(Int(Date().timeIntervalSince1970))"
                : "neko-live2d://vrmapp/index.html"
        }

        if let existing = webView {
            if forceReloadPage, let url = URL(string: targetURLString) {
                isPageReady = false
                isEngineActive = false
                scheduleLoadTimeout(seconds: 8.0, reason: "渲染引擎重新加载超时，已自动回退 2D 精灵")
                existing.load(URLRequest(url: url))
            }
            return
        }

        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(
            Live2DSchemeHandler(
                appWebRoot: appWebRoot,
                localLive2DRoot: localLive2DRoot,
                nekoEvolutionRoot: nekoEvolutionRoot,
                vrmWebRoot: vrmWebRoot,
                localVRMRoot: localVRMRoot
            ),
            forURLScheme: "neko-live2d"
        )
        config.userContentController.add(WeakScriptMessageProxy(target: self), name: "nekoLive2D")
        #if DEBUG
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        #endif

        let wv = WKWebView(frame: bounds, configuration: config)
        wv.navigationDelegate = self
        wv.autoresizingMask = [.width, .height]
        wv.setValue(false, forKey: "drawsBackground")
        wv.underPageBackgroundColor = .clear
        wv.wantsLayer = true
        wv.layer?.backgroundColor = NSColor.clear.cgColor

        addSubview(wv)
        self.webView = wv
        self.currentPageKind = kind
        self.isPageReady = false
        self.isEngineActive = false
        scheduleLoadTimeout(seconds: 8.0, reason: "渲染引擎初始化超时，已自动回退 2D 精灵")

        if let url = URL(string: targetURLString) {
            wv.load(URLRequest(url: url))
        }
    }

    private func dispatchPendingTarget() {
        guard let target = pendingTarget else { return }
        switch target {
        case let .live2D(model):
            let encodedPath = Self.encodeURLPath(model.relativePath)
            let modelURL = "neko-live2d://local/models/\(encodedPath)"
            self.pendingLive2DURL = modelURL
            let escapedURL = modelURL.replacingOccurrences(of: "'", with: "\\'")
            scheduleLoadTimeout(seconds: 12.0, reason: "Live2D 模型加载超时，已自动回退 2D 精灵")
            evalJS("window.nekoBridge && window.nekoBridge.loadModel('\(escapedURL)', \(pendingFacingLeft ? "true" : "false"));")
        case let .vrm(model, chibiHead, showStarClip, qualityMode):
            let encodedPath = Self.encodeURLPath(model.relativePath)
            let modelURL = "neko-live2d://vrmlocal/models/\(encodedPath)"
            self.pendingVRMURL = modelURL
            let escapedURL = modelURL.replacingOccurrences(of: "'", with: "\\'")
            scheduleLoadTimeout(seconds: 25.0, reason: "3D VRM 加载超时（25s），本次已临时回退 2D 精灵")
            evalJS(
                "window.nekoBridge && window.nekoBridge.loadVRM('\(escapedURL)', \(pendingFacingLeft ? "true" : "false"), { chibiHead: \(chibiHead ? "true" : "false"), showStarClip: \(showStarClip ? "true" : "false"), qualityMode: '\(qualityMode.rawValue)' });"
            )
        }
    }

    /// 刚装好的第一次，房间材质要现场准备；等第一帧画完再撤加载画面，不然会露出只有人、没有房间的空窗口。
    /// 画不出来或迟迟没回音时，最多等 8 秒也要撤，不能让用户一直看着加载画面
    private func revealRoomWhenDrawn(model: VRMModelDescriptor, reveal: @escaping () -> Void) {
        let startedAt = Date()
        roomRevealWorkItem?.cancel()
        var note = "等待超时，直接显示"
        var revealed = false
        let item = DispatchWorkItem { [weak self] in
            // 超时先放行、结果后到时，只算第一次，不然会把用户刚切的镜头重置掉
            guard !revealed else { return }
            revealed = true
            // 等的时候可能已经换了模型或停掉了引擎，过期的结果不算
            guard let self, self.isEngineActive, case let .vrm(current, _, _, _) = self.activeTarget,
                  current.relativePath == model.relativePath else { return }
            fputs(String(format: "[Live2DHostView] 房间首帧：%@，用时 %.1f 秒\n", note, Date().timeIntervalSince(startedAt)), stderr)
            reveal()
        }
        roomRevealWorkItem = item
        webView?.evaluateJavaScript("window.nekoBridge.renderRoomNow()") { _, error in
            guard !item.isCancelled else { return }
            note = error.map { "出错（\($0.localizedDescription)），直接显示" } ?? "就绪"
            item.perform()
            item.cancel()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: item)
    }

    private func cancelLoadTimeout() {
        loadTimeoutWorkItem?.cancel()
        loadTimeoutWorkItem = nil
    }

    private func scheduleLoadTimeout(seconds: TimeInterval, reason: String) {
        cancelLoadTimeout()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let failedTarget = self.pendingTarget
            fputs("[Live2DHostView] \(reason)\n", stderr)
            // WHY-NOT: 超时降级必须先通知 JS 递增 loadGeneration 并彻底 unload WebView，杜绝后台“幽灵 VRM”继续占 GPU 或迟到覆盖状态。
            self.evalJS("window.nekoBridge && window.nekoBridge.cancelLoad && window.nekoBridge.cancelLoad();")
            self.unload()
            if case .vrm = failedTarget {
                self.onVRMFailed?(reason)
            } else {
                self.onModelFailed?(reason)
            }
        }
        loadTimeoutWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let failedTarget = activeTarget ?? pendingTarget
        if case .vrm = failedTarget, webProcessRecoveryCount < 2 {
            webProcessRecoveryCount += 1
            fputs("[Live2DHostView] WebKit WebContent 进程异常终止，1 秒后自动恢复 3D VRM（第 \(webProcessRecoveryCount)/2 次）...\n", stderr)
            let savedTarget = failedTarget
            let savedFacing = pendingFacingLeft
            unload()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self, let savedTarget else { return }
                self.pendingTarget = savedTarget
                self.pendingFacingLeft = savedFacing
                self.ensureWebViewInitialized(for: .vrm, forceReloadPage: false)
                if self.isPageReady {
                    self.dispatchPendingTarget()
                }
            }
            return
        }
        fputs("[Live2DHostView] WebKit WebContent 进程连续异常终止，已自动回退 2D 精灵\n", stderr)
        unload()
        if case .vrm = failedTarget {
            onVRMFailed?("3D 渲染进程连续异常，本次已临时回退 2D 精灵")
        } else if case .live2D = failedTarget {
            onModelFailed?("Live2D 渲染进程异常重启，本次已临时回退 2D 精灵")
        }
    }

    private static func encodeURLPath(_ relativePath: String) -> String {
        relativePath
            .split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
    }

    private func evalJS(_ script: String) {
        webView?.evaluateJavaScript(script) { _, err in
            if let err {
                fputs("[Live2DHostView] evalJS 错误: \(err.localizedDescription)\n", stderr)
            }
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else {
            return
        }
        handleBridgeMessage(
            type: type,
            reason: body["error"] as? String ?? body["reason"] as? String,
            callbackURL: body["url"] as? String,
            maskSize: body["size"] as? Int,
            bitset: body["bitset"] as? String,
            region: body["region"] as? String,
            metaVersion: body["metaVersion"] as? String,
            triangles: body["triangles"] as? Int ?? 0,
            hitAreas: body["hitAreas"] as? [String] ?? []
        )
    }

    private func handleBridgeMessage(
        type: String,
        reason: String?,
        callbackURL: String?,
        maskSize: Int?,
        bitset: String?,
        region: String?,
        metaVersion: String?,
        triangles: Int,
        hitAreas: [String]
    ) {
        switch type {
        case "ready":
            cancelLoadTimeout()
            isPageReady = true
            dispatchPendingTarget()
        case "vrmLoaded":
            // 丢弃快速切形态时乱序到达的过期回调，防止污染 activeTarget 与成长形态显示
            if let expected = pendingVRMURL, let actual = callbackURL, expected != actual {
                return
            }
            cancelLoadTimeout()
            if case let .vrm(model, _, _, _) = pendingTarget {
                activeTarget = pendingTarget
                isEngineActive = true
                webProcessRecoveryCount = 0
                setMood(lastMood)
                evalJS(String(format: "window.nekoBridge && window.nekoBridge.setLocomotion && window.nekoBridge.setLocomotion('%@', %.3f);", lastLocomotionState.rawValue, lastLocomotionSpeedRatio))
                if lastAerialSeat != .none {
                    evalJS("window.nekoBridge && window.nekoBridge.setAerialSeat && window.nekoBridge.setAerialSeat('\(lastAerialSeat.rawValue)');")
                }
                if lastSleepy { setSleepy(true) }
                if let studioJSON = lastStudioJSON {
                    evalJS("window.nekoBridge && window.nekoBridge.setStudioParams && window.nekoBridge.setStudioParams(\(studioJSON));")
                }
                if let wardrobeJSON = lastWardrobeJSON {
                    evalJS("window.nekoBridge && window.nekoBridge.setWardrobe && window.nekoBridge.setWardrobe(\(wardrobeJSON));")
                }
                evalJS("window.nekoBridge && window.nekoBridge.setDisplayMode && window.nekoBridge.setDisplayMode('\(lastDisplayMode.rawValue)');")
                if let roomJSON = lastRoomSnapshotJSON {
                    evalJS("window.nekoBridge && window.nekoBridge.setRoomSnapshot && window.nekoBridge.setRoomSnapshot(\(roomJSON));")
                }
                if isPowerSuspendedDesired {
                    evalJS("window.nekoBridge && window.nekoBridge.setPowerSuspended && window.nekoBridge.setPowerSuspended(true);")
                }
                let ver = metaVersion ?? "?"
                fputs("[Live2DHostView] 3D VRM 加载成功: \(model.displayName) (VRM \(ver), triangles=\(triangles))\n", stderr)
                guard lastDisplayMode == .cozyRoom else {
                    onVRMReady?(model, ver, triangles)
                    return
                }
                revealRoomWhenDrawn(model: model) { [weak self] in self?.onVRMReady?(model, ver, triangles) }
            }
        case "vrmLoadFailed":
            if let expected = pendingVRMURL, let actual = callbackURL, expected != actual {
                return
            }
            cancelLoadTimeout()
            isEngineActive = false
            activeTarget = nil
            onVRMFailed?(reason ?? "3D VRM 模型加载失败")
        case "modelLoaded":
            if let expected = pendingLive2DURL, let actual = callbackURL, expected != actual {
                return
            }
            cancelLoadTimeout()
            if case let .live2D(model) = pendingTarget {
                activeTarget = pendingTarget
                isEngineActive = true
                setMood(lastMood)
                evalJS(String(format: "window.nekoBridge && window.nekoBridge.setLocomotion && window.nekoBridge.setLocomotion('%@', %.3f);", lastLocomotionState.rawValue, lastLocomotionSpeedRatio))
                if lastAerialSeat != .none {
                    evalJS("window.nekoBridge && window.nekoBridge.setAerialSeat && window.nekoBridge.setAerialSeat('\(lastAerialSeat.rawValue)');")
                }
                if lastSleepy { setSleepy(true) }
                if let studioJSON = lastStudioJSON {
                    evalJS("window.nekoBridge && window.nekoBridge.setStudioParams && window.nekoBridge.setStudioParams(\(studioJSON));")
                }
                if let wardrobeJSON = lastWardrobeJSON {
                    evalJS("window.nekoBridge && window.nekoBridge.setWardrobe && window.nekoBridge.setWardrobe(\(wardrobeJSON));")
                }
                evalJS("window.nekoBridge && window.nekoBridge.setDisplayMode && window.nekoBridge.setDisplayMode('\(lastDisplayMode.rawValue)');")
                if let roomJSON = lastRoomSnapshotJSON {
                    evalJS("window.nekoBridge && window.nekoBridge.setRoomSnapshot && window.nekoBridge.setRoomSnapshot(\(roomJSON));")
                }
                if isPowerSuspendedDesired {
                    evalJS("window.nekoBridge && window.nekoBridge.setPowerSuspended && window.nekoBridge.setPowerSuspended(true);")
                }
                fputs("[Live2DHostView] Live2D 模型加载成功: \(model.displayName) (hitAreas=\(hitAreas))\n", stderr)
                onModelReady?(model)
            }
        case "error":
            // 单帧渲染级运行异常仅限流记日志，绝不因为偶发单帧报错就强行销毁 3D 引擎把用户踢回 2D 精灵！
            let now = Date().timeIntervalSinceReferenceDate
            if now - lastRuntimeErrorLogAt >= 3.0 {
                lastRuntimeErrorLogAt = now
                fputs("[Live2DHostView] 渲染运行期异常（保持 3D 运行不回退）: \(reason ?? "unknown")\n", stderr)
            }
        case "modelLoadFailed":
            if let expected = pendingLive2DURL, let actual = callbackURL, expected != actual {
                return
            }
            cancelLoadTimeout()
            isEngineActive = false
            activeTarget = nil
            if case .vrm = pendingTarget {
                onVRMFailed?(reason ?? "3D VRM 渲染初始化失败")
            } else {
                onModelFailed?(reason ?? "Live2D 模型加载失败")
            }
        case "alphaMask":
            if let size = maskSize, let bitset {
                onAlphaMaskUpdated?(AlphaHitMask(size: size, bitsetBase64: bitset))
            }
        case "pokeResult":
            onPokeResult?(region ?? "body", hitAreas)
        case "roomInteract":
            if let target = region {
                onRoomInteract?(target)
            }
        case "accessoryLoadFailed":
            onAccessoryLoadFailed?(reason ?? "外置配饰加载失败")
        case "contextLost":
            fputs("[Live2DHostView] WebGL 上下文丢失，尝试恢复\n", stderr)
        case "contextRestored":
            if let active = activeTarget {
                pendingTarget = active
                dispatchPendingTarget()
            }
        default:
            break
        }
    }

    private static func locateBundledSubdir(name: String, sentinel: String) -> URL? {
        var candidates: [URL] = []
        if let resourceURL = Bundle.main.resourceURL {
            candidates.append(resourceURL.appendingPathComponent(name, isDirectory: true))
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        candidates.append(cwd.appendingPathComponent("assets/\(name)", isDirectory: true))
        candidates.append(cwd.deletingLastPathComponent().appendingPathComponent("assets/\(name)", isDirectory: true))
        if let execURL = Bundle.main.executableURL {
            var cursor = execURL.deletingLastPathComponent()
            for _ in 0..<6 {
                candidates.append(cursor.appendingPathComponent("assets/\(name)", isDirectory: true))
                cursor = cursor.deletingLastPathComponent()
            }
        }
        for dir in candidates {
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent(sentinel).path) {
                return dir
            }
        }
        return nil
    }
}
