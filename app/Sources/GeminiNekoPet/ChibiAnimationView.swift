import AppKit
import AVFoundation
import SwiftUI

/// 播放一段带透明的小视频（支持循环播放与单次过场播放）。换动作时旧画面留到新画面能显示为止，中间不闪空
struct ChibiAnimationView: NSViewRepresentable {
    let url: URL
    /// 视频还没解出第一帧时先垫着的图，免得从静态图切过来闪一下空白
    let still: NSImage?
    /// true = 无缝循环播放；false = 单次过场播放，播完停在尾帧等待无缝衔接下一段
    var loops: Bool = true
    /// 单次过场重播令牌（变化时即使 URL 相同也从头重新播放）
    var playToken: UInt64 = 0

    func makeNSView(context: Context) -> ChibiPlayerView {
        let view = ChibiPlayerView()
        view.showStill(still)
        view.play(url, loops: loops, playToken: playToken)
        return view
    }

    func updateNSView(_ view: ChibiPlayerView, context: Context) {
        view.play(url, loops: loops, playToken: playToken)
    }

    static func dismantleNSView(_ view: ChibiPlayerView, coordinator: ()) {
        view.stop()
    }
}

@MainActor
final class ChibiPlayerView: NSView {
    @MainActor
    private final class Clip {
        let url: URL
        let loops: Bool
        let playToken: UInt64
        let player = AVQueuePlayer()
        let layer: AVPlayerLayer
        private let looper: AVPlayerLooper?
        var readyObservation: NSKeyValueObservation?

        init(url: URL, loops: Bool, playToken: UInt64) {
            self.url = url
            self.loops = loops
            self.playToken = playToken
            let item = AVPlayerItem(url: url)
            if loops {
                looper = AVPlayerLooper(player: player, templateItem: item)
            } else {
                looper = nil
                player.insert(item, after: nil)
                // 单次过场播完稳停尾帧（已与后续慢吃首帧对齐），绝不闪黑或回跳第 0 帧
                player.actionAtItemEnd = .pause
            }
            player.isMuted = true
            // 默认会让屏幕一直不熄灭
            player.preventsDisplaySleepDuringVideoPlayback = false
            layer = AVPlayerLayer(player: player)
            layer.videoGravity = .resizeAspect
            // 不指定带透明的格式，背景会变成黑色
            layer.pixelBufferAttributes = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        }

        func matches(url: URL, loops: Bool, playToken: UInt64) -> Bool {
            guard self.url == url, self.loops == loops else { return false }
            return loops ? true : (self.playToken == playToken)
        }

        func tearDown() {
            readyObservation?.invalidate()
            looper?.disableLooping()
            player.pause()
            player.removeAllItems()
            layer.removeFromSuperlayer()
        }
    }

    private var shown: Clip?
    private var incoming: Clip?
    private var occlusionObserver: NSObjectProtocol?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    func play(_ url: URL, loops: Bool = true, playToken: UInt64 = 0) {
        if let incoming {
            if incoming.matches(url: url, loops: loops, playToken: playToken) { return }
            incoming.tearDown()
            self.incoming = nil
        }
        guard shown?.matches(url: url, loops: loops, playToken: playToken) != true else { return }
        let clip = Clip(url: url, loops: loops, playToken: playToken)
        incoming = clip
        clip.layer.frame = bounds
        clip.layer.opacity = 0
        layer?.addSublayer(clip.layer)
        clip.readyObservation = clip.layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self, weak clip] layer, _ in
            guard layer.isReadyForDisplay else { return }
            Task { @MainActor in
                guard let self, let clip, self.incoming === clip else { return }
                self.reveal(clip)
            }
        }
        syncPlayback()
    }

    func showStill(_ image: NSImage?) {
        layer?.contentsGravity = .resizeAspect
        layer?.contents = image
    }

    func stop() {
        shown?.tearDown()
        incoming?.tearDown()
        shown = nil
        incoming = nil
    }

    private func reveal(_ clip: Clip) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clip.layer.opacity = 1
        layer?.contents = nil
        shown?.tearDown()
        CATransaction.commit()
        shown = clip
        incoming = nil
    }

    /// 被全屏挡住或藏起来时暂停，不白费电
    private func syncPlayback() {
        let visible = window?.occlusionState.contains(.visible) ?? false
        for clip in [shown, incoming].compactMap({ $0 }) {
            if visible { clip.player.play() } else { clip.player.pause() }
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shown?.layer.frame = bounds
        incoming?.layer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        if let window {
            occlusionObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.syncPlayback() }
            }
        }
        syncPlayback()
    }
}
