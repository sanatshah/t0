import XCTest
@testable import DeckMixCore

final class BeatGridTests: XCTestCase {
    func testPhaseIsZeroOnTheDownbeat() {
        let grid = BeatGrid(bpm: 120, firstDownbeatFrame: 1_000, sampleRate: 1_000)
        XCTAssertEqual(grid.framesPerBeat, 500)
        XCTAssertEqual(grid.phase(at: 1_000), 0, accuracy: 1e-9)
        XCTAssertEqual(grid.phase(at: 1_250), 0.5, accuracy: 1e-9)
        XCTAssertEqual(grid.phase(at: 900), 0.8, accuracy: 1e-9)
    }

    func testBeatFlashPeaksOnTheBeat() {
        XCTAssertEqual(BeatFlash.intensity(phase: 0), 1, accuracy: 1e-9)
        XCTAssertEqual(BeatFlash.intensity(phase: 1), 1, accuracy: 1e-9)
        XCTAssertGreaterThan(BeatFlash.intensity(phase: 0.02), 0.7)
        XCTAssertLessThan(BeatFlash.intensity(phase: 0.5), 0.05)
        XCTAssertEqual(BeatFlash.intensity(phase: .nan), 0, accuracy: 1e-9)
    }

    func testFramesPerBeatRoundsToAnInteger() {
        let grid = BeatGrid(bpm: 128, firstDownbeatFrame: 0, sampleRate: 44_100)
        // 60/128 * 44100 = 20671.875
        XCTAssertEqual(grid.framesPerBeat, 20_672)

        let exact = BeatGrid(bpm: 120, firstDownbeatFrame: 0, sampleRate: 44_100)
        XCTAssertEqual(exact.framesPerBeat, 22_050)
    }

    func testLoopStartsOnTheBeatThatContainsThePlayhead() {
        let grid = BeatGrid(bpm: 120, firstDownbeatFrame: 1_000, sampleRate: 44_100)
        let beat = grid.framesPerBeat
        let playhead = 1_000 + 5 * beat + 10
        let loop = grid.loop(containing: playhead, beats: 4, fileLength: 1_000 + 40 * beat)
        XCTAssertEqual(loop, SampleRange(startFrame: 1_000 + 5 * beat, lengthFrames: 4 * beat))
        XCTAssertTrue(loop?.contains(playhead) ?? false)
        XCTAssertEqual((loop!.startFrame - grid.firstDownbeatFrame) % beat, 0)
    }

    func testEightAndSixteenBeatLengths() {
        let grid = BeatGrid(bpm: 120, firstDownbeatFrame: 0, sampleRate: 44_100)
        let file = grid.framesPerBeat * 64
        let eight = grid.loop(containing: grid.framesPerBeat * 3 + 5, beats: 8, fileLength: file)
        let sixteen = grid.loop(containing: grid.framesPerBeat * 3 + 5, beats: 16, fileLength: file)
        XCTAssertEqual(eight?.lengthFrames, grid.framesPerBeat * 8)
        XCTAssertEqual(sixteen?.lengthFrames, grid.framesPerBeat * 16)
        XCTAssertEqual(eight?.startFrame, grid.framesPerBeat * 3)
        XCTAssertEqual(sixteen?.startFrame, grid.framesPerBeat * 3)
    }

    func testPlayheadBeforeTheDownbeatStartsAtBeatZero() {
        let grid = BeatGrid(bpm: 120, firstDownbeatFrame: 5_000, sampleRate: 44_100)
        let loop = grid.loop(containing: 100, beats: 4, fileLength: grid.framesPerBeat * 20)
        XCTAssertEqual(loop?.startFrame, 5_000)
        XCTAssertEqual(loop?.lengthFrames, grid.framesPerBeat * 4)
    }

    func testLoopSlidesBackByWholeBeatsWhenItWouldRunPastTheFile() {
        let grid = BeatGrid(bpm: 120, firstDownbeatFrame: 0, sampleRate: 44_100)
        let beat = grid.framesPerBeat
        let fileLength = beat * 6
        let playhead = beat * 5 + 100
        let loop = grid.loop(containing: playhead, beats: 4, fileLength: fileLength)
        XCTAssertEqual(loop?.startFrame, beat * 2)
        XCTAssertEqual(loop?.lengthFrames, beat * 4)
        XCTAssertEqual(loop?.endFrame, fileLength)
        XCTAssertTrue(loop?.contains(playhead) ?? false)
        XCTAssertEqual(loop!.startFrame % beat, 0)
    }

    func testLoopLongerThanTheFileIsNil() {
        let grid = BeatGrid(bpm: 120, firstDownbeatFrame: 0, sampleRate: 44_100)
        let fileLength = grid.framesPerBeat * 6
        XCTAssertNil(grid.loop(containing: 0, beats: 8, fileLength: fileLength))
        XCTAssertNil(grid.loop(containing: 0, beats: 3, fileLength: fileLength * 4))
        XCTAssertNil(grid.loop(containing: 0, beats: 4, fileLength: 0))
    }

    func testNegativeDownbeatStillLandsOnTheGrid() {
        let grid = BeatGrid(bpm: 120, firstDownbeatFrame: -200, sampleRate: 1_000)
        XCTAssertEqual(grid.framesPerBeat, 500)
        let loop = grid.loop(containing: 100, beats: 4, fileLength: 5_000)
        XCTAssertNotNil(loop)
        let start = try! XCTUnwrap(loop).startFrame
        XCTAssertGreaterThanOrEqual(start, 0)
        XCTAssertEqual((start - grid.firstDownbeatFrame) % grid.framesPerBeat, 0)
        XCTAssertEqual(loop?.lengthFrames, 2_000)
    }

    func testBPMChangeKeepsTheDownbeatAndGridNudgeMovesIt() {
        let grid = BeatGrid(bpm: 120, firstDownbeatFrame: 2_000, sampleRate: 44_100)
        let nudged = grid.withBPM(128.5)
        XCTAssertEqual(nudged.bpm, 128.5)
        XCTAssertEqual(nudged.firstDownbeatFrame, 2_000)

        let later = grid.shiftingDownbeat(byMilliseconds: 10)
        XCTAssertEqual(later.firstDownbeatFrame, 2_000 + 441)
        XCTAssertEqual(later.bpm, 120)

        let oneBeat = grid.shiftingDownbeat(byBeats: -1)
        XCTAssertEqual(oneBeat.firstDownbeatFrame, 2_000 - grid.framesPerBeat)
    }

    func testBPMIsClampedIntoTheMusicalRange() {
        let grid = BeatGrid(bpm: 100, firstDownbeatFrame: 0, sampleRate: 44_100)
        XCTAssertEqual(grid.withBPM(10).bpm, 40)
        XCTAssertEqual(grid.withBPM(400).bpm, 240)
    }
}
