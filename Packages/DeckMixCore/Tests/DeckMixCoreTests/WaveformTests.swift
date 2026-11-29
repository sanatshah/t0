import XCTest
@testable import DeckMixCore

final class WaveformTests: XCTestCase {
    func testBucketsPartitionARamp() {
        let samples = (0..<1_000).map { Float($0) }
        let waveform = Waveform.peaks(samples: samples, buckets: 40)
        XCTAssertEqual(waveform.count, 40)
        XCTAssertEqual(waveform.minimums.min(), 0)
        XCTAssertEqual(waveform.maximums.max(), 999)
        for index in 0..<(waveform.count - 1) {
            XCTAssertEqual(waveform.maximums[index] + 1, waveform.minimums[index + 1], accuracy: 0)
            XCTAssertLessThanOrEqual(waveform.minimums[index], waveform.maximums[index])
        }
    }

    func testStreamingMatchesOneShot() {
        let samples: [Float] = (0..<500).map { index in
            sin(Float(index) / 9) * (index.isMultiple(of: 2) ? 0.4 : 1)
        }
        let oneShot = Waveform.peaks(samples: samples, buckets: 17)
        var accumulator = WaveformAccumulator(totalFrames: samples.count, buckets: 17)
        accumulator.add(Array(samples.prefix(120)))
        accumulator.add(Array(samples.dropFirst(120).prefix(200)))
        accumulator.add(Array(samples.dropFirst(320)))
        XCTAssertEqual(accumulator.finish(), oneShot)
    }

    func testEmptyInputs() {
        XCTAssertEqual(Waveform.peaks(samples: [], buckets: 8), .empty)
        XCTAssertEqual(Waveform.peaks(samples: [0.2, -0.2], buckets: 0), .empty)
    }

    func testNormalizeUsesTheLouderSide() {
        let waveform = Waveform(minimums: [-0.25], maximums: [0.5]).normalized()
        XCTAssertEqual(waveform.minimums[0], -0.5, accuracy: 1e-6)
        XCTAssertEqual(waveform.maximums[0], 1, accuracy: 1e-6)
        let silent = Waveform(minimums: [0], maximums: [0]).normalized()
        XCTAssertEqual(silent.maximums[0], 0)
    }

    func testClockFormatting() {
        XCTAssertEqual(TimeFormat.clock(frames: 0, sampleRate: 44_100), "0:00")
        XCTAssertEqual(TimeFormat.clock(frames: -5, sampleRate: 44_100), "0:00")
        XCTAssertEqual(TimeFormat.clock(frames: 44_100, sampleRate: 44_100), "0:01")
        XCTAssertEqual(TimeFormat.clock(frames: 90 * 44_100, sampleRate: 44_100), "1:30")
        XCTAssertEqual(TimeFormat.clock(frames: 44_099, sampleRate: 44_100), "0:00")
    }
}
