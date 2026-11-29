import XCTest
@testable import DeckMixCore

final class ChannelEQTests: XCTestCase {
    func testEndsAndCenter() {
        XCTAssertEqual(ChannelEQ.gain(forPosition: 0), -26, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.gain(forPosition: 0.5), 0, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.gain(forPosition: 1), 6, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.position(forGain: -26), 0, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.position(forGain: 0), 0.5, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.position(forGain: 6), 1, accuracy: 1e-9)
    }

    func testHalvesOfTheThrowAreUnevenInDecibels() {
        XCTAssertEqual(ChannelEQ.gain(forPosition: 0.25), -13, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.gain(forPosition: 0.75), 3, accuracy: 1e-9)
    }

    func testPositionAndGainRoundTrip() {
        for gain in stride(from: -26.0, through: 6.0, by: 1) {
            let position = ChannelEQ.position(forGain: gain)
            XCTAssertEqual(ChannelEQ.gain(forPosition: position), gain, accuracy: 1e-9)
        }
    }

    func testOutOfRangeValuesClamp() {
        XCTAssertEqual(ChannelEQ.clamped(40), 6, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.clamped(-80), -26, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.clamped(.nan), 0, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.gain(forPosition: -2), -26, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.gain(forPosition: 3), 6, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.gain(forPosition: .infinity), 0, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.position(forGain: 100), 1, accuracy: 1e-9)
        XCTAssertEqual(ChannelEQ.position(forGain: -100), 0, accuracy: 1e-9)
    }

    func testBandFrequenciesAndMidWidth() {
        XCTAssertEqual(EQBand.low.frequency, 100)
        XCTAssertEqual(EQBand.mid.frequency, 1_000)
        XCTAssertEqual(EQBand.high.frequency, 8_000)
        XCTAssertEqual(EQBand.low.bandwidth, 0)
        XCTAssertEqual(EQBand.high.bandwidth, 0)
        XCTAssertGreaterThanOrEqual(EQBand.mid.bandwidth, 1)
        XCTAssertLessThanOrEqual(EQBand.mid.bandwidth, 1.5)
    }
}
