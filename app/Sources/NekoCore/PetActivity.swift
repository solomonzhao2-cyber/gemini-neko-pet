import CoreGraphics
import Foundation

/// 本地物理互动与陪伴活动层（严格与 Hook 驱动的 PetMood 正交分离）
/// WHY-NOT: Hook 驱动的 PetMood 负责多会话 AI 工作状态聚合（apologizing > celebrating > coding > thinking > idle），
/// 不可将本地摸头/坐窗口/追玩具塞进 PetMood，否则会破坏多会话聚合语义或冲掉任务完成/报错状态。
public enum PetActivity: String, Codable, Sendable, Equatable, CaseIterable {
    case none
    case sitting
    case petting
    case chasing
    case dragged

    public var displayName: String {
        switch self {
        case .none: return "自由活动"
        case .sitting: return "窗沿坐姿"
        case .petting: return "被轻抚中"
        case .chasing: return "追逐玩具"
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
    /// 3) petting / chasing 在遇到强提醒（apologizing/celebrating）时表情礼让提醒。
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
        case .chasing:
            let urgentMood = (mood == .apologizing)
            return PetEffectivePose(
                visualActivity: urgentMood ? .none : .chasing,
                upperBodyMood: urgentMood ? mood : .idle,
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
