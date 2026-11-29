import Foundation

/// How many beats long an echo or delay repeat is.
public enum BeatFraction: CaseIterable, Hashable, Equatable {
    case quarter
    case half
    case threeQuarter
    case whole

    public var beats: Double {
        switch self {
        case .quarter: return 0.25
        case .half: return 0.5
        case .threeQuarter: return 0.75
        case .whole: return 1
        }
    }
}

/// Beat length in seconds for the send effects.
///
/// Delay time is `beats * 60 / bpm`. A missing or unusable tempo falls back to
/// 120, and the result is kept inside the range `AVAudioUnitDelay` can play.
public enum EffectTiming {
    public static let fallbackBPM = 120.0
    public static let minimumSeconds = 0.01
    public static let maximumSeconds = 2.0
    /// Repeats must die. 1.0 feedback on a delay unit runs away.
    public static let maximumFeedback = 0.92

    public static func seconds(beats: Double, bpm: Double) -> Double {
        let tempo = (bpm.isFinite && bpm > 0) ? bpm : fallbackBPM
        let length = (beats.isFinite && beats > 0) ? beats : 1
        let raw = length * 60.0 / tempo
        guard raw.isFinite else { return minimumSeconds }
        return min(maximumSeconds, max(minimumSeconds, raw))
    }

    public static func seconds(fraction: BeatFraction, bpm: Double) -> Double {
        seconds(beats: fraction.beats, bpm: bpm)
    }

    public static func feedback(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(maximumFeedback, max(0, value))
    }

    /// Wet return level. 0 is dry only; 1 is the full effect return added on top.
    public static func wet(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }
}
