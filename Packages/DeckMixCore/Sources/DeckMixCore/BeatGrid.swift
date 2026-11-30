import Foundation

/// A contiguous region of a track, in sample frames.
public struct SampleRange: Equatable {
    public let startFrame: Int
    public let lengthFrames: Int

    public init(startFrame: Int, lengthFrames: Int) {
        self.startFrame = startFrame
        self.lengthFrames = lengthFrames
    }

    public var endFrame: Int { startFrame + lengthFrames }

    /// Half-open: the frame at `endFrame` is the first sample past the region.
    public func contains(_ frame: Int) -> Bool {
        frame >= startFrame && frame < endFrame
    }
}

/// Tempo and the sample frame of beat zero.
///
/// Beat N starts at `firstDownbeatFrame + N * framesPerBeat`. N may be negative
/// after a grid nudge. `framesPerBeat` is rounded to a whole number of frames so
/// a loop of N beats is an integer length and can repeat without fractional-frame drift.
public struct BeatGrid: Equatable {
    public let bpm: Double
    public let firstDownbeatFrame: Int
    public let sampleRate: Double

    public init(bpm: Double, firstDownbeatFrame: Int, sampleRate: Double) {
        self.bpm = bpm
        self.firstDownbeatFrame = firstDownbeatFrame
        self.sampleRate = sampleRate
    }

    /// Unrounded frames per beat. Continuous phase math uses this so non-integer
    /// beat lengths (e.g. 128 BPM = 20,671.875 frames at 44.1 kHz) do not drift.
    public var exactFramesPerBeat: Double {
        guard bpm > 0, sampleRate > 0 else { return 1 }
        return sampleRate * 60.0 / bpm
    }

    public var framesPerBeat: Int {
        guard bpm > 0, sampleRate > 0 else { return 1 }
        return max(1, Int(exactFramesPerBeat.rounded()))
    }

    /// 0 at a beat, just under 1 at the frame before the next beat.
    public func phase(at frame: Int) -> Double {
        phase(atExactFrame: Double(frame))
    }

    /// Continuous beat phase in [0, 1) at a fractional source frame.
    public func phase(atExactFrame frame: Double) -> Double {
        let period = exactFramesPerBeat
        guard period > 0, period.isFinite, frame.isFinite else { return 0 }
        let remainder = (frame - Double(firstDownbeatFrame)).truncatingRemainder(dividingBy: period)
        let into = remainder >= 0 ? remainder : remainder + period
        let normalized = into / period
        return normalized >= 1 ? 0 : normalized
    }

    public func withBPM(_ bpm: Double) -> BeatGrid {
        BeatGrid(
            bpm: TempoNudge.apply(bpm: bpm, delta: 0),
            firstDownbeatFrame: firstDownbeatFrame,
            sampleRate: sampleRate
        )
    }

    /// Move beat zero by a signed number of milliseconds. Positive is later.
    public func shiftingDownbeat(byMilliseconds milliseconds: Double) -> BeatGrid {
        let frames = Int((milliseconds / 1000.0 * sampleRate).rounded())
        return BeatGrid(bpm: bpm, firstDownbeatFrame: firstDownbeatFrame + frames, sampleRate: sampleRate)
    }

    /// Move beat zero by a signed number of beats. Positive is later.
    public func shiftingDownbeat(byBeats beats: Int) -> BeatGrid {
        BeatGrid(
            bpm: bpm,
            firstDownbeatFrame: firstDownbeatFrame + beats * framesPerBeat,
            sampleRate: sampleRate
        )
    }

    /// A 4, 8, or 16 beat loop snapped so both edges sit on this grid.
    ///
    /// The loop starts at the beat that contains `frame` (the beat the playhead
    /// is already in) and runs for exactly `beats` beats. If that window hangs
    /// off the start or the end of the file, it slides by whole beats until it
    /// fits. Returns nil when a full loop cannot fit, or when `beats` is not 4, 8, or 16.
    public func loop(containing frame: Int, beats: Int, fileLength: Int) -> SampleRange? {
        guard beats == 4 || beats == 8 || beats == 16 else { return nil }
        guard bpm > 0, sampleRate > 0, fileLength > 0 else { return nil }
        let framesPerBeat = framesPerBeat
        let length = framesPerBeat * beats
        guard framesPerBeat > 0, length > 0, length <= fileLength else { return nil }

        let startBeat: Int
        if frame <= firstDownbeatFrame {
            startBeat = 0
        } else {
            startBeat = floorDiv(frame - firstDownbeatFrame, framesPerBeat)
        }
        var start = firstDownbeatFrame + startBeat * framesPerBeat

        if start < 0 {
            start += ceilDiv(-start, framesPerBeat) * framesPerBeat
        }
        if start + length > fileLength {
            let overflow = start + length - fileLength
            start -= ceilDiv(overflow, framesPerBeat) * framesPerBeat
        }
        guard start >= 0, start + length <= fileLength else { return nil }
        return SampleRange(startFrame: start, lengthFrames: length)
    }
}

func floorDiv(_ value: Int, _ divisor: Int) -> Int {
    precondition(divisor > 0)
    let quotient = value / divisor
    let remainder = value % divisor
    if remainder != 0 && value < 0 {
        return quotient - 1
    }
    return quotient
}

func ceilDiv(_ value: Int, _ divisor: Int) -> Int {
    precondition(divisor > 0)
    if value <= 0 { return 0 }
    return (value + divisor - 1) / divisor
}
