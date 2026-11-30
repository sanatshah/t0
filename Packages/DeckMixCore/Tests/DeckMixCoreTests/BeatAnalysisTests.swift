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
}
