import XCTest
@testable import DeckMixCore

final class TempoSyncTests: XCTestCase {
    func testMatchingTemposStayNearRateOne() {
        guard case .match(let match) = TempoSync.plan(sourceBPM: 118, targetEffectiveBPM: 124) else {
            return XCTFail("expected a match")
        }
        XCTAssertEqual(match.rate, 124.0 / 118.0, accuracy: 1e-9)
        XCTAssertEqual(match.effectiveBPM, 124, accuracy: 1e-6)
        XCTAssertEqual(match.leaderBeatsPerFollowerBeat, 1, accuracy: 1e-9)
    }

    func testHalfTimePrefersTheNearerMultiple() {
        guard case .match(let match) = TempoSync.plan(sourceBPM: 62, targetEffectiveBPM: 124) else {
            return XCTFail("expected half time to fit inside the rate clamp")
        }
        XCTAssertEqual(match.rate, 1, accuracy: 1e-9)
        XCTAssertEqual(match.effectiveBPM, 62, accuracy: 1e-6)
        XCTAssertEqual(match.leaderBeatsPerFollowerBeat, 2, accuracy: 1e-9)
    }

    func testDoubleTimePrefersTheNearerMultiple() {
        guard case .match(let match) = TempoSync.plan(sourceBPM: 124, targetEffectiveBPM: 62) else {
            return XCTFail("expected double time to fit inside the rate clamp")
        }
        XCTAssertEqual(match.rate, 1, accuracy: 1e-9)
        XCTAssertEqual(match.effectiveBPM, 124, accuracy: 1e-6)
        XCTAssertEqual(match.leaderBeatsPerFollowerBeat, 0.5, accuracy: 1e-9)
    }

    func testSeventyAgainstOneTwentyEightPlaysNearSixtyFour() {
        guard case .match(let match) = TempoSync.plan(sourceBPM: 70, targetEffectiveBPM: 128) else {
            return XCTFail("expected a half-time match")
        }
        XCTAssertEqual(match.rate, 128.0 / 70.0 / 2.0, accuracy: 1e-9)
        XCTAssertEqual(match.effectiveBPM, 64, accuracy: 1e-6)
        XCTAssertEqual(match.leaderBeatsPerFollowerBeat, 2, accuracy: 1e-9)
    }

    func testRateIsNotCompoundedWhenTheSourceTempoIsReused() {
        guard case .match(let once) = TempoSync.plan(sourceBPM: 120, targetEffectiveBPM: 126) else {
            return XCTFail("expected a match")
        }
        guard case .match(let twice) = TempoSync.plan(sourceBPM: 120, targetEffectiveBPM: 126) else {
            return XCTFail("expected a match")
        }
        XCTAssertEqual(once.rate, 1.05, accuracy: 1e-9)
        XCTAssertEqual(twice.rate, once.rate, accuracy: 1e-12)
    }

    func testSixteenPercentIsInclusiveAndJustPastItIsRefused() {
        guard case .match(let slow) = TempoSync.plan(sourceBPM: 100, targetEffectiveBPM: 84) else {
            return XCTFail("16% slow should match")
        }
        XCTAssertEqual(slow.rate, 0.84, accuracy: 1e-9)
        guard case .match(let fast) = TempoSync.plan(sourceBPM: 100, targetEffectiveBPM: 116) else {
            return XCTFail("16% fast should match")
        }
        XCTAssertEqual(fast.rate, 1.16, accuracy: 1e-9)

        guard case .outOfRange(let rate) = TempoSync.plan(sourceBPM: 100, targetEffectiveBPM: 124) else {
            return XCTFail("24% should be out of range")
        }
        XCTAssertEqual(rate, 1.24, accuracy: 1e-9)
        guard case .outOfRange(let slower) = TempoSync.plan(sourceBPM: 100, targetEffectiveBPM: 83) else {
            return XCTFail("17% slow should be out of range")
        }
        XCTAssertEqual(slower, 0.83, accuracy: 1e-9)
    }

    func testMissingTempoIsUnavailable() {
        XCTAssertEqual(TempoSync.plan(sourceBPM: 0, targetEffectiveBPM: 120), .unavailable)
        XCTAssertEqual(TempoSync.plan(sourceBPM: 120, targetEffectiveBPM: 0), .unavailable)
        XCTAssertEqual(TempoSync.plan(sourceBPM: -5, targetEffectiveBPM: 120), .unavailable)
        XCTAssertEqual(TempoSync.plan(sourceBPM: .nan, targetEffectiveBPM: 120), .unavailable)
        XCTAssertEqual(TempoSync.plan(sourceBPM: 120, targetEffectiveBPM: .infinity), .unavailable)
    }

    func testLeaderEffectiveTempoIncludesTheLeadersRate() {
        // 120 at rate 1.05 is 126. A 120 BPM follower should land on 1.05, not 1.
        let leaderEffective = 120.0 * 1.05
        guard case .match(let match) = TempoSync.plan(sourceBPM: 120, targetEffectiveBPM: leaderEffective) else {
            return XCTFail("expected a match")
        }
        XCTAssertEqual(match.rate, 1.05, accuracy: 1e-9)
        XCTAssertEqual(match.effectiveBPM, 126, accuracy: 1e-6)
    }

    func testEqualPhaseDoesNotMove() {
        let leader = deck(frame: 2_200, bpm: 120)
        let follower = deck(frame: 5_200, bpm: 120)
        let frame = PhaseSync.alignedFrame(
            follower: follower,
            leader: leader,
            leaderBeatsPerFollowerBeat: 1,
            fileLength: 20_000
        )
        XCTAssertEqual(frame, 5_200)
    }

    func testNearestPhaseNudgeCanGoBackward() {
        // 120 BPM at 1 kHz is 500 frames per beat. Follower is 100 frames ahead.
        let leader = deck(frame: 100, bpm: 120)
        let follower = deck(frame: 4_700, bpm: 120)
        let frame = PhaseSync.alignedFrame(
            follower: follower,
            leader: leader,
            leaderBeatsPerFollowerBeat: 1,
            fileLength: 20_000
        )
        XCTAssertEqual(frame, 4_600)
        XCTAssertEqual(PhaseSync.framesIntoBeat(frame, grid: grid(bpm: 120)), 100)
    }

    func testPhaseWrapsTheShortWayAcrossTheDownbeat() {
        let leader = deck(frame: 50, bpm: 120)
        let follower = deck(frame: 450, bpm: 120)
        let frame = PhaseSync.alignedFrame(
            follower: follower,
            leader: leader,
            leaderBeatsPerFollowerBeat: 1,
            fileLength: 20_000
        )
        XCTAssertEqual(frame, 550)
        XCTAssertEqual(PhaseSync.framesIntoBeat(frame, grid: grid(bpm: 120)), 50)
    }

    func testHalfTimeDownbeatsCanMeet() {
        let leader = deck(frame: 100, bpm: 120)
        let follower = deck(frame: 0, bpm: 60)
        let frame = PhaseSync.alignedFrame(
            follower: follower,
            leader: leader,
            leaderBeatsPerFollowerBeat: 2,
            fileLength: 100_000
        )
        XCTAssertEqual(frame, 100)
        XCTAssertTrue(sharesDownbeat(followerFrame: frame, followerBPM: 60, leaderFrame: 100, leaderBPM: 120))
    }

    func testDoubleTimeDownbeatsCanMeet() {
        let leader = deck(frame: 100, bpm: 60)
        let follower = deck(frame: 0, bpm: 120)
        let frame = PhaseSync.alignedFrame(
            follower: follower,
            leader: leader,
            leaderBeatsPerFollowerBeat: 0.5,
            fileLength: 100_000
        )
        XCTAssertEqual(frame, 100)
        XCTAssertTrue(sharesDownbeat(followerFrame: frame, followerBPM: 120, leaderFrame: 100, leaderBPM: 60))
    }

    func testPlaybackRateScalesBackToSourceFrames() {
        let leader = SyncDeck(frame: 1_000, bpm: 120, firstDownbeatFrame: 0, sampleRate: 44_100, rate: 1.05)
        let follower = SyncDeck(frame: 22_050, bpm: 120, firstDownbeatFrame: 0, sampleRate: 44_100, rate: 1.05)
        let frame = PhaseSync.alignedFrame(
            follower: follower,
            leader: leader,
            leaderBeatsPerFollowerBeat: 1,
            fileLength: 500_000
        )
        XCTAssertEqual(frame, 23_050)
    }

    func testNudgeWrapsInsideTheFileToPreservePhase() {
        // 120 BPM at 1 kHz is 500 frames per beat. Leader at 400 (phase 0.8),
        // follower near start at 10. Shortest move (-110 -> -100) goes past 0,
        // so it steps forward by one beat to 400 and stays dead on-beat.
        let leader = deck(frame: 400, bpm: 120)
        let follower = deck(frame: 10, bpm: 120)
        let frame = PhaseSync.alignedFrame(
            follower: follower,
            leader: leader,
            leaderBeatsPerFollowerBeat: 1,
            fileLength: 20_000
        )
        XCTAssertEqual(frame, 400)
        XCTAssertEqual(PhaseSync.framesIntoBeat(frame, grid: grid(bpm: 120)), 400)

        // Fresh track at frame 0 when master is in the second half of its beat.
        let fromZero = PhaseSync.alignedFrame(
            follower: deck(frame: 0, bpm: 120),
            leader: deck(frame: 375, bpm: 120),
            leaderBeatsPerFollowerBeat: 1,
            fileLength: 20_000
        )
        XCTAssertEqual(fromZero, 375)

        // Near the end of the file: steps back by a beat instead of clamping off-beat.
        let nearEnd = PhaseSync.alignedFrame(
            follower: deck(frame: 19_980, bpm: 120),
            leader: deck(frame: 100, bpm: 120),
            leaderBeatsPerFollowerBeat: 1,
            fileLength: 20_000
        )
        XCTAssertEqual(nearEnd, 19_600)
        XCTAssertEqual(PhaseSync.framesIntoBeat(nearEnd, grid: grid(bpm: 120)), 100)

        // Only falls back to clamping if the file is shorter than one beat.
        let tinyFile = PhaseSync.alignedFrame(
            follower: deck(frame: 10, bpm: 120),
            leader: deck(frame: 400, bpm: 120),
            leaderBeatsPerFollowerBeat: 1,
            fileLength: 200
        )
        XCTAssertEqual(tinyFile, 0)
    }

    func testPhaseErrorSecondsAccountsForPlaybackRate() {
        // 120 BPM at rate 1.08 => 129.6 BPM effective => 0.462963 s/beat.
        let sampleRate = 44_100.0
        let rate = 1.08
        let leader = SyncDeck(frame: 2_205, bpm: 120, firstDownbeatFrame: 0, sampleRate: sampleRate, rate: rate)
        let follower = SyncDeck(frame: 0, bpm: 120, firstDownbeatFrame: 0, sampleRate: sampleRate, rate: rate)
        let error = PhaseSync.phaseErrorSeconds(follower: follower, leader: leader, leaderBeatsPerFollowerBeat: 1)
        // 2205 source frames at 44100 * 1.08 frames/s = 0.05 / 1.08 = 0.046296 s.
        XCTAssertEqual(error, 0.05 / rate, accuracy: 1e-6)
    }

    func testProjectedFrameMapsRateNotOneAndWrapsLoops() {
        let sampleRate = 44_100.0
        let rate = 1.08
        let plain = PlaybackSchedule.segments(from: 10_000, fileLength: 500_000, loop: nil)
        let projected = SyncClock.projectedFrame(
            secondsAfter: 0.12,
            renderedFrames: 5_000,
            schedule: plain,
            sampleRate: sampleRate,
            rate: rate
        )
        let expectedDelta = Int((0.12 * sampleRate * rate).rounded())
        XCTAssertEqual(projected, 10_000 + 5_000 + expectedDelta)

        // Rotated loop wrapping across its boundary at rate != 1.
        let loop = SampleRange(startFrame: 20_000, lengthFrames: 4_000)
        let loopSchedule = PlaybackSchedule.segments(from: 23_500, fileLength: 500_000, loop: loop)
        let wrapped = SyncClock.projectedFrame(
            secondsAfter: 0.10,
            renderedFrames: 200,
            schedule: loopSchedule,
            sampleRate: sampleRate,
            rate: 0.92
        )
        let delta = Int((0.10 * sampleRate * 0.92).rounded())
        let expectedOffset = (3_500 + 200 + delta) % 4_000
        XCTAssertEqual(wrapped, 20_000 + expectedOffset)
    }

    func testLoopEquivalentStaysInsideAndKeepsPhase() {
        let loop = SampleRange(startFrame: 0, lengthFrames: 4_000)
        let kept = PhaseSync.closestEquivalent(to: 900, inside: loop, near: 50, framesPerBeat: 1_000)
        XCTAssertEqual(kept, 900)

        let wrapped = PhaseSync.closestEquivalent(to: -100, inside: loop, near: 50, framesPerBeat: 1_000)
        XCTAssertEqual(wrapped, 900)
        XCTAssertEqual(PhaseSync.framesIntoBeat(wrapped, grid: BeatGrid(bpm: 60, firstDownbeatFrame: 0, sampleRate: 1_000)), 900)

        let fromPastTheEnd = PhaseSync.closestEquivalent(to: 4_500, inside: loop, near: 3_900, framesPerBeat: 1_000)
        XCTAssertEqual(fromPastTheEnd, 3_500)
        XCTAssertTrue(loop.contains(fromPastTheEnd))
    }

    func testSyncedLoopLastsAsLongAsTheMatchingLeaderBeats() {
        assertLoopMatchesLeader(source: 120, target: 126, beats: 8, multiple: 1)
        assertLoopMatchesLeader(source: 60, target: 120, beats: 4, multiple: 2)
        assertLoopMatchesLeader(source: 140, target: 70, beats: 8, multiple: 0.5)
    }

    private func assertLoopMatchesLeader(source: Double, target: Double, beats: Int, multiple: Double) {
        guard case .match(let match) = TempoSync.plan(sourceBPM: source, targetEffectiveBPM: target) else {
            return XCTFail("expected \(source) against \(target) to match")
        }
        XCTAssertEqual(match.leaderBeatsPerFollowerBeat, multiple, accuracy: 1e-9)
        let sampleRate = 44_100.0
        let follower = BeatGrid(bpm: source, firstDownbeatFrame: 0, sampleRate: sampleRate)
        let leader = BeatGrid(bpm: target, firstDownbeatFrame: 0, sampleRate: sampleRate)
        let loop = follower.loop(containing: follower.framesPerBeat, beats: beats, fileLength: follower.framesPerBeat * 80)
        let length = try! XCTUnwrap(loop).lengthFrames
        XCTAssertEqual(length, follower.framesPerBeat * beats, "loop stays \(beats) source beats at the new rate")
        let heard = Double(length) / sampleRate / match.rate
        let leaderBeats = Int((Double(beats) * multiple).rounded())
        let leaderHeard = Double(leader.framesPerBeat * leaderBeats) / sampleRate
        XCTAssertEqual(heard, leaderHeard, accuracy: 2.0 / sampleRate)
    }

    private func sharesDownbeat(followerFrame: Int, followerBPM: Double, leaderFrame: Int, leaderBPM: Double) -> Bool {
        let sampleRate = 1_000.0
        let follower = grid(bpm: followerBPM)
        let leader = grid(bpm: leaderBPM)
        let followerBeat = Double(follower.framesPerBeat) / sampleRate
        let leaderBeat = Double(leader.framesPerBeat) / sampleRate
        let followerPos = Double(PhaseSync.framesIntoBeat(followerFrame, grid: follower)) / sampleRate
        let leaderPos = Double(PhaseSync.framesIntoBeat(leaderFrame, grid: leader)) / sampleRate
        func remain(_ position: Double, _ beat: Double) -> Double {
            let into = position.truncatingRemainder(dividingBy: beat)
            let positive = into >= 0 ? into : into + beat
            if positive < 1e-9 { return 0 }
            return beat - positive
        }
        let delta = abs(remain(followerPos, followerBeat) - remain(leaderPos, leaderBeat))
        let shorter = min(followerBeat, leaderBeat)
        let multiples = delta / shorter
        return delta < 0.002 || abs(multiples - multiples.rounded()) < 0.02
    }

    private func deck(frame: Int, bpm: Double, rate: Double = 1) -> SyncDeck {
        SyncDeck(frame: frame, bpm: bpm, firstDownbeatFrame: 0, sampleRate: 1_000, rate: rate)
    }

    private func grid(bpm: Double) -> BeatGrid {
        BeatGrid(bpm: bpm, firstDownbeatFrame: 0, sampleRate: 1_000)
    }
}
