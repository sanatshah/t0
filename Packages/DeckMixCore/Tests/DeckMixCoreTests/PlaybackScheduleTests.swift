import XCTest
@testable import DeckMixCore

final class PlaybackScheduleTests: XCTestCase {
    func testPlainPlaybackIsOneSegmentToTheEnd() {
        let segments = PlaybackSchedule.segments(from: 1_000, fileLength: 5_000, loop: nil)
        XCTAssertEqual(segments, [ScheduledSegment(startFrame: 1_000, lengthFrames: 4_000, loops: false)])
        XCTAssertEqual(PlayheadMapper.sourceFrame(renderedFrames: 0, schedule: segments), 1_000)
        XCTAssertEqual(PlayheadMapper.sourceFrame(renderedFrames: 250, schedule: segments), 1_250)
        XCTAssertEqual(PlayheadMapper.sourceFrame(renderedFrames: 9_999, schedule: segments), 4_999)
    }

    func testEmptyAndFinished() {
        XCTAssertEqual(PlaybackSchedule.segments(from: 0, fileLength: 0, loop: nil), [])
        XCTAssertEqual(PlaybackSchedule.segments(from: 20, fileLength: 20, loop: nil), [])
        XCTAssertEqual(PlayheadMapper.sourceFrame(renderedFrames: 5, schedule: []), 0)
    }

    func testInsideALoopSchedulesOneRotatedLoop() {
        let loop = SampleRange(startFrame: 1_000, lengthFrames: 400)
        let segments = PlaybackSchedule.segments(from: 1_110, fileLength: 10_000, loop: loop)
        XCTAssertEqual(segments.count, 1)
        XCTAssertEqual(segments[0].loops, true)
        XCTAssertEqual(segments[0].loopOffset, 110)
        XCTAssertEqual(segments[0].lengthFrames, 400)
    }

    func testRotatedLoopVisitsEverySourceFrameOncePerCycle() {
        let loop = SampleRange(startFrame: 1_000, lengthFrames: 400)
        let segments = PlaybackSchedule.segments(from: 1_110, fileLength: 10_000, loop: loop)
        var seen = Set<Int>()
        for rendered in 0..<400 {
            seen.insert(PlayheadMapper.sourceFrame(renderedFrames: rendered, schedule: segments))
        }
        XCTAssertEqual(seen, Set(1_000..<1_400))
        let last = PlayheadMapper.sourceFrame(renderedFrames: 399, schedule: segments)
        let wrapped = PlayheadMapper.sourceFrame(renderedFrames: 400, schedule: segments)
        XCTAssertEqual(wrapped, PlayheadMapper.sourceFrame(renderedFrames: 0, schedule: segments))
        XCTAssertNotEqual(last, wrapped)
    }

    func testBufferPlanMatchesThePlayheadMap() {
        let loop = SampleRange(startFrame: 1_000, lengthFrames: 400)
        let offset = 110
        let slices = LoopBufferPlan.slices(loop: loop, offset: offset)
        var bufferFrames: [Int] = []
        for slice in slices {
            bufferFrames.append(contentsOf: slice.startFrame..<(slice.startFrame + slice.lengthFrames))
        }
        XCTAssertEqual(bufferFrames.count, loop.lengthFrames)
        let segment = ScheduledSegment(
            startFrame: loop.startFrame,
            lengthFrames: loop.lengthFrames,
            loops: true,
            loopOffset: offset
        )
        for index in 0..<loop.lengthFrames {
            XCTAssertEqual(
                PlayheadMapper.sourceFrame(renderedFrames: index, schedule: [segment]),
                bufferFrames[index],
                "frame \(index)"
            )
        }
    }

    func testZeroOffsetIsTheUnrotatedRegion() {
        let loop = SampleRange(startFrame: 50, lengthFrames: 80)
        XCTAssertEqual(LoopBufferPlan.slices(loop: loop, offset: 0), [loop])
        XCTAssertEqual(LoopBufferPlan.slices(loop: loop, offset: 80), [loop])
    }

    func testLeadInHandsOffWithoutSkippingAFrame() {
        let loop = SampleRange(startFrame: 150, lengthFrames: 400)
        let segments = PlaybackSchedule.segments(from: 100, fileLength: 5_000, loop: loop)
        XCTAssertEqual(segments.count, 2)
        XCTAssertFalse(segments[0].loops)
        XCTAssertEqual(segments[0].lengthFrames, 50)
        XCTAssertTrue(segments[1].loops)
        XCTAssertEqual(PlayheadMapper.sourceFrame(renderedFrames: 0, schedule: segments), 100)
        XCTAssertEqual(PlayheadMapper.sourceFrame(renderedFrames: 49, schedule: segments), 149)
        XCTAssertEqual(PlayheadMapper.sourceFrame(renderedFrames: 50, schedule: segments), 150)
        XCTAssertEqual(PlayheadMapper.sourceFrame(renderedFrames: 449, schedule: segments), 549)
        XCTAssertEqual(PlayheadMapper.sourceFrame(renderedFrames: 450, schedule: segments), 150)
    }

    func testPlayheadPastTheLoopJumpsToTheLoopStart() {
        let loop = SampleRange(startFrame: 100, lengthFrames: 40)
        let segments = PlaybackSchedule.segments(from: 900, fileLength: 1_000, loop: loop)
        XCTAssertEqual(segments, [
            ScheduledSegment(startFrame: 100, lengthFrames: 40, loops: true, loopOffset: 0),
        ])
    }

    func testALoopThatDoesNotFitInTheFileIsIgnored() {
        let loop = SampleRange(startFrame: 10, lengthFrames: 50)
        let segments = PlaybackSchedule.segments(from: 0, fileLength: 40, loop: loop)
        XCTAssertEqual(segments, [ScheduledSegment(startFrame: 0, lengthFrames: 40, loops: false)])
    }
}
