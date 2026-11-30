import DeckMixCore
import Foundation

enum DeckID: String, CaseIterable, Identifiable {
    case a
    case b

    var id: String { rawValue }
    var letter: String { self == .a ? "A" : "B" }
    var name: String { self == .a ? "Deck A" : "Deck B" }
    var other: DeckID { self == .a ? .b : .a }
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
    /// Decibels. 0 is flat. The knobs run from a deep cut up to a small boost.
    var lowGain = ChannelEQ.unityGainDB
    var midGain = ChannelEQ.unityGainDB
    var highGain = ChannelEQ.unityGainDB
    /// Post-fader sends. Off stops new audio into the effect; it does not clear the tail.
    var echoSend = false
    var delaySend = false
    /// 0 is full low-pass, 0.5 is bypass, 1 is full high-pass.
    var filterPosition = ChannelFilter.centerPosition
    /// Xone-style filter assign. Off takes the filter out of the circuit.
    var filterEnabled = true
    var activeLoopBeats: Int?
    var loop: SampleRange?
    var cueFrame: Int?
    var tap = TapTempo()
    var tapHint: String?
    /// 1 plays the file at its original speed. Sync writes this; nudging the grid does not.
    var playbackRate = 1.0

    var hasTrack: Bool { frameCount > 0 && fileURL != nil }

    /// Tempo the deck is actually playing: grid BPM times `playbackRate`.
    var effectiveBPM: Double? {
        guard let beatGrid, beatGrid.bpm > 0, playbackRate > 0 else { return nil }
        return beatGrid.bpm * playbackRate
    }

    var bpmText: String {
        guard let beatGrid else { return "—" }
        let digits = String(format: "%.1f", beatGrid.bpm)
        if let bpmConfidence, bpmConfidence < 0.55 {
            return digits + "?"
        }
        return digits
    }

    var heardBPMText: String {
        guard let effectiveBPM else { return "—" }
        return Self.formatBPM(effectiveBPM)
    }

    func gain(_ band: EQBand) -> Double {
        switch band {
        case .low: return lowGain
        case .mid: return midGain
        case .high: return highGain
        }
    }

    static func formatBPM(_ bpm: Double) -> String {
        guard bpm.isFinite else { return "—" }
        let nearest = bpm.rounded()
        if abs(bpm - nearest) < 0.05 {
            return String(Int(nearest))
        }
        return String(format: "%.1f", bpm)
    }
}
