import XCTest
@testable import DeckMixCore

final class ChannelFilterTests: XCTestCase {
    func testCenterIsBypassedWithNoResonance() {
        let edge = ChannelFilter.bypassWidth / 2
        for position in [0.5, 0.49, 0.51, 0.5 - edge, 0.5 + edge] {
            let curve = ChannelFilter.curve(forPosition: position)
            XCTAssertEqual(curve.side, .bypass, "position \(position)")
            XCTAssertEqual(curve.resonanceGainDB, 0, accuracy: 1e-9)
        }
    }

    func testFullLeftIsLowPassAtTheFloor() {
        let curve = ChannelFilter.curve(forPosition: 0)
        XCTAssertEqual(curve.side, .lowPass)
        XCTAssertEqual(curve.cutoffHz, ChannelFilter.lowPassFloorHz, accuracy: 1e-6)
        XCTAssertEqual(curve.resonanceGainDB, ChannelFilter.resonanceGainDB, accuracy: 1e-9)
        XCTAssertGreaterThan(curve.resonanceGainDB, 3)
        XCTAssertLessThan(curve.resonanceGainDB, 12)
    }

    func testFullRightIsHighPassAtTheCeiling() {
        let curve = ChannelFilter.curve(forPosition: 1)
        XCTAssertEqual(curve.side, .highPass)
        XCTAssertEqual(curve.cutoffHz, ChannelFilter.highPassCeilingHz, accuracy: 1e-6)
    }

    func testLowPassOpensTowardCenterAndFallsLogarithmically() {
        let near = ChannelFilter.curve(forPosition: 0.5 - ChannelFilter.bypassWidth / 2 - 0.001)
        XCTAssertEqual(near.side, .lowPass)
        XCTAssertGreaterThan(near.cutoffHz, 10_000)

        let mid = ChannelFilter.curve(forPosition: 0.25)
        let full = ChannelFilter.curve(forPosition: 0)
        XCTAssertGreaterThan(mid.cutoffHz, full.cutoffHz)
        XCTAssertLessThan(mid.cutoffHz, near.cutoffHz)

        // A log sweep is not linear in hertz: the midpoint of the throw is
        // closer to a geometric mean than to an arithmetic one.
        let geometric = sqrt(ChannelFilter.lowPassOpenHz * ChannelFilter.lowPassFloorHz)
        let arithmetic = (ChannelFilter.lowPassOpenHz + ChannelFilter.lowPassFloorHz) / 2
        XCTAssertLessThan(abs(mid.cutoffHz - geometric), abs(mid.cutoffHz - arithmetic))
    }

    func testHighPassRisesTowardTheRight() {
        let near = ChannelFilter.curve(forPosition: 0.5 + ChannelFilter.bypassWidth / 2 + 0.001)
        XCTAssertEqual(near.side, .highPass)
        XCTAssertLessThan(near.cutoffHz, 80)

        let mid = ChannelFilter.curve(forPosition: 0.75)
        let full = ChannelFilter.curve(forPosition: 1)
        XCTAssertLessThan(near.cutoffHz, mid.cutoffHz)
        XCTAssertLessThan(mid.cutoffHz, full.cutoffHz)
        XCTAssertEqual(full.cutoffHz, 8_000, accuracy: 1e-6)
    }

    func testSweepIsMonotonicOnEachSide() {
        var previous = ChannelFilter.curve(forPosition: 0).cutoffHz
        var position = 0.02
        while position < 0.5 - ChannelFilter.bypassWidth / 2 {
            let cutoff = ChannelFilter.curve(forPosition: position).cutoffHz
            XCTAssertGreaterThanOrEqual(cutoff, previous)
            previous = cutoff
            position += 0.02
        }
        previous = ChannelFilter.curve(forPosition: 0.5 + ChannelFilter.bypassWidth / 2 + 0.001).cutoffHz
        position = 0.55
        while position <= 1 {
            let cutoff = ChannelFilter.curve(forPosition: position).cutoffHz
            XCTAssertGreaterThanOrEqual(cutoff, previous)
            previous = cutoff
            position += 0.05
        }
    }

    func testBadPositionsBypass() {
        XCTAssertEqual(ChannelFilter.curve(forPosition: .nan).side, .bypass)
        XCTAssertEqual(ChannelFilter.curve(forPosition: -4).side, .lowPass)
        XCTAssertEqual(ChannelFilter.curve(forPosition: 9).side, .highPass)
        XCTAssertEqual(ChannelFilter.curve(forPosition: -4).cutoffHz, ChannelFilter.lowPassFloorHz, accuracy: 1e-6)
        XCTAssertEqual(ChannelFilter.curve(forPosition: 9).cutoffHz, ChannelFilter.highPassCeilingHz, accuracy: 1e-6)
    }
}
