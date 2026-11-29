import Foundation

/// Averages the gaps between recent taps. A gap longer than `maxInterval`
/// starts a new run, because the previous taps are no longer one tempo.
public struct TapTempo {
    public var maxInterval: Double
    public var maxTaps: Int
    public static let bpmRange: ClosedRange<Double> = 40...240

    private var taps: [Double] = []

    public init(maxInterval: Double = 2.0, maxTaps: Int = 6) {
        self.maxInterval = maxInterval
        self.maxTaps = max(2, maxTaps)
    }

    public var count: Int { taps.count }

    public mutating func reset() {
        taps.removeAll()
    }

    /// `time` is a monotonic clock in seconds. The first tap of a run returns nil.
    /// Results outside 40...240 BPM are clamped into that range.
    public mutating func registerTap(at time: Double) -> Double? {
        if let last = taps.last, time - last > maxInterval || time < last {
            taps = [time]
            return nil
        }
        taps.append(time)
        if taps.count > maxTaps {
            taps.removeFirst(taps.count - maxTaps)
        }
        guard taps.count >= 2 else { return nil }

        var total = 0.0
        for index in 1..<taps.count {
            total += taps[index] - taps[index - 1]
        }
        let average = total / Double(taps.count - 1)
        guard average > 0 else { return nil }
        return TempoNudge.apply(bpm: 60.0 / average, delta: 0)
    }
}

public enum TempoNudge {
    public static let range: ClosedRange<Double> = TapTempo.bpmRange

    public static func apply(bpm: Double, delta: Double) -> Double {
        let next = bpm + delta
        return min(range.upperBound, max(range.lowerBound, next))
    }
}
