import DeckMixCore
import Foundation

enum DeckID: String, CaseIterable, Identifiable {
    case a
    case b

    var id: String { rawValue }
    var letter: String { self == .a ? "A" : "B" }
    var name: String { self == .a ? "Deck A" : "Deck B" }
}

struct DeckState {
    var title = "No track loaded"
    var fileURL: URL?
    var frameCount = 0
    var sampleRate = 44_100.0
    var waveform = Waveform.empty
    var beatGrid: BeatGrid?
    var bpmConfidence: Double?
    var isAnalyzing = false
    var isPlaying = false
    var playhead = 0
    var playStartedAt = Date.distantPast
    var volume = 0.85
    var activeLoopBeats: Int?
    var loop: SampleRange?
    var cueFrame: Int?
    var tap = TapTempo()
    var tapHint: String?

    var hasTrack: Bool { frameCount > 0 && fileURL != nil }

    var bpmText: String {
        guard let beatGrid else { return "—" }
        let digits = String(format: "%.1f", beatGrid.bpm)
        if let bpmConfidence, bpmConfidence < 0.55 {
            return digits + "?"
        }
        return digits
    }
}
