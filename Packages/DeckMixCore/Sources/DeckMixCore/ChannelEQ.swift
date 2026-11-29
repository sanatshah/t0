import Foundation

/// One band of the per-deck tone control.
///
/// Low and high are shelves. Mid is a parametric band about an octave and a
/// quarter wide. The numbers are the ones the audio unit is built with.
public enum EQBand: CaseIterable, Equatable {
    case low
    case mid
    case high

    public var frequency: Double {
        switch self {
        case .low: return 100
        case .mid: return 1_000
        case .high: return 8_000
        }
    }

    /// Octaves. Shelves do not use a bandwidth; mid sits between 1 and 1.5.
    public var bandwidth: Double {
        switch self {
        case .low, .high: return 0
        case .mid: return 1.25
        }
    }
}

/// Maps a knob to decibels.
///
/// The middle of the control is 0 dB. The bottom is a deep cut, the top is a
/// small boost, so the two halves of the throw are not the same number of decibels.
public enum ChannelEQ {
    public static let minimumGainDB = -26.0
    public static let maximumGainDB = 6.0
    public static let unityGainDB = 0.0
    public static let unityPosition = 0.5

    public static func clamped(_ gain: Double) -> Double {
        guard gain.isFinite else { return unityGainDB }
        return min(maximumGainDB, max(minimumGainDB, gain))
    }

    /// `position` 0 is full cut, 1 is full boost, 0.5 is unity.
    public static func gain(forPosition position: Double) -> Double {
        guard position.isFinite else { return unityGainDB }
        let t = min(1, max(0, position))
        if t <= unityPosition {
            let span = unityGainDB - minimumGainDB
            return minimumGainDB + (t / unityPosition) * span
        }
        let span = maximumGainDB - unityGainDB
        return unityGainDB + ((t - unityPosition) / (1 - unityPosition)) * span
    }

    public static func position(forGain gain: Double) -> Double {
        let gain = clamped(gain)
        if gain <= unityGainDB {
            return unityPosition * (gain - minimumGainDB) / (unityGainDB - minimumGainDB)
        }
        return unityPosition + (1 - unityPosition) * (gain - unityGainDB) / (maximumGainDB - unityGainDB)
    }
}
