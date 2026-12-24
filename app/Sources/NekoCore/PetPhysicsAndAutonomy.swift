import CoreGraphics
import Foundation

/// 窗口顶边可见段 Z 序遮挡裁剪纯函数（确保只坐肉眼可见、未被前方窗口盖住的顶边区间）
public enum WindowTopEdgeVisibility {
    /// 计算目标窗口顶边被所有更靠前窗口（frontWindows）遮挡后，剩余的可见水平区间（升序、无重叠）
    public static func visibleTopEdgeSegments(
        of target: CGRect,
        occludedBy frontWindows: [CGRect]
    ) -> [ClosedRange<CGFloat>] {
        guard target.width > 1.0, target.height > 1.0 else { return [] }
        // 取目标窗口顶边附近极薄条带（窗框顶沿 14pt 范围），凡是更靠前窗口覆盖到该顶边即视为遮挡
        let topStrip = CGRect(
            x: target.minX,
            y: target.maxY - 14.0,
            width: target.width,
            height: 16.0
        )
        var segments: [ClosedRange<CGFloat>] = [target.minX...target.maxX]
        for front in frontWindows {
            guard front.intersects(topStrip) else { continue }
            let cutMin = front.minX
            let cutMax = front.maxX
            var next: [ClosedRange<CGFloat>] = []
            for seg in segments {
                if cutMax <= seg.lowerBound || cutMin >= seg.upperBound {
                    next.append(seg)
                } else {
                    if cutMin > seg.lowerBound + 1.0 {
                        next.append(seg.lowerBound...cutMin)
                    }
                    if cutMax < seg.upperBound - 1.0 {
                        next.append(cutMax...seg.upperBound)
                    }
                }
            }
            segments = next
            if segments.isEmpty { break }
        }
        return segments
    }

    /// 选取最宽且满足最小落座宽度的一段可见顶边；若整条顶边被挡住或露得太窄则返回 nil
    public static func bestVisibleSpan(
        of target: CGRect,
        occludedBy frontWindows: [CGRect],
        minWidth: CGFloat
    ) -> ClosedRange<CGFloat>? {
        let required = max(24.0, minWidth)
        return visibleTopEdgeSegments(of: target, occludedBy: frontWindows)
            .filter { ($0.upperBound - $0.lowerBound) >= required }
            .max { ($0.upperBound - $0.lowerBound) < ($1.upperBound - $1.lowerBound) }
    }

    /// 检查目标窗口顶边指定 X 坐标处是否未被更靠前窗口遮挡（允许左右留出半身安全边距）
    public static func isTopEdgePointVisible(
        x: CGFloat,
        windowFrame: CGRect,
        occludedBy frontWindows: [CGRect],
        halfMargin: CGFloat = 12.0
    ) -> Bool {
        let segments = visibleTopEdgeSegments(of: windowFrame, occludedBy: frontWindows)
        return segments.contains { seg in
            x >= seg.lowerBound + halfMargin && x <= seg.upperBound - halfMargin
        }
    }
}

/// 窗口顶边平台抽象（供抛掷碰撞、跳上窗沿与自主选窗共享，纯值类型便于无头单测）
public struct PetWindowPlatform: Sendable, Equatable {
    public let windowNumber: UInt32
    public let ownerName: String
    public let nsFrame: CGRect
    /// 猫娘脚底落在此窗口顶边时的目标 origin.y（已包含贴顶安全下压与 sitEmbedOffset）
    public let sitOriginY: CGFloat
    /// 未被前方窗口遮挡的实际可见顶边水平范围（默认等于 nsFrame.minX...nsFrame.maxX）
    public let visibleMinX: CGFloat
    public let visibleMaxX: CGFloat

    public init(
        windowNumber: UInt32,
        ownerName: String,
        nsFrame: CGRect,
        sitOriginY: CGFloat,
        visibleMinX: CGFloat? = nil,
        visibleMaxX: CGFloat? = nil
    ) {
        self.windowNumber = windowNumber
        self.ownerName = ownerName
        self.nsFrame = nsFrame
        self.sitOriginY = sitOriginY
        self.visibleMinX = visibleMinX ?? nsFrame.minX
        self.visibleMaxX = visibleMaxX ?? nsFrame.maxX
    }

    /// 可见顶边中心 X
    public var visibleMidX: CGFloat {
        (visibleMinX + visibleMaxX) * 0.5
    }

    /// 计算此窗口可见顶边上距离参考中点 X 最近的安全落座 origin.x
    public func clampedSitOriginX(nearMidX preferredMidX: CGFloat, petWidth: CGFloat) -> CGFloat {
        let spanMin = visibleMinX + 8.0
        let spanMax = max(spanMin, visibleMaxX - petWidth - 8.0)
        return max(spanMin, min(preferredMidX - petWidth * 0.5, spanMax))
    }

    /// 检查给定脚底中点是否位于窗口可见顶边安全宽度区间内
    public func containsHorizontalFootprint(midX: CGFloat, inset: CGFloat = 16.0) -> Bool {
        let effInset = min(inset, max(4.0, (visibleMaxX - visibleMinX) * 0.25))
        return midX >= visibleMinX + effInset && midX <= visibleMaxX - effInset
    }
}

/// 拖拽滑动窗口速度估算器（平滑估算松手抛掷初速并限幅，低速死区防轻放误甩飞）
public struct PetDragVelocityTracker: Sendable {
    private struct Sample: Sendable {
        let point: CGPoint
        let timestamp: TimeInterval
    }

    private var samples: [Sample] = []
    private let windowSeconds: TimeInterval = 0.11
    private let maxSamples: Int = 8

    public init() {}

    public mutating func reset() {
        samples.removeAll(keepingCapacity: true)
    }

    /// 记录一次拖拽位置样本，同时返回实时拎起滞后倾斜角目标（弧度）
    @discardableResult
    public mutating func record(point: CGPoint, at timestamp: TimeInterval) -> Double {
        let prev = samples.last
        samples.append(Sample(point: point, timestamp: timestamp))
        let cutoff = timestamp - windowSeconds
        while samples.count > 2, let first = samples.first, first.timestamp < cutoff {
            samples.removeFirst()
        }
        if samples.count > maxSamples {
            samples.removeFirst(samples.count - maxSamples)
        }
        guard let prev else { return 0.0 }
        let dt = max(0.008, timestamp - prev.timestamp)
        let vx = Double(point.x - prev.point.x) / dt
        // 向右甩时猫娘脚朝左滞后摆动（负 Z 偏转），平滑限幅至 ±0.32 rad
        return max(-0.32, min(0.32, -vx * 0.00042))
    }

    /// 计算松手时的限幅抛掷初速向量（pt/s）
    public func releaseVelocity(at releaseTimestamp: TimeInterval, maxSpeed: Double) -> CGVector {
        guard samples.count >= 2, let latest = samples.last else {
            return .zero
        }
        // 松手前已经停顿超过 0.12s，视为原地轻放
        guard releaseTimestamp - latest.timestamp <= 0.12 else {
            return .zero
        }
        let cutoff = latest.timestamp - windowSeconds
        let anchor = samples.first(where: { $0.timestamp >= cutoff }) ?? samples[0]
        let dt = latest.timestamp - anchor.timestamp
        guard dt >= 0.008 else { return .zero }

        let vx = (latest.point.x - anchor.point.x) / CGFloat(dt)
        let vy = (latest.point.y - anchor.point.y) / CGFloat(dt)
        let speed = hypot(vx, vy)
        if speed < 45.0 {
            return .zero
        }
        let cap = CGFloat(max(100.0, maxSpeed))
        if speed > cap {
            let scale = cap / speed
            return CGVector(dx: vx * scale, dy: vy * scale)
        }
        return CGVector(dx: vx, dy: vy)
    }
}

/// 抛掷或起跳单步碰撞结果
public enum PetThrowStepOutcome: Sendable, Equatable {
    case airborne(origin: CGPoint, velocity: CGVector)
    case landedOnWindow(platform: PetWindowPlatform, origin: CGPoint, impactSpeedY: CGFloat)
    case landedOnFloor(origin: CGPoint, impactSpeedY: CGFloat)
}

/// 抛掷与单向平台（窗口顶边 + 桌面底边）抛物线物理步进纯函数
public enum PetThrowPhysics {
    public static func step(
        petFrame: CGRect,
        velocity: CGVector,
        visibleFrame: CGRect,
        edgeMargin: CGFloat,
        platforms: [PetWindowPlatform],
        preferredWindowNumber: UInt32? = nil,
        gravity: CGFloat,
        dt: TimeInterval
    ) -> PetThrowStepOutcome {
        let clampedDt = CGFloat(max(0.001, min(0.08, dt)))
        let minX = visibleFrame.minX + edgeMargin
        let maxX = max(minX, visibleFrame.maxX - petFrame.width - edgeMargin)
        let floorY = visibleFrame.minY + edgeMargin
        // 顶部安全天花板保留 2pt 贴菜单栏下沿，严禁减去 24pt edgeMargin 导致低于贴顶窗口的 sitOriginY（-4pt）而无法落座
        let maxY = max(floorY, visibleFrame.maxY - petFrame.height - 2.0)

        var vx = velocity.dx * pow(0.985, clampedDt * 30.0)
        var vy = velocity.dy - gravity * clampedDt

        var nextX = petFrame.minX + vx * clampedDt
        var nextY = petFrame.minY + vy * clampedDt

        // 屏幕左右边界温和弹性反射，防止飞出屏幕
        if nextX < minX {
            nextX = minX
            vx = abs(vx) * 0.38
        } else if nextX > maxX {
            nextX = maxX
            vx = -abs(vx) * 0.38
        }

        // 屏幕顶部防越界
        if nextY > maxY {
            nextY = maxY
            if vy > 0 { vy = 0 }
        }

        // 单向平台判定：仅在下落相位（vy <= 0）且脚底自上而下穿过窗口顶边时接住落座
        if vy <= 0.0 && !platforms.isEmpty {
            let prevY = petFrame.minY
            let nextMidX = nextX + petFrame.width * 0.5
            let orderedPlatforms: [PetWindowPlatform]
            if let preferred = preferredWindowNumber {
                orderedPlatforms = platforms.sorted { lhs, rhs in
                    if lhs.windowNumber == preferred { return true }
                    if rhs.windowNumber == preferred { return false }
                    return lhs.sitOriginY > rhs.sitOriginY
                }
            } else {
                orderedPlatforms = platforms
            }

            for platform in orderedPlatforms {
                guard platform.containsHorizontalFootprint(midX: nextMidX) else { continue }
                let topY = platform.sitOriginY
                if prevY >= topY - 12.0 && nextY <= topY + 10.0 {
                    let landedX = platform.clampedSitOriginX(nearMidX: nextMidX, petWidth: petFrame.width)
                    return .landedOnWindow(
                        platform: platform,
                        origin: CGPoint(x: landedX, y: topY),
                        impactSpeedY: abs(vy)
                    )
                }
            }
        }

        if nextY <= floorY {
            return .landedOnFloor(
                origin: CGPoint(x: nextX, y: floorY),
                impactSpeedY: abs(vy)
            )
        }

        return .airborne(origin: CGPoint(x: nextX, y: nextY), velocity: CGVector(dx: vx, dy: vy))
    }
}

/// 坐窗“小跑至窗下 → 蹲蓄前摇 → 抛物线跃上 → 命中窗沿落座”规划器
public struct WindowJumpPlan: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case approachingTakeoff
        case waitingAnticipation
        case flyingToWindow
    }

    public let platform: PetWindowPlatform
    public let takeoffOriginX: CGFloat
    public let landingOriginX: CGFloat
    public var phase: Phase

    public init(
        platform: PetWindowPlatform,
        takeoffOriginX: CGFloat,
        landingOriginX: CGFloat,
        phase: Phase = .approachingTakeoff
    ) {
        self.platform = platform
        self.takeoffOriginX = takeoffOriginX
        self.landingOriginX = landingOriginX
        self.phase = phase
    }

    /// 为指定起点与目标窗沿构造跳窗计划（起跳点落在目标落座点附近，保持自然斜向弧线）
    public static func make(
        petFrame: CGRect,
        platform: PetWindowPlatform,
        visibleFrame: CGRect,
        edgeMargin: CGFloat
    ) -> WindowJumpPlan {
        let minX = visibleFrame.minX + edgeMargin
        let maxX = max(minX, visibleFrame.maxX - petFrame.width - edgeMargin)
        let desiredLandX = platform.clampedSitOriginX(nearMidX: platform.visibleMidX, petWidth: petFrame.width)
        let clampedLandX = max(minX, min(maxX, desiredLandX))

        // 从当前位置一侧稍微偏离目标落座点约 65pt 起跳，使抛物线更自然立体
        let approachSide: CGFloat = (petFrame.minX <= clampedLandX) ? -1.0 : 1.0
        let rawTakeoffX = clampedLandX + approachSide * 68.0
        let clampedTakeoffX = max(minX, min(maxX, rawTakeoffX))
        return WindowJumpPlan(
            platform: platform,
            takeoffOriginX: clampedTakeoffX,
            landingOriginX: clampedLandX,
            phase: .approachingTakeoff
        )
    }

    /// 计算从起跳原点跃上目标窗沿的抛物线初速（确保顶点高出窗沿约 44pt 且不冲出屏幕顶边）
    public func computeLaunchVelocity(
        from currentOrigin: CGPoint,
        petHeight: CGFloat,
        visibleFrame: CGRect,
        edgeMargin: CGFloat,
        gravity: CGFloat
    ) -> CGVector {
        let maxSafeTopY = max(currentOrigin.y + 40.0, visibleFrame.maxY - petHeight - 2.0)
        let targetY = min(platform.sitOriginY, maxSafeTopY)
        let desiredApexY = min(maxSafeTopY, max(currentOrigin.y, targetY) + 46.0)
        let rise = max(48.0, desiredApexY - currentOrigin.y)
        // 补偿 30Hz 半隐式欧拉离散积分的顶点高度亏损（约 0.5 * v0 * dt），确保高跳至贴顶窗口时能稳稳触达平台
        let vy = sqrt(2.0 * gravity * rise) + gravity * 0.035

        let tUp = vy / gravity
        let dropFromApex = max(6.0, desiredApexY - targetY)
        let tDown = sqrt(2.0 * dropFromApex / gravity)
        let totalTime = max(0.24, tUp + tDown)

        let dx = landingOriginX - currentOrigin.x
        let vx = max(-420.0, min(420.0, dx / totalTime))
        return CGVector(dx: vx, dy: vy)
    }
}

/// 轻量自主生活节奏输入上下文
public struct PetAutonomyContext: Sendable {
    public let mood: PetMood
    public let activity: PetActivity
    public let hasUnreadAlert: Bool
    public let yieldOnUnreadAlert: Bool
    public let hasActiveBubble: Bool
    public let isDragging: Bool
    public let isAirborne: Bool
    public let isToyActive: Bool
    public let isSleepy: Bool
    public let isSittingOnWindow: Bool
    public let locomotionState: PetLocomotionState
    public let wanderEnabled: Bool
    public let windowSittingEnabled: Bool
    public let feel: PetLocomotionFeelConfig
    public let petFrame: CGRect
    public let visibleFrame: CGRect
    public let edgeMargin: CGFloat
    public let availableWindows: [PetWindowPlatform]

    public init(
        mood: PetMood,
        activity: PetActivity,
        hasUnreadAlert: Bool,
        yieldOnUnreadAlert: Bool = true,
        hasActiveBubble: Bool,
        isDragging: Bool,
        isAirborne: Bool,
        isToyActive: Bool,
        isSleepy: Bool,
        isSittingOnWindow: Bool,
        locomotionState: PetLocomotionState = .idle,
        wanderEnabled: Bool,
        windowSittingEnabled: Bool,
        feel: PetLocomotionFeelConfig,
        petFrame: CGRect,
        visibleFrame: CGRect,
        edgeMargin: CGFloat,
        availableWindows: [PetWindowPlatform]
    ) {
        self.mood = mood
        self.activity = activity
        self.hasUnreadAlert = hasUnreadAlert
        self.yieldOnUnreadAlert = yieldOnUnreadAlert
        self.hasActiveBubble = hasActiveBubble
        self.isDragging = isDragging
        self.isAirborne = isAirborne
        self.isToyActive = isToyActive
        self.isSleepy = isSleepy
        self.isSittingOnWindow = isSittingOnWindow
        self.locomotionState = locomotionState
        self.wanderEnabled = wanderEnabled
        self.windowSittingEnabled = windowSittingEnabled
        self.feel = feel
        self.petFrame = petFrame
        self.visibleFrame = visibleFrame
        self.edgeMargin = edgeMargin
        self.availableWindows = availableWindows
    }
}

/// 轻量自主行为决策输出
public enum PetAutonomyDecision: Sendable, Equatable {
    case yieldToWork
    case keepCurrent
    case rest
    case stretch
    case loungeOnSofa
    case napOnSofa
    case standUpFromSofa
    case stroll(targetOriginX: CGFloat)
    case sitOnWindow(PetWindowPlatform)
    case hopDownFromWindow
}

/// 轻量效用行为决策器（Utility AI）：
/// - 空闲冷却到期后在原地伸懒腰、口袋沙发坐下/打盹/起身、散步、跳上窗沿小坐间柔和切换；
/// - 即使关闭满屏散步，依然在原地保持生动的「站 ↔ 伸懒腰 ↔ 坐沙发 ↔ 打盹 ↔ 起身」节奏；
/// - AI 工作态（thinking / coding / celebrating / apologizing）或有未读提醒时 100% 强制礼让。
public struct PetAutonomyDirector: Sendable {
    public private(set) var nextDecisionIn: TimeInterval
    public private(set) var sittingElapsed: TimeInterval = 0.0
    public private(set) var loungeElapsed: TimeInterval = 0.0

    public init(initialDelay: TimeInterval = 4.5) {
        self.nextDecisionIn = max(1.0, initialDelay)
    }

    public mutating func resetCooldown(seconds: TimeInterval) {
        nextDecisionIn = max(1.0, seconds)
    }

    public mutating func step(
        dt: TimeInterval,
        context: PetAutonomyContext,
        randomRoll: Double,
        secondaryRoll: Double = 0.5
    ) -> PetAutonomyDecision {
        let clampedDt = max(0.0, min(1.0, dt))

        // 强门禁：AI 工作态、未读提醒（可选）、玩具、拖拽、气泡或关闭自主开关时立刻礼让
        let blockedByUnread = context.yieldOnUnreadAlert && context.hasUnreadAlert
        guard context.feel.autonomyEnabled,
              context.mood == .idle,
              !blockedByUnread,
              !context.hasActiveBubble,
              !context.isDragging,
              !context.isAirborne,
              !context.isToyActive,
              !context.isSleepy,
              (context.activity == .none || context.activity == .sitting) else {
            sittingElapsed = context.isSittingOnWindow ? sittingElapsed : 0.0
            loungeElapsed = 0.0
            nextDecisionIn = max(nextDecisionIn, 3.0)
            return .yieldToWork
        }

        if context.isSittingOnWindow {
            sittingElapsed += clampedDt
        } else {
            sittingElapsed = 0.0
        }

        if context.locomotionState.isLoungeState {
            loungeElapsed += clampedDt
        } else {
            loungeElapsed = 0.0
        }

        // 正在伸懒腰或起身过渡期不抢占决策
        if context.locomotionState == .stretch || context.locomotionState == .sitExit {
            return .keepCurrent
        }

        nextDecisionIn -= clampedDt * context.feel.autonomyFrequencyScale
        guard nextDecisionIn <= 0.0 else {
            return .keepCurrent
        }

        let r = max(0.0, min(0.9999, randomRoll))
        let r2 = max(0.0, min(0.9999, secondaryRoll))

        // 1) 已在窗沿小坐：坐满 32s 后有概率起身跳回桌面换换姿势
        if context.isSittingOnWindow {
            if sittingElapsed >= 32.0 && r < 0.62 {
                sittingElapsed = 0.0
                nextDecisionIn = 8.0 + r2 * 6.0
                return .hopDownFromWindow
            }
            nextDecisionIn = 8.0 + r2 * 7.0
            return .rest
        }

        // 2) 已在口袋沙发上小坐：坐一会儿后可自然歪靠打盹或精神起身收沙发
        if context.locomotionState == .loungeSit {
            if !context.feel.pocketFurnitureEnabled || loungeElapsed >= 46.0 {
                loungeElapsed = 0.0
                nextDecisionIn = 8.0 + r2 * 6.0
                return .standUpFromSofa
            }
            if loungeElapsed >= 16.0 {
                if r < 0.48 {
                    loungeElapsed = 0.0
                    nextDecisionIn = 18.0 + r2 * 10.0
                    return .napOnSofa
                } else if r < 0.82 {
                    loungeElapsed = 0.0
                    nextDecisionIn = 8.0 + r2 * 6.0
                    return .standUpFromSofa
                }
            }
            nextDecisionIn = 7.0 + r2 * 5.0
            return .keepCurrent
        }

        // 3) 已在口袋沙发上打盹：小睡一会儿后自动睡醒起身，收起家具换回精神站姿
        if context.locomotionState == .loungeNap {
            if !context.feel.pocketFurnitureEnabled || loungeElapsed >= 40.0 || (loungeElapsed >= 18.0 && r < 0.68) {
                loungeElapsed = 0.0
                nextDecisionIn = 7.0 + r2 * 5.0
                return .standUpFromSofa
            }
            nextDecisionIn = 7.5 + r2 * 5.0
            return .keepCurrent
        }

        // 4) 在桌面地面：按效用权重在「安静站立 / 伸大懒腰 / 变出小沙发坐下 / 桌面漫步 / 跳上窗沿」间选择
        let canStroll = context.wanderEnabled && (context.visibleFrame.width - context.petFrame.width - context.edgeMargin * 2) > 60.0
        let canSitWindow = context.windowSittingEnabled && !context.availableWindows.isEmpty
        let canLounge = context.feel.pocketFurnitureEnabled

        let restWeight: Double = canStroll ? 0.14 : 0.16
        let stretchWeight: Double = canStroll ? 0.10 : 0.24
        let loungeWeight: Double = canLounge ? (canStroll ? 0.14 : 0.46) : 0.0
        let strollWeight: Double = canStroll ? 0.36 : 0.0
        let sitWeight: Double = canSitWindow ? (canStroll ? 0.26 : 0.14) : 0.0
        let total = restWeight + stretchWeight + loungeWeight + strollWeight + sitWeight

        let pick = r * total
        var cursor = restWeight
        if pick < cursor {
            nextDecisionIn = 6.0 + r2 * 5.0
            return .rest
        }

        cursor += stretchWeight
        if pick < cursor {
            nextDecisionIn = 8.5 + r2 * 5.5
            return .stretch
        }

        cursor += loungeWeight
        if pick < cursor, canLounge {
            loungeElapsed = 0.0
            nextDecisionIn = 18.0 + r2 * 10.0
            return .loungeOnSofa
        }

        cursor += strollWeight
        if pick < cursor, canStroll {
            let minX = context.visibleFrame.minX + context.edgeMargin
            let maxX = max(minX, context.visibleFrame.maxX - context.petFrame.width - context.edgeMargin)
            let span = max(1.0, maxX - minX)
            var candidateX = minX + span * CGFloat(r2)
            // 避免挑到太近的原地目标，保证迈出自然几步
            if abs(candidateX - context.petFrame.minX) < 110.0 {
                let offset: CGFloat = (context.petFrame.minX < (minX + maxX) * 0.5) ? 190.0 : -190.0
                candidateX = max(minX, min(maxX, context.petFrame.minX + offset))
            }
            nextDecisionIn = 8.5 + r2 * 6.5
            return .stroll(targetOriginX: candidateX)
        }

        if canSitWindow, let platform = context.availableWindows.first {
            nextDecisionIn = 13.0 + r2 * 9.0
            return .sitOnWindow(platform)
        }

        nextDecisionIn = 6.5
        return .rest
    }
}
