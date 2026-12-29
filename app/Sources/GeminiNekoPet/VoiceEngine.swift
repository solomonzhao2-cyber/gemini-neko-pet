import AVFoundation
import CryptoKit
import Foundation
import NekoCore

/// 四级降级猫娘语音引擎：
/// Level 1: 本地预缓存高频语音包（tts/cache/*.mp3，零延迟、带 250ms 蓝牙静音头）
/// Level 2: 独立 .venv edge-tts 实时合成（严格 3s 超时 + 运行期内容哈希缓存）
/// Level 3: macOS 原生 AVSpeechSynthesizer 离线中文朗读
/// Level 4: 250ms 静音头必响系统提示音兜底（绝不静音失效）
@MainActor
final class VoiceEngine {
    private var config: AppConfig
    private let audioManager: AudioManager
    private let speechSynthesizer = AVSpeechSynthesizer()
    private var activeEdgeTask: Task<Void, Never>?

    private let runtimeCacheDir: URL = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GeminiNekoPet/tts_cache", isDirectory: true)
    }()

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
        activeEdgeTask?.cancel()
        activeEdgeTask = nil
        audioManager.stopCurrentVoice()
        if speechSynthesizer.isSpeaking {
            speechSynthesizer.stopSpeaking(at: .immediate)
        }
    }

    /// 统一返回当前嘴型张合度（0.0~1.0）：优先取 AVAudioPlayer 真实音量，离线 TTS 档用柔和包络
    func currentMouthOpenLevel(at now: Date = Date()) -> Double {
        let audioAmp = audioManager.currentVoiceAmplitude()
        if audioAmp > 0.01 {
            return audioAmp
        }
        if speechSynthesizer.isSpeaking {
            let t = now.timeIntervalSinceReferenceDate
            return 0.25 + 0.55 * abs(sin(t * 14.0))
        }
        return 0.0
    }

    /// 统一音频/语音调度入口：严格遵守三档声音模式，并执行 1 -> 2 -> 3 -> 4 级降级链
    func playEffect(cue: SoundCue, phraseKey: VoicePhraseKey?, text: String?) {
        guard config.shouldPlaySound(for: cue) else { return }

        // 关闭语音时直接走 Level 4（250ms 静音头必响提示音）
        guard config.voiceEnabled else {
            audioManager.play(cue: cue)
            return
        }

        // Level 1：优先命中预缓存高频猫娘语音包（零延迟 + 250ms 蓝牙静音头）
        // 语音包是猫娘口吻录的，其他角色改走实时朗读
        let persona = config.personaVoice
        if persona == .neko, let phraseKey, let bundledURL = locateBundledVoice(for: phraseKey) {
            if audioManager.playVoiceFileWithLeadSilence(url: bundledURL) {
                return
            }
        }

        // 清理文本准备动态朗读
        let cleanText = text.map { persona.adapt($0) }?
            .replacingOccurrences(of: "♥", with: "")
            .replacingOccurrences(of: "✦", with: "")
            .replacingOccurrences(of: "★", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let speakable = cleanText, !speakable.isEmpty else {
            audioManager.play(cue: cue)
            return
        }

        // 若运行期动态哈希缓存已存在，直接走 Level 1 级秒播
        let cachedDynamicURL = runtimeCacheURL(for: speakable)
        if FileManager.default.fileExists(atPath: cachedDynamicURL.path),
           audioManager.playVoiceFileWithLeadSilence(url: cachedDynamicURL) {
            return
        }

        // Level 2：独立 .venv edge-tts 异步实时合成（3s 硬超时），超时或不可用自动降级到 Level 3/4
        if let env = locateEdgeTTSRuntime() {
            activeEdgeTask?.cancel()
            let timeout = max(1.0, config.edgeTTSTimeoutSeconds)
            let cacheDir = runtimeCacheDir
            activeEdgeTask = Task { [weak self] in
                let ok = await Self.runEdgeTTS(
                    pythonPath: env.pythonPath,
                    scriptPath: env.scriptPath,
                    text: speakable,
                    outputURL: cachedDynamicURL,
                    cacheDir: cacheDir,
                    timeoutSeconds: timeout
                )
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self else { return }
                    if ok, self.audioManager.playVoiceFileWithLeadSilence(url: cachedDynamicURL) {
                        return
                    }
                    self.fallbackToOfflineSpeechOrChime(text: speakable, cue: cue)
                }
            }
            return
        }

        // Level 3 -> Level 4 降级
        fallbackToOfflineSpeechOrChime(text: speakable, cue: cue)
    }

    /// Level 3（AVSpeechSynthesizer 离线中文）-> Level 4（必响提示音）
    private func fallbackToOfflineSpeechOrChime(text: String, cue: SoundCue) {
        guard let voice = AVSpeechSynthesisVoice(language: "zh-CN")
            ?? AVSpeechSynthesisVoice.speechVoices().first(where: { $0.language.lowercased().hasPrefix("zh") }) else {
            fputs("[VoiceEngine] 本机无离线中文语音，降级至 Level 4 提示音\n", stderr)
            audioManager.play(cue: cue)
            return
        }

        if speechSynthesizer.isSpeaking {
            speechSynthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.pitchMultiplier = 1.18
        utterance.rate = 0.50
        utterance.volume = max(0.0, min(1.0, config.soundVolume))
        speechSynthesizer.speak(utterance)
    }

    private func locateBundledVoice(for key: VoicePhraseKey) -> URL? {
        let filename = "\(key.rawValue).mp3"
        for dir in candidateTTSCacheDirs() {
            let fileURL = dir.appendingPathComponent(filename)
            if FileManager.default.fileExists(atPath: fileURL.path) {
                return fileURL
            }
        }
        return nil
    }

    private func candidateTTSCacheDirs() -> [URL] {
        var dirs: [URL] = []
        if let resourceURL = Bundle.main.resourceURL {
            dirs.append(resourceURL.appendingPathComponent("tts/cache", isDirectory: true))
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        dirs.append(cwd.appendingPathComponent("tts/cache", isDirectory: true))
        dirs.append(cwd.deletingLastPathComponent().appendingPathComponent("tts/cache", isDirectory: true))
        if let execURL = Bundle.main.executableURL {
            var cursor = execURL.deletingLastPathComponent()
            for _ in 0..<5 {
                dirs.append(cursor.appendingPathComponent("tts/cache", isDirectory: true))
                cursor = cursor.deletingLastPathComponent()
            }
        }
        return dirs
    }

    private struct EdgeTTSRuntime {
        let pythonPath: String
        let scriptPath: String
    }

    private func locateEdgeTTSRuntime() -> EdgeTTSRuntime? {
        var roots: [URL] = [
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        ]
        if let execURL = Bundle.main.executableURL {
            var cursor = execURL.deletingLastPathComponent()
            for _ in 0..<6 {
                roots.append(cursor)
                cursor = cursor.deletingLastPathComponent()
            }
        }
        for root in roots {
            let py = root.appendingPathComponent("tts/.venv/bin/python").path
            let script = root.appendingPathComponent("tts/speak_edge.py").path
            if FileManager.default.isExecutableFile(atPath: py),
               FileManager.default.fileExists(atPath: script) {
                return EdgeTTSRuntime(pythonPath: py, scriptPath: script)
            }
        }
        return nil
    }

    private func runtimeCacheURL(for text: String) -> URL {
        let digest = SHA256.hash(data: Data(text.utf8))
        let hex = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        return runtimeCacheDir.appendingPathComponent("\(hex).mp3")
    }

    private static func runEdgeTTS(
        pythonPath: String,
        scriptPath: String,
        text: String,
        outputURL: URL,
        cacheDir: URL,
        timeoutSeconds: TimeInterval
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                let process = Process()
                process.executableURL = URL(fileURLWithPath: pythonPath)
                process.arguments = [
                    scriptPath,
                    "--text", text,
                    "--out", outputURL.path,
                    "--timeout", String(format: "%.1f", timeoutSeconds)
                ]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: false)
                    return
                }

                let deadline = Date().addingTimeInterval(timeoutSeconds + 0.4)
                while process.isRunning && Date() < deadline {
                    usleep(40_000)
                }
                if process.isRunning {
                    process.terminate()
                    continuation.resume(returning: false)
                    return
                }

                let ok = (process.terminationStatus == 0)
                    && FileManager.default.fileExists(atPath: outputURL.path)
                continuation.resume(returning: ok)
            }
        }
    }
}
