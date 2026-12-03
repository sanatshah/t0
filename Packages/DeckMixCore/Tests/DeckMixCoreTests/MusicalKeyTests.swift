import XCTest
@testable import DeckMixCore

final class MusicalKeyTests: XCTestCase {
    func testCamelotAndWrittenNames() {
        let aMinor = KeyEstimate(pitchClass: 9, mode: .minor)
        XCTAssertEqual(aMinor.camelot, "8A")
        XCTAssertEqual(aMinor.name, "A minor")
        XCTAssertEqual(aMinor.label, "8A / A minor")

        let cMajor = KeyEstimate(pitchClass: 0, mode: .major)
        XCTAssertEqual(cMajor.camelot, "8B")
        XCTAssertEqual(cMajor.name, "C major")
        XCTAssertEqual(cMajor.label, "8B / C major")

        let fSharpMinor = KeyEstimate(pitchClass: 6, mode: .minor)
        XCTAssertEqual(fSharpMinor.camelot, "11A")
        XCTAssertEqual(fSharpMinor.name, "F♯ minor")
    }

    func testMajorTriadIsCMajor() {
        let samples = triad(pitches: [60, 64, 67], sampleRate: 44_100, seconds: 2)
        let key = MusicalKey.detect(samples: samples, sampleRate: 44_100)
        XCTAssertEqual(key, KeyEstimate(pitchClass: 0, mode: .major))
    }

    func testMinorTriadIsAMinor() {
        let samples = triad(pitches: [57, 60, 64], sampleRate: 44_100, seconds: 2)
        let key = MusicalKey.detect(samples: samples, sampleRate: 44_100)
        XCTAssertEqual(key, KeyEstimate(pitchClass: 9, mode: .minor))
    }

    func testAnotherMajorKey() {
        let samples = triad(pitches: [67, 71, 74], sampleRate: 44_100, seconds: 2)
        let key = MusicalKey.detect(samples: samples, sampleRate: 44_100)
        XCTAssertEqual(key?.pitchClass, 7)
        XCTAssertEqual(key?.mode, .major)
        XCTAssertEqual(key?.label, "9B / G major")
    }

    func testSilenceHasNoKey() {
        let samples = [Float](repeating: 0, count: 44_100)
        XCTAssertNil(MusicalKey.detect(samples: samples, sampleRate: 44_100))
        XCTAssertNil(MusicalKey.detect(samples: [0, 0, 1], sampleRate: 44_100))
    }

    private func triad(pitches: [Int], sampleRate: Double, seconds: Double) -> [Float] {
        let count = Int(sampleRate * seconds)
        var samples = [Float](repeating: 0, count: count)
        for midi in pitches {
            let frequency = 440.0 * pow(2.0, Double(midi - 69) / 12.0)
            for index in 0..<count {
                let phase = 2.0 * Double.pi * frequency * Double(index) / sampleRate
                samples[index] += Float(sin(phase) * 0.3)
            }
        }
        return samples
    }
}
