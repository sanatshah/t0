import Foundation

public enum TimeFormat {
    /// `frames` at `sampleRate` as `m:ss`, rounding down. Negative frames read as 0:00.
    public static func clock(frames: Int, sampleRate: Double) -> String {
        guard sampleRate > 0, frames > 0 else { return "0:00" }
        let totalSeconds = Int(Double(frames) / sampleRate)
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        let secondText = seconds < 10 ? "0\(seconds)" : "\(seconds)"
        return "\(minutes):\(secondText)"
    }
}
