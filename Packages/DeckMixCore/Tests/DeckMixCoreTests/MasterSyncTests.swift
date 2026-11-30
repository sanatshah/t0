import XCTest
@testable import DeckMixCore

final class MasterSyncTests: XCTestCase {
    func testSlaveRateAndPhaseFollowTheMaster() {
        let master = SyncDeck(frame: 100, bpm: 120, firstDownbeatFrame: 0, sampleRate: 1_000, rate: 1)
        let slave = SyncDeck(frame: 4_700, bpm: 120, firstDownbeatFrame: 0, sampleRate: 1_000, rate: 1)
        guard case .lock(let lock) = MasterSync.lock(master: master, slave: slave, slaveFileLength: 20_000) else {
            return XCTFail("expected a lock")
        }
        XCTAssertEqual(lock.rate, 1, accuracy: 1e-9)
        XCTAssertEqual(lock.effectiveBPM, 120, accuracy: 1e-6)
        XCTAssertEqual(lock.alignedFrame, 4_600)
        XCTAssertEqual(lock.leaderBeatsPerFollowerBeat, 1, accuracy: 1e-9)
    }

    func testHalfTimeSlaveStaysNearItsOwnTempo() {
        let master = SyncDeck(frame: 100, bpm: 124, firstDownbeatFrame: 0, sampleRate: 1_000, rate: 1)
        let slave = SyncDeck(frame: 0, bpm: 62, firstDownbeatFrame: 0, sampleRate: 1_000, rate: 1)
        guard case .lock(let lock) = MasterSync.lock(master: master, slave: slave, slaveFileLength: 100_000) else {
            return XCTFail("expected half time to lock")
        }
        XCTAssertEqual(lock.rate, 1, accuracy: 1e-9)
        XCTAssertEqual(lock.effectiveBPM, 62, accuracy: 1e-6)
        XCTAssertEqual(lock.leaderBeatsPerFollowerBeat, 2, accuracy: 1e-9)
        XCTAssertEqual(lock.alignedFrame, 100)
    }

    func testMasterPlaybackRateIsTheTargetTempo() {
        let master = SyncDeck(frame: 0, bpm: 120, firstDownbeatFrame: 0, sampleRate: 44_100, rate: 1.05)
        let slave = SyncDeck(frame: 0, bpm: 120, firstDownbeatFrame: 0, sampleRate: 44_100, rate: 1)
        guard case .lock(let lock) = MasterSync.lock(master: master, slave: slave, slaveFileLength: 500_000) else {
            return XCTFail("expected a lock")
        }
        XCTAssertEqual(lock.rate, 1.05, accuracy: 1e-9)
        XCTAssertEqual(lock.effectiveBPM, 126, accuracy: 1e-6)
    }

    func testFarTemposDoNotLock() {
        let master = SyncDeck(frame: 0, bpm: 124, firstDownbeatFrame: 0, sampleRate: 44_100, rate: 1)
        let slave = SyncDeck(frame: 0, bpm: 100, firstDownbeatFrame: 0, sampleRate: 44_100, rate: 1)
        guard case .outOfRange(let rate) = MasterSync.lock(master: master, slave: slave, slaveFileLength: 500_000) else {
            return XCTFail("expected the rate to be refused")
        }
        XCTAssertEqual(rate, 1.24, accuracy: 1e-9)
    }

    func testPhaseNudgeStaysInsideAnActiveLoop() {
        let master = SyncDeck(frame: 50, bpm: 120, firstDownbeatFrame: 0, sampleRate: 1_000, rate: 1)
        let slave = SyncDeck(frame: 4_450, bpm: 120, firstDownbeatFrame: 0, sampleRate: 1_000, rate: 1)
        let loop = SampleRange(startFrame: 4_000, lengthFrames: 2_000)
        guard case .lock(let lock) = MasterSync.lock(master: master, slave: slave, slaveFileLength: 20_000, loop: loop) else {
            return XCTFail("expected a lock")
        }
        XCTAssertTrue(loop.contains(lock.alignedFrame))
        XCTAssertEqual(lock.alignedFrame % 500, 50)
    }

    func testAFutureLeaderFrameKeepsTheFollowerOnTheSameBeat() {
        let sampleRate = 44_100.0
        let bpm = 120.0
        let now = 80_000
        let future = SyncClock.frame(secondsAfter: SyncClock.scheduleLead, from: now, sampleRate: sampleRate, rate: 1)
        let slave = SyncDeck(frame: 12_000, bpm: bpm, firstDownbeatFrame: 900, sampleRate: sampleRate, rate: 1)
        guard case .lock(let caughtUp) = MasterSync.lock(
            master: SyncDeck(frame: future, bpm: bpm, firstDownbeatFrame: 400, sampleRate: sampleRate, rate: 1),
            slave: slave,
            slaveFileLength: 2_000_000
        ) else {
            return XCTFail("expected a lock")
        }
        guard case .lock(let late) = MasterSync.lock(
            master: SyncDeck(frame: now, bpm: bpm, firstDownbeatFrame: 400, sampleRate: sampleRate, rate: 1),
            slave: slave,
            slaveFileLength: 2_000_000
        ) else {
            return XCTFail("expected a lock")
        }
        let grid = BeatGrid(bpm: bpm, firstDownbeatFrame: 400, sampleRate: sampleRate)
        let follower = BeatGrid(bpm: bpm, firstDownbeatFrame: 900, sampleRate: sampleRate)
        XCTAssertEqual(grid.phase(at: future), follower.phase(at: caughtUp.alignedFrame), accuracy: 1.0 / Double(grid.framesPerBeat))
        XCTAssertEqual(caughtUp.alignedFrame - late.alignedFrame, future - now)
    }

    func testLeadScalesWithTheLeadersPlaybackRate() {
        let sampleRate = 44_100.0
        let plain = SyncClock.frame(secondsAfter: 0.1, from: 1_000, sampleRate: sampleRate, rate: 1)
        let fast = SyncClock.frame(secondsAfter: 0.1, from: 1_000, sampleRate: sampleRate, rate: 1.05)
        XCTAssertEqual(plain - 1_000, Int((0.1 * sampleRate).rounded()))
        XCTAssertEqual(fast - 1_000, Int((0.1 * sampleRate * 1.05).rounded()))
        XCTAssertEqual(SyncClock.frame(secondsAfter: 0, from: 50, sampleRate: sampleRate, rate: 1), 50)
        XCTAssertEqual(SyncClock.frame(secondsAfter: .nan, from: 50, sampleRate: sampleRate, rate: 1), 50)
    }

    func testMissingTempoIsUnavailable() {
        let master = SyncDeck(frame: 0, bpm: 0, firstDownbeatFrame: 0, sampleRate: 44_100, rate: 1)
        let slave = SyncDeck(frame: 0, bpm: 120, firstDownbeatFrame: 0, sampleRate: 44_100, rate: 1)
        XCTAssertEqual(MasterSync.lock(master: master, slave: slave, slaveFileLength: 10_000), .unavailable)
        XCTAssertEqual(MasterSync.lock(master: slave, slave: master, slaveFileLength: 10_000), .unavailable)
    }

    func testExactBeatGridPhaseDoesNotDriftAtNonIntegerBeatLengths() {
        let sampleRate = 44_100.0
        let bpm = 127.3
        let grid = BeatGrid(bpm: bpm, firstDownbeatFrame: 1_234, sampleRate: sampleRate)
        let exactBeat = sampleRate * 60.0 / bpm
        // 500 beats (~3.9 minutes) into the track.
        let beat500 = 1_234 + Int((500.0 * exactBeat).rounded())
        let phase = grid.phase(at: beat500)
        let wrapped = min(phase, 1.0 - phase)
        let errorMs = wrapped * (60.0 / bpm) * 1_000.0
        XCTAssertLessThan(errorMs, 0.1, "exact phase should stay sub-0.1 ms at beat 500")
    }

    func testPhaseLockHoldsSyncOverTwoMinutesWithRealisticBPMError() {
        let sampleRate = 44_100.0
        let masterBPM = 128.0
        // Simulate a +0.15 BPM mismatch between nominal rate and actual rate
        // (e.g. slight rate/clock/loop-length discrepancy).
        let nominalSlaveBPM = 128.0
        let actualSlaveBPM = 128.15
        let baseRate = masterBPM / nominalSlaveBPM

        let dt = 1.0 / 30.0
        let totalTicks = Int(150.0 / dt) // 2.5 minutes

        // First confirm that without phase correction this drifts > 150 ms.
        var openMasterFrame = 0.0
        var openSlaveFrame = 0.0
        for _ in 0..<totalTicks {
            openMasterFrame += dt * sampleRate * 1.0
            openSlaveFrame += dt * sampleRate * baseRate
        }
        let openError = PhaseSync.phaseErrorSeconds(
            follower: SyncDeck(frame: Int(openSlaveFrame.rounded()), bpm: actualSlaveBPM, firstDownbeatFrame: 0, sampleRate: sampleRate, rate: baseRate),
            leader: SyncDeck(frame: Int(openMasterFrame.rounded()), bpm: masterBPM, firstDownbeatFrame: 0, sampleRate: sampleRate, rate: 1.0),
            leaderBeatsPerFollowerBeat: 1
        )
        XCTAssertGreaterThan(abs(openError), 0.12, "uncorrected drift over 2.5 min should be large")

        // Now run with PhaseLockController.
        var controller = PhaseLockController()
        var masterFrame = 0.0
        var slaveFrame = 0.0
        var appliedRate = baseRate
        var maxAbsError = 0.0
        for tick in 0..<totalTicks {
            masterFrame += dt * sampleRate * 1.0
            slaveFrame += dt * sampleRate * appliedRate
            let error = PhaseSync.phaseErrorSeconds(
                follower: SyncDeck(frame: Int(slaveFrame.rounded()), bpm: actualSlaveBPM, firstDownbeatFrame: 0, sampleRate: sampleRate, rate: baseRate),
                leader: SyncDeck(frame: Int(masterFrame.rounded()), bpm: masterBPM, firstDownbeatFrame: 0, sampleRate: sampleRate, rate: 1.0),
                leaderBeatsPerFollowerBeat: 1
            )
            maxAbsError = max(maxAbsError, abs(error))
            appliedRate = controller.adjustedRate(baseRate: baseRate, phaseErrorSeconds: error, dt: dt)
            XCTAssertLessThanOrEqual(abs(appliedRate / baseRate - 1.0), PhaseLockController.maximumTrim + 1e-9)
            if tick == totalTicks - 1 {
                XCTAssertLessThan(abs(error), 0.002, "steady-state phase error should stay under 2 ms")
            }
        }
        XCTAssertLessThan(maxAbsError, 0.005, "peak phase error over 2.5 min should stay under 5 ms")
    }

    func testPhaseLockConvergesFromInitialStartupOffsetAndRespectsDeadband() {
        let sampleRate = 44_100.0
        let masterBPM = 124.0
        let slaveBPM = 119.23
        guard case .match(let match) = TempoSync.plan(sourceBPM: slaveBPM, targetEffectiveBPM: masterBPM) else {
            return XCTFail("expected tempo match")
        }

        for initialOffsetMs in [25.0, -25.0] {
            var controller = PhaseLockController()
            let dt = 1.0 / 30.0
            var masterFrame = 100_000.0
            // Start follower off by initialOffsetMs (behind if positive, ahead if negative).
            var slaveFrame = 100_000.0 - (initialOffsetMs / 1_000.0) * sampleRate * match.rate
            // Align initial phase except for initialOffsetMs:
            let aligned = PhaseSync.alignedFrame(
                follower: SyncDeck(frame: 100_000, bpm: slaveBPM, firstDownbeatFrame: 0, sampleRate: sampleRate, rate: match.rate),
                leader: SyncDeck(frame: 100_000, bpm: masterBPM, firstDownbeatFrame: 0, sampleRate: sampleRate, rate: 1.0),
                leaderBeatsPerFollowerBeat: match.leaderBeatsPerFollowerBeat,
                fileLength: 10_000_000
            )
            slaveFrame = Double(aligned) - (initialOffsetMs / 1_000.0) * sampleRate * match.rate

            var appliedRate = match.rate
            var lastError = 0.0
            for _ in 0..<Int(10.0 / dt) {
                masterFrame += dt * sampleRate
                slaveFrame += dt * sampleRate * appliedRate
                lastError = PhaseSync.phaseErrorSeconds(
                    follower: SyncDeck(frame: Int(slaveFrame.rounded()), bpm: slaveBPM, firstDownbeatFrame: 0, sampleRate: sampleRate, rate: match.rate),
                    leader: SyncDeck(frame: Int(masterFrame.rounded()), bpm: masterBPM, firstDownbeatFrame: 0, sampleRate: sampleRate, rate: 1.0),
                    leaderBeatsPerFollowerBeat: match.leaderBeatsPerFollowerBeat
                )
                appliedRate = controller.adjustedRate(baseRate: match.rate, phaseErrorSeconds: lastError, dt: dt)
                XCTAssertLessThanOrEqual(abs(appliedRate / match.rate - 1.0), PhaseLockController.maximumTrim + 1e-9)
            }
            XCTAssertLessThan(abs(lastError), 0.002, "offset \(initialOffsetMs) ms should converge under 2 ms")
        }

        // Deadband check: errors <= 1.5 ms return exact baseRate.
        var fresh = PhaseLockController()
        XCTAssertEqual(fresh.adjustedRate(baseRate: 1.05, phaseErrorSeconds: 0.001, dt: 1.0 / 30.0), 1.05, accuracy: 1e-12)
        XCTAssertEqual(fresh.adjustedRate(baseRate: 1.05, phaseErrorSeconds: -0.001, dt: 1.0 / 30.0), 1.05, accuracy: 1e-12)
    }
}
