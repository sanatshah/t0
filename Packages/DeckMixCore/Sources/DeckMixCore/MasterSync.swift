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
