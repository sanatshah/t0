import Foundation

/// One channel of a meter block: RMS and the loudest sample.
public struct LevelReading: Equatable, Sendable {
    public var rms: Double
    public var peak: Double

    public init(rms: Double, peak: Double) {
        self.rms = rms
        self.peak = peak
    }

    public static let silence = LevelReading(rms: 0, peak: 0)

    /// What the bar chases. The peak keeps a short transient from disappearing
    /// into the RMS of the block.
    public var drive: Double {
        let steady = rms.isFinite ? max(0, rms) : 0
        let transient = peak.isFinite ? max(0, peak) : 0
        return max(steady, transient)
    }
}

/// Displayed meter position, plus an optional held peak.
public struct MeterEnvelope: Equatable {
    public var position: Double
    public var peak: Double
    public var holdRemaining: Double

    /// Time constant for a rising signal. Short, so a kick lights the bar on the next frame.
    public static let attackSeconds = 0.012
    /// Time constant for a falling signal.
    public static let releaseSeconds = 0.30

    public init(position: Double = 0, peak: Double = 0, holdRemaining: Double = 0) {
        self.position = position
        self.peak = peak
        self.holdRemaining = holdRemaining
    }

    /// `measuredLinear` is an amplitude (1 is full scale). `holdSeconds` of 0
    /// turns peak hold off and the peak follows the bar.
    public func advanced(measuredLinear: Double, dt: Double, holdSeconds: Double = 0) -> MeterEnvelope {
        let measured = LevelMeter.position(linear: measuredLinear)
        let step = (dt.isFinite && dt > 0) ? dt : 0
        let rising = measured >= position
        var next = MeterEnvelope.approach(
            position,
            toward: measured,
            dt: step,
            seconds: rising ? Self.attackSeconds : Self.releaseSeconds
        )
        if next < 0.015, measured < 0.015 { next = 0 }

        let held = holdSeconds.isFinite ? max(0, holdSeconds) : 0
        var nextPeak = peak
        var remaining = holdRemaining
        if held <= 0 {
            nextPeak = next
            remaining = 0
        } else if measured >= peak {
            nextPeak = measured
            remaining = held
        } else if remaining > step {
            remaining -= step
        } else {
            remaining = 0
            nextPeak = MeterEnvelope.approach(peak, toward: measured, dt: step, seconds: Self.releaseSeconds)
            if nextPeak < 0.015, measured < 0.015 { nextPeak = 0 }
        }
        return MeterEnvelope(position: next, peak: nextPeak, holdRemaining: remaining)
    }

    private static func approach(_ value: Double, toward target: Double, dt: Double, seconds: Double) -> Double {
        guard seconds > 0, dt > 0 else { return target }
        let alpha = 1 - exp(-dt / seconds)
        return value + (target - value) * alpha
    }
}

/// Pre-fader channel meter scale. Linear amplitude becomes dBFS, then a 0...1
/// position from `floorDB` up to 0 dBFS, then a count of LED segments.
public enum LevelMeter {
    /// Bottom of the bar. Quieter than this stays dark.
    public static let floorDB = -48.0
    public static let segmentCount = 12
    /// The top segments are the clip zone and draw in the accent color.
    public static let clipSegmentCount = 2

    public static func measure(_ samples: [Float]) -> LevelReading {
        guard !samples.isEmpty else { return .silence }
        return samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return .silence }
            return measure(samples: base, count: buffer.count)
        }
    }

    /// RMS and peak of one channel. Non-finite samples are ignored.
    public static func measure(samples: UnsafePointer<Float>, count: Int) -> LevelReading {
        guard count > 0 else { return .silence }
        var sum = 0.0
        var peak = 0.0
        var finite = 0
        for index in 0..<count {
            let value = Double(samples[index])
            guard value.isFinite else { continue }
            finite += 1
            let magnitude = abs(value)
            if magnitude > peak { peak = magnitude }
            sum += value * value
        }
        guard finite > 0 else { return .silence }
        let mean = sum / Double(finite)
        let rms = mean.squareRoot()
        return LevelReading(rms: rms.isFinite ? rms : 0, peak: peak)
    }

    /// dBFS. Silence and non-finite input sit below the meter floor.
    public static func decibels(linear: Double) -> Double {
        guard linear.isFinite, linear > 1e-8 else { return floorDB - 24 }
        return 20 * log10(linear)
    }

    /// 0 is the bottom of the meter, 1 is 0 dBFS. Hotter than full scale stays at 1.
    public static func position(linear: Double) -> Double {
        let db = decibels(linear: linear)
        guard db.isFinite else { return 0 }
        let span = 0 - floorDB
        let unit = (db - floorDB) / span
        guard unit.isFinite else { return 0 }
        return min(1, max(0, unit))
    }

    /// How many segments are lit, counting from the bottom.
    public static func litSegments(position: Double) -> Int {
        guard position.isFinite, position > 0 else { return 0 }
        if position >= 1 { return segmentCount }
        let scaled = position * Double(segmentCount)
        return min(segmentCount, max(0, Int(scaled.rounded(.up))))
    }

    /// True for the top clip segments. `index` 0 is the bottom of the bar.
    public static func isClipSegment(_ index: Int) -> Bool {
        index >= segmentCount - clipSegmentCount && index < segmentCount
    }
}
