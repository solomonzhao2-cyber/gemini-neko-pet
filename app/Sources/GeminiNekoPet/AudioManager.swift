import AVFoundation
import Foundation
import NekoCore

/// 必响音频引擎
/// 约束：绕开 macOS 通知中心，强引用 AVAudioPlayer 直出音频；
/// 内置提示音（done.wav / error.wav）与角色语音文件本身已前后垫静音防蓝牙吞字，
/// 外部自定义提示音仍由解码层前后补静音。
@MainActor
final class AudioManager: NSObject, AVAudioPlayerDelegate {
    private var config: AppConfig
    private var cachedWAVByCue: [SoundCue: Data] = [:]
    private var cachedWAVByVoiceKey: [String: Data] = [:]
    private var cachedVoiceKeyOrder: [String] = []
    private static let maxCachedVoiceEntries = 64
    private static let maxCustomAudioBytes: UInt64 = 10 * 1024 * 1024
    private static let maxAudioDurationSeconds: Double = 30.0
    /// 强引用正在播放的独立提示音播放器，避免局部释放导致截断
    private var activePlayers: [AVAudioPlayer] = []
    /// 等待接力播放人声的前置提示音播放器
    private var activeCuePlayer: AVAudioPlayer?
    /// 当前正在播报的角色语音播放器（同一时间只保留一个人声，新的打断旧的）
    private var activeVoicePlayer: AVAudioPlayer?
    /// 提示音播完后待接力的人声请求（带 generation 令牌防竞态）
    private var pendingVoiceAfterCue: (url: URL, volumeScale: Float, generation: UInt64, voiceRelativePath: String?, targetBubbleID: UUID?)?
    private var voiceGeneration: UInt64 = 0
    /// 预录角色语音真正开口播放时的回调（传入相对路径、音频实际时长与关联气泡 ID）
    var onVoicePlaybackStarted: ((String, TimeInterval, UUID?) -> Void)?

    /// 提示音接力人声时跳过人声文件开头部分前置静音，保留约 70ms 自然停顿
    private static let chainedVoiceTrimLeadMs = 180
    private static let externalTailSilenceMs = 200

    init(config: AppConfig) {
        self.config = config
        super.init()
        preloadAudioBuffers()
    }

    func updateConfig(_ newConfig: AppConfig) {
        let shouldRebuild = newConfig.bluetoothLeadSilenceMs != config.bluetoothLeadSilenceMs
            || newConfig.completionSoundPath != config.completionSoundPath
            || newConfig.alertSoundPath != config.alertSoundPath
            || newConfig.headpatSoundPath != config.headpatSoundPath
        self.config = newConfig
        if shouldRebuild {
            cachedWAVByVoiceKey.removeAll()
            cachedVoiceKeyOrder.removeAll()
            preloadAudioBuffers()
        }
    }

    /// 仅播放提示音（.headpat 未配置自定义音效时静默返回）
    func play(cue: SoundCue) {
        guard config.shouldPlaySound(for: cue) else { return }
        guard let wavData = cachedWAVByCue[cue] else { return }

        do {
            let player = try AVAudioPlayer(data: wavData, fileTypeHint: AVFileType.wav.rawValue)
            player.delegate = self
            let volumeScale: Float = (cue == .headpat) ? 0.65 : 1.0
            player.volume = max(0.0, min(1.0, config.soundVolume * volumeScale))
            player.prepareToPlay()
            activePlayers.append(player)
            if !player.play() {
                fputs("[AudioManager] AVAudioPlayer.play() 返回 false\n", stderr)
                activePlayers.removeAll { $0 === player }
            }
        } catch {
            fputs("[AudioManager] 创建 AVAudioPlayer 失败: \(error.localizedDescription)\n", stderr)
        }
    }

    /// 先响提示音、紧接着播放预录角色语音；无提示音的场合（如摸头）直接播人声。
    /// 同一时间只允许一个人声，新请求立即打断旧人声和待接力的旧任务。
    @discardableResult
    func playCueThenVoice(
        cue: SoundCue,
        voiceURL: URL,
        voiceRelativePath: String? = nil,
        targetBubbleID: UUID? = nil,
        volumeScale: Float = 1.0
    ) -> Bool {
        guard config.shouldPlaySound(for: cue) else { return false }
        guard FileManager.default.fileExists(atPath: voiceURL.path) else {
            play(cue: cue)
            return false
        }

        // 打断任何正在说或等待接力的旧人声
        stopCurrentVoice()
        let generation = voiceGeneration

        // 有提示音（做完 / 等你确认 / 出错 / 久坐，或用户自定义摸头音）：先响提示音，播完立即接人声
        if let cueData = cachedWAVByCue[cue] {
            do {
                let cuePlayer = try AVAudioPlayer(data: cueData, fileTypeHint: AVFileType.wav.rawValue)
                cuePlayer.delegate = self
                let cueVolumeScale: Float = (cue == .headpat) ? 0.65 : 1.0
                cuePlayer.volume = max(0.0, min(1.0, config.soundVolume * cueVolumeScale))
                cuePlayer.prepareToPlay()
                activeCuePlayer = cuePlayer
                pendingVoiceAfterCue = (
                    url: voiceURL,
                    volumeScale: volumeScale,
                    generation: generation,
                    voiceRelativePath: voiceRelativePath,
                    targetBubbleID: targetBubbleID
                )
                if cuePlayer.play() {
                    return true
                }
                activeCuePlayer = nil
                pendingVoiceAfterCue = nil
            } catch {
                fputs("[AudioManager] 播放前置提示音失败: \(error.localizedDescription)\n", stderr)
                activeCuePlayer = nil
                pendingVoiceAfterCue = nil
            }
        }

        // 无提示音（如摸头）或前置提示音意外失败：保留完整前置蓝牙静音头直接播人声
        return playVoiceFile(
            url: voiceURL,
            trimLeadMs: 0,
            volumeScale: volumeScale,
            voiceRelativePath: voiceRelativePath,
            targetBubbleID: targetBubbleID
        ) != nil
    }

    /// 播放本地预录语音文件（文件已前后垫 250ms 静音；接力播放时可适度裁去开头静音让衔接更自然）；
    /// 成功启动时返回实际播放时长，失败返回 nil。
    @discardableResult
    func playVoiceFile(
        url: URL,
        trimLeadMs: Int = 0,
        volumeScale: Float = 1.0,
        voiceRelativePath: String? = nil,
        targetBubbleID: UUID? = nil
    ) -> TimeInterval? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }

        let cacheKey = "\(url.path)#trim=\(trimLeadMs)"
        let wavData: Data
        if let cached = cachedWAVByVoiceKey[cacheKey] {
            wavData = cached
        } else if let decoded = decodeAudioToWAV(
            path: url.path,
            leadSilenceMs: 0,
            tailSilenceMs: 0,
            trimLeadMs: trimLeadMs
        ) {
            if cachedWAVByVoiceKey.count >= Self.maxCachedVoiceEntries,
               let oldest = cachedVoiceKeyOrder.first {
                cachedVoiceKeyOrder.removeFirst()
                cachedWAVByVoiceKey.removeValue(forKey: oldest)
            }
            cachedWAVByVoiceKey[cacheKey] = decoded
            cachedVoiceKeyOrder.append(cacheKey)
            wavData = decoded
        } else {
            return nil
        }

        do {
            activeVoicePlayer?.stop()
            let player = try AVAudioPlayer(data: wavData, fileTypeHint: AVFileType.wav.rawValue)
            player.delegate = self
            player.isMeteringEnabled = true
            player.volume = max(0.0, min(1.0, config.soundVolume * volumeScale))
            player.prepareToPlay()
            activeVoicePlayer = player
            if !player.play() {
                activeVoicePlayer = nil
                return nil
            }
            let duration = player.duration
            if let voiceRelativePath {
                onVoicePlaybackStarted?(voiceRelativePath, duration, targetBubbleID)
            }
            return duration
        } catch {
            fputs("[AudioManager] 播放语音文件失败 \(url.lastPathComponent): \(error.localizedDescription)\n", stderr)
            activeVoicePlayer = nil
            return nil
        }
    }

    /// 实时读取当前语音播放音量并归一化为 0.0~1.0（提示音阶段返回 0，仅在角色开口说话时对口型）
    /// 当前是否正在播报语音或排队等待接力（用于保证招牌动作闲聊绝不抢占正事提醒语音）
    var isSpeakingOrQueued: Bool {
        (activeVoicePlayer?.isPlaying == true) || activeCuePlayer != nil || pendingVoiceAfterCue != nil
    }

    func currentVoiceAmplitude() -> Double {
        guard let player = activeVoicePlayer, player.isPlaying else {
            return 0.0
        }
        player.updateMeters()
        let power = Double(player.averagePower(forChannel: 0)) // 通常在 -55dB ~ 0dB
        let normalized = (power + 48.0) / 38.0
        return max(0.0, min(1.0, normalized))
    }

    func stopCurrentVoice() {
        voiceGeneration &+= 1
        pendingVoiceAfterCue = nil
        activeCuePlayer?.stop()
        activeCuePlayer = nil
        activeVoicePlayer?.stop()
        activeVoicePlayer = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let playerID = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.activePlayers.removeAll { ObjectIdentifier($0) == playerID }
            if let voice = self.activeVoicePlayer, ObjectIdentifier(voice) == playerID {
                self.activeVoicePlayer = nil
            }
            if let cuePlayer = self.activeCuePlayer, ObjectIdentifier(cuePlayer) == playerID {
                self.activeCuePlayer = nil
                guard flag else {
                    self.pendingVoiceAfterCue = nil
                    return
                }
                if let pending = self.pendingVoiceAfterCue, pending.generation == self.voiceGeneration {
                    self.pendingVoiceAfterCue = nil
                    _ = self.playVoiceFile(
                        url: pending.url,
                        trimLeadMs: Self.chainedVoiceTrimLeadMs,
                        volumeScale: pending.volumeScale,
                        voiceRelativePath: pending.voiceRelativePath,
                        targetBubbleID: pending.targetBubbleID
                    )
                }
            }
        }
    }

    private func preloadAudioBuffers() {
        cachedWAVByCue.removeAll()
        let silenceMs = max(0, config.bluetoothLeadSilenceMs)

        // 四人共用两枚内置提示音：done.wav（做完 / 等你确认 / 久坐）与 error.wav（出错了）
        let bundledDone = loadBundledCueWAV(filename: "done.wav")
        let bundledError = loadBundledCueWAV(filename: "error.wav")

        cachedWAVByCue[.completion] = loadCueBuffer(
            customPath: config.customSoundPath(for: .completion),
            bundledData: bundledDone,
            leadSilenceMs: silenceMs,
            fallbackFrequencies: [880.0, 1174.66]
        )
        cachedWAVByCue[.attention] = loadCueBuffer(
            customPath: config.customSoundPath(for: .attention),
            bundledData: bundledDone,
            leadSilenceMs: silenceMs,
            fallbackFrequencies: [880.0, 1174.66]
        )
        cachedWAVByCue[.apology] = loadCueBuffer(
            customPath: config.customSoundPath(for: .apology),
            bundledData: bundledError,
            leadSilenceMs: silenceMs,
            fallbackFrequencies: [659.25, 523.25]
        )
        // 摸头默认不要提示音效；只有用户明确自定义过 headpatSoundPath 才加载
        if let customHeadpat = config.customSoundPath(for: .headpat),
           let decoded = decodeAudioToWAV(
               path: customHeadpat,
               leadSilenceMs: min(120, silenceMs),
               tailSilenceMs: Self.externalTailSilenceMs,
               trimLeadMs: 0
           ) {
            cachedWAVByCue[.headpat] = decoded
        }
    }

    private func loadCueBuffer(
        customPath: String?,
        bundledData: Data?,
        leadSilenceMs: Int,
        fallbackFrequencies: [Double]
    ) -> Data {
        if let customPath,
           let decoded = decodeAudioToWAV(
               path: customPath,
               leadSilenceMs: leadSilenceMs,
               tailSilenceMs: Self.externalTailSilenceMs,
               trimLeadMs: 0
           ) {
            return decoded
        }
        if let bundledData {
            return bundledData
        }
        fputs("[AudioManager] 未找到内置提示音，已降级为内存合成提示音\n", stderr)
        return synthesizeFallbackWAV(leadSilenceMs: leadSilenceMs, frequencies: fallbackFrequencies)
    }

    private func loadBundledCueWAV(filename: String) -> Data? {
        for dir in VoiceAssetLocator.candidateVoiceDirs() {
            let fileURL = dir.appendingPathComponent("cues", isDirectory: true).appendingPathComponent(filename)
            if FileManager.default.fileExists(atPath: fileURL.path),
               let data = try? Data(contentsOf: fileURL),
               !data.isEmpty {
                return data
            }
        }
        return nil
    }

    private func decodeAudioToWAV(
        path: String,
        leadSilenceMs: Int,
        tailSilenceMs: Int,
        trimLeadMs: Int
    ) -> Data? {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
           let fileSize = attrs[.size] as? UInt64,
           fileSize > Self.maxCustomAudioBytes {
            fputs("[AudioManager] 跳过超大音频文件（超过 10MB）: \(url.lastPathComponent)\n", stderr)
            return nil
        }

        do {
            let sourceFile = try AVAudioFile(forReading: url)
            let sampleRate: Double = 44_100
            let channels: AVAudioChannelCount = 2
            guard let targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatInt16,
                sampleRate: sampleRate,
                channels: channels,
                interleaved: true
            ) else {
                return nil
            }

            let sourceFormat = sourceFile.processingFormat
            let maxAllowedFrames = Int64(max(1.0, sourceFormat.sampleRate) * Self.maxAudioDurationSeconds)
            guard sourceFile.length > 0, sourceFile.length <= maxAllowedFrames else {
                fputs("[AudioManager] 跳过超长音频文件（超过 \(Int(Self.maxAudioDurationSeconds))s）: \(url.lastPathComponent)\n", stderr)
                return nil
            }
            let sourceFrameCount = AVAudioFrameCount(sourceFile.length)
            guard sourceFrameCount > 0,
                  let inputBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: sourceFrameCount) else {
                return nil
            }
            try sourceFile.read(into: inputBuffer)

            guard let converter = AVAudioConverter(from: sourceFormat, to: targetFormat) else {
                return nil
            }

            let ratio = sampleRate / sourceFormat.sampleRate
            let estimatedFrames = AVAudioFrameCount(ceil(Double(inputBuffer.frameLength) * ratio)) + 8192
            guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: estimatedFrames) else {
                return nil
            }

            var provided = false
            var conversionError: NSError?
            let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
                if provided {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                provided = true
                outStatus.pointee = .haveData
                return inputBuffer
            }

            guard status != .error, conversionError == nil, outputBuffer.frameLength > 0,
                  let int16Data = outputBuffer.int16ChannelData else {
                return nil
            }

            let totalDecodedFrames = Int(outputBuffer.frameLength)
            let trimFrames = min(max(0, Int(sampleRate * Double(trimLeadMs) / 1000.0)), max(0, totalDecodedFrames - 1))
            let keptFrames = totalDecodedFrames - trimFrames
            guard keptFrames > 0 else { return nil }

            let bytesPerFrame = Int(channels) * MemoryLayout<Int16>.size
            let leadSilenceFrames = Int(sampleRate * Double(max(0, leadSilenceMs)) / 1000.0)
            let tailSilenceFrames = Int(sampleRate * Double(max(0, tailSilenceMs)) / 1000.0)
            let leadByteCount = leadSilenceFrames * bytesPerFrame
            let tailByteCount = tailSilenceFrames * bytesPerFrame

            var pcmPayload = Data(count: leadByteCount)
            let startSampleOffset = trimFrames * Int(channels)
            let keptSampleCount = keptFrames * Int(channels)
            pcmPayload.append(UnsafeBufferPointer(start: int16Data[0].advanced(by: startSampleOffset), count: keptSampleCount))
            if tailByteCount > 0 {
                pcmPayload.append(Data(count: tailByteCount))
            }
            return wrapPCMAsWAV(pcmData: pcmPayload, sampleRate: UInt32(sampleRate), channels: UInt16(channels), bitsPerSample: 16)
        } catch {
            return nil
        }
    }

    private func synthesizeFallbackWAV(leadSilenceMs: Int, frequencies: [Double]) -> Data {
        let sampleRate = 44_100
        let channels = 2
        let leadFrames = sampleRate * leadSilenceMs / 1000
        let tailFrames = sampleRate * Self.externalTailSilenceMs / 1000
        let noteFrames = sampleRate * 140 / 1000
        let totalFrames = leadFrames + noteFrames * frequencies.count + tailFrames

        var samples = [Int16](repeating: 0, count: totalFrames * channels)
        for (noteIndex, freq) in frequencies.enumerated() {
            let startFrame = leadFrames + noteIndex * noteFrames
            for i in 0..<noteFrames {
                let t = Double(i) / Double(sampleRate)
                let progress = Double(i) / Double(noteFrames)
                let envelope = sin(.pi * progress)
                let value = sin(2.0 * .pi * freq * t) * envelope * 0.35
                let sample = Int16(max(-1.0, min(1.0, value)) * Double(Int16.max))
                let frameOffset = (startFrame + i) * channels
                samples[frameOffset] = sample
                samples[frameOffset + 1] = sample
            }
        }

        let pcmData = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        return wrapPCMAsWAV(pcmData: pcmData, sampleRate: UInt32(sampleRate), channels: UInt16(channels), bitsPerSample: 16)
    }

    private func wrapPCMAsWAV(pcmData: Data, sampleRate: UInt32, channels: UInt16, bitsPerSample: UInt16) -> Data {
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = UInt32(pcmData.count)
        let chunkSize = 36 + dataSize

        var wav = Data(capacity: 44 + pcmData.count)
        wav.append("RIFF".data(using: .ascii)!)
        wav.append(littleEndian: chunkSize)
        wav.append("WAVE".data(using: .ascii)!)
        wav.append("fmt ".data(using: .ascii)!)
        wav.append(littleEndian: UInt32(16))
        wav.append(littleEndian: UInt16(1)) // PCM
        wav.append(littleEndian: channels)
        wav.append(littleEndian: sampleRate)
        wav.append(littleEndian: byteRate)
        wav.append(littleEndian: blockAlign)
        wav.append(littleEndian: bitsPerSample)
        wav.append("data".data(using: .ascii)!)
        wav.append(littleEndian: dataSize)
        wav.append(pcmData)
        return wav
    }
}

/// 定位内置语音与提示音目录（.app Bundle Resources/voice 优先，其次开发态 assets/voice）
enum VoiceAssetLocator {
    static func candidateVoiceDirs() -> [URL] {
        var dirs: [URL] = []
        if let resourceURL = Bundle.main.resourceURL {
            dirs.append(resourceURL.appendingPathComponent("voice", isDirectory: true))
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        dirs.append(cwd.appendingPathComponent("assets/voice", isDirectory: true))
        dirs.append(cwd.deletingLastPathComponent().appendingPathComponent("assets/voice", isDirectory: true))
        if let execURL = Bundle.main.executableURL {
            var cursor = execURL.deletingLastPathComponent()
            for _ in 0..<6 {
                dirs.append(cursor.appendingPathComponent("assets/voice", isDirectory: true))
                cursor = cursor.deletingLastPathComponent()
            }
        }
        return dirs
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(littleEndian value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
