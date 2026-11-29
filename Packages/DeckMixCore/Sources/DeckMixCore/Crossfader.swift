import Foundation

/// Equal-power crossfader. Position 0 is all deck A, 1 is all deck B.
///
/// Constant power (a² + b² = 1) keeps the middle of the throw from dipping the
/// way a linear fade does when the two songs are unrelated.
public enum Crossfader {
    public static func equalPower(position: Double) -> (a: Double, b: Double) {
        let clamped = min(1, max(0, position))
        let angle = clamped * Double.pi / 2
        return (cos(angle), sin(angle))
    }

    /// Deck faders and the crossfader, with the master fader kept separate so
    /// the app can put it on the mixer's output.
    public static func mix(
        position: Double,
        volumeA: Double,
        volumeB: Double,
        master: Double
    ) -> MixGains {
        let curve = equalPower(position: position)
        return MixGains(
            deckA: Float(clamp01(volumeA) * curve.a),
            deckB: Float(clamp01(volumeB) * curve.b),
            master: Float(clamp01(master))
        )
    }

    private static func clamp01(_ value: Double) -> Double {
        min(1, max(0, value))
    }
}

public struct MixGains: Equatable {
    public let deckA: Float
    public let deckB: Float
    public let master: Float

    public init(deckA: Float, deckB: Float, master: Float) {
        self.deckA = deckA
        self.deckB = deckB
        self.master = master
    }
}
