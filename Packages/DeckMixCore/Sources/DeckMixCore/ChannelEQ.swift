import Foundation

/// One band of the per-deck tone control.
///
/// Shelves sit where a DJ mixer splits the band: low around 250 Hz, high around
/// 4.5 kHz. Mid is a wide parametric dip/boost around 1 kHz. These are the
/// frequencies the audio unit is built with.
public enum EQBand: CaseIterable, Equatable {
    case low
    case mid
    case high

    public var frequency: Double {
        switch self {
        case .low: return 250
        case .mid: return 1_000
        case .high: return 4_500
        }
    }

    /// Octaves. Shelves do not use a bandwidth. Mid is wide, about two octaves.
    public var bandwidth: Double {
        switch self {
        case .low, .high: return 0
        case .mid: return 2
        }
    }
}

/// Maps a knob to decibels.
///
/// The middle of the control is 0 dB and the top is a small boost. The lower
/// half reaches a deep cut partway down, then the rest of the throw kills the
/// band. The two directions are not the same number of decibels.
public enum ChannelEQ {
    public static let killGainDB = -96.0
    public static let deepCutDB = -26.0
    public static let maximumGainDB = 6.0
    public static let unityGainDB = 0.0
    public static let unityPosition = 0.5
    /// Knob position where the cut reaches −26 dB. Below this it falls off to a kill.
    public static let deepCutPosition = 0.2

    public static func clamped(_ gain: Double) -> Double {
        guard gain.isFinite else { return unityGainDB }
        return min(maximumGainDB, max(killGainDB, gain))
    }

    /// `position` 0 is a kill, 1 is full boost, 0.5 is unity.
    public static func gain(forPosition position: Double) -> Double {
        guard position.isFinite else { return unityGainDB }
        let t = min(1, max(0, position))
        if t >= unityPosition {
            let span = maximumGainDB - unityGainDB
            return unityGainDB + ((t - unityPosition) / (1 - unityPosition)) * span
        }
        if t >= deepCutPosition {
            let span = unityGainDB - deepCutDB
            let unit = (t - deepCutPosition) / (unityPosition - deepCutPosition)
            return deepCutDB + unit * span
        }
        let span = deepCutDB - killGainDB
        return killGainDB + (t / deepCutPosition) * span
    }

    public static func position(forGain gain: Double) -> Double {
        let gain = clamped(gain)
        if gain >= unityGainDB {
            return unityPosition + (1 - unityPosition) * (gain - unityGainDB) / (maximumGainDB - unityGainDB)
        }
        if gain >= deepCutDB {
            let unit = (gain - deepCutDB) / (unityGainDB - deepCutDB)
            return deepCutPosition + unit * (unityPosition - deepCutPosition)
        }
        let unit = (gain - killGainDB) / (deepCutDB - killGainDB)
        return unit * deepCutPosition
    }
}
