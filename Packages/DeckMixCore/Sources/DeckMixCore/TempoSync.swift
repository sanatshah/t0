import Foundation

/// Tempo match from one deck onto the other.
///
/// The follower's playback rate is chosen so its effective tempo
/// (source BPM times rate) lands on the nearest power-of-two multiple of the
/// leader. 62 against 124 stays near rate 1 and plays at half time, instead of
/// doubling the file. Anything past ±16% is refused and the decks are left alone.
public enum TempoSync {
    /// Largest |rate − 1| that still gets applied. 0.16 is 16%.
    public static let maximumOffset: Double = 0.16

    public struct Match: Equatable {
        /// Playback rate for the follower. 1 is the file's original speed.
        public let rate: Double
        /// Source BPM times `rate`.
        public let effectiveBPM: Double
        /// Leader beats in one follower beat. 1 is the same tempo, 2 is half time, 0.5 is double time.
        public let leaderBeatsPerFollowerBeat: Double

        public init(rate: Double, effectiveBPM: Double, leaderBeatsPerFollowerBeat: Double) {
            self.rate = rate
            self.effectiveBPM = effectiveBPM
            self.leaderBeatsPerFollowerBeat = leaderBeatsPerFollowerBeat
        }
    }

    public enum Plan: Equatable {
        case match(Match)
        /// `rate` is the closest power-of-two attempt, and it sits outside the clamp.
        case outOfRange(rate: Double)
        case unavailable
    }

    public static func plan(
        sourceBPM: Double,
        targetEffectiveBPM: Double,
        maximumOffset: Double = maximumOffset
    ) -> Plan {
        guard sourceBPM.isFinite, targetEffectiveBPM.isFinite,
              sourceBPM > 0, targetEffectiveBPM > 0,
              maximumOffset.isFinite, maximumOffset >= 0 else {
            return .unavailable
        }
        let ratio = targetEffectiveBPM / sourceBPM
        guard ratio.isFinite, ratio > 0 else { return .unavailable }

        // Among 2^k, pick the multiple that pulls the rate closest to 1.
        var bestShift = 0
        var bestRate = ratio
        var bestDistance = abs(ratio - 1)
        for shift in -4...4 {
            let factor = octave(shift)
            let rate = ratio / factor
            let distance = abs(rate - 1)
            if distance < bestDistance - 1e-12 || (abs(distance - bestDistance) <= 1e-12 && abs(shift) < abs(bestShift)) {
                bestShift = shift
                bestRate = rate
                bestDistance = distance
            }
        }
        guard bestRate.isFinite, bestRate > 0 else { return .unavailable }
        let match = Match(
            rate: bestRate,
            effectiveBPM: sourceBPM * bestRate,
            leaderBeatsPerFollowerBeat: octave(bestShift)
        )
        if abs(bestRate - 1) > maximumOffset + 1e-9 {
            return .outOfRange(rate: bestRate)
        }
        return .match(match)
    }

    private static func octave(_ shift: Int) -> Double {
        let clamped = min(4, max(-4, shift))
        if clamped >= 0 {
            return Double(1 << clamped)
        }
        return 1.0 / Double(1 << -clamped)
    }
}

/// Where a deck is, in source frames, and how fast those frames are playing.
public struct SyncDeck: Equatable {
    public let frame: Int
    public let bpm: Double
    public let firstDownbeatFrame: Int
    public let sampleRate: Double
    public let rate: Double

    public init(frame: Int, bpm: Double, firstDownbeatFrame: Int, sampleRate: Double, rate: Double) {
        self.frame = frame
        self.bpm = bpm
        self.firstDownbeatFrame = firstDownbeatFrame
        self.sampleRate = sampleRate
        self.rate = rate
    }
}

/// How far a playing follower has to be queued so its first sample meets the leader.
///
/// Sampling the leader and then calling play() starts the follower late: the
/// leader keeps moving while the player is stopped and rescheduled. The
/// follower is instead placed on a host time that is still ahead when the node
/// is queued, and aimed at the leader frame it will have reached by then.
public enum SyncClock {
    /// Long enough that the schedule call returns before this host time arrives.
    public static let scheduleLead = 0.12

    /// Source frames the leader renders during `seconds` of host time.
    /// `rate` above 1 consumes the file faster, so the frame moves further.
    public static func frame(secondsAfter seconds: Double, from frame: Int, sampleRate: Double, rate: Double) -> Int {
        guard seconds.isFinite, seconds > 0, sampleRate > 0, rate > 0 else { return frame }
        let advance = seconds * sampleRate * rate
        guard advance.isFinite else { return frame }
        let frames = Int(advance.rounded())
        return frame + frames
    }
}

/// Nudge a follower so its downbeats land on the leader's downbeats.
///
/// The move is the smallest one that shares a downbeat from now on, at most
/// half a follower beat. When the follower is at half or double time there is
/// more than one such spot per follower beat, and the nearest wins.
public enum PhaseSync {
    public static func alignedFrame(
        follower: SyncDeck,
        leader: SyncDeck,
        leaderBeatsPerFollowerBeat: Double,
        fileLength: Int
    ) -> Int {
        guard fileLength > 0 else { return 0 }
        let clampedFallback = min(max(0, follower.frame), fileLength - 1)
        guard follower.bpm > 0, leader.bpm > 0,
              follower.sampleRate > 0, leader.sampleRate > 0,
              follower.rate > 0, leader.rate > 0,
              leaderBeatsPerFollowerBeat > 0,
              follower.bpm.isFinite, leader.bpm.isFinite else {
            return clampedFallback
        }

        let followerGrid = BeatGrid(
            bpm: follower.bpm,
            firstDownbeatFrame: follower.firstDownbeatFrame,
            sampleRate: follower.sampleRate
        )
        let leaderGrid = BeatGrid(
            bpm: leader.bpm,
            firstDownbeatFrame: leader.firstDownbeatFrame,
            sampleRate: leader.sampleRate
        )
        let followerBeatFrames = followerGrid.framesPerBeat
        let leaderBeatFrames = leaderGrid.framesPerBeat
        guard followerBeatFrames > 0, leaderBeatFrames > 0 else { return clampedFallback }

        let followerBeat = Double(followerBeatFrames) / follower.sampleRate / follower.rate
        let leaderBeat = Double(leaderBeatFrames) / leader.sampleRate / leader.rate
        guard followerBeat > 0, leaderBeat > 0 else { return clampedFallback }

        let followerPos = Double(framesIntoBeat(follower.frame, grid: followerGrid)) / follower.sampleRate / follower.rate
        let leaderPos = Double(framesIntoBeat(leader.frame, grid: leaderGrid)) / leader.sampleRate / leader.rate

        let slots = max(1, Int(leaderBeatsPerFollowerBeat.rounded()))
        let quantum = followerBeat / Double(slots)
        guard quantum > 0 else { return clampedFallback }

        let base = modulo(leaderPos, quantum)
        var bestDelta = 0.0
        var bestAbs = Double.greatestFiniteMagnitude
        for step in 0..<slots {
            let target = base + Double(step) * quantum
            var delta = target - followerPos
            if delta > followerBeat / 2 { delta -= followerBeat }
            if delta < -followerBeat / 2 { delta += followerBeat }
            let distance = abs(delta)
            if distance < bestAbs - 1e-12 {
                bestAbs = distance
                bestDelta = delta
            }
        }

        let deltaFrames = Int((bestDelta * follower.sampleRate * follower.rate).rounded())
        let frame = follower.frame + deltaFrames
        return min(max(0, frame), fileLength - 1)
    }

    /// A beat-equivalent of `aligned` that stays inside `loop`, closest to `anchor`.
    ///
    /// Shifting by whole beats keeps the same phase against the leader, so a
    /// loop that is already a whole number of beats does not have to be cleared
    /// just because the shortest nudge fell outside it.
    public static func closestEquivalent(
        to aligned: Int,
        inside loop: SampleRange?,
        near anchor: Int,
        framesPerBeat: Int
    ) -> Int {
        guard let loop, loop.lengthFrames > 0, framesPerBeat > 0 else { return aligned }
        if loop.contains(aligned) { return aligned }

        let first = ceilingQuotient(loop.startFrame - aligned, framesPerBeat)
        let last = ceilingQuotient(loop.endFrame - aligned, framesPerBeat)
        var best: Int?
        var bestDistance = Int.max
        var step = first
        while step < last && step < first + 64 {
            let frame = aligned + step * framesPerBeat
            if loop.contains(frame) {
                let distance = abs(frame - anchor)
                if distance < bestDistance {
                    bestDistance = distance
                    best = frame
                }
            }
            step += 1
        }
        return best ?? aligned
    }

    static func framesIntoBeat(_ frame: Int, grid: BeatGrid) -> Int {
        let framesPerBeat = grid.framesPerBeat
        guard framesPerBeat > 0 else { return 0 }
        let remainder = (frame - grid.firstDownbeatFrame) % framesPerBeat
        return remainder >= 0 ? remainder : remainder + framesPerBeat
    }

    private static func modulo(_ value: Double, _ period: Double) -> Double {
        guard period > 0 else { return 0 }
        let remainder = value.truncatingRemainder(dividingBy: period)
        return remainder >= 0 ? remainder : remainder + period
    }

    /// Integer division rounded toward +∞. Swift's `/` already does that for
    /// negative values, because it truncates toward zero.
    private static func ceilingQuotient(_ value: Int, _ divisor: Int) -> Int {
        precondition(divisor > 0)
        if value >= 0 {
            return (value + divisor - 1) / divisor
        }
        return value / divisor
    }
}
