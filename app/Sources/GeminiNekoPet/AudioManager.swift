import AVFoundation
import Foundation
import NekoCore

/// 必响音频引擎
/// 约束：绕开 macOS 通知中心，强引用 AVAudioPlayer 直出音频，并在音频前拼接 250ms 静音头防止蓝牙吞音。
@MainActor
final class AudioManager: NSObject, AVAudioPlayerDelegate {
    private var config: AppConfig
    private var cachedWAVByCue: [SoundCue: Data] = [:]
    private var cachedWAVByFilePath: [String: Data] = [:]
    /// 强引用正在播放的提示音播放器，避免局部释放导致静音或截断
    private var activePlayers: [AVAudioPlayer] = []
    /// 当前正在播报的语音播放器（新语音到来时替换旧语音，避免多句叠加吵杂）
    private var activeVoicePlayer: AVAudioPlayer?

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
            cachedWAVByFilePath.removeAll()
            preloadAudioBuffers()
        }
    }

    func play(cue: SoundCue) {
        guard config.shouldPlaySound(for: cue) else { return }

        guard let wavData = cachedWAVByCue[cue] else {
            fputs("[AudioManager] 缺少预加载音频缓冲: \(cue.rawValue)\n", stderr)
            return
        }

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

    /// 播放本地语音文件（同样拼接 250ms 蓝牙防吞静音头，避免蓝牙耳机吞掉第一个字）
    @discardableResult
    func playVoiceFileWithLeadSilence(url: URL, volumeScale: Float = 1.0) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }

        let wavData: Data
        if let cached = cachedWAVByFilePath[url.path] {
            wavData = cached
        } else if let decoded = decodeSystemAudioWithLeadSilence(
            path: url.path,
            leadSilenceMs: max(0, config.bluetoothLeadSilenceMs)
        ) {
            cachedWAVByFilePath[url.path] = decoded
            wavData = decoded
        } else {
            return false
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
                return false
            }
            return true
        } catch {
            fputs("[AudioManager] 播放语音文件失败 \(url.lastPathComponent): \(error.localizedDescription)\n", stderr)
            activeVoicePlayer = nil
            return false
        }
    }

    /// 实时读取当前语音播放音量并归一化为 0.0~1.0（用于 Live2D 说话对口型）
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
        activeVoicePlayer?.stop()
        activeVoicePlayer = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let playerID = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            self?.activePlayers.removeAll { ObjectIdentifier($0) == playerID }
            if let voice = self?.activeVoicePlayer, ObjectIdentifier(voice) == playerID {
                self?.activeVoicePlayer = nil
            }
        }
    }

    private func preloadAudioBuffers() {
        let silenceMs = max(0, config.bluetoothLeadSilenceMs)
        cachedWAVByCue[.completion] = loadOrSynthesizeWAV(
            path: config.completionSoundPath,
            leadSilenceMs: silenceMs,
            fallbackFrequencies: [880.0, 1174.66]
        )
        cachedWAVByCue[.attention] = loadOrSynthesizeWAV(
            path: config.alertSoundPath,
            leadSilenceMs: silenceMs,
            fallbackFrequencies: [783.99, 1046.50]
        )
        cachedWAVByCue[.apology] = loadOrSynthesizeWAV(
            path: config.alertSoundPath,
            leadSilenceMs: silenceMs,
            fallbackFrequencies: [659.25, 523.25]
        )
        cachedWAVByCue[.headpat] = loadOrSynthesizeWAV(
            path: config.headpatSoundPath,
            leadSilenceMs: min(120, silenceMs),
            fallbackFrequencies: [1046.50, 1318.51]
        )
    }

    /// 读取系统音频文件并转换为带前置静音头的标准 16-bit 44.1kHz 立体声 WAV；失败时回退至合成提示音
    private func loadOrSynthesizeWAV(
        path: String,
        leadSilenceMs: Int,
        fallbackFrequencies: [Double]
    ) -> Data {
        if let decoded = decodeSystemAudioWithLeadSilence(path: path, leadSilenceMs: leadSilenceMs) {
            return decoded
        }
        fputs("[AudioManager] 无法读取系统音频 \(path)，已降级为内存合成提示音（仍含 \(leadSilenceMs)ms 蓝牙静音头）\n", stderr)
        return synthesizeFallbackWAV(leadSilenceMs: leadSilenceMs, frequencies: fallbackFrequencies)
    }

    private func decodeSystemAudioWithLeadSilence(path: String, leadSilenceMs: Int) -> Data? {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else { return nil }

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
            let estimatedFrames = AVAudioFrameCount(ceil(Double(inputBuffer.frameLength) * ratio)) + 4096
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

            let bytesPerFrame = Int(channels) * MemoryLayout<Int16>.size
            let leadSilenceFrames = Int(sampleRate * Double(leadSilenceMs) / 1000.0)
            let silenceByteCount = leadSilenceFrames * bytesPerFrame
            let audioByteCount = Int(outputBuffer.frameLength) * bytesPerFrame

            var pcmPayload = Data(count: silenceByteCount)
            pcmPayload.append(UnsafeBufferPointer(start: int16Data[0], count: Int(outputBuffer.frameLength) * Int(channels)))
            if pcmPayload.count != silenceByteCount + audioByteCount {
                return nil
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
        let noteFrames = sampleRate * 140 / 1000
        let totalFrames = leadFrames + noteFrames * frequencies.count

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

private extension Data {
    mutating func append<T: FixedWidthInteger>(littleEndian value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
