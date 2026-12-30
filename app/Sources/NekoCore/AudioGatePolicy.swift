import Foundation

/// Stop 事件音频门控决策（纯逻辑，供 NekoCoreTests 直接覆盖）
public enum StopAudioGateDecision: Equatable, Sendable {
    case silent
    case playImmediate
    case muted
    case quickMuted
    case frontmostMuted
    case deferred(TimeInterval)

    public var auditLabel: String {
        switch self {
        case .silent: return "silent"
        case .playImmediate: return "ok"
        case .muted: return "sound_muted"
        case .quickMuted: return "quick_muted"
        case .frontmostMuted: return "frontmost_muted"
        case .deferred(let delay): return String(format: "deferred_%.1fs", delay)
        }
    }
}

/// 延迟完成音到期时的二次检查决策
public enum DeferredCompletionAudioDecision: Equatable, Sendable {
    case play
    case staleSkipped
    case soundMuted
    case frontmostMuted
}

/// 统一裁决 Stop 事件的即时播放、静音过滤与短延迟防抖。
/// WHY-NOT: 短延迟取消（1.2s）、短活静音与前台静音仅适用于普通完成音（.completion）；
/// 报错（.apology）、后台超时和反问提醒（.attention）绝不能被延迟校验或前台静音吞掉。
public enum AudioGatePolicy {
    public static func decideStopAudio(
        cue: SoundCue?,
        bypassAudioGate: Bool,
        config: AppConfig,
        workDurationSeconds: TimeInterval,
        isSourceFrontmost: Bool
    ) -> StopAudioGateDecision {
        guard let cue else { return .silent }
        guard config.shouldPlaySound(for: cue) else { return .muted }
        if bypassAudioGate || cue != .completion {
            return .playImmediate
        }
        if config.isQuickTask(seconds: workDurationSeconds) {
            return .quickMuted
        }
        if config.muteWhenSourceAppActive && isSourceFrontmost {
            return .frontmostMuted
        }
        let delay = config.stopSoundDebounceSeconds
        if delay > 0.01 {
            return .deferred(delay)
        }
        return .playImmediate
    }

    public static func evaluateDeferredCompletion(
        sessionMood: PetMood?,
        cue: SoundCue,
        config: AppConfig,
        isSourceFrontmost: Bool
    ) -> DeferredCompletionAudioDecision {
        guard sessionMood == .celebrating else { return .staleSkipped }
        guard config.shouldPlaySound(for: cue) else { return .soundMuted }
        if config.muteWhenSourceAppActive && isSourceFrontmost {
            return .frontmostMuted
        }
        return .play
    }
}
