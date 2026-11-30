import Foundation

/// One-knob channel filter in the style of an Allen & Heath Xone VCF.
///
/// Center is out of circuit: no cutoff and no resonance, so the band is
/// transparent. Left sweeps a low-pass down; right sweeps a high-pass up.
/// Frequency moves logarithmically, the way a musical cutoff knob does.
/// Resonance is a fixed, audible peak at the cutoff (a Xone resonance knob
/// left in a musical position, not up at self-oscillation).
public enum ChannelFilter {
    public enum Side: Equatable {
        case bypass
        case lowPass
        case highPass
    }

    public struct Curve: Equatable {
        public let side: Side
        public let cutoffHz: Double
        /// Extra peak at the cutoff, in dB. Zero when the filter is bypassed.
        public let resonanceGainDB: Double
        public let resonanceBandwidth: Double

        public init(side: Side, cutoffHz: Double, resonanceGainDB: Double, resonanceBandwidth: Double) {
            self.side = side
            self.cutoffHz = cutoffHz
            self.resonanceGainDB = resonanceGainDB
            self.resonanceBandwidth = resonanceBandwidth
        }
    }

    public static let centerPosition = 0.5
    /// Total width of the center zone that stays fully bypassed.
    public static let bypassWidth = 0.04

    public static let lowPassFloorHz = 200.0
    public static let lowPassOpenHz = 16_000.0
    public static let highPassStartHz = 30.0
    public static let highPassCeilingHz = 8_000.0

    /// A clear peak, short of the whistle a Xone makes with resonance dimed.
    public static let resonanceGainDB = 7.0
    public static let resonanceBandwidth = 0.5

    public static func curve(forPosition position: Double) -> Curve {
        let neutral = Curve(
            side: .bypass,
            cutoffHz: 1_000,
            resonanceGainDB: 0,
            resonanceBandwidth: resonanceBandwidth
        )
        guard position.isFinite else { return neutral }
        let p = min(1, max(0, position))
        let half = bypassWidth / 2
        if abs(p - centerPosition) <= half + 1e-8 {
            return neutral
        }
        if p < centerPosition {
            let span = centerPosition - half
            let t = span > 0 ? (span - p) / span : 1
            return Curve(
                side: .lowPass,
                cutoffHz: logSweep(from: lowPassOpenHz, to: lowPassFloorHz, t: t),
                resonanceGainDB: resonanceGainDB,
                resonanceBandwidth: resonanceBandwidth
            )
        }
        let span = 1 - (centerPosition + half)
        let t = span > 0 ? (p - (centerPosition + half)) / span : 1
        return Curve(
            side: .highPass,
            cutoffHz: logSweep(from: highPassStartHz, to: highPassCeilingHz, t: t),
            resonanceGainDB: resonanceGainDB,
            resonanceBandwidth: resonanceBandwidth
        )
    }

    /// `t` 0 is `from`, 1 is `to`, on a log frequency scale.
    static func logSweep(from: Double, to: Double, t: Double) -> Double {
        let unit = min(1, max(0, t))
        let start = log(from)
        let end = log(to)
        return exp(start + (end - start) * unit)
    }
}
