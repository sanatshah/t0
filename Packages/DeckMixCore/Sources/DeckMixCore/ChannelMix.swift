import Foundation

/// Level into the main mix. Each channel fader is the whole of that deck's
/// gain. The mix output stays at unity, so there is no master fader and no crossfader.
public struct MixGains: Equatable, Sendable {
    public let deckA: Float
    public let deckB: Float

    public init(deckA: Float, deckB: Float) {
        self.deckA = deckA
        self.deckB = deckB
    }
}

public enum ChannelMix {
    public static func gains(volumeA: Double, volumeB: Double) -> MixGains {
        MixGains(deckA: Float(clamp01(volumeA)), deckB: Float(clamp01(volumeB)))
    }

    private static func clamp01(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }
}
