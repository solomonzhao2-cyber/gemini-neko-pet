import Foundation

/// 渲染模式选项（老配置里的 "evolution"、"auto" 自动兼容迁移到当前模式）
public enum RenderMode: String, Codable, Sendable, Equatable, CaseIterable {
    /// 3D VRM 引擎（Three.js + @pixiv/three-vrm + VRMA 动捕，支持三阶成长与三档节能）
    case vrm
    /// 动画版：每个角色一套 Q 版循环小动画
    case sprite
    /// 简洁模式：平时静止的 Q 版图，只管提醒，最省电
    case lite

    public var displayName: String {
        switch self {
        case .vrm: return "形象模式：3D VRM 模型（Three.js）"
        case .sprite: return "形象模式：动画版（Q 版动画 · 省电）"
        case .lite: return "形象模式：简洁模式（只管提醒 · 最省电）"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if raw == "evolution" {
            // 向后兼容历史配置：已废弃的 2D 网格微动自动平滑迁移至动画版
            self = .sprite
            return
        }
        if raw == "auto" {
            // Live2D 已取消，用过它的人自动切到 3D
            self = .vrm
            return
        }
        guard let parsed = RenderMode(rawValue: raw) else {
            self = .sprite
            return
        }
        self = parsed
    }
}
