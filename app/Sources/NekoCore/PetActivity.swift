import CoreGraphics
import Foundation

/// 本地物理互动与陪伴活动层（严格与 Hook 驱动的 PetMood 正交分离）
/// WHY-NOT: Hook 驱动的 PetMood 负责多会话 AI 工作状态聚合（apologizing > celebrating > coding > thinking > idle），
/// 不可将本地摸头/坐窗口/吃零食/追玩具塞进 PetMood，否则会破坏多会话聚合语义或冲掉任务完成/报错状态。
public enum PetActivity: String, Codable, Sendable, Equatable, CaseIterable {
    case none
    case sitting
    case petting
    case eating
    case chasing
    case focusing
    case dragged

    public var displayName: String {
        switch self {
        case .none: return "自由活动"
        case .sitting: return "窗沿坐姿"
        case .petting: return "被轻抚中"
        case .eating: return "吃零食中"
        case .chasing: return "追逐玩具"
        case .focusing: return "专注陪跑"
        case .dragged: return "被拎起中"
        }
    }

    /// 活动是否在进入后应暂停桌面自动巡逻散步
    public var pausesWandering: Bool {
        self != .none
    }
}

/// 展示层合成姿态快照（由 PetActivityMatrix 根据 PetMood × PetActivity 确定性计算）
public struct PetEffectivePose: Sendable, Equatable {
    /// 传给 WebGL（3D VRM / Live2D）的最终 activity 参数
    public let visualActivity: PetActivity
    /// 上半身/表情应呈现的基准情绪
    public let upperBodyMood: PetMood
    /// 是否保持下半身坐姿（允许坐姿时叠加庆祝/思考/报错，不打断坐姿）
    public let preserveSittingLowerBody: Bool
    /// 是否允许自动桌面散步
    public let allowWandering: Bool

    public init(
        visualActivity: PetActivity,
        upperBodyMood: PetMood,
        preserveSittingLowerBody: Bool,
        allowWandering: Bool
    ) {
        self.visualActivity = visualActivity
        self.upperBodyMood = upperBodyMood
        self.preserveSittingLowerBody = preserveSittingLowerBody
        self.allowWandering = allowWandering
    }
}

/// PetMood × PetActivity 正交合成规则矩阵
public enum PetActivityMatrix {
    /// 按正交分层规则计算最终呈现姿态：
    /// 1) dragged 临时接管全身（拎起悬空）；
    /// 2) sitting 保持下半身坐姿，上半身完整响应 Hook 情绪（如坐在窗口上挥手庆祝）；
    /// 3) petting / eating / chasing 在遇到强提醒（apologizing/celebrating）时表情礼让提醒；
    /// 4) focusing 在待机时呈现安静陪跑态，Hook 进入工作/提醒时无缝叠加情绪。
    public static func resolve(mood: PetMood, activity: PetActivity, hasUnreadAlert: Bool = false) -> PetEffectivePose {
        switch activity {
        case .dragged:
            return PetEffectivePose(
                visualActivity: .dragged,
                upperBodyMood: mood,
                preserveSittingLowerBody: false,
                allowWandering: false
            )
        case .sitting:
            return PetEffectivePose(
                visualActivity: .sitting,
                upperBodyMood: mood,
                preserveSittingLowerBody: true,
                allowWandering: false
            )
        case .petting:
            let urgentMood = (mood == .apologizing || mood == .celebrating)
            return PetEffectivePose(
                visualActivity: urgentMood ? .none : .petting,
                upperBodyMood: mood,
                preserveSittingLowerBody: false,
                allowWandering: false
            )
        case .eating:
            let urgentMood = (mood == .apologizing)
            return PetEffectivePose(
                visualActivity: urgentMood ? .none : .eating,
                upperBodyMood: urgentMood ? mood : .celebrating,
                preserveSittingLowerBody: false,
                allowWandering: false
            )
        case .chasing:
            let urgentMood = (mood == .apologizing)
            return PetEffectivePose(
                visualActivity: urgentMood ? .none : .chasing,
                upperBodyMood: urgentMood ? mood : .idle,
                preserveSittingLowerBody: false,
                allowWandering: false
            )
        case .focusing:
            return PetEffectivePose(
                visualActivity: .focusing,
                upperBodyMood: mood,
                preserveSittingLowerBody: false,
                allowWandering: false
            )
        case .none:
            return PetEffectivePose(
                visualActivity: .none,
                upperBodyMood: mood,
                preserveSittingLowerBody: false,
                allowWandering: mood == .idle && !hasUnreadAlert
            )
        }
    }
}

/// 多屏 CG（左上原点）↔ NS（左下原点）坐标换算纯函数集合（便于无头单测）
public enum ScreenCoordinateConverter {
    /// 将 CoreGraphics 窗口矩形（以主屏左上角为原点、Y 向下）转换为 AppKit 屏幕坐标（以主屏左下角为原点、Y 向上）
    public static func cgRectToNSRect(_ cgRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        let nsY = primaryScreenHeight - cgRect.origin.y - cgRect.size.height
        return CGRect(x: cgRect.origin.x, y: nsY, width: cgRect.size.width, height: cgRect.size.height)
    }

    /// 精确识别铺满整屏（覆盖菜单栏）的全屏 / 无边框全屏窗口，避免误杀贴顶最大化的普通 IDE / 浏览器窗口
    public static func isFullscreenCoveringWindow(
        _ windowNSFrame: CGRect,
        onScreenFrame screenFrame: CGRect
    ) -> Bool {
        guard screenFrame.intersects(windowNSFrame) else { return false }
        let coversWidth = windowNSFrame.width >= screenFrame.width - 2.0
        let coversHeight = windowNSFrame.height >= screenFrame.height - 2.0
        let coversTop = windowNSFrame.maxY >= screenFrame.maxY - 2.0
        return coversWidth && coversHeight && coversTop
    }

    /// 计算窗口坐姿目标脚底 origin.y：
    /// - 普通窗口上方有空间时坐在窗沿外侧（`windowNSFrame.maxY - sitEmbedOffset`）；
    /// - 贴顶最大化窗口上方空间不足时自动下压至标题栏/顶部可见区安全内沿，防止猫娘头部被屏幕顶边裁切。
    public static func sittingOriginY(
        for windowNSFrame: CGRect,
        petHeight: CGFloat,
        visibleFrame: CGRect,
        sitEmbedOffset: CGFloat = 14.0
    ) -> CGFloat {
        let idealY = windowNSFrame.maxY - sitEmbedOffset
        let maxSafeY = visibleFrame.maxY - petHeight - 4.0
        if idealY <= maxSafeY {
            return idealY
        }
        return max(windowNSFrame.minY, maxSafeY)
    }

    /// 窗口顶边上方是否留有足够净空让桌宠真正坐上去。
    /// 扣除臀部以下垂出窗框的 sitEmbedOffset 后，只需保证上半身不被菜单栏裁切即可。
    public static func hasSitHeadroom(
        above windowNSFrame: CGRect,
        petHeight: CGFloat,
        visibleFrame: CGRect,
        sitEmbedOffset: CGFloat
    ) -> Bool {
        let neededAboveEdge = max(petHeight * 0.45, petHeight - sitEmbedOffset + 8.0)
        return visibleFrame.maxY - windowNSFrame.maxY >= neededAboveEdge
    }

    /// 计算桌宠松手时是否靠近某个窗口顶边，若命中返回吸附后的脚底 origin.y
    public static func snapTopEdgeOriginY(
        petFrame: CGRect,
        windowNSFrame: CGRect,
        visibleFrame: CGRect? = nil,
        verticalTolerance: CGFloat = 32.0,
        sitEmbedOffset: CGFloat = 14.0
    ) -> CGFloat? {
        // 脚底中点须落在窗口宽范围内
        let petCenterX = petFrame.midX
        guard petCenterX >= windowNSFrame.minX + 16.0 && petCenterX <= windowNSFrame.maxX - 16.0 else {
            return nil
        }
        let targetOriginY: CGFloat
        if let visibleFrame {
            targetOriginY = sittingOriginY(
                for: windowNSFrame,
                petHeight: petFrame.height,
                visibleFrame: visibleFrame,
                sitEmbedOffset: sitEmbedOffset
            )
        } else {
            targetOriginY = windowNSFrame.maxY - sitEmbedOffset
        }
        let diff = abs(petFrame.minY - targetOriginY)
        guard diff <= verticalTolerance else {
            return nil
        }
        return targetOriginY
    }
}

/// 桌面玩具追逐（星光逗猫棒 / 弹跳毛线球）单步 2D 奔跑与高处飞扑物理结果
public struct PetChaseStepResult: Sendable, Equatable {
    public let origin: CGPoint
    public let velocityY: CGFloat
    public let jumpCooldownRemaining: TimeInterval
    public let isAirborne: Bool
    public let isWalking: Bool
    public let facingLeft: Bool?
    /// 落地瞬间的归一化冲击强度（0 表示未落地或轻落，>0 可联动 3D 落地缓震）
    public let landingImpactIntensity: CGFloat

    public init(
        origin: CGPoint,
        velocityY: CGFloat,
        jumpCooldownRemaining: TimeInterval,
        isAirborne: Bool,
        isWalking: Bool,
        facingLeft: Bool?,
        landingImpactIntensity: CGFloat
    ) {
        self.origin = origin
        self.velocityY = velocityY
        self.jumpCooldownRemaining = jumpCooldownRemaining
        self.isAirborne = isAirborne
        self.isWalking = isWalking
        self.facingLeft = facingLeft
        self.landingImpactIntensity = landingImpactIntensity
    }
}

/// 追逐玩具 2D 奔跑 + 高处自适应飞扑物理纯函数（地面奔跑、高处目标按高度自动算初速跃扑、顶底安全夹逼）
public enum PetChasePhysics {
    public static let groundSpeed: CGFloat = 240.0
    public static let airControlSpeed: CGFloat = 270.0
    public static let gravity: CGFloat = 1550.0
    public static let catchPointHeightRatio: CGFloat = 0.42
    public static let maxJumpVelocityY: CGFloat = 1550.0
    public static let landingJumpCooldown: TimeInterval = 0.24

    public static func step(
        petFrame: CGRect,
        target: CGPoint,
        visibleFrame: CGRect,
        edgeMargin: CGFloat,
        velocityY: CGFloat,
        jumpCooldownRemaining: TimeInterval,
        dt: TimeInterval
    ) -> PetChaseStepResult {
        let clampedDt = CGFloat(max(0.001, min(0.08, dt)))
        let minX = visibleFrame.minX + edgeMargin
        let maxX = max(minX, visibleFrame.maxX - petFrame.width - edgeMargin)
        let floorY = visibleFrame.minY + edgeMargin
        let maxY = max(floorY, visibleFrame.maxY - petFrame.height - edgeMargin)

        let dx = target.x - petFrame.midX
        let catchY = petFrame.minY + petFrame.height * catchPointHeightRatio
        let dy = target.y - catchY

        var vy = velocityY
        var cooldown = max(0.0, jumpCooldownRemaining - Double(clampedDt))
        let onGround = (petFrame.minY <= floorY + 2.0) && vy <= 0.0

        // 目标位于猫娘上方且水平进入起跳区间时，按高度差自适应计算抛物线飞扑初速
        if onGround && cooldown <= 0.0 && dy > 36.0 && abs(dx) <= 260.0 && maxY > floorY + 8.0 {
            let desiredRise = max(48.0, min(maxY - floorY, dy + 28.0))
            vy = min(maxJumpVelocityY, sqrt(2.0 * gravity * desiredRise))
            cooldown = landingJumpCooldown
        }

        var nextY = petFrame.minY
        var isAirborne = false
        var landingImpact: CGFloat = 0.0

        if vy != 0.0 || petFrame.minY > floorY + 0.5 {
            vy -= gravity * clampedDt
            nextY = petFrame.minY + vy * clampedDt
            if nextY >= maxY {
                nextY = maxY
                if vy > 0.0 {
                    vy = 0.0
                }
                isAirborne = (maxY > floorY + 0.5)
            } else if nextY <= floorY {
                nextY = floorY
                if abs(vy) > 260.0 {
                    landingImpact = min(1.0, max(0.25, abs(vy) / 1150.0))
                }
                vy = 0.0
                isAirborne = false
                cooldown = max(cooldown, landingJumpCooldown)
            } else {
                isAirborne = true
            }
        } else {
            nextY = floorY
            vy = 0.0
            isAirborne = false
        }

        var nextX = petFrame.minX
        var facingLeft: Bool? = nil
        let horizontalActive = abs(dx) > 14.0
        if horizontalActive {
            let dir: CGFloat = dx >= 0 ? 1.0 : -1.0
            let speed = isAirborne ? airControlSpeed : groundSpeed
            let stepX = dir * min(abs(dx), speed * clampedDt)
            nextX = max(minX, min(maxX, petFrame.minX + stepX))
            facingLeft = (dir < 0)
        }

        return PetChaseStepResult(
            origin: CGPoint(x: nextX, y: nextY),
            velocityY: vy,
            jumpCooldownRemaining: cooldown,
            isAirborne: isAirborne,
            isWalking: !isAirborne && horizontalActive,
            facingLeft: facingLeft,
            landingImpactIntensity: landingImpact
        )
    }
}
