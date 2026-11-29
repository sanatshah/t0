import Foundation

/// One piece of audio to hand to a player node.
///
/// A looping segment describes the whole loop region, not a rotated copy.
/// `loopOffset` is how far into that region playback starts. The player buffer
/// is the region rotated so sample 0 is that offset; `LoopBufferPlan` and
/// `PlayheadMapper` agree on that layout, which is what makes the wrap
/// sample-accurate instead of "close enough for a timer".
public struct ScheduledSegment: Equatable {
    public let startFrame: Int
    public let lengthFrames: Int
    public let loops: Bool
    public let loopOffset: Int

    public init(startFrame: Int, lengthFrames: Int, loops: Bool, loopOffset: Int = 0) {
        self.startFrame = startFrame
        self.lengthFrames = lengthFrames
        self.loops = loops
        self.loopOffset = loopOffset
    }
}

public enum LoopBufferPlan {
    /// Frame ranges, in playback order, that concatenate into the looping buffer.
    /// Their lengths sum to the loop length, and the join in the middle is the
    /// musical loop point (end of region, then start of region).
    public static func slices(loop: SampleRange, offset: Int) -> [SampleRange] {
        let length = loop.lengthFrames
        guard length > 0 else { return [] }
        let clamped = min(max(0, offset), length)
        if clamped == 0 || clamped == length {
            return [loop]
        }
        return [
            SampleRange(startFrame: loop.startFrame + clamped, lengthFrames: length - clamped),
            SampleRange(startFrame: loop.startFrame, lengthFrames: clamped),
        ]
    }
}

public enum PlaybackSchedule {
    /// What to queue for a play or seek.
    ///
    /// Inside a loop, this is a single looping segment so the node can repeat
    /// a buffer with its hardware looper. Before the loop, a lead-in segment
    /// plays up to the loop and the looping buffer is already queued behind it,
    /// so the handoff is the next scheduled buffer rather than a timer.
    /// A playhead past the loop jumps to the loop start.
    public static func segments(from frame: Int, fileLength: Int, loop: SampleRange?) -> [ScheduledSegment] {
        guard fileLength > 0 else { return [] }
        let frame = min(max(0, frame), fileLength)
        if let loop, loop.lengthFrames > 0, loop.startFrame >= 0, loop.endFrame <= fileLength {
            if frame >= loop.startFrame && frame < loop.endFrame {
                return [
                    ScheduledSegment(
                        startFrame: loop.startFrame,
                        lengthFrames: loop.lengthFrames,
                        loops: true,
                        loopOffset: frame - loop.startFrame
                    ),
                ]
            }
            if frame < loop.startFrame {
                let lead = loop.startFrame - frame
                return [
                    ScheduledSegment(startFrame: frame, lengthFrames: lead, loops: false),
                    ScheduledSegment(
                        startFrame: loop.startFrame,
                        lengthFrames: loop.lengthFrames,
                        loops: true,
                        loopOffset: 0
                    ),
                ]
            }
            return [
                ScheduledSegment(
                    startFrame: loop.startFrame,
                    lengthFrames: loop.lengthFrames,
                    loops: true,
                    loopOffset: 0
                ),
            ]
        }
        guard frame < fileLength else { return [] }
        return [ScheduledSegment(startFrame: frame, lengthFrames: fileLength - frame, loops: false)]
    }
}

/// Maps "frames the player has rendered since the schedule started" back to a
/// source frame. Looping uses modulo on the last segment, so a wrapped
/// `sampleTime` and a continuously increasing one land on the same source frame.
public enum PlayheadMapper {
    public static func sourceFrame(renderedFrames: Int, schedule: [ScheduledSegment]) -> Int {
        guard let first = schedule.first else { return 0 }
        var remaining = max(0, renderedFrames)
        for (index, segment) in schedule.enumerated() {
            let isLast = index == schedule.count - 1
            let length = segment.lengthFrames
            if length <= 0 {
                if isLast { return segment.startFrame }
                continue
            }
            if segment.loops && isLast {
                return unrotate(segment: segment, position: remaining % length)
            }
            if remaining < length {
                return segment.startFrame + remaining
            }
            if isLast {
                return segment.startFrame + length - 1
            }
            remaining -= length
        }
        return first.startFrame
    }

    static func unrotate(segment: ScheduledSegment, position: Int) -> Int {
        let length = segment.lengthFrames
        guard length > 0 else { return segment.startFrame }
        let offset = min(max(0, segment.loopOffset), length)
        let rotation = offset == length ? 0 : offset
        let head = length - rotation
        if position < head {
            return segment.startFrame + rotation + position
        }
        return segment.startFrame + (position - head)
    }
}
