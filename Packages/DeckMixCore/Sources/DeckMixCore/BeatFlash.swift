import Foundation

/// How bright a playing dot is across one beat. 1 on the beat, then a quick fall.
public enum BeatFlash {
    public static func intensity(phase: Double) -> Double {
        guard phase.isFinite else { return 0 }
        var wrapped = phase - floor(phase)
        if wrapped < 0 { wrapped += 1 }
        return exp(-wrapped * 10)
    }
}
