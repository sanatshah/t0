import XCTest
@testable import DeckMixCore

final class BeatAnalysisTests: XCTestCase {
    func testDetectsCommonTemposAndTheFirstKick() {
        let cases: [(bpm: Double, downbeatSeconds: Double)] = [
            (80, 0.20),
            (90, 0.40),
            (100, 0.10),
            (120, 0),
            (128, 0.50),
            (140, 0.25),
            (174, 0.15),
        ]
        for test in cases {
            let sampleRate = 44_100.0
            let downbeat = Int((test.downbeatSeconds * sampleRate).rounded())
            let samples = renderKicks(
                bpm: test.bpm,
                sampleRate: sampleRate,
                firstFrame: downbeat,
                bars: 6
            )
            expectTempo(samples, sampleRate: sampleRate, bpm: test.bpm, downbeat: downbeat)
        }
    }

    func testDetectsAtAnotherSampleRate() {
        let sampleRate = 48_000.0
        let downbeat = Int(sampleRate * 0.3)
        let samples = renderKicks(bpm: 126, sampleRate: sampleRate, firstFrame: downbeat, bars: 6)
        expectTempo(samples, sampleRate: sampleRate, bpm: 126, downbeat: downbeat)
    }

    func testKicksUnderAQuietNoiseFloorStillLock() {
        let sampleRate = 44_100.0
        let downbeat = Int(sampleRate * 0.2)
        var samples = renderKicks(bpm: 124, sampleRate: sampleRate, firstFrame: downbeat, bars: 6)
        var state: UInt64 = 0x1234
        for index in samples.indices {
            state = state &* 6364136223846793005 &+ 1
            let noise = Float(Int64(bitPattern: state) % 2000) / 2000
            samples[index] += noise * 0.03
        }
        expectTempo(samples, sampleRate: sampleRate, bpm: 124, downbeat: downbeat, bpmTolerance: 1.5)
    }

    func testSilenceAndShortBuffersAreNil() {
        XCTAssertNil(BeatAnalysis.detect(samples: [Float](repeating: 0, count: 44_100 * 5), sampleRate: 44_100))
        XCTAssertNil(BeatAnalysis.detect(samples: renderKicks(bpm: 120, sampleRate: 44_100, firstFrame: 0, bars: 1), sampleRate: 44_100))
        XCTAssertNil(BeatAnalysis.detect(samples: [], sampleRate: 44_100))
    }

    func testAnchorStaysWithinTenMillisecondsAcrossOffsetsIntrosAndHats() {
        let sampleRate = 44_100.0
        let limit = Int(sampleRate * 0.010)
        let offsets = [0.0, 0.013, 0.081, 0.2, 0.41, 0.55]
        for bpm in [90.0, 120.0, 128.0, 174.0] {
            for seconds in offsets {
                let downbeat = Int((seconds * sampleRate).rounded())
                let plain = renderKicks(bpm: bpm, sampleRate: sampleRate, firstFrame: downbeat, bars: 8)
                expectAnchor(plain, sampleRate: sampleRate, bpm: bpm, downbeat: downbeat, limit: limit)
                var hatted = plain
                let beatFrames = 60.0 / bpm * sampleRate
                let beats = 8 * 4
                for beat in 0..<beats {
                    let kick = downbeat + Int((Double(beat) * beatFrames).rounded())
                    addHat(&hatted, at: kick + Int((beatFrames * 0.5).rounded()), sampleRate: sampleRate)
                }
                expectAnchor(hatted, sampleRate: sampleRate, bpm: bpm, downbeat: downbeat, limit: limit)
            }
        }
        let slowAt = Int(0.25 * sampleRate)
        let slow = renderSlowKicks(bpm: 120, sampleRate: sampleRate, firstFrame: slowAt, bars: 8)
        expectAnchor(slow, sampleRate: sampleRate, bpm: 120, downbeat: slowAt, limit: limit)
    }

    func testLeadingClickDoesNotStealTheDownbeat() {
        let sampleRate = 44_100.0
        let downbeat = Int(sampleRate * 0.5)
        var samples = renderKicks(bpm: 120, sampleRate: sampleRate, firstFrame: downbeat, bars: 8)
        let clickAt = Int(sampleRate * 0.05)
        let clickLength = Int(sampleRate * 0.02)
        for index in 0..<clickLength {
            let time = Float(index) / Float(sampleRate)
            samples[clickAt + index] += exp(-time * 80) * 0.9
        }
        expectTempo(samples, sampleRate: sampleRate, bpm: 120, downbeat: downbeat)
    }

    func testNoiseDoesNotInventATempo() {
        var state: UInt64 = 7
        var samples = [Float](repeating: 0, count: 44_100 * 6)
        for index in samples.indices {
            state = state &* 6364136223846793005 &+ 1
            samples[index] = Float(Int64(bitPattern: state) % 10_000) / 10_000 - 0.5
        }
        XCTAssertNil(BeatAnalysis.detect(samples: samples, sampleRate: 44_100))
    }

    func testLongTrackPreciseBPMAndAnchorAcrossFractionalHopTempos() {
        let sampleRate = 44_100.0
        let tempos = [120.0, 124.0, 127.3, 128.0, 128.5, 132.7, 140.0]
        for bpm in tempos {
            let downbeat = Int((0.31 * sampleRate).rounded())
            // ~90 seconds of beats (matches TrackLoader's 90s analysis window).
            let bars = Int((90.0 * bpm / 60.0 / 4.0).rounded())
            let samples = renderKicks(bpm: bpm, sampleRate: sampleRate, firstFrame: downbeat, bars: bars)
            guard let result = BeatAnalysis.detect(samples: samples, sampleRate: sampleRate) else {
                XCTFail("no detection for long \(bpm) BPM track")
                continue
            }
            XCTAssertEqual(result.bpm, bpm, accuracy: 0.03, "BPM \(result.bpm) vs \(bpm)")
            let anchorErrorMs = abs(Double(result.firstDownbeatFrame - downbeat)) / sampleRate * 1_000
            XCTAssertLessThan(anchorErrorMs, 5.0, "anchor error \(anchorErrorMs) ms at \(bpm) BPM")

            // Verify the detected grid stays tight even 2 minutes into the track.
            let grid = BeatGrid(bpm: result.bpm, firstDownbeatFrame: result.firstDownbeatFrame, sampleRate: sampleRate)
            let beatAtTwoMin = Int((120.0 * bpm / 60.0).rounded())
            let trueFrameAtTwoMin = downbeat + Int((Double(beatAtTwoMin) * 60.0 / bpm * sampleRate).rounded())
            let phase = grid.phase(at: trueFrameAtTwoMin)
            let wrapped = min(phase, 1.0 - phase)
            let driftMs = wrapped * (60.0 / bpm) * 1_000
            XCTAssertLessThan(driftMs, 10.0, "grid drifted \(driftMs) ms by 2:00 at \(bpm) BPM (detected \(result.bpm))")
        }
    }

    func testOffBeatHatsAndOffBeatBassDoNotStealKickAnchor() {
        let sampleRate = 44_100.0
        let bpm = 128.0
        let downbeat = Int((0.23 * sampleRate).rounded())
        let bars = 48 // 90 seconds at 128 BPM
        var samples = renderKicks(bpm: bpm, sampleRate: sampleRate, firstFrame: downbeat, bars: bars)
        let beatFrames = 60.0 / bpm * sampleRate
        let totalBeats = bars * 4
        for beat in 0..<totalBeats {
            let kick = downbeat + Int((Double(beat) * beatFrames).rounded())
            let offBeat = kick + Int((beatFrames * 0.5).rounded())
            // Loud open hi-hat on every off-beat.
            addHat(&samples, at: offBeat, sampleRate: sampleRate)
            // Sidechained sub-bass swell peaking on the off-beat.
            addOffBeatBass(&samples, at: offBeat, durationSeconds: 0.14, sampleRate: sampleRate)
        }
        guard let result = BeatAnalysis.detect(samples: samples, sampleRate: sampleRate) else {
            return XCTFail("expected detection")
        }
        XCTAssertEqual(result.bpm, bpm, accuracy: 0.03)
        let beat = Int(beatFrames.rounded())
        let wrapped = abs(result.firstDownbeatFrame - downbeat) % beat
        let errorMs = Double(min(wrapped, beat - wrapped)) / sampleRate * 1_000
        XCTAssertLessThan(errorMs, 6.0, "locked off-beat by \(errorMs) ms (anchor \(result.firstDownbeatFrame) vs \(downbeat))")
    }

    func testDrumlessIntroBreakdownAndJitterStillLock() {
        let sampleRate = 44_100.0
        let bpm = 125.4
        let beatFrames = 60.0 / bpm * sampleRate
        let totalDuration = 90.0
        let count = Int((totalDuration * sampleRate).rounded())
        var samples = [Float](repeating: 0, count: count)
        let introOffset = Int((15.2 * sampleRate).rounded())
        let totalBeats = Int(((totalDuration - 16.0) * bpm / 60.0).rounded())
        var rng: UInt64 = 0x517cc1b727220a95
        for beat in 0..<totalBeats {
            // 16-beat breakdown in the middle with no kicks.
            if beat >= 64 && beat < 80 { continue }
            rng = rng &* 6364136223846793005 &+ 1
            let jitterMs = (Double(Int64(bitPattern: rng) % 600) / 100.0) - 3.0 // ±3 ms
            let at = introOffset + Int((Double(beat) * beatFrames + jitterMs / 1_000.0 * sampleRate).rounded())
            let clickLength = Int(sampleRate * 0.035)
            for idx in 0..<clickLength where at + idx >= 0 && at + idx < count {
                let t = Float(idx) / Float(sampleRate)
                samples[at + idx] += exp(-t * 40) * sin(2 * Float.pi * 72 * t) * 0.9
            }
        }
        guard let result = BeatAnalysis.detect(samples: samples, sampleRate: sampleRate) else {
            return XCTFail("expected detection despite intro and breakdown")
        }
        XCTAssertEqual(result.bpm, bpm, accuracy: 0.05)
        let grid = BeatGrid(bpm: result.bpm, firstDownbeatFrame: result.firstDownbeatFrame, sampleRate: sampleRate)
        let beat100 = introOffset + Int((100.0 * beatFrames).rounded())
        let phase = grid.phase(at: beat100)
        let errorMs = min(phase, 1.0 - phase) * (60.0 / bpm) * 1_000
        XCTAssertLessThan(errorMs, 8.0, "grid off by \(errorMs) ms at beat 100")
    }

    func testTwoDetectedTracksAlignPhysicallyOnBeatOne() {
        let sampleRate = 44_100.0
        let masterBPM = 124.0
        let slaveBPM = 128.0
        let masterFirst = Int((0.17 * sampleRate).rounded())
        let slaveFirst = Int((0.43 * sampleRate).rounded())

        var trackA = renderKicks(bpm: masterBPM, sampleRate: sampleRate, firstFrame: masterFirst, bars: 44)
        var trackB = renderSlowKicks(bpm: slaveBPM, sampleRate: sampleRate, firstFrame: slaveFirst, bars: 46)
        let beatA = 60.0 / masterBPM * sampleRate
        let beatB = 60.0 / slaveBPM * sampleRate
        for beat in 0..<(44 * 4) {
            let kick = masterFirst + Int((Double(beat) * beatA).rounded())
            addHat(&trackA, at: kick + Int((beatA * 0.5).rounded()), sampleRate: sampleRate)
        }
        for beat in 0..<(46 * 4) {
            let kick = slaveFirst + Int((Double(beat) * beatB).rounded())
            addHat(&trackB, at: kick + Int((beatB * 0.5).rounded()), sampleRate: sampleRate)
        }

        guard let detA = BeatAnalysis.detect(samples: trackA, sampleRate: sampleRate),
              let detB = BeatAnalysis.detect(samples: trackB, sampleRate: sampleRate) else {
            return XCTFail("both tracks should detect")
        }

        // Sync mid-track (45 s into track A, track B at 0 s — fresh load!).
        let masterFrame = Int((45.0 * sampleRate).rounded())
        guard case .lock(let lock) = MasterSync.lock(
            master: SyncDeck(frame: masterFrame, bpm: detA.bpm, firstDownbeatFrame: detA.firstDownbeatFrame, sampleRate: sampleRate, rate: 1.0),
            slave: SyncDeck(frame: 0, bpm: detB.bpm, firstDownbeatFrame: detB.firstDownbeatFrame, sampleRate: sampleRate, rate: 1.0),
            slaveFileLength: trackB.count
        ) else {
            return XCTFail("expected lock")
        }

        // Compare time-to-next-TRUE-kick for both tracks!
        let trueGridA = BeatGrid(bpm: masterBPM, firstDownbeatFrame: masterFirst, sampleRate: sampleRate)
        let trueGridB = BeatGrid(bpm: slaveBPM, firstDownbeatFrame: slaveFirst, sampleRate: sampleRate)
        let truePhaseError = PhaseSync.phaseErrorSeconds(
            follower: SyncDeck(frame: lock.alignedFrame, bpm: trueGridB.bpm, firstDownbeatFrame: trueGridB.firstDownbeatFrame, sampleRate: sampleRate, rate: lock.rate),
            leader: SyncDeck(frame: masterFrame, bpm: trueGridA.bpm, firstDownbeatFrame: trueGridA.firstDownbeatFrame, sampleRate: sampleRate, rate: 1.0),
            leaderBeatsPerFollowerBeat: lock.leaderBeatsPerFollowerBeat
        )
        XCTAssertLessThan(abs(truePhaseError) * 1_000, 6.0, "actual kicks off by \(truePhaseError * 1_000) ms from beat 1")
    }

    private func expectAnchor(
        _ samples: [Float],
        sampleRate: Double,
        bpm: Double,
        downbeat: Int,
        limit: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let result = BeatAnalysis.detect(samples: samples, sampleRate: sampleRate) else {
            XCTFail("no detection for \(bpm) at \(downbeat)", file: file, line: line)
            return
        }
        let beat = max(1, Int((60.0 / bpm * sampleRate).rounded()))
        let delta = result.firstDownbeatFrame - downbeat
        let wrapped = abs(delta) % beat
        let error = min(wrapped, beat - wrapped)
        XCTAssertLessThan(
            error,
            limit,
            "anchor \(result.firstDownbeatFrame) vs \(downbeat) (\(Double(error) / sampleRate * 1000) ms), bpm \(result.bpm)",
            file: file,
            line: line
        )
    }

    private func expectTempo(
        _ samples: [Float],
        sampleRate: Double,
        bpm: Double,
        downbeat: Int,
        bpmTolerance: Double = 1.0,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let result = BeatAnalysis.detect(samples: samples, sampleRate: sampleRate)
        guard let result else {
            XCTFail("no detection for \(bpm) BPM", file: file, line: line)
            return
        }
        XCTAssertEqual(
            result.bpm,
            bpm,
            accuracy: bpmTolerance,
            "got \(result.bpm) confidence \(result.confidence)",
            file: file,
            line: line
        )
        let tolerance = Int(sampleRate * 0.03)
        XCTAssertLessThan(
            abs(result.firstDownbeatFrame - downbeat),
            tolerance,
            "downbeat \(result.firstDownbeatFrame) vs \(downbeat), bpm \(result.bpm)",
            file: file,
            line: line
        )
        XCTAssertGreaterThan(result.confidence, 0.45, file: file, line: line)
    }

    private func renderKicks(bpm: Double, sampleRate: Double, firstFrame: Int, bars: Int) -> [Float] {
        let beatFrames = 60.0 / bpm * sampleRate
        let totalBeats = bars * 4
        let clickLength = Int(sampleRate * 0.03)
        let count = firstFrame + Int(beatFrames * Double(totalBeats)) + clickLength + 8
        var samples = [Float](repeating: 0, count: count)
        for beat in 0..<totalBeats {
            let at = firstFrame + Int((Double(beat) * beatFrames).rounded())
            guard at + clickLength < samples.count else { break }
            for index in 0..<clickLength {
                let time = Float(index) / Float(sampleRate)
                let envelope = exp(-time * 45)
                let tone = sin(2 * Float.pi * 80 * time)
                samples[at + index] += envelope * tone * 0.95
            }
        }
        return samples
    }

    private func renderSlowKicks(bpm: Double, sampleRate: Double, firstFrame: Int, bars: Int) -> [Float] {
        let beatFrames = 60.0 / bpm * sampleRate
        let totalBeats = bars * 4
        let clickLength = Int(sampleRate * 0.08)
        let count = firstFrame + Int(beatFrames * Double(totalBeats)) + clickLength
        var samples = [Float](repeating: 0, count: count)
        for beat in 0..<totalBeats {
            let at = firstFrame + Int((Double(beat) * beatFrames).rounded())
            for index in 0..<clickLength where at + index < samples.count {
                let time = Float(index) / Float(sampleRate)
                let attack: Float = min(1, time / 0.008)
                samples[at + index] += attack * exp(-time * 28) * sin(2 * Float.pi * 55 * time) * 0.9
            }
        }
        return samples
    }

    private func addHat(_ samples: inout [Float], at: Int, sampleRate: Double) {
        let length = Int(sampleRate * 0.012)
        var state = UInt64(bitPattern: Int64(at)) &* 0x9E3779B97F4A7C15
        for index in 0..<length {
            let frame = at + index
            guard frame >= 0, frame < samples.count else { continue }
            state = state &* 6364136223846793005 &+ 1
            let noise = Float(Int64(bitPattern: state % 2000)) / 1000 - 1
            let time = Float(index) / Float(sampleRate)
            samples[frame] += noise * exp(-time * 180) * 0.85
        }
    }

    private func addOffBeatBass(_ samples: inout [Float], at: Int, durationSeconds: Double, sampleRate: Double) {
        let length = Int(sampleRate * durationSeconds)
        for index in 0..<length {
            let frame = at + index
            guard frame >= 0, frame < samples.count else { continue }
            let time = Float(index) / Float(sampleRate)
            let attack = min(1, time / 0.035)
            let release = exp(-max(0, time - 0.035) * 14)
            samples[frame] += attack * release * sin(2 * Float.pi * 65 * time) * 0.35
        }
    }
}
