import XCTest
@testable import DeckMixCore

final class LevelMeterTests: XCTestCase {
    func testSilenceAndEmptyBlocks() {
        XCTAssertEqual(LevelMeter.measure([]), .silence)
        XCTAssertEqual(LevelMeter.measure([0, 0, 0, 0]), .silence)
        XCTAssertEqual(LevelMeter.decibels(linear: 0), LevelMeter.floorDB - 24, accuracy: 1e-9)
        XCTAssertEqual(LevelMeter.position(linear: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(LevelMeter.litSegments(position: 0), 0)
        XCTAssertEqual(LevelMeter.litSegments(position: .nan), 0)
    }

    func testNonFiniteSamplesAreIgnored() {
        let reading = LevelMeter.measure([.nan, .infinity, -.infinity, 0.25])
        XCTAssertEqual(reading.peak, 0.25, accuracy: 1e-9)
        XCTAssertEqual(reading.rms, 0.25, accuracy: 1e-9)
        XCTAssertEqual(LevelMeter.measure([.nan, .infinity]), .silence)
    }

    func testRmsPeakAndDrive() {
        let tone = LevelMeter.measure([0.5, -0.5, 0.5, -0.5])
        XCTAssertEqual(tone.rms, 0.5, accuracy: 1e-9)
        XCTAssertEqual(tone.peak, 0.5, accuracy: 1e-9)
        XCTAssertEqual(tone.drive, 0.5, accuracy: 1e-9)

        let impulse = LevelMeter.measure([0, 0, 1, 0])
        XCTAssertEqual(impulse.peak, 1, accuracy: 1e-9)
        XCTAssertEqual(impulse.rms, 0.5, accuracy: 1e-9)
        XCTAssertEqual(impulse.drive, 1, accuracy: 1e-9)
    }

    func testDecibelScale() {
        XCTAssertEqual(LevelMeter.decibels(linear: 1), 0, accuracy: 1e-9)
        XCTAssertEqual(LevelMeter.decibels(linear: 0.1), -20, accuracy: 1e-6)
        XCTAssertEqual(LevelMeter.decibels(linear: 2), 20 * log10(2), accuracy: 1e-6)
        XCTAssertLessThan(LevelMeter.decibels(linear: .nan), LevelMeter.floorDB)
    }

    func testPositionRunsFromTheFloorToFullScale() {
        XCTAssertEqual(LevelMeter.position(linear: 1), 1, accuracy: 1e-9)
        XCTAssertEqual(LevelMeter.position(linear: 2), 1, accuracy: 1e-9)
        let halfway = pow(10, LevelMeter.floorDB / 40)
        XCTAssertEqual(LevelMeter.position(linear: halfway), 0.5, accuracy: 1e-6)
        let below = pow(10, (LevelMeter.floorDB - 12) / 20)
        XCTAssertEqual(LevelMeter.position(linear: below), 0, accuracy: 1e-9)
    }

    func testSegmentsAndClipZone() {
        XCTAssertEqual(LevelMeter.segmentCount, 12)
        XCTAssertEqual(LevelMeter.litSegments(position: 1), 12)
        XCTAssertEqual(LevelMeter.litSegments(position: 0.5), 6)
        XCTAssertEqual(LevelMeter.litSegments(position: 0.01), 1)
        XCTAssertFalse(LevelMeter.isClipSegment(0))
        XCTAssertFalse(LevelMeter.isClipSegment(9))
        XCTAssertTrue(LevelMeter.isClipSegment(10))
        XCTAssertTrue(LevelMeter.isClipSegment(11))
        XCTAssertFalse(LevelMeter.isClipSegment(12))
    }

    func testAttackIsFastAndReleaseIsAbout300ms() {
        let attack = MeterEnvelope().advanced(
            measuredLinear: 1,
            dt: MeterEnvelope.attackSeconds
        )
        XCTAssertEqual(attack.position, 1 - exp(-1), accuracy: 1e-6)

        let release = MeterEnvelope(position: 1).advanced(
            measuredLinear: 0,
            dt: MeterEnvelope.releaseSeconds
        )
        XCTAssertEqual(release.position, exp(-1), accuracy: 1e-6)
        XCTAssertEqual(MeterEnvelope.releaseSeconds, 0.30, accuracy: 1e-9)
    }

    func testAQuietTailSnapsOff() {
        let settled = MeterEnvelope(position: 0.01).advanced(measuredLinear: 0, dt: 0.05)
        XCTAssertEqual(settled.position, 0, accuracy: 1e-9)
        XCTAssertEqual(LevelMeter.litSegments(position: settled.position), 0)
    }

    func testPeakHoldStaysThenFalls() {
        let struck = MeterEnvelope().advanced(measuredLinear: 1, dt: 0.001, holdSeconds: 0.5)
        XCTAssertEqual(struck.peak, 1, accuracy: 1e-9)
        XCTAssertLessThan(struck.position, 0.2)
        XCTAssertEqual(struck.holdRemaining, 0.5, accuracy: 1e-9)

        let held = struck.advanced(measuredLinear: 0, dt: 0.2, holdSeconds: 0.5)
        XCTAssertEqual(held.peak, 1, accuracy: 1e-9)
        XCTAssertEqual(held.holdRemaining, 0.3, accuracy: 1e-9)
        XCTAssertLessThan(held.position, struck.position)

        let dropped = MeterEnvelope(position: 0, peak: 1, holdRemaining: 0.01)
            .advanced(measuredLinear: 0, dt: 0.05, holdSeconds: 0.5)
        XCTAssertLessThan(dropped.peak, 1)
        XCTAssertEqual(dropped.holdRemaining, 0, accuracy: 1e-9)
    }

    func testPeakHoldCanBeTurnedOff() {
        let followed = MeterEnvelope(position: 0.8, peak: 0.8).advanced(measuredLinear: 0, dt: 0.05, holdSeconds: 0)
        XCTAssertEqual(followed.peak, followed.position, accuracy: 1e-9)
        XCTAssertEqual(followed.holdRemaining, 0, accuracy: 1e-9)
    }
}

final class FXMappingTests: XCTestCase {
    func testDefaultsAndStoredValues() {
        XCTAssertEqual(FXSlotID.fx1.defaultKind, .echo)
        XCTAssertEqual(FXSlotID.fx2.defaultKind, .delay)
        XCTAssertEqual(FXMapping.kind(stored: nil, for: .fx1), .echo)
        XCTAssertEqual(FXMapping.kind(stored: "", for: .fx2), .delay)
        XCTAssertEqual(FXMapping.kind(stored: "nope", for: .fx1), .echo)
        XCTAssertEqual(FXMapping.kind(stored: EffectKind.delay.rawValue, for: .fx1), .delay)
        XCTAssertEqual(FXMapping.kind(stored: EffectKind.echo.rawValue, for: .fx2), .echo)
    }

    func testKindsAreTheOnesTheSlotsCanRun() {
        XCTAssertEqual(EffectKind.allCases, [.echo, .delay])
        XCTAssertEqual(FXSlotID.allCases.map(\.title), ["FX1", "FX2"])
    }
}
