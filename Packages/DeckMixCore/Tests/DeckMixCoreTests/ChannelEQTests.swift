import XCTest
@testable import DeckMixCore

final class ChannelEQTests: XCTestCase {
    func testEndsAndCenter() {
        XCTAssertEqual(ChannelEQ.gain(forPosition: 0), ChannelEQ.killGainDB, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.gain(forPosition: ChannelEQ.deepCutPosition), ChannelEQ.deepCutDB, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.gain(forPosition: 0.5), 0, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.gain(forPosition: 1), 6, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.position(forGain: ChannelEQ.killGainDB), 0, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.position(forGain: -26), ChannelEQ.deepCutPosition, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.position(forGain: 0), 0.5, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.position(forGain: 6), 1, accuracy: 1e-9)
    }

    func testBoostHalfIsStillThreeDecibelsAtThreeQuarters() {
        XCTAssertEqual(ChannelEQ.gain(forPosition: 0.75), 3, accuracy: 1e-9)
    }

    func testPositionAndGainRoundTrip() {
        var gain = ChannelEQ.killGainDB
        while gain <= ChannelEQ.maximumGainDB + 0.001 {
            let position = ChannelEQ.position(forGain: gain)
            XCTAssertEqual(ChannelEQ.gain(forPosition: position), gain, accuracy: 1e-6)
            gain += 1
        }
    }

    func testOutOfRangeValuesClamp() {
        XCTAssertEqual(ChannelEQ.clamped(40), 6, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.clamped(-200), ChannelEQ.killGainDB, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.clamped(.nan), 0, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.gain(forPosition: -2), ChannelEQ.killGainDB, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.gain(forPosition: 3), 6, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.gain(forPosition: .infinity), 0, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.position(forGain: 100), 1, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.position(forGain: -200), 0, accuracy: 1e-9)
    }

    func testBandFrequenciesAndMidWidth() {
        XCTAssertEqual(EQBand.low.frequency, 250)
        XCTAssertEqual(EQBand.mid.frequency, 1_000)
        XCTAssertEqual(EQBand.high.frequency, 4_500)
        XCTAssertEqual(EQBand.low.bandwidth, 0)
        XCTAssertEqual(EQBand.high.bandwidth, 0)
        XCTAssertEqual(EQBand.mid.bandwidth, 2, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(EQBand.mid.bandwidth, 1.5)
        XCTAssertLessThanOrEqual(EQBand.mid.bandwidth, 2.5)
    }
}
