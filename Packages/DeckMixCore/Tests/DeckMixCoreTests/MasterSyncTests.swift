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
}
