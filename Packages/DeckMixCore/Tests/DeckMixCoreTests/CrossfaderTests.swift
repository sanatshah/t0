import XCTest
@testable import DeckMixCore

final class CrossfaderTests: XCTestCase {
    func testEndpointsAndCenter() {
        let fullA = Crossfader.equalPower(position: 0)
        XCTAssertEqual(fullA.a, 1, accuracy: 1e-12)
        XCTAssertEqual(fullA.b, 0, accuracy: 1e-12)

        let fullB = Crossfader.equalPower(position: 1)
        XCTAssertEqual(fullB.a, 0, accuracy: 1e-9)
        XCTAssertEqual(fullB.b, 1, accuracy: 1e-12)

        let center = Crossfader.equalPower(position: 0.5)
        XCTAssertEqual(center.a, center.b, accuracy: 1e-12)
        XCTAssertEqual(center.a, sqrt(0.5), accuracy: 1e-12)
    }

    func testConstantPowerAcrossTheThrow() {
        for step in 0...20 {
            let position = Double(step) / 20
            let gain = Crossfader.equalPower(position: position)
            XCTAssertEqual(gain.a * gain.a + gain.b * gain.b, 1, accuracy: 1e-9)
            XCTAssertGreaterThanOrEqual(gain.a, 0)
            XCTAssertGreaterThanOrEqual(gain.b, 0)
        }
    }

    func testCurveIsMonotonic() {
        var previousA = 2.0
        var previousB = -1.0
        for step in 0...40 {
            let gain = Crossfader.equalPower(position: Double(step) / 40)
            XCTAssertLessThanOrEqual(gain.a, previousA + 1e-12)
            XCTAssertGreaterThanOrEqual(gain.b, previousB - 1e-12)
            previousA = gain.a
            previousB = gain.b
        }
    }

    func testPositionAndVolumesClamp() {
        let low = Crossfader.equalPower(position: -0.4)
        XCTAssertEqual(low.a, 1, accuracy: 1e-12)
        let high = Crossfader.equalPower(position: 3)
        XCTAssertEqual(high.b, 1, accuracy: 1e-12)

        let mixed = Crossfader.mix(position: 0, volumeA: 2, volumeB: -1, master: 0.5)
        XCTAssertEqual(mixed.deckA, 1, accuracy: 1e-6)
        XCTAssertEqual(mixed.deckB, 0, accuracy: 1e-6)
        XCTAssertEqual(mixed.master, 0.5, accuracy: 1e-6)

        let center = Crossfader.mix(position: 0.5, volumeA: 0.8, volumeB: 0.8, master: 1)
        XCTAssertEqual(Double(center.deckA), 0.8 * sqrt(0.5), accuracy: 1e-5)
        XCTAssertEqual(center.deckA, center.deckB, accuracy: 1e-5)
    }
}
