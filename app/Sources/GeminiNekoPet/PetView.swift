import AppKit
import NekoAssets
import NekoCore
import Observation
import SwiftUI

/// UI 只读观测模型（核心状态修改统一归口到 PetStateStore / PetWindowController）
@MainActor
@Observable
final class PetViewModel {
    var snapshot: PetSnapshot
    var soundMode: SoundMode
    var renderMode: RenderMode
    /// 动画版播 Q 版动画（此时 renderMode 是 .lite）
    var animatesChibi: Bool = false
    var displayMode: PetDisplayMode = .cozyRoom
    var roomWindowSizePreset: RoomWindowSizePreset = .standard
    var roomReadingDodgeEnabled: Bool = false
    var interactionLocked: Bool = false
    var isRoomHudVisible: Bool = false
    var roomSnapshot: RoomSnapshot?
    /// 小房间「看脸」近景开关（不落盘，换机位 / 换模型 / 离开房间自动复位）
    var isRoomCloseUp: Bool = false
    /// 最新未读提醒到达时间戳：未读红点仅在前 8 秒做脉动动画，随后静态常亮（彻底消灭 30fps 主线程空转）
    var lastAlertPulseAt: Date?
    /// WHY-NOT: 纯 CLT（MacOSX27.2 SDK）未附带 SwiftUIMacros 插件，SwiftUI 视图严禁使用 @State 宏；
    /// 所有动效时间戳与状态统一放在 @Observable ViewModel（由 CLT 原生 ObservationMacros 支持）驱动。
    var lastHeadpatDate: Date?
    var lastPokeRegion: String = "head"
    var facingLeft: Bool = false
    var isWalking: Bool = false
    /// 当 WebGL 引擎（3D VRM / 2D 微动 / 外部 Live2D）激活时隐藏原生 2D 精灵，仅叠加不可静音未读角标、摸头爱心与状态胶囊
    var isLive2DActive: Bool = false
    /// 仅当 3D VRM 确实缺失或多次重试彻底失败时才允许回退 2D 精灵，加载等待期绝不闪现 2D 纸片造成“模型乱切”错觉
    var isVRMFailedFallback: Bool = false
    var spritePack: StageSpritePack
    /// 2D 模式里正坐着的月亮或秋千
    var activeSeat: PetAerialSeatKind = .none
    /// 正抱着毛线球
    var isHuggingToy: Bool = false
    /// 追玩具的专用图，只在玩的时候放进内存；空的表示这个角色还没有
    var chaseFrames: [String: NSImage] = [:]
    /// 动画版空闲散步与思考低头慢踱的按需预解码序列帧，与玩具缓存隔离，走完/打断立刻释放
    var strollFrames: [String: NSImage] = [:]
    /// 气泡是否贴屏顶下翻到桌宠下方（由 repositionBubbleRelativeToPet 按变化写入，控制顶/底对齐避免断层）
    var isBubbleFlippedBelow: Bool = false
    var renderState: SpriteRenderState = SpriteRenderState()
    var fxClock: Double = 0.0

    init(
        snapshot: PetSnapshot,
        soundMode: SoundMode,
        renderMode: RenderMode = .sprite,
        spritePack: StageSpritePack
    ) {
        self.snapshot = snapshot
        self.soundMode = soundMode
        self.renderMode = renderMode
        self.spritePack = spritePack
    }

    var currentSprite: NSImage? {
        if let name = renderState.chaseFrame, let image = chaseFrames[name] ?? strollFrames[name] { return image }
        return spritePack.image(for: renderState.pose)
    }

    var isCozyRoomActive: Bool {
        displayMode == .cozyRoom && renderMode == .vrm && !isVRMFailedFallback
    }

    /// 未读角标相对窗口中心的位置（y 向下为正），画角标和判断点没点中共用
    func unreadBadgeOffset(width w: CGFloat, height h: CGFloat) -> CGPoint {
        isCozyRoomActive
            ? NekoTheme.roomBadgeOffset(width: w, height: h)
            : NekoTheme.unreadBadgeOffset(renderMode: isVRMFailedFallback ? .lite : renderMode, width: w, height: h)
    }

    func isOnUnreadBadge(nx: Double, nyTopDown: Double, size: CGSize) -> Bool {
        guard snapshot.hasUnreadAlert else { return false }
        let center = unreadBadgeOffset(width: size.width, height: size.height)
        let dx = (nx - 0.5) * size.width - center.x
        let dy = (nyTopDown - 0.5) * size.height - center.y
        return abs(dx) <= 27.0 && abs(dy) <= 18.0
    }

    var currentHitMask: AlphaHitMask? {
        spritePack.mask(for: renderState.pose)
    }
}

/// 猫娘桌宠原生 2D 精灵与叠加层渲染视图：
/// - 原生 2D 精灵模式：零 WebView、零 TimelineView 空转，由 PetWindowController 的三档节能动画器驱动多帧精灵 + 弹簧物理 + 原生粒子
/// - WebGL 模式激活时：自动隐藏原生精灵，仅作轻量叠加层展示摸头爱心、状态胶囊与不可静音未读角标
struct PetRendererView: View {
    let viewModel: PetViewModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var mood: PetMood { viewModel.snapshot.mood }
    private var rs: SpriteRenderState { viewModel.renderState }

    private var accentColor: Color {
        switch mood {
        case .idle:
            return Color(red: 0.48, green: 0.56, blue: 1.0)
        case .thinking:
            return Color(red: 0.35, green: 0.74, blue: 1.0)
        case .coding:
            return Color(red: 0.25, green: 0.86, blue: 0.82)
        case .celebrating:
            return Color(red: 1.0, green: 0.74, blue: 0.28)
        case .apologizing:
            return Color(red: 0.98, green: 0.34, blue: 0.45)
        }
    }

    /// 仅当 WebGL 激活且存在 8 秒内的新未读脉冲或摸头/专属粒子时，才需 SwiftUI 局部驱动动画；
    /// 超过 8 秒的未读红点自动转为静态常亮，杜绝长时间 30fps 主线程空转。
    private var needsWebOverlayTimeline: Bool {
        guard viewModel.isLive2DActive, !reduceMotion else { return false }
        let now = Date()
        if viewModel.snapshot.hasUnreadAlert,
           let pulseAt = viewModel.lastAlertPulseAt,
           now.timeIntervalSince(pulseAt) <= 8.0 {
            return true
        }
        if let last = viewModel.lastHeadpatDate, now.timeIntervalSince(last) <= 1.25 {
            return true
        }
        return false
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            if needsWebOverlayTimeline {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    overlayContent(at: context.date, width: w, height: h)
                }
            } else {
                // WHY-NOT: 原生 2D 精灵由 PetWindowController 统一做三档节能步进（活跃 30fps / 平稳 10fps），
                // WebGL 激活且无未读脉动/摸头粒子时亦关闭 SwiftUI TimelineView，避免待机空转消耗主进程 CPU。
                overlayContent(at: Date(timeIntervalSinceReferenceDate: viewModel.fxClock), width: w, height: h)
            }
        }
    }

    private var activeChibiClip: (url: URL, loops: Bool, token: UInt64)? {
        guard rs.chaseFrame == nil, viewModel.animatesChibi, !reduceMotion else { return nil }
        if let oneShot = rs.oneShotClipName,
           let url = viewModel.spritePack.extraClip(named: oneShot) {
            return (url, false, rs.clipPlayToken)
        }
        if let clip = viewModel.spritePack.clip(for: rs.pose) {
            return (clip, rs.clipLoops, rs.clipLoops ? 0 : rs.clipPlayToken)
        }
        return nil
    }

    @ViewBuilder
    private func spriteContent(width w: CGFloat, height h: CGFloat, anchor: UnitPoint) -> some View {
        if let active = activeChibiClip {
            ChibiAnimationView(
                url: active.url,
                still: viewModel.currentSprite,
                loops: active.loops,
                playToken: active.token
            )
                .frame(width: w * 0.90, height: h * 0.90)
                .scaleEffect(x: rs.scaleX, y: rs.scaleY, anchor: anchor)
                .offset(x: rs.offsetX, y: rs.offsetY - 2)
        } else if let sprite = viewModel.currentSprite {
            // 散步/思考踱步/追玩具源图均朝右，向左移动时水平镜像
            let effectiveScaleX = rs.scaleX * rs.facingScaleX
            let suppressShadowForChibiMove = viewModel.animatesChibi && rs.chaseFrame != nil
            Image(nsImage: sprite)
                .resizable()
                .interpolation(.high)
                .antialiased(true)
                .aspectRatio(contentMode: .fit)
                .frame(width: w * 0.90, height: h * 0.90)
                .shadow(
                    color: suppressShadowForChibiMove ? .clear : accentColor.opacity(mood == .idle ? 0.16 : 0.36),
                    radius: suppressShadowForChibiMove ? 0 : 7,
                    y: suppressShadowForChibiMove ? 0 : 2
                )
                .scaleEffect(x: effectiveScaleX, y: rs.scaleY, anchor: anchor)
                .rotationEffect(.degrees(rs.rotationDeg), anchor: anchor)
                .offset(x: rs.offsetX, y: rs.offsetY - 2)
        } else {
            FallbackBadgeView(accentColor: accentColor, mood: mood)
                .offset(y: rs.offsetY)
        }
    }

    @ViewBuilder
    private func overlayContent(at now: Date, width w: CGFloat, height h: CGFloat) -> some View {
        let t = now.timeIntervalSinceReferenceDate
        let headpatProgress = headpatElapsed(at: now)
        let anchor: UnitPoint = rs.anchorAtTop ? .top : .bottom

        ZStack {
            Color.clear

            let isWaitingForVRM = (viewModel.renderMode == .vrm && !viewModel.isLive2DActive && !viewModel.isVRMFailedFallback)
            if isWaitingForVRM {
                if viewModel.displayMode == .cozyRoom {
                    ZStack {
                        LinearGradient(
                            colors: [
                                Color(red: 0.13, green: 0.12, blue: 0.24),
                                Color(red: 0.20, green: 0.16, blue: 0.34)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        VStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(Color(red: 0.88, green: 0.80, blue: 1.0))
                            Text("正在布置 3D 星辰客厅…")
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.84))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            } else if !viewModel.isLive2DActive {
                // 柔和脚底接地阴影（悬空拎起时自然淡出；仅离地上移 offsetY < 0 时淡化缩小，椭圆前弧下移保持接地感）
                if !rs.anchorAtTop && ![.moon, .swing, .leap].contains(rs.pose) {
                    let liftFactor = rs.offsetY < 0 ? max(0.55, 1.0 - abs(rs.offsetY) / 28.0) : 1.0
                    Ellipse()
                        .fill(
                            (mood == .idle && !viewModel.snapshot.hasUnreadAlert)
                                ? Color.black.opacity(0.18 * liftFactor)
                                : accentColor.opacity((viewModel.snapshot.hasUnreadAlert ? 0.34 : 0.24) * liftFactor)
                        )
                        .frame(width: w * (rs.isSleepy ? 0.48 : 0.44) * rs.scaleX * liftFactor, height: viewModel.renderMode == .lite ? 9 : 15)
                        .blur(radius: viewModel.renderMode == .lite ? 4 : 7)
                        .offset(y: h * (viewModel.renderMode == .lite ? 0.41 : 0.425))
                }

                spriteContent(width: w, height: h, anchor: anchor)

                // 打盹态慢飘 Zzz 气泡彩蛋
                if rs.isSleepy && !reduceMotion && !viewModel.animatesChibi {
                    SleepyZzzOverlay(time: t, width: w, height: h)
                }
            }

            if let progress = headpatProgress, !reduceMotion {
                PokeParticlesOverlay(
                    progress: progress,
                    region: viewModel.lastPokeRegion,
                    height: h
                )
            }

            if let pillText = statusPillText {
                let isCozy = viewModel.isCozyRoomActive
                let isCompactCozy = isCozy && w <= 300.0
                let pillY = isCozy
                    ? (-h * 0.5 + (isCompactCozy ? 18.0 : 22.0))
                    : NekoTheme.statusPillOffsetY(
                        renderMode: viewModel.isVRMFailedFallback ? .lite : viewModel.renderMode,
                        height: h
                    )
                let pillOffsetX: CGFloat = (isCompactCozy && viewModel.snapshot.hasUnreadAlert) ? -24.0 : 0.0
                HStack(spacing: isCompactCozy ? 4.0 : 5.5) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: isCompactCozy ? 5 : 6, height: isCompactCozy ? 5 : 6)
                        .shadow(color: accentColor.opacity(0.85), radius: 3)
                    Text(pillText)
                        .font(.system(size: isCompactCozy ? 9.5 : 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.95))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .padding(.horizontal, isCompactCozy ? 8.0 : 10.5)
                .padding(.vertical, isCompactCozy ? 3.0 : 4.0)
                .frame(maxWidth: isCompactCozy ? (w - (viewModel.snapshot.hasUnreadAlert ? 96.0 : 24.0)) : nil)
                .background(
                    ZStack {
                        NekoVisualEffectView(material: .hudWindow, blendingMode: .behindWindow, forcedDark: true)
                        LinearGradient(
                            colors: [NekoTheme.overlayGlassTop, NekoTheme.overlayGlassBottom],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    .clipShape(Capsule())
                )
                .overlay(
                    Capsule()
                        .stroke(NekoTheme.overlayBorder, lineWidth: 1.0)
                )
                .shadow(color: .black.opacity(0.30), radius: 8, y: 3)
                .environment(\.colorScheme, .dark)
                .offset(x: pillOffsetX, y: pillY)
                .accessibilityLabel("桌宠当前状态：\(pillText)")
            }

            if viewModel.snapshot.hasUnreadAlert {
                let badgePos = viewModel.unreadBadgeOffset(width: w, height: h)
                let pulseActive = !reduceMotion && viewModel.isLive2DActive
                    && (viewModel.lastAlertPulseAt.map { now.timeIntervalSince($0) <= 8.0 } ?? false)
                UnreadBadgeView(
                    count: viewModel.snapshot.unreadCount,
                    agents: viewModel.snapshot.unreadAgents,
                    pulseScale: pulseActive ? (1.0 + 0.14 * sin(t * 5.2)) : 1.0
                )
                .offset(x: badgePos.x, y: badgePos.y)
                .accessibilityLabel("有 \(viewModel.snapshot.unreadCount) 条未读提醒，点一下查看")
            }

            if viewModel.isCozyRoomActive {
                // 小房间原生星辉描边（画在圆角最外沿，零 WebGL 额外开销）
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.30),
                                Color(red: 0.72, green: 0.64, blue: 1.0).opacity(0.24),
                                Color(red: 0.96, green: 0.84, blue: 0.54).opacity(0.20)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.2
                    )
                    .allowsHitTesting(false)
            }
        }
        .frame(width: w, height: h)
    }

    private var statusPillText: String? {
        if (viewModel.renderMode == .lite || viewModel.isVRMFailedFallback),
           viewModel.snapshot.previewNeedsYou || viewModel.snapshot.conversations.contains(where: { $0.phase == .needsYou }) {
            return "等你确认"
        }
        if mood != .idle {
            return mood.displayName
        }
        // 有专门画的动作时看得出在玩，牌子会挡住脚
        if viewModel.snapshot.activity == .chasing, viewModel.renderState.chaseFrame == nil {
            return "追玩具中 ✦"
        }
        return nil
    }

    private func headpatElapsed(at now: Date) -> Double? {
        guard let last = viewModel.lastHeadpatDate else { return nil }
        let elapsed = now.timeIntervalSince(last)
        let duration = 1.20
        guard elapsed >= 0, elapsed <= duration else { return nil }
        return elapsed / duration
    }
}

/// 摸头/分部位点戳粒子特效层
private struct PokeParticlesOverlay: View {
    let progress: Double
    let region: String
    let height: CGFloat

    var body: some View {
        let opacity = progress < 0.18 ? (progress / 0.18) : max(0.0, 1.0 - (progress - 0.18) / 0.82)
        let rise = CGFloat(progress * 52.0)
        let baseY = -height * 0.25
        let primarySymbol = (region == "tail") ? "⚡" : "♥"
        let secondarySymbol = (region == "face") ? "✿" : "✦"

        ZStack {
            Text(primarySymbol)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.72))
                .offset(x: -34 - CGFloat(progress * 12), y: baseY - rise)
            Text(secondarySymbol)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Color(red: 0.48, green: 0.80, blue: 1.0))
                .scaleEffect(0.85 + 0.35 * sin(progress * .pi))
                .offset(x: 2, y: baseY - 16 - rise * 1.18)
            Text("♥")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Color(red: 0.78, green: 0.50, blue: 1.0))
                .offset(x: 34 + CGFloat(progress * 10), y: baseY + 6 - rise * 0.92)
        }
        .opacity(opacity)
        .shadow(color: .white.opacity(0.65), radius: 3)
    }
}

/// 打盹彩蛋：三枚柔和浮升的 Zzz 字符
private struct SleepyZzzOverlay: View {
    let time: Double
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { idx in
                let phase = (time * 0.36 + Double(idx) * 0.33).truncatingRemainder(dividingBy: 1.0)
                let alpha = sin(phase * .pi) * 0.90
                let size = CGFloat(10.0 + phase * 8.0)
                let x = width * 0.18 + CGFloat(phase * 26.0) + CGFloat(sin(phase * 4.0) * 4.0)
                let y = -height * 0.16 - CGFloat(phase * 46.0)
                Text(idx == 0 ? "z" : "Z")
                    .font(.system(size: size, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color(red: 0.78, green: 0.84, blue: 1.0))
                    .opacity(alpha)
                    .offset(x: x, y: y)
                    .shadow(color: Color(red: 0.25, green: 0.22, blue: 0.55).opacity(0.85), radius: 3)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct FallbackBadgeView: View {
    let accentColor: Color
    let mood: PetMood

    var body: some View {
        Circle()
            .fill(Color(red: 0.20, green: 0.18, blue: 0.42))
            .frame(width: 96, height: 96)
            .overlay(Circle().stroke(accentColor, lineWidth: 3))
            .overlay(Text("🐱").font(.system(size: 40)))
    }
}

/// 未读角标：单一来源用该工具的颜色，多家都有未读时平分，认不出来源时用粉红
private struct UnreadBadgeView: View {
    let count: Int
    let agents: [AgentKind]
    let pulseScale: Double

    private var fillStops: [Gradient.Stop] {
        let colors = agents.map { NekoTheme.agentColor(for: $0) }
        guard !colors.isEmpty else {
            return [
                .init(color: Color(red: 0.99, green: 0.28, blue: 0.48), location: 0),
                .init(color: Color(red: 0.84, green: 0.16, blue: 0.42), location: 1)
            ]
        }
        let share = 1.0 / Double(colors.count)
        return colors.enumerated().flatMap { index, color in
            [Gradient.Stop(color: color, location: Double(index) * share), Gradient.Stop(color: color, location: Double(index + 1) * share)]
        }
    }

    var body: some View {
        ZStack {
            Capsule()
                .stroke(
                    LinearGradient(
                        colors: [Color(red: 1.0, green: 0.42, blue: 0.70).opacity(0.65), Color(red: 1.0, green: 0.82, blue: 0.45).opacity(0.45)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 2.2
                )
                .frame(width: 50, height: 31)
                .scaleEffect(pulseScale)
                .opacity(max(0.15, 1.3 - pulseScale * 0.85))

            // 带个铃铛，一眼能看出是提醒、可以点
            HStack(spacing: 3.5) {
                Image(systemName: "bell.fill")
                    .font(.system(size: 9.5, weight: .bold))
                Text(count > 9 ? "9+" : "\(count)")
                    .font(.system(size: 11.5, weight: .heavy, design: .rounded))
            }
                .foregroundStyle(.white)
                .frame(width: 42, height: 23)
                .background(
                    Capsule()
                        .fill(
                            LinearGradient(
                                stops: fillStops,
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                )
                .overlay(Capsule().stroke(Color.white.opacity(0.92), lineWidth: 1.6))
                .shadow(color: Color(red: 0.96, green: 0.22, blue: 0.46).opacity(0.55), radius: 5, y: 1)
        }
    }
}

/// 独立气泡子 Panel 渲染视图（方案 C 融合风：高通透 macOS 原生暗色磨砂 + 1px 轻薰衣草高光微边，无尖三角贴底生长）
struct BubbleContentView: View {
    let viewModel: PetViewModel
    let onTapBubble: () -> Void
    let onBubbleAction: (BubbleActionKind) -> Void

    var body: some View {
        let flipped = viewModel.isBubbleFlippedBelow
        Group {
            if let bubble = viewModel.snapshot.bubble {
                let accent = bubble.agent.map { NekoTheme.agentColor(for: $0) } ?? NekoTheme.moodColor(for: bubble.mood)
                let cardA11y = "\(bubble.agent.map { "\($0.displayName) " } ?? "")\(bubble.project.map { "\($0) " } ?? "")\(bubble.title)：\(bubble.body)"
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        if let agent = bubble.agent {
                            Text(agent.displayName)
                                .font(.system(size: 11.5, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .background(Capsule().fill(accent))
                                .fixedSize()
                        } else {
                            Circle()
                                .fill(accent)
                                .frame(width: 7.5, height: 7.5)
                                .shadow(color: accent.opacity(0.85), radius: 3.5)
                        }
                        Text(bubble.title)
                            .font(.system(size: 12.2, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .layoutPriority(1)
                        Spacer(minLength: 4)
                        if bubble.agent == nil, let project = bubble.project {
                            HStack(spacing: 3) {
                                Image(systemName: bubble.sourceApp != nil ? "arrow.up.forward" : "sparkles")
                                    .font(.system(size: 8.5, weight: .bold))
                                Text(project)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(Color(red: 0.90, green: 0.86, blue: 1.0))
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(Color(red: 0.54, green: 0.36, blue: 0.96).opacity(0.22)))
                            .overlay(Capsule().stroke(Color(red: 0.78, green: 0.71, blue: 1.0).opacity(0.32), lineWidth: 0.8))
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                    // AI 对话的名字单独一行：同时跑几个时，最要紧的是看清是哪个
                    if bubble.agent != nil, let name = bubble.project {
                        Text(name)
                            .font(.system(size: 12.5, weight: .bold, design: .rounded))
                            .foregroundStyle(accent)
                            .brightness(0.18)
                            .lineLimit(1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }

                    Text(bubble.body)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineSpacing(1.6)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineLimit(bubble.agent != nil && bubble.project != nil ? 3 : 4)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                    HStack(spacing: 6) {
                        HStack(spacing: 4) {
                            if let sourceApp = bubble.sourceApp {
                                Image(systemName: "arrow.up.forward")
                                    .font(.system(size: 9, weight: .semibold))
                                Text("点击切回 \(IDEFocusSwitcher.displayName(for: sourceApp))")
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            } else {
                                Text("点击收起")
                                    .lineLimit(1)
                            }
                        }
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.50))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                        Spacer(minLength: 4)

                        if let action = bubble.action {
                            BubbleActionPillButton(
                                action: action,
                                isFollowUp: bubble.isFollowUpAction,
                                onTap: { onBubbleAction(action) }
                            )
                        }
                    }
                    .padding(.top, 1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .frame(width: 272, alignment: .leading)
                // WHY-NOT: 非激活 NSPanel 下用非嵌套兄弟分层：底层 .background 全卡 Button 覆盖全部边距零死区，
                // 前景文本 .allowsHitTesting(false) 穿透至底卡且 .accessibilityHidden(true) 防 VoiceOver 双重播报，
                // 独立动作按钮在前景层带对称触控垫圈零冒泡、绝不误切 IDE。
                .background {
                    ZStack {
                        NekoVisualEffectView(material: .hudWindow, blendingMode: .behindWindow, forcedDark: true)
                        LinearGradient(
                            colors: [NekoTheme.overlayGlassTop, NekoTheme.overlayGlassBottom],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Button(action: onTapBubble) {
                            Color.clear
                                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(cardA11y)
                        .accessibilityHint(bubble.sourceApp != nil ? "切回来源应用" : "收起气泡")
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [
                                    NekoTheme.overlayTopHighlight,
                                    NekoTheme.overlayBorder,
                                    accent.opacity(bubble.agent == nil ? 0.32 : 0.95)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.0
                        )
                        .allowsHitTesting(false)
                )
                .shadow(color: .black.opacity(0.34), radius: 12, y: 5)
                .padding(.horizontal, 8)
                .padding(.top, flipped ? 8 : 0)
                .padding(.bottom, flipped ? 0 : 8)
                .environment(\.colorScheme, .dark)
                .accessibilityElement(children: .contain)
            } else {
                Color.clear
            }
        }
        // WHY-NOT: NSHostingView 默认垂直居中内容；普通在上方贴底对齐、贴屏顶下翻时切顶对齐，保证 1～4 行气泡始终紧贴角色不飘空。
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: flipped ? .top : .bottom)
    }
}

/// 气泡底栏右侧独立轻互动胶囊按钮（带对称透明防误触垫圈，点击仅触发专属互动，绝不穿透触发整卡切回 IDE）
private struct BubbleActionPillButton: View {
    let action: BubbleActionKind
    let isFollowUp: Bool
    let onTap: () -> Void

    private var labelText: String {
        switch action {
        case .feedRice:
            return isFollowUp ? "🍚 再加一碗" : "🍚 加碗米饭"
        case .feedFish:
            return isFollowUp ? "🐟 再喂一根" : "🐟 喂小鱼干"
        }
    }

    private var accessibilityText: String {
        switch action {
        case .feedRice:
            return isFollowUp ? "再给大肥鱼加一碗大米饭" : "给大肥鱼加一碗大米饭"
        case .feedFish:
            return isFollowUp ? "再给双子猫娘喂一根小鱼干" : "给双子猫娘喂一根小鱼干"
        }
    }

    private var gradientColors: [Color] {
        switch action {
        case .feedRice:
            return [
                Color(red: 0.96, green: 0.64, blue: 0.24).opacity(0.36),
                Color(red: 0.92, green: 0.42, blue: 0.36).opacity(0.30)
            ]
        case .feedFish:
            return [
                Color(red: 0.62, green: 0.46, blue: 0.98).opacity(0.40),
                Color(red: 0.44, green: 0.66, blue: 0.98).opacity(0.32)
            ]
        }
    }

    private var strokeColor: Color {
        switch action {
        case .feedRice:
            return Color(red: 1.0, green: 0.84, blue: 0.56).opacity(0.58)
        case .feedFish:
            return Color(red: 0.82, green: 0.76, blue: 1.0).opacity(0.62)
        }
    }

    var body: some View {
        Button(action: onTap) {
            Text(labelText)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Color(red: 1.0, green: 0.96, blue: 0.86))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: gradientColors,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .overlay(
                    Capsule()
                        .stroke(strokeColor, lineWidth: 0.9)
                )
                .padding(.vertical, 3)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(NekoPressButtonStyle())
        .padding(.vertical, -3)
        .padding(.horizontal, -6)
        .fixedSize()
        .accessibilityLabel(accessibilityText)
    }
}
