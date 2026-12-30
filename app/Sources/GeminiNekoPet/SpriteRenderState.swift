import CoreGraphics
import Foundation
import NekoAssets
import NekoCore

/// 单次瞬时精灵渲染输出（纯数值，供 SwiftUI 视图零逻辑直出）
struct SpriteRenderState: Sendable, Equatable {
    var pose: PetSpritePose = .idle
    var offsetX: CGFloat = 0
    var offsetY: CGFloat = 0
    var scaleX: CGFloat = 1.0
    var scaleY: CGFloat = 1.0
    var rotationDeg: Double = 0.0
    /// 水平朝向因子（+1.0 朝右，-1.0 朝左）
    var facingScaleX: CGFloat = 1.0
    /// 锚点模式：普通站立以脚底为中心，被拎起悬空时切到头顶
    var anchorAtTop: Bool = false
    /// 当前是否正在打盹（控制 Zzz 粒子）
    var isSleepy: Bool = false
    /// 追玩具专用图的名字；有这张图时优先显示它
    var chaseFrame: String?
}

extension SpriteRenderState {
    init(lite frame: LitePetDirector.Frame) {
        self.init()
        switch frame.pose {
        case .idle: pose = .idle
        case .blink: pose = .blink
        case .working: pose = .coding1
        case .thinking: pose = .thinking
        case .celebrating: pose = .celebrating
        case .apologizing: pose = .apologizing
        case .waiting: pose = .waiting
        case .headpat: pose = .headpat
        case .sleepy: pose = .sleepy
        case .dragged: pose = .dragged
        case .special: pose = .special
        case .special2: pose = .special2
        case .special3: pose = .special3
        }
        offsetY = CGFloat(frame.offsetY)
        scaleX = CGFloat(frame.scaleX)
        scaleY = CGFloat(frame.scaleY)
        anchorAtTop = frame.pose == .dragged
        isSleepy = frame.pose == .sleepy
    }
}
