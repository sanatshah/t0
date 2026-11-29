import XCTest
@testable import DeckMixCore

final class EffectTimingTests: XCTestCase {
    func testBeatDivisionsAt120() {
        XCTAssertEqual(EffectTiming.seconds(beats: 1, bpm: 120), 0.5, accuracy: 1e-9)
        XCTAssertEqual(EffectTiming.seconds(fraction: .quarter, bpm: 120), 0.125, accuracy: 1e-9)
        XCTAssertEqual(EffectTiming.seconds(fraction: .half, bpm: 120), 0.25, accuracy: 1e-9)
        XCTAssertEqual(EffectTiming.seconds(fraction: .threeQuarter, bpm: 120), 0.375, accuracy: 1e-9)
        XCTAssertEqual(EffectTiming.seconds(fraction: .whole, bpm: 120), 0.5, accuracy: 1e-9)
    }

    func testTempoScalesTheRepeat() {
        XCTAssertEqual(EffectTiming.seconds(fraction: .whole, bpm: 60), 1, accuracy: 1e-9)
        XCTAssertEqual(EffectTiming.seconds(fraction: .quarter, bpm: 90), 60.0 / 90.0 / 4, accuracy: 1e-9)
        XCTAssertEqual(EffectTiming.seconds(fraction: .half, bpm: 128), 0.5 * 60.0 / 128.0, accuracy: 1e-9)
    }

    func testMissingTempoUsesTheFallback() {
        let expected = EffectTiming.seconds(beats: 1, bpm: EffectTiming.fallbackBPM)
        XCTAssertEqual(EffectTiming.seconds(beats: 1, bpm: 0), expected, accuracy: 1e-9)
        XCTAssertEqual(EffectTiming.seconds(beats: 1, bpm: -10), expected, accuracy: 1e-9)
        XCTAssertEqual(EffectTiming.seconds(beats: 1, bpm: .nan), expected, accuracy: 1e-9)
        XCTAssertEqual(EffectTiming.seconds(beats: .infinity, bpm: 120), EffectTiming.seconds(beats: 1, bpm: 120), accuracy: 1e-9)
    }

    func testVerySlowTemposStayInsideTheDelayUnit() {
        XCTAssertEqual(EffectTiming.seconds(beats: 1, bpm: 20), EffectTiming.maximumSeconds, accuracy: 1e-9)
        XCTAssertEqual(EffectTiming.seconds(beats: 0.25, bpm: 20_000), EffectTiming.minimumSeconds, accuracy: 1e-9)
    }

    func testFeedbackAndWetClamp() {
        XCTAssertEqual(EffectTiming.feedback(-1), 0, accuracy: 1e-9)
        XCTAssertEqual(EffectTiming.feedback(0.4), 0.4, accuracy: 1e-9)
        XCTAssertEqual(EffectTiming.feedback(2), EffectTiming.maximumFeedback, accuracy: 1e-9)
        XCTAssertEqual(EffectTiming.feedback(.nan), 0, accuracy: 1e-9)
        XCTAssertEqual(EffectTiming.wet(-0.2), 0, accuracy: 1e-9)
        XCTAssertEqual(EffectTiming.wet(0.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(EffectTiming.wet(4), 1, accuracy: 1e-9)
    }

    func testFractionsAreTheFourMusicalValues() {
        XCTAssertEqual(BeatFraction.allCases.map(\.beats), [0.25, 0.5, 0.75, 1])
    }
}
