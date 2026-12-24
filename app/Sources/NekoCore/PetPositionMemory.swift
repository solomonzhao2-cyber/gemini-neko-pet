import CoreGraphics
import Foundation

/// 持久化到 UserDefaults 的桌宠位置记忆（不写入 AppConfig，避免拖放频刷 config.json）
public struct SavedPetPosition: Codable, Sendable, Equatable {
    /// 目标显示器稳定硬件 UUID（CGDisplayCreateUUIDFromDisplayID）
    public let displayUUID: String
    /// 相对目标屏可移动水平区间的归一化位置（0.0 = 左边距，1.0 = 右边距）
    public let normalizedX: Double
    /// 相对目标屏可移动垂直区间的归一化位置（0.0 = 底边距，1.0 = 顶边距）
    public let normalizedY: Double
    public let savedAt: Date

    public init(
        displayUUID: String,
        normalizedX: Double,
        normalizedY: Double,
        savedAt: Date = Date()
    ) {
        self.displayUUID = displayUUID
        self.normalizedX = max(0.0, min(1.0, normalizedX))
        self.normalizedY = max(0.0, min(1.0, normalizedY))
        self.savedAt = savedAt
    }
}

/// 位置记忆、多屏归一化映射与缩放联动纯函数集合（无 AppKit 依赖，便于无头单测）
public enum PetPositionGeometry {
    /// 自由缩放允许范围（70% ~ 135%）
    public static let minScale: Double = 0.70
    public static let maxScale: Double = 1.35
    /// 窗口透明度允许范围（35% ~ 100%）
    public static let minOpacity: Double = 0.35
    public static let maxOpacity: Double = 1.00

    public static func clampScale(_ raw: Double) -> Double {
        guard raw.isFinite else { return 1.0 }
        return max(minScale, min(maxScale, raw))
    }

    public static func clampOpacity(_ raw: Double) -> Double {
        guard raw.isFinite else { return 1.0 }
        return max(minOpacity, min(maxOpacity, raw))
    }

    /// 窗沿坐姿脚底嵌入偏移随缩放比例等比联动
    public static func sitEmbedOffset(forScale scale: Double) -> CGFloat {
        16.0 * CGFloat(clampScale(scale))
    }

    /// 气泡与桌宠头顶/底部的贴合重叠距离随缩放比例等比联动
    public static func bubbleVerticalOverlap(forScale scale: Double, invertedBelow: Bool) -> CGFloat {
        let base: CGFloat = invertedBelow ? 16.0 : 12.0
        return base * CGFloat(clampScale(scale))
    }

    /// 将当前桌宠窗口坐标编码为相对目标屏幕可见区的归一化记忆
    public static func encodePosition(
        petFrame: CGRect,
        visibleFrame: CGRect,
        displayUUID: String,
        edgeMargin: CGFloat,
        now: Date = Date()
    ) -> SavedPetPosition {
        let minX = visibleFrame.minX + edgeMargin
        let maxX = max(minX, visibleFrame.maxX - petFrame.width - edgeMargin)
        let minY = visibleFrame.minY + edgeMargin
        let maxY = max(minY, visibleFrame.maxY - petFrame.height - edgeMargin)

        let spanX = maxX - minX
        let spanY = maxY - minY
        let nx = spanX > 1.0 ? Double((petFrame.origin.x - minX) / spanX) : 1.0
        let ny = spanY > 1.0 ? Double((petFrame.origin.y - minY) / spanY) : 0.0

        return SavedPetPosition(
            displayUUID: displayUUID,
            normalizedX: nx,
            normalizedY: ny,
            savedAt: now
        )
    }

    /// 将记忆的归一化坐标还原到目标屏幕安全可见区内（自动防缩放/换分辨率后出界）
    public static func resolveOrigin(
        saved: SavedPetPosition,
        visibleFrame: CGRect,
        petSize: CGSize,
        edgeMargin: CGFloat
    ) -> CGPoint {
        let minX = visibleFrame.minX + edgeMargin
        let maxX = max(minX, visibleFrame.maxX - petSize.width - edgeMargin)
        let minY = visibleFrame.minY + edgeMargin
        let maxY = max(minY, visibleFrame.maxY - petSize.height - edgeMargin)

        let x = minX + (maxX - minX) * CGFloat(max(0.0, min(1.0, saved.normalizedX)))
        let y = minY + (maxY - minY) * CGFloat(max(0.0, min(1.0, saved.normalizedY)))
        return CGPoint(x: x.rounded(), y: y.rounded())
    }

    /// 计算屏幕右下角安全停靠原点
    public static func bottomRightOrigin(
        visibleFrame: CGRect,
        petSize: CGSize,
        edgeMargin: CGFloat
    ) -> CGPoint {
        let minX = visibleFrame.minX + edgeMargin
        let maxX = max(minX, visibleFrame.maxX - petSize.width - edgeMargin)
        let minY = visibleFrame.minY + edgeMargin
        return CGPoint(x: maxX.rounded(), y: minY.rounded())
    }
}
