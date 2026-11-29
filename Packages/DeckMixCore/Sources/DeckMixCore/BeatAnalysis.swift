import Foundation

/// Offline tempo and beat-grid detection from mono samples.
///
/// The detector low-passes the signal, builds an energy onset envelope, and
/// picks the autocorrelation lag inside the BPM range. The grid anchor is the
/// phase of that period that lines up with the onsets, so the first beat is
/// set on load. It is meant for a kick pulse. Tracks with no drums, a long
/// silent intro, or a strong half-time feel can come back nil or on the wrong octave.
public enum BeatAnalysis {
    public struct Detection: Equatable {
        public let bpm: Double
        public let firstDownbeatFrame: Int
        public let confidence: Double

        public init(bpm: Double, firstDownbeatFrame: Int, confidence: Double) {
            self.bpm = bpm
            self.firstDownbeatFrame = firstDownbeatFrame
            self.confidence = confidence
        }
    }

    /// - Parameters:
    ///   - samples: Mono pulse-code values, nominally in -1...1.
    ///   - sampleRate: Frames per second of `samples`.
    ///   - bpmRange: Tempos the search is allowed to return.
    /// - Returns: Nil when the buffer is shorter than a few seconds or has no
    ///   repeating onset stronger than the background.
    public static func detect(
        samples: [Float],
        sampleRate: Double,
        bpmRange: ClosedRange<Double> = 70...175
    ) -> Detection? {
        guard sampleRate > 1, bpmRange.lowerBound > 0, bpmRange.upperBound > bpmRange.lowerBound else {
            return nil
        }
        let cappedCount = min(samples.count, Int(sampleRate * 120))
        guard Double(cappedCount) / sampleRate >= 3 else { return nil }
        let input = cappedCount == samples.count ? samples : Array(samples.prefix(cappedCount))

        let envelopeRate = 200.0
        let hop = max(1, Int((sampleRate / envelopeRate).rounded()))
        let bass = lowpass(input, sampleRate: sampleRate, cutoff: 150)
        let onset = onsetEnvelope(samples: input, bass: bass, hop: hop)
        guard onset.count > 8 else { return nil }

        let centered = centeredSignal(onset)
        let rate = sampleRate / Double(hop)
        let minLag = max(1, Int((rate * 60.0 / bpmRange.upperBound).rounded(.down)))
        let maxLag = min(centered.count / 2, Int((rate * 60.0 / bpmRange.lowerBound).rounded(.up)))
        guard minLag < maxLag else { return nil }

        var scores = [Float](repeating: 0, count: maxLag + 1)
        var bestLag = minLag
        var bestScore: Float = -.greatestFiniteMagnitude
        for lag in minLag...maxLag {
            let score = correlate(centered, lag: lag)
            scores[lag] = score
            if score > bestScore {
                bestScore = score
                bestLag = lag
            }
        }
        guard bestScore > 0 else { return nil }

        // Half-time lags often outscore the pulse, because every other kick
        // still lines up. Only consider moving faster than the raw winner, and
        // only when that faster lag is a real peak that the DJ-range weighting
        // prefers. Never slow a fast winner down: 174 should stay 174.
        let lag = fasterLagIfItWins(
            bestLag: bestLag,
            bestScore: bestScore,
            scores: scores,
            minLag: minLag,
            maxLag: maxLag,
            rate: rate,
            bpmRange: bpmRange
        )
        let refinedLag = parabolicLag(around: lag, scores: scores, minLag: minLag, maxLag: maxLag)
        var bpm = rate * 60.0 / refinedLag
        bpm = min(bpmRange.upperBound, max(bpmRange.lowerBound, bpm))

        let zeroLag = centered.reduce(Float(0)) { $0 + $1 * $1 } / Float(max(centered.count, 1))
        let normalized = zeroLag > 0 ? bestScore / zeroLag : 0
        let considered = (minLag...maxLag).map { scores[$0] }.sorted()
        let upper = considered[min(considered.count - 1, (considered.count * 9) / 10)]
        let contrast = (bestScore - max(upper, 0)) / bestScore
        // Noise has a flat autocorrelation, so its best lag is barely above the
        // 90th percentile and is a small fraction of the signal energy.
        guard normalized >= 0.12, contrast >= 0.35 else { return nil }
        let confidence = Double(min(1, max(0, contrast)))

        let period = max(1, Int(refinedLag.rounded()))
        let downbeatHop = downbeatHop(onset, period: period)
        let downbeat = min(input.count - 1, max(0, downbeatHop * hop))
        return Detection(bpm: bpm, firstDownbeatFrame: downbeat, confidence: min(1, max(0, confidence)))
    }

    private static func lowpass(_ samples: [Float], sampleRate: Double, cutoff: Double) -> [Float] {
        var output = [Float](repeating: 0, count: samples.count)
        let dt = 1.0 / sampleRate
        let rc = 1.0 / (2.0 * Double.pi * cutoff)
        let alpha = Float(dt / (rc + dt))
        var state: Float = 0
        for index in samples.indices {
            state += alpha * (samples[index] - state)
            output[index] = state
        }
        return output
    }

    private static func onsetEnvelope(samples: [Float], bass: [Float], hop: Int) -> [Float] {
        let frames = samples.count / hop
        guard frames > 1 else { return [] }
        var energy = [Float](repeating: 0, count: frames)
        let inverse = 1 / Float(hop)
        for frame in 0..<frames {
            let start = frame * hop
            var full: Float = 0
            var low: Float = 0
            for offset in 0..<hop {
                let sample = samples[start + offset]
                let bassSample = bass[start + offset]
                full += sample * sample
                low += bassSample * bassSample
            }
            energy[frame] = 0.35 * sqrt(full * inverse) + 0.65 * sqrt(low * inverse)
        }

        var onset = [Float](repeating: 0, count: frames)
        var peak: Float = 0
        var previous: Float = 0
        for index in 0..<frames {
            let delta = energy[index] - previous
            previous = energy[index]
            if delta > 0 {
                onset[index] = delta
                if delta > peak { peak = delta }
            }
        }
        guard peak > 0 else { return onset }
        for index in onset.indices {
            onset[index] /= peak
        }
        return onset
    }

    private static func centeredSignal(_ onset: [Float]) -> [Float] {
        let mean = onset.reduce(0, +) / Float(onset.count)
        return onset.map { $0 - mean }
    }

    private static func correlate(_ values: [Float], lag: Int) -> Float {
        guard lag > 0, lag < values.count else { return 0 }
        let count = values.count - lag
        var sum: Float = 0
        for index in 0..<count {
            sum += values[index] * values[index + lag]
        }
        return sum / Float(count)
    }

    private static func fasterLagIfItWins(
        bestLag: Int,
        bestScore: Float,
        scores: [Float],
        minLag: Int,
        maxLag: Int,
        rate: Double,
        bpmRange: ClosedRange<Double>
    ) -> Int {
        var lag = bestLag
        for _ in 0..<2 {
            let bpm = rate * 60.0 / Double(lag)
            let doubled = bpm * 2
            guard doubled <= bpmRange.upperBound + 0.01 else { break }
            let faster = max(minLag, min(maxLag, Int((rate * 60.0 / doubled).rounded())))
            guard faster < lag, faster > 0 else { break }
            let fasterScore = scores[faster]
            guard fasterScore >= bestScore * 0.5 else { break }
            let fasterBPM = rate * 60.0 / Double(faster)
            let fasterWeighted = fasterScore * tempoWeight(fasterBPM)
            let currentWeighted = scores[lag] * tempoWeight(bpm)
            if fasterWeighted >= currentWeighted {
                lag = faster
            } else {
                break
            }
        }
        return lag
    }

    /// Peaks near 124 BPM and falls off toward the edges of the search range.
    private static func tempoWeight(_ bpm: Double) -> Float {
        let distance = (bpm - 124.0) / 36.0
        return Float(exp(-0.5 * distance * distance))
    }

    /// Hop of beat zero for a comb at `period`.
    ///
    /// The phase is whichever offset lines up with the onsets across the whole
    /// clip, so one early click does not become the grid. Beat zero is then the
    /// first strong onset on that phase.
    private static func downbeatHop(_ onset: [Float], period: Int) -> Int {
        guard period > 1, onset.count > period * 2 else {
            return firstStrongOnset(onset)
        }
        var bestPhase = 0
        var bestScore: Float = -1
        for phase in 0..<period {
            var sum: Float = 0
            var count = 0
            var index = phase
            while index < onset.count {
                sum += onset[index]
                count += 1
                index += period
            }
            let score = count > 0 ? sum / Float(count) : 0
            if score > bestScore {
                bestScore = score
                bestPhase = phase
            }
        }

        let tolerance = max(2, period / 12)
        var earliest: Int?
        for index in onset.indices where onset[index] >= 0.35 {
            var delta = index - bestPhase
            delta %= period
            if delta > period / 2 { delta -= period }
            if delta < -period / 2 { delta += period }
            if abs(delta) <= tolerance, earliest == nil || index < earliest! {
                earliest = index
            }
        }
        let anchor = earliest ?? bestPhase
        let radius = min(4, max(1, period / 8))
        let start = max(0, anchor - radius)
        let end = min(onset.count - 1, anchor + radius)
        var peak = anchor
        for index in start...end where onset[index] > onset[peak] {
            peak = index
        }
        // The comb can lock onto a later kick of the same grid. Step back
        // while the previous beat still has an onset, so beat zero is the first one.
        while peak - period >= 0 {
            let previous = peak - period
            let lookStart = max(0, previous - tolerance)
            let lookEnd = min(onset.count - 1, previous + tolerance)
            var local = lookStart
            for index in lookStart...lookEnd where onset[index] > onset[local] {
                local = index
            }
            if onset[local] < 0.35 { break }
            peak = local
        }
        return peak
    }

    private static func firstStrongOnset(_ onset: [Float]) -> Int {
        let threshold: Float = 0.5
        guard let crossing = onset.firstIndex(where: { $0 >= threshold }) else {
            return onset.indices.max(by: { onset[$0] < onset[$1] }) ?? 0
        }
        let windowEnd = min(onset.count, crossing + 8)
        var best = crossing
        for index in crossing..<windowEnd where onset[index] > onset[best] {
            best = index
        }
        return best
    }

    private static func parabolicLag(around lag: Int, scores: [Float], minLag: Int, maxLag: Int) -> Double {
        guard lag > minLag, lag < maxLag else { return Double(lag) }
        let left = scores[lag - 1]
        let mid = scores[lag]
        let right = scores[lag + 1]
        let denominator = left - 2 * mid + right
        guard abs(denominator) > 1e-8 else { return Double(lag) }
        var delta = 0.5 * Double(left - right) / Double(denominator)
        delta = min(0.5, max(-0.5, delta))
        return Double(lag) + delta
    }
}
