import Foundation

/// Min/max peaks for one column of an overview waveform.
public struct Waveform: Equatable {
    public let minimums: [Float]
    public let maximums: [Float]

    public init(minimums: [Float], maximums: [Float]) {
        self.minimums = minimums
        self.maximums = maximums
    }

    public static let empty = Waveform(minimums: [], maximums: [])

    public var count: Int { minimums.count }

    public static func peaks(samples: [Float], buckets: Int) -> Waveform {
        guard buckets > 0, !samples.isEmpty else { return .empty }
        var accumulator = WaveformAccumulator(totalFrames: samples.count, buckets: buckets)
        accumulator.add(samples)
        return accumulator.finish()
    }

    /// Scales the loudest sample in either direction to 1, so a quiet file
    /// still draws a readable overview. Silence stays silence.
    public func normalized() -> Waveform {
        var peak: Float = 0
        for value in minimums where value < 0 { peak = max(peak, -value) }
        for value in maximums where value > 0 { peak = max(peak, value) }
        guard peak > 0.000_01 else { return self }
        let scale = 1 / peak
        return Waveform(
            minimums: minimums.map { $0 * scale },
            maximums: maximums.map { $0 * scale }
        )
    }
}

/// Streaming peak builder. Feed mono frames in order; `finish` uses the same
/// bucket edges as `Waveform.peaks`.
public struct WaveformAccumulator {
    public let totalFrames: Int
    public let buckets: Int

    private var minimums: [Float]
    private var maximums: [Float]
    private var filled: [Bool]
    private var seen = 0

    public init(totalFrames: Int, buckets: Int) {
        self.totalFrames = max(0, totalFrames)
        let count = max(0, buckets)
        self.buckets = count
        minimums = Array(repeating: .greatestFiniteMagnitude, count: count)
        maximums = Array(repeating: -.greatestFiniteMagnitude, count: count)
        filled = Array(repeating: false, count: count)
    }

    public mutating func add(_ samples: [Float]) {
        guard buckets > 0, totalFrames > 0 else { return }
        for sample in samples {
            if seen >= totalFrames { return }
            let bucket = min(buckets - 1, seen * buckets / totalFrames)
            if sample < minimums[bucket] { minimums[bucket] = sample }
            if sample > maximums[bucket] { maximums[bucket] = sample }
            filled[bucket] = true
            seen += 1
        }
    }

    public func finish() -> Waveform {
        var lows = [Float](repeating: 0, count: buckets)
        var highs = [Float](repeating: 0, count: buckets)
        for index in 0..<buckets where filled[index] {
            lows[index] = minimums[index]
            highs[index] = maximums[index]
        }
        return Waveform(minimums: lows, maximums: highs)
    }
}
