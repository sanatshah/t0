import Foundation

/// One deck is the tempo master. The other deck, while sync is on, takes the
/// master's effective tempo and a playhead whose downbeats land on the master's.
/// The master's rate is left alone.
public enum MasterSync {
    public struct Lock: Equatable {
        public let rate: Double
        public let effectiveBPM: Double
        public let alignedFrame: Int
        /// Leader beats in one follower beat. 1, 2 (half time), or 0.5 (double time).
        public let leaderBeatsPerFollowerBeat: Double

        public init(rate: Double, effectiveBPM: Double, alignedFrame: Int, leaderBeatsPerFollowerBeat: Double) {
            self.rate = rate
            self.effectiveBPM = effectiveBPM
            self.alignedFrame = alignedFrame
            self.leaderBeatsPerFollowerBeat = leaderBeatsPerFollowerBeat
        }
    }

    public enum Result: Equatable {
        case lock(Lock)
        case outOfRange(rate: Double)
        case unavailable
    }

    public static func lock(master: SyncDeck, slave: SyncDeck, slaveFileLength: Int, loop: SampleRange? = nil) -> Result {
        guard master.bpm > 0, slave.bpm > 0, master.rate > 0, slaveFileLength > 0 else {
            return .unavailable
        }
        let target = master.bpm * master.rate
        switch TempoSync.plan(sourceBPM: slave.bpm, targetEffectiveBPM: target) {
        case .unavailable:
            return .unavailable
        case .outOfRange(let rate):
            return .outOfRange(rate: rate)
        case .match(let match):
            let follower = SyncDeck(
                frame: slave.frame,
                bpm: slave.bpm,
                firstDownbeatFrame: slave.firstDownbeatFrame,
                sampleRate: slave.sampleRate,
                rate: match.rate
            )
            let nearest = PhaseSync.alignedFrame(
                follower: follower,
                leader: master,
                leaderBeatsPerFollowerBeat: match.leaderBeatsPerFollowerBeat,
                fileLength: slaveFileLength
            )
            let grid = BeatGrid(bpm: slave.bpm, firstDownbeatFrame: slave.firstDownbeatFrame, sampleRate: slave.sampleRate)
            let aligned = PhaseSync.closestEquivalent(
                to: nearest,
                inside: loop,
                near: slave.frame,
                framesPerBeat: grid.framesPerBeat
            )
            return .lock(Lock(
                rate: match.rate,
                effectiveBPM: match.effectiveBPM,
                alignedFrame: aligned,
                leaderBeatsPerFollowerBeat: match.leaderBeatsPerFollowerBeat
            ))
        }
    }
}

/// Smooth, bounded proportional-integral phase lock that holds a synced
/// follower onto the master's beats with tiny rate nudges instead of reseeks.
public struct PhaseLockController: Equatable {
    /// Phase errors smaller than 1.5 ms are ignored to avoid rate churn.
    public static let deadbandSeconds = 0.0015
    /// Proportional rate trim per second of phase error (10 ms -> +0.8% rate).
    public static let proportionalGain = 0.8
    /// Integral gain to cancel steady-state rate/clock mismatch over minutes.
    public static let integralGain = 0.08
    /// Anti-windup window: only integrate steady small drift (< 12 ms), not large step transients.
    public static let integralWindowSeconds = 0.012
    /// Maximum fractional rate trim around the tempo-matched base rate (±2%).
    public static let maximumTrim = 0.02
    /// Maximum accumulated integral trim (±0.5%).
    public static let maximumIntegralTrim = 0.005

    public private(set) var integralTrim: Double = 0

    public init() {}

    public mutating func reset() {
        integralTrim = 0
    }

    /// Return the nudged follower playback rate for the current signed phase error
    /// (positive = follower is behind master and needs to speed up slightly).
    public mutating func adjustedRate(
        baseRate: Double,
        phaseErrorSeconds: Double,
        dt: Double
    ) -> Double {
        guard baseRate.isFinite, baseRate > 0, phaseErrorSeconds.isFinite else {
            return baseRate
        }
        let safeDt = dt.isFinite ? min(0.25, max(0, dt)) : 0
        let absError = abs(phaseErrorSeconds)
        let effectiveError = absError <= Self.deadbandSeconds ? 0 : phaseErrorSeconds

        if safeDt > 0, effectiveError != 0, absError <= Self.integralWindowSeconds {
            integralTrim += effectiveError * Self.integralGain * safeDt
            integralTrim = min(Self.maximumIntegralTrim, max(-Self.maximumIntegralTrim, integralTrim))
        }

        let proportional = effectiveError * Self.proportionalGain
        let trim = min(Self.maximumTrim, max(-Self.maximumTrim, proportional + integralTrim))
        return baseRate * (1.0 + trim)
    }
}
