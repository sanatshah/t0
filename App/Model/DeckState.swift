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
    /// Camelot and written name, for example "8A / A minor".
    var musicalKey: String?
    var isAnalyzing = false
    var isPlaying = false
    var playhead = 0
    var playStartedAt = Date.distantPast
    var volume = 0.85
    /// Decibels. 0 is flat. The knobs run from a deep cut up to a small boost.
    var lowGain = ChannelEQ.unityGainDB
    var midGain = ChannelEQ.unityGainDB
    var highGain = ChannelEQ.unityGainDB
    /// Post-fader sends into FX1–FX4. Off stops new audio; it does not clear the tail.
    var fx1Send = false
    var fx2Send = false
    var fx3Send = false
    var fx4Send = false
    /// 0 is full low-pass, 0.5 is bypass, 1 is full high-pass. Always in the circuit.
    var filterPosition = ChannelFilter.centerPosition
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

    func fxSend(_ slot: FXSlotID) -> Bool {
        switch slot {
        case .fx1: return fx1Send
        case .fx2: return fx2Send
        case .fx3: return fx3Send
        case .fx4: return fx4Send
        }
    }

    mutating func setFXSend(_ slot: FXSlotID, _ enabled: Bool) {
        switch slot {
        case .fx1: fx1Send = enabled
        case .fx2: fx2Send = enabled
        case .fx3: fx3Send = enabled
        case .fx4: fx4Send = enabled
        }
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
