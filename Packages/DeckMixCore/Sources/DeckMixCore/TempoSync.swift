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
        return frame + frameDelta(seconds: seconds, sampleRate: sampleRate, rate: rate)
    }

    /// Signed source-frame displacement over `seconds` of host time.
    public static func frameDelta(seconds: Double, sampleRate: Double, rate: Double) -> Int {
        guard seconds.isFinite, sampleRate > 0, rate > 0 else { return 0 }
        let advance = seconds * sampleRate * rate
        guard advance.isFinite else { return 0 }
        return Int(advance.rounded())
    }

    /// Project a playing deck's source frame across `seconds` of host time,
    /// respecting loops and multi-segment lead-ins in `schedule`.
    public static func projectedFrame(
        secondsAfter seconds: Double,
        renderedFrames: Int,
        schedule: [ScheduledSegment],
        sampleRate: Double,
        rate: Double
    ) -> Int {
        let delta = frameDelta(seconds: seconds, sampleRate: sampleRate, rate: rate)
        return PlayheadMapper.sourceFrame(renderedFrames: max(0, renderedFrames + delta), schedule: schedule)
    }
}

/// Nudge a follower so its downbeats land on the leader's downbeats.
///
/// The move is the smallest one that shares a downbeat from now on, at most
/// half a follower beat. When the follower is at half or double time there is
/// more than one such spot per follower beat, and the nearest wins.
public enum PhaseSync {
    /// Signed time offset in seconds by which `follower` must move forward to
    /// share beats with `leader`. Positive means the follower is behind the
    /// leader (needs to jump forward or speed up); negative means it is ahead.
    public static func phaseErrorSeconds(
        follower: SyncDeck,
        leader: SyncDeck,
        leaderBeatsPerFollowerBeat: Double
    ) -> Double {
        guard follower.bpm > 0, leader.bpm > 0,
              follower.sampleRate > 0, leader.sampleRate > 0,
              follower.rate > 0, leader.rate > 0,
              leaderBeatsPerFollowerBeat > 0,
              follower.bpm.isFinite, leader.bpm.isFinite,
              follower.rate.isFinite, leader.rate.isFinite else {
            return 0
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
        let followerBeat = followerGrid.exactFramesPerBeat / follower.sampleRate / follower.rate
        let leaderBeat = leaderGrid.exactFramesPerBeat / leader.sampleRate / leader.rate
        guard followerBeat > 0, leaderBeat > 0 else { return 0 }

        let followerPos = followerGrid.phase(at: follower.frame) * followerBeat
        let leaderPos = leaderGrid.phase(at: leader.frame) * leaderBeat

        let slots = max(1, Int(leaderBeatsPerFollowerBeat.rounded()))
        let quantum = followerBeat / Double(slots)
        guard quantum > 0 else { return 0 }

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
        return bestDelta
    }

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

        let bestDelta = phaseErrorSeconds(
            follower: follower,
            leader: leader,
            leaderBeatsPerFollowerBeat: leaderBeatsPerFollowerBeat
        )
        let deltaFrames = Int((bestDelta * follower.sampleRate * follower.rate).rounded())
        var frame = follower.frame + deltaFrames

        // Keep phase intact when the shortest move lands past the start or end
        // of the file (e.g. syncing a freshly loaded deck at frame 0 while the
        // master is in the second half of its beat) by stepping in whole quanta.
        let followerGrid = BeatGrid(
            bpm: follower.bpm,
            firstDownbeatFrame: follower.firstDownbeatFrame,
            sampleRate: follower.sampleRate
        )
        let slots = max(1, Int(leaderBeatsPerFollowerBeat.rounded()))
        let quantumFrames = followerGrid.exactFramesPerBeat / Double(slots)
        if quantumFrames >= 1 {
            if frame < 0 {
                let steps = ceil(Double(-frame) / quantumFrames)
                let candidate = frame + Int((steps * quantumFrames).rounded())
                if candidate >= 0 && candidate < fileLength {
                    frame = candidate
                }
            } else if frame >= fileLength {
                let steps = ceil(Double(frame - (fileLength - 1)) / quantumFrames)
                let candidate = frame - Int((steps * quantumFrames).rounded())
                if candidate >= 0 && candidate < fileLength {
                    frame = candidate
                }
            }
        }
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
