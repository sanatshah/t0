import ActivityKit
import Foundation

/// What the Dynamic Island and the lock screen show while a deck is playing.
/// Compiled into the app and the widget extension so both sides share one type.
struct PlaybackAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Titles of the decks that are playing, joined for display.
        var titles: String
        /// The tempo master's heard BPM, or an em dash when it has no grid.
        var bpm: String
    }
}
