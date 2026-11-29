import XCTest
@testable import DeckMixCore

final class TapTempoTests: XCTestCase {
    func testTwoTapsMakeATempoAndMoreTapsAverage() {
        var tap = TapTempo()
        XCTAssertNil(tap.registerTap(at: 10))
        XCTAssertEqual(tap.registerTap(at: 10.5) ?? 0, 120, accuracy: 0.001)

        var steady = TapTempo()
        for index in 0..<5 {
            _ = steady.registerTap(at: Double(index) * 0.5)
        }
        XCTAssertEqual(steady.registerTap(at: 2.5) ?? 0, 120, accuracy: 0.001)
        XCTAssertLessThanOrEqual(steady.count, 6)
    }

    func testALongGapStartsOver() {
        var tap = TapTempo()
        XCTAssertNil(tap.registerTap(at: 0))
        XCTAssertNotNil(tap.registerTap(at: 0.5))
        XCTAssertNil(tap.registerTap(at: 3.0))
        XCTAssertEqual(tap.count, 1)
        XCTAssertEqual(tap.registerTap(at: 3.5) ?? 0, 120, accuracy: 0.001)
    }

    func testOutOfRangeTapsClamp() {
        var fast = TapTempo()
        _ = fast.registerTap(at: 0)
        XCTAssertEqual(fast.registerTap(at: 0.1) ?? 0, 240, accuracy: 0.001)

        var slow = TapTempo(maxInterval: 5)
        _ = slow.registerTap(at: 0)
        XCTAssertEqual(slow.registerTap(at: 3) ?? 0, 40, accuracy: 0.001)
    }

    func testClockGoingBackwardsResets() {
        var tap = TapTempo()
        _ = tap.registerTap(at: 5)
        _ = tap.registerTap(at: 5.5)
        XCTAssertNil(tap.registerTap(at: 5.4))
    }

    func testNudgeClamps() {
        XCTAssertEqual(TempoNudge.apply(bpm: 128, delta: 0.1), 128.1, accuracy: 1e-9)
        XCTAssertEqual(TempoNudge.apply(bpm: 239.5, delta: 1), 240, accuracy: 1e-9)
        XCTAssertEqual(TempoNudge.apply(bpm: 40.2, delta: -1), 40, accuracy: 1e-9)
    }
}
