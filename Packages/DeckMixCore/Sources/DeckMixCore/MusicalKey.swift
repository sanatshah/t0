import Foundation

/// Major or minor mode for a detected key.
public enum KeyMode: String, Equatable, Sendable {
    case major
    case minor
}

/// A key as Camelot notation and a written name, for example `8A / A minor`.
public struct KeyEstimate: Equatable, Sendable {
    public let pitchClass: Int
    public let mode: KeyMode

    public init(pitchClass: Int, mode: KeyMode) {
        self.pitchClass = ((pitchClass % 12) + 12) % 12
        self.mode = mode
    }

    /// Camelot code. Major is `B`, minor is `A`.
    public var camelot: String {
        let number: Int
        switch mode {
        case .major:
            number = [8, 3, 10, 5, 12, 7, 2, 9, 4, 11, 6, 1][pitchClass]
        case .minor:
            number = [5, 12, 7, 2, 9, 4, 11, 6, 1, 8, 3, 10][pitchClass]
        }
        return "\(number)\(mode == .major ? "B" : "A")"
    }

    public var name: String {
        let note = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"][pitchClass]
        return "\(note) \(mode == .major ? "major" : "minor")"
    }

    public var label: String { "\(camelot) / \(name)" }
}

/// Chroma profile matched to the Krumhansl–Schmuckler major and minor templates.
public enum MusicalKey {
    /// C major weights, pitch class 0 is C.
    static let majorProfile: [Double] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    /// C minor weights.
    static let minorProfile: [Double] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    /// Nil when the buffer is silent. The best of the 24 rotated templates otherwise.
    public static func detect(samples: [Float], sampleRate: Double) -> KeyEstimate? {
        guard sampleRate > 1, samples.count > 1_024 else { return nil }
        let chroma = chromaVector(samples: samples, sampleRate: sampleRate)
        let energy = chroma.reduce(0, +)
        guard energy > 1e-8 else { return nil }
        var best = KeyEstimate(pitchClass: 0, mode: .major)
        var bestScore = -Double.greatestFiniteMagnitude
        for tonic in 0..<12 {
            let major = correlation(chroma, rotated(majorProfile, by: tonic))
            if major > bestScore {
                bestScore = major
                best = KeyEstimate(pitchClass: tonic, mode: .major)
            }
            let minor = correlation(chroma, rotated(minorProfile, by: tonic))
            if minor > bestScore {
                bestScore = minor
                best = KeyEstimate(pitchClass: tonic, mode: .minor)
            }
        }
        return best
    }

    static func rotated(_ profile: [Double], by tonic: Int) -> [Double] {
        (0..<12).map { profile[($0 - tonic + 12) % 12] }
    }

    static func correlation(_ a: [Double], _ b: [Double]) -> Double {
        let count = Double(min(a.count, b.count))
        guard count > 1 else { return 0 }
        let meanA = a.reduce(0, +) / count
        let meanB = b.reduce(0, +) / count
        var num = 0.0
        var denA = 0.0
        var denB = 0.0
        for index in 0..<Int(count) {
            let da = a[index] - meanA
            let db = b[index] - meanB
            num += da * db
            denA += da * da
            denB += db * db
        }
        let den = (denA * denB).squareRoot()
        return den > 0 ? num / den : 0
    }

    /// Energy in each pitch class, summed across octaves 2 through 6.
    static func chromaVector(samples: [Float], sampleRate: Double) -> [Double] {
        var chroma = [Double](repeating: 0, count: 12)
        let window = 8_192
        guard samples.count >= window else { return chroma }
        var start = 0
        var windows = 0
        while start + window <= samples.count && windows < 24 {
            let slice = Array(samples[start..<(start + window)])
            for pitch in 0..<12 {
                var sum = 0.0
                for octave in 2...6 {
                    let midi = (octave + 1) * 12 + pitch
                    let frequency = 440.0 * pow(2.0, Double(midi - 69) / 12.0)
                    guard frequency < sampleRate * 0.45 else { continue }
                    sum += goertzelPower(slice, sampleRate: sampleRate, frequency: frequency)
                }
                chroma[pitch] += sum
            }
            start += window
            windows += 1
        }
        return chroma
    }

    static func goertzelPower(_ samples: [Float], sampleRate: Double, frequency: Double) -> Double {
        let coefficient = 2.0 * cos(2.0 * Double.pi * frequency / sampleRate)
        var previous = 0.0
        var prior = 0.0
        for sample in samples {
            let next = Double(sample) + coefficient * previous - prior
            prior = previous
            previous = next
        }
        return previous * previous + prior * prior - coefficient * previous * prior
    }
}
