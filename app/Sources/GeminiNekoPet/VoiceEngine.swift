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

    init(config: AppConfig, audioManager: AudioManager) {
        self.config = config
        self.audioManager = audioManager
    }

    func updateConfig(_ newConfig: AppConfig) {
        self.config = newConfig
        if !newConfig.voiceEnabled || newConfig.soundMode == .muted {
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
    func playEffect(cue: SoundCue, phraseKey: VoicePhraseKey?, text: String?) {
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
                if audioManager.playCueThenVoice(cue: cue, voiceURL: voiceURL) {
                    return
                }
            }
        }

        // 没有预录语音的句子只响提示音，不退回系统机械音
        audioManager.play(cue: cue)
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
