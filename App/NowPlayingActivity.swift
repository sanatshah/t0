import ActivityKit
import Foundation

/// Local Live Activity. No push token. The widget extension draws it.
enum NowPlayingActivity {
    static func sync(playing: Bool, titles: String, bpm: String) {
        let state = PlaybackAttributes.ContentState(titles: titles, bpm: bpm)
        let existing = Activity<PlaybackAttributes>.activities
        if !playing {
            for activity in existing {
                Task { await activity.end(nil, dismissalPolicy: .immediate) }
            }
            return
        }
        if let current = existing.first {
            let content = ActivityContent(state: state, staleDate: nil)
            Task { await current.update(content) }
            for extra in existing.dropFirst() {
                Task { await extra.end(nil, dismissalPolicy: .immediate) }
            }
            return
        }
        Task {
            _ = try? Activity.request(
                attributes: PlaybackAttributes(),
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
        }
    }

    static func end() {
        sync(playing: false, titles: "", bpm: "")
    }
}
