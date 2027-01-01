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
    /// 追玩具、空闲散步或思考踱步序列帧的名字；非 nil 时优先显示对应序列帧
    var chaseFrame: String?
    /// 一次性过场小视频名（如大肥鱼接新碗 / 光速扒光续碗 / 吃撑 / 打盹惊醒）；非 nil 时单次播放并在尾帧衔接
    var oneShotClipName: String? = nil
    /// 当前视频是否循环播放（大肥鱼 4 口吃光收碗及全部过场小视频均为 false，彻底杜绝无限续杯）
    var clipLoops: Bool = true
    /// 重播令牌：连续触发同一单次动画时递增，驱动视频从第 0 帧重新起播
    var clipPlayToken: UInt64 = 0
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
        case .stretch: pose = .stretch
        case .peek: pose = .peek
        case .hum: pose = .hum
        }
        offsetY = CGFloat(frame.offsetY)
        scaleX = CGFloat(frame.scaleX)
        scaleY = CGFloat(frame.scaleY)
        anchorAtTop = frame.pose == .dragged
        isSleepy = frame.pose == .sleepy
    }
}
