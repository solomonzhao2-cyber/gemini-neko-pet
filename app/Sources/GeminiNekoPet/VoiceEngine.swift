import Foundation
import NekoCore

/// 预录角色语音引擎：
/// - 静音或当前声音档位不允许该提醒：不发声
/// - 关闭「角色语音」：只响提示音（摸头不响提示音）
/// - 开启「角色语音」：有预录语音的场合先响提示音再由当前角色轮着说一句（摸头直接说话）；
///   没有预录语音的句子只响提示音，不再退回系统机械音或联网合成。
@MainActor
final class VoiceEngine {
    private var config: AppConfig
    private let audioManager: AudioManager
    private var rotator = VoiceClipRotator()
    /// 命中并真正开口播放某条报信/互动预录语音时的回调（传入相对路径、音频时长与关联气泡 UUID）
    var onVoiceClipStarted: ((String, TimeInterval, UUID?) -> Void)?

    init(config: AppConfig, audioManager: AudioManager) {
        self.config = config
        self.audioManager = audioManager
        audioManager.onVoicePlaybackStarted = { [weak self] relativePath, duration, bubbleID in
            self?.onVoiceClipStarted?(relativePath, duration, bubbleID)
        }
    }

    func updateConfig(_ newConfig: AppConfig) {
        let personaChanged = newConfig.personaVoice != config.personaVoice
        self.config = newConfig
        if !newConfig.voiceEnabled || newConfig.soundMode == .muted || personaChanged {
            stopSpeaking()
        }
    }

    func stopSpeaking() {
        audioManager.stopCurrentVoice()
    }

    /// 统一返回当前嘴型张合度（0.0~1.0）：取 AVAudioPlayer 实时人声音量
    func currentMouthOpenLevel(at now: Date = Date()) -> Double {
        audioManager.currentVoiceAmplitude()
    }

    /// 统一音频与角色语音调度入口
    func playEffect(cue: SoundCue, phraseKey: VoicePhraseKey?, text: String?, targetBubbleID: UUID? = nil) {
        guard config.shouldPlaySound(for: cue) else { return }

        // 关闭角色语音：只响提示音（摸头没有内置提示音即保持安静）
        guard config.voiceEnabled else {
            audioManager.play(cue: cue)
            return
        }

        // 命中 5 种预设场合时，按当前角色顺序轮播一条预录语音
        if let phraseKey {
            let relativePath = rotator.nextRelativePath(for: config.personaVoice, phraseKey: phraseKey)
            if let voiceURL = locateVoiceClip(relativePath: relativePath) {
                if audioManager.playCueThenVoice(
                    cue: cue,
                    voiceURL: voiceURL,
                    voiceRelativePath: relativePath,
                    targetBubbleID: targetBubbleID
                ) {
                    return
                }
            }
        }

        // 没有预录语音的句子只响提示音，不退回系统机械音
        audioManager.play(cue: cue)
    }

    /// 动画版空闲招牌动作配套轻声语音：严守静音/开关，绝不抢占正事提醒语音，也不响前置叮咚音
    @discardableResult
    func playSignatureVoice(for pose: LitePose) -> Bool {
        guard config.voiceEnabled,
              config.soundMode != .muted,
              !audioManager.isSpeakingOrQueued,
              let relativePath = VoiceClipRotator.signatureRelativePath(for: config.personaVoice, pose: pose),
              let voiceURL = locateVoiceClip(relativePath: relativePath) else {
            return false
        }
        return audioManager.playVoiceFile(url: voiceURL, trimLeadMs: 0, volumeScale: 0.90) != nil
    }

    /// 用户主动触发的角色专属投喂/互动语音：不响前置叮咚音，先清掉任何排队中的旧提示音防叠音反杀，返回真实时长
    @discardableResult
    func playCharacterTreatVoice(relativePath: String) -> TimeInterval? {
        guard config.voiceEnabled,
              config.soundMode != .muted,
              let voiceURL = locateVoiceClip(relativePath: relativePath) else {
            return nil
        }
        audioManager.stopCurrentVoice()
        return audioManager.playVoiceFile(url: voiceURL, trimLeadMs: 0, volumeScale: 1.0)
    }

    private func locateVoiceClip(relativePath: String) -> URL? {
        for dir in VoiceAssetLocator.candidateVoiceDirs() {
            let fileURL = dir.appendingPathComponent(relativePath)
            if FileManager.default.fileExists(atPath: fileURL.path) {
                return fileURL
            }
        }
        return nil
    }
}
