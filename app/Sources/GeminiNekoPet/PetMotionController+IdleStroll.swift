import AppKit
import NekoAssets
import NekoCore

// 动画版空闲小范围自主散步 & AI 思考侧身低头慢踱：
// 后台线程按需预解码移动帧、走完/静思即释、按槽位严格隔离同名 front.webp 与加载锁、全场景原子中断与锚点管理
extension PetMotionController {
    var isIdleStrolling: Bool {
        idleStroll.isActive
    }

    var isThinkingPacing: Bool {
        thinkingPace.isActive
    }

    /// 记住当前位置作为散步活动中心（仅在用户拖拽、重置、恢复坐标、追玩具结束等明确停靠时更新）
    func updateIdleStrollHomeX() {
        idleStroll.updateHome(midX: petPanel.frame.midX)
    }

    /// 清空锚点（外接显示器拔插或分辨率变化时调用，防止固化非法旧坐标）
    func clearIdleStrollHomeX() {
        idleStroll.clearHome()
    }

    /// 原子取消散步与思考踱步：失效进行中的后台帧加载、复位双状态机、释放帧缓存并清洗渲染态残留（保留跨工具思考冷却）
    func cancelIdleStroll(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        strollLoadGeneration &+= 1
        isLoadingIdleStrollFrames = false
        isLoadingThinkingPaceFrames = false
        let wasActive = idleStroll.isActive || thinkingPace.isActive
        idleStroll.cancel()
        thinkingPace.reset(now: now)
        clearMotionFramesCache()
        if isToyActiveProvider?() != true,
           wasActive || viewModel.renderState.chaseFrame != nil {
            viewModel.renderState = SpriteRenderState(pose: viewModel.renderState.pose)
        }
    }

    /// 仅取消空闲散步与其后台预解码（切入思考态时调用，绝不重置思考计时或思考冷却）
    func cancelIdleStrollOnly() {
        let wasActive = idleStroll.isActive
        let wasLoading = isLoadingIdleStrollFrames
        if wasLoading {
            strollLoadGeneration &+= 1
            isLoadingIdleStrollFrames = false
        }
        idleStroll.cancel()
        if case .idleStroll = strollFrameSlot {
            clearMotionFramesCache()
        }
        if wasActive && !thinkingPace.isActive && isToyActiveProvider?() != true {
            viewModel.renderState = SpriteRenderState(pose: viewModel.renderState.pose)
        }
    }

    /// 退出 AI 思考态或被打断时复位思考踱步（仅在活跃踱步被打断时记入 35s 冷却，立即释放 think/ 帧缓存与 chaseFrame）
    func resetThinkingPace(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let wasActive = thinkingPace.isActive
        if isLoadingThinkingPaceFrames {
            strollLoadGeneration &+= 1
            isLoadingThinkingPaceFrames = false
        }
        thinkingPace.reset(now: now)
        if case .thinkingPace = strollFrameSlot {
            clearMotionFramesCache()
        }
        if wasActive && !idleStroll.isActive && isToyActiveProvider?() != true,
           viewModel.renderState.chaseFrame != nil {
            viewModel.renderState = SpriteRenderState(pose: viewModel.renderState.pose)
        }
    }

    /// 仅在切角色、切模式或挂起恢复时显式清零思考踱步的跨工具冷却
    func clearThinkingPaceCooldown() {
        thinkingPace.clearCooldown()
    }

    /// 推进一帧 AI 思考侧身低头慢踱；返回 true 表示正在执行活跃踱步（需 30fps），false 表示等待/冷却或原地静思
    @discardableResult
    func stepThinkingPace(now: TimeInterval, dt: TimeInterval) -> Bool {
        guard !isDraggingPet, !isFalling, !isCozyRoomActive, isToyActiveProvider?() != true, viewModel.animatesChibi else {
            resetThinkingPace(now: now)
            return false
        }
        let persona = config.personaVoice
        guard PetAssetLoader.hasThinkingPaceFrames(for: persona) else {
            resetThinkingPace(now: now)
            return false
        }
        guard let bounds = currentStrollBounds() else {
            resetThinkingPace(now: now)
            return false
        }

        if thinkingPace.isActive {
            // 若缓存槽意外丢失或角色不匹配，安全收口回 thinking.mov
            guard strollFrameSlot == .thinkingPace(persona), !viewModel.strollFrames.isEmpty else {
                resetThinkingPace(now: now)
                return false
            }
            let frame = petPanel.frame
            let result = thinkingPace.step(
                currentOriginX: frame.minX,
                size: frame.size,
                bounds: bounds,
                petScale: config.petScale,
                now: now,
                dt: dt
            )
            if abs(result.originX - frame.minX) > 0.1 {
                petPanel.setFrameOrigin(NSPoint(x: result.originX, y: frame.minY))
                onRepositionBubble()
            }
            if result.isFinished {
                // 走完进入 35s 冷却静思：立即释放 ~28MB 思考帧缓存，切回高清 thinking.mov
                clearMotionFramesCache()
                viewModel.renderState = SpriteRenderState(pose: .thinking)
                return false
            }
            let facing: CGFloat = result.facingLeft ? -1 : 1
            let next = SpriteRenderState(
                pose: .thinking,
                facingScaleX: facing,
                chaseFrame: result.frameName
            )
            if next != viewModel.renderState {
                viewModel.renderState = next
            }
            return true
        }

        if isLoadingThinkingPaceFrames {
            return false
        }

        if thinkingPace.tickWaiting(now: now, dt: dt) {
            _ = beginThinkingPace(persona: persona, bounds: bounds, now: now)
            return thinkingPace.isActive
        }
        return false
    }

    /// 显示器参数变化后将普通悬浮桌宠安全夹紧回可用屏幕范围
    func clampPanelToAvailableScreen() {
        guard let visible = (PetPositionStore.screenContaining(petFrame: petPanel.frame) ?? NSScreen.screens.first)?.visibleFrame else {
            return
        }
        let margin = CGFloat(config.screenEdgeMargin)
        let frame = petPanel.frame
        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - frame.width - margin)
        let minY = visible.minY + margin
        let maxY = max(minY, visible.maxY - frame.height - margin)
        let clamped = NSPoint(
            x: max(minX, min(maxX, frame.origin.x)),
            y: max(minY, min(maxY, frame.origin.y))
        )
        if abs(clamped.x - frame.origin.x) > 0.5 || abs(clamped.y - frame.origin.y) > 0.5 {
            petPanel.setFrameOrigin(clamped)
            onRepositionBubble()
        }
    }

    /// 尝试发起一次动画版空闲散步；按槽位归属按需切后台预解码，完成后通过 onMotionFramesReady 唤醒
    @discardableResult
    func beginIdleStroll() -> Bool {
        guard !isDraggingPet,
              !isFalling,
              !isCozyRoomActive,
              isToyActiveProvider?() != true,
              viewModel.animatesChibi,
              !idleStroll.isActive,
              !isLoadingIdleStrollFrames,
              (isIdleStrollAllowedProvider?() ?? true) else {
            return false
        }
        guard let bounds = currentStrollBounds() else { return false }

        // 切入空闲散步前确保无残留思考解码任务或思考帧槽
        if isLoadingThinkingPaceFrames || thinkingPace.isActive {
            resetThinkingPace()
        }
        let persona = config.personaVoice
        let needsFrames = !PetAssetLoader.strollFrameNames(for: persona).isEmpty
        let hasMatchingCache = (strollFrameSlot == .idleStroll(persona)) && !viewModel.strollFrames.isEmpty
        if needsFrames && !hasMatchingCache {
            clearMotionFramesCache()
            // 先试探空间是否足够，窄屏直接放弃，避免白跑一次后台解码
            var probe = idleStroll
            guard probe.begin(
                persona: persona,
                origin: petPanel.frame.origin,
                size: petPanel.frame.size,
                bounds: bounds,
                petScale: config.petScale
            ) else {
                return false
            }

            isLoadingIdleStrollFrames = true
            strollLoadGeneration &+= 1
            let gen = strollLoadGeneration
            Task.detached(priority: .utility) { [weak self] in
                let decoded = PetAssetLoader.loadStrollCGImages(for: persona)
                await MainActor.run {
                    guard let self else { return }
                    guard self.strollLoadGeneration == gen, self.isLoadingIdleStrollFrames else { return }
                    self.isLoadingIdleStrollFrames = false
                    guard !decoded.isEmpty,
                          self.config.personaVoice == persona,
                          self.viewModel.animatesChibi,
                          !self.isDraggingPet,
                          !self.isFalling,
                          !self.isCozyRoomActive,
                          self.isToyActiveProvider?() != true,
                          (self.isIdleStrollAllowedProvider?() ?? true) else {
                        return
                    }
                    self.installMotionFrames(decoded, slot: .idleStroll(persona))
                    if self.startIdleStrollLoaded(persona: persona) {
                        self.onMotionFramesReady?()
                    } else {
                        self.clearMotionFramesCache()
                    }
                }
            }
            return true
        }

        return startIdleStrollLoaded(persona: persona)
    }

    /// 尝试发起一次思考侧身低头慢踱（与散步对称的后台预解码 + 槽位归属保护 + 失败单调时钟退避）
    @discardableResult
    private func beginThinkingPace(persona: PersonaVoice, bounds: CGRect, now: TimeInterval) -> Bool {
        guard !isLoadingThinkingPaceFrames,
              !thinkingPace.isActive else {
            return false
        }
        guard (isThinkingPaceAllowedProvider?() ?? true) else {
            thinkingPace.deferRetry(now: now)
            return false
        }
        // 确认活动空间足够走 2~3 个整半步，窄屏退避 5s 后再探，避免 4Hz 忙等
        var probe = thinkingPace
        guard probe.begin(
            origin: petPanel.frame.origin,
            size: petPanel.frame.size,
            bounds: bounds,
            petScale: config.petScale
        ) else {
            thinkingPace.deferRetry(now: now)
            return false
        }

        if strollFrameSlot == .thinkingPace(persona), !viewModel.strollFrames.isEmpty {
            if startThinkingPaceLoaded() {
                return true
            }
            thinkingPace.deferRetry(now: now)
            return false
        }

        clearMotionFramesCache()
        isLoadingThinkingPaceFrames = true
        strollLoadGeneration &+= 1
        let gen = strollLoadGeneration
        Task.detached(priority: .utility) { [weak self] in
            let decoded = PetAssetLoader.loadThinkingPaceCGImages(for: persona)
            await MainActor.run {
                guard let self else { return }
                guard self.strollLoadGeneration == gen, self.isLoadingThinkingPaceFrames else { return }
                self.isLoadingThinkingPaceFrames = false
                let monoNow = ProcessInfo.processInfo.systemUptime
                guard !decoded.isEmpty else {
                    // 磁盘缺帧或损坏：施加 35s 长退避，彻底杜绝后台解码风暴
                    self.thinkingPace.deferRetry(now: monoNow, duration: ChibiThinkingPace.cooldownDuration)
                    return
                }
                guard self.config.personaVoice == persona,
                      self.viewModel.animatesChibi,
                      !self.isDraggingPet,
                      !self.isFalling,
                      !self.isCozyRoomActive,
                      self.isToyActiveProvider?() != true,
                      (self.isThinkingPaceAllowedProvider?() ?? true) else {
                    self.thinkingPace.deferRetry(now: monoNow)
                    return
                }
                self.installMotionFrames(decoded, slot: .thinkingPace(persona))
                if self.startThinkingPaceLoaded() {
                    self.onMotionFramesReady?()
                } else {
                    self.clearMotionFramesCache()
                    self.thinkingPace.deferRetry(now: monoNow)
                }
            }
        }
        return true
    }

    /// 按真实帧间隔推进散步；返回 true 表示仍在散步，false 表示已结束并已释放帧缓存
    @discardableResult
    func stepIdleStroll(dt: TimeInterval) -> Bool {
        guard idleStroll.isActive else { return false }
        let persona = config.personaVoice
        if !PetAssetLoader.strollFrameNames(for: persona).isEmpty {
            guard strollFrameSlot == .idleStroll(persona), !viewModel.strollFrames.isEmpty else {
                cancelIdleStrollOnly()
                return false
            }
        }
        guard let bounds = currentStrollBounds() else {
            cancelIdleStrollOnly()
            return false
        }

        let frame = petPanel.frame
        let result = idleStroll.step(
            currentOriginX: frame.minX,
            size: frame.size,
            bounds: bounds,
            petScale: config.petScale,
            dt: dt
        )
        if abs(result.originX - frame.minX) > 0.1 {
            petPanel.setFrameOrigin(NSPoint(x: result.originX, y: frame.minY))
            onRepositionBubble()
        }

        if result.isFinished {
            clearMotionFramesCache()
            viewModel.renderState = SpriteRenderState(pose: .idle)
            return false
        }

        let facing: CGFloat = result.facingLeft ? -1 : 1
        let next = SpriteRenderState(
            pose: .idle,
            offsetY: result.offsetY,
            scaleX: result.scaleX,
            scaleY: result.scaleY,
            rotationDeg: result.rotationDeg,
            facingScaleX: facing,
            chaseFrame: result.frameName
        )
        if next != viewModel.renderState {
            viewModel.renderState = next
        }
        return true
    }

    private func installMotionFrames(_ decoded: [String: CGImage], slot: StrollFrameSlot) {
        var frames: [String: NSImage] = [:]
        frames.reserveCapacity(decoded.count)
        for (name, cg) in decoded {
            frames[name] = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        viewModel.strollFrames = frames
        strollFrameSlot = slot
    }

    private func clearMotionFramesCache() {
        if !viewModel.strollFrames.isEmpty {
            viewModel.strollFrames = [:]
        }
        strollFrameSlot = .empty
    }

    private func startIdleStrollLoaded(persona: PersonaVoice) -> Bool {
        guard let bounds = currentStrollBounds() else { return false }
        return idleStroll.begin(
            persona: persona,
            origin: petPanel.frame.origin,
            size: petPanel.frame.size,
            bounds: bounds,
            petScale: config.petScale
        )
    }

    private func startThinkingPaceLoaded() -> Bool {
        guard let bounds = currentStrollBounds() else { return false }
        return thinkingPace.begin(
            origin: petPanel.frame.origin,
            size: petPanel.frame.size,
            bounds: bounds,
            petScale: config.petScale
        )
    }

    private func currentStrollBounds() -> CGRect? {
        // WHY-NOT: 严禁使用 NSScreen.main（.accessory 无焦点桌宠常错判副屏）
        guard let visible = (PetPositionStore.screenContaining(petFrame: petPanel.frame) ?? NSScreen.screens.first)?.visibleFrame else {
            return nil
        }
        let margin = CGFloat(config.screenEdgeMargin)
        return visible.insetBy(dx: margin, dy: margin)
    }
}
