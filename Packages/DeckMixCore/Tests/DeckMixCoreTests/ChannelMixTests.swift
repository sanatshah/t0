import XCTest
@testable import DeckMixCore

final class ChannelMixTests: XCTestCase {
    func testChannelFadersPassThrough() {
        let gains = ChannelMix.gains(volumeA: 0.8, volumeB: 0.25)
        XCTAssertEqual(gains.deckA, 0.8, accuracy: 1e-6)
        XCTAssertEqual(gains.deckB, 0.25, accuracy: 1e-6)
    }

    func testDecksDoNotAffectEachOther() {
        let quietB = ChannelMix.gains(volumeA: 1, volumeB: 0)
        XCTAssertEqual(quietB.deckA, 1, accuracy: 1e-6)
        XCTAssertEqual(quietB.deckB, 0, accuracy: 1e-6)

        let quietA = ChannelMix.gains(volumeA: 0, volumeB: 1)
        XCTAssertEqual(quietA.deckA, 0, accuracy: 1e-6)
        XCTAssertEqual(quietA.deckB, 1, accuracy: 1e-6)
    }

    func testVolumesClamp() {
        let mixed = ChannelMix.gains(volumeA: 2, volumeB: -1)
        XCTAssertEqual(mixed.deckA, 1, accuracy: 1e-6)
        XCTAssertEqual(mixed.deckB, 0, accuracy: 1e-6)

        let broken = ChannelMix.gains(volumeA: .nan, volumeB: .infinity)
        XCTAssertEqual(broken.deckA, 0, accuracy: 1e-6)
        XCTAssertEqual(broken.deckB, 0, accuracy: 1e-6)
    }
}

final class FXAssignmentTests: XCTestCase {
    func testFactoryAssignmentAndEffectDefaults() {
        XCTAssertEqual(FXAssignment.standard, FXAssignment(fx1: .echo, fx2: .delay))
        XCTAssertEqual(FXMapping.assignment(fx1: nil, fx2: nil), .standard)
        XCTAssertEqual(EffectKind.echo.defaults, EffectParameters(division: .half, feedback: 0.7))
        XCTAssertEqual(EffectKind.delay.defaults, EffectParameters(division: .quarter, feedback: 0.35))
        XCTAssertEqual(EffectKind.allCases.map(\.title), ["Echo", "Delay"])
    }

    func testStoredValuesAndEmptySlots() {
        XCTAssertEqual(FXMapping.assignment(fx1: "delay", fx2: "echo"), FXAssignment(fx1: .delay, fx2: .echo))
        XCTAssertEqual(FXMapping.assignment(fx1: FXMapping.none, fx2: "delay"), FXAssignment(fx1: nil, fx2: .delay))
        XCTAssertEqual(FXMapping.assignment(fx1: "nope", fx2: FXMapping.none), FXAssignment(fx1: nil, fx2: nil))
        XCTAssertEqual(FXMapping.store(nil), FXMapping.none)
        XCTAssertEqual(FXMapping.store(.echo), EffectKind.echo.rawValue)
    }

    func testOneEffectCannotOccupyTwoSlots() {
        let doubled = FXMapping.assignment(fx1: "echo", fx2: "echo")
        XCTAssertEqual(doubled, FXAssignment(fx1: .echo, fx2: nil))
        let later = FXMapping.assignment(fx1: "echo", fx2: "delay", fx3: "echo", fx4: "delay")
        XCTAssertEqual(later, FXAssignment(fx1: .echo, fx2: .delay))
    }

    func testExtraSlotsStartEmptyUnlessStored() {
        XCTAssertNil(FXAssignment.standard.fx3)
        XCTAssertNil(FXAssignment.standard.fx4)
        XCTAssertEqual(FXSlotID.allCases.map(\.title), ["FX1", "FX2", "FX3", "FX4"])
        let stored = FXMapping.assignment(fx1: "echo", fx2: FXMapping.none, fx3: "delay", fx4: "none")
        XCTAssertEqual(stored, FXAssignment(fx1: .echo, fx2: nil, fx3: .delay, fx4: nil))
        XCTAssertEqual(stored.slot(of: .delay), .fx3)
    }

    func testAssigningToALaterSlotClearsTheEarlierOne() {
        let moved = FXAssignment.standard.assigning(.echo, to: .fx4)
        XCTAssertEqual(moved, FXAssignment(fx1: nil, fx2: .delay, fx4: .echo))
        XCTAssertEqual(moved.slot(of: .echo), .fx4)
        XCTAssertEqual(moved.kind(on: .fx2), .delay)
    }

    func testAssigningReplacesTheSlotAndClearsTheOldOne() {
        let start = FXAssignment.standard
        let moved = start.assigning(.echo, to: .fx2)
        XCTAssertEqual(moved, FXAssignment(fx1: nil, fx2: .echo))
        XCTAssertEqual(moved.slot(of: .echo), .fx2)
        XCTAssertNil(moved.slot(of: .delay))
        XCTAssertEqual(moved.kind(on: .fx2), .echo)

        let replaced = FXAssignment.standard.assigning(.delay, to: .fx1)
        XCTAssertEqual(replaced, FXAssignment(fx1: .delay, fx2: nil))
    }

    func testClearingASlotLeavesTheOtherAlone() {
        let cleared = FXAssignment.standard.assigning(.echo, to: nil)
        XCTAssertEqual(cleared, FXAssignment(fx1: nil, fx2: .delay))
        XCTAssertNil(cleared.slot(of: .echo))
        XCTAssertEqual(cleared.kind(on: .fx2), .delay)
    }
}
