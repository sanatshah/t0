import Combine
import DeckMixCore
import Foundation

final class MixerModel: ObservableObject {
    @Published private(set) var deckA = DeckState()
    @Published private(set) var deckB = DeckState()
    @Published var crossfader = 0.5
    @Published var master = 0.9
    @Published var selectedDeck: DeckID = .a
    @Published var showImporter = false
    @Published var errorMessage: String?

    private var audio: MixerEngine?
    private var timer: Timer?
    private var didStart = false
    private var queued: [DeckID: Bool] = [:]
    private var loadTokens: [DeckID: UUID] = [:]
    private var pausedByRemote: [DeckID] = []
    private var resumeAfterInterruption: [DeckID] = []
    private var transportLock = false

    func state(_ id: DeckID) -> DeckState {
        id == .a ? deckA : deckB
    }

    func start() {
        guard !didStart else { return }
        didStart = true
        do {
            let engine = try MixerEngine()
            engine.onRemotePlay = { [weak self] in self?.remotePlay() }
            engine.onRemotePause = { [weak self] in self?.remotePause() }
            engine.onRouteLost = { [weak self] in self?.headphonesUnplugged() }
            engine.onInterruptionBegan = { [weak self] in self?.interruptionBegan() }
            engine.onInterruptionEnded = { [weak self] in self?.interruptionEnded(shouldResume: $0) }
            audio = engine
            pushGains()
        } catch {
            errorMessage = "Audio didn't start. Force-quit Deck Mix and open it again."
        }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func handlePickedFile(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            errorMessage = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            importTrack(from: url, into: selectedDeck)
        }
    }

    func importTrack(from url: URL, into id: DeckID) {
        let token = UUID()
        loadTokens[id] = token
        update(id) { $0.isAnalyzing = true }
        Task.detached { [weak self] in
            let result: Result<TrackLoader.LoadedTrack, Error>
            do {
                result = .success(try TrackLoader.load(from: url))
            } catch {
                result = .failure(error)
            }
            await MainActor.run { [weak self] in
                self?.finishImport(result, into: id, token: token)
            }
        }
    }

    func togglePlay(_ id: DeckID) {
        var deck = state(id)
        guard deck.hasTrack else { return }
        if deck.isPlaying {
            if let frame = audio?.playhead(id) { deck.playhead = frame }
            audio?.pause(id)
            deck.isPlaying = false
            write(deck, to: id)
            refreshNowPlaying()
            return
        }
        if deck.loop == nil && deck.playhead >= max(0, deck.frameCount - Int(deck.sampleRate / 8)) {
            deck.playhead = 0
            queued[id] = false
        }
        deck.playStartedAt = Date()
        deck.isPlaying = true
        write(deck, to: id)
        do {
            if queued[id] == true {
                try requireEngine().resume(id)
            } else {
                try transport(id, playing: true)
            }
        } catch {
            update(id) { $0.isPlaying = false }
            errorMessage = error.localizedDescription
        }
        refreshNowPlaying()
    }

    func scrub(_ id: DeckID, fraction: Double) {
        let deck = state(id)
        guard deck.frameCount > 1 else { return }
        let clamped = min(1, max(0, fraction))
        let frame = Int((clamped * Double(deck.frameCount - 1)).rounded())
        seek(id, toFrame: frame)
    }

    func seek(_ id: DeckID, toFrame frame: Int) {
        var deck = state(id)
        guard deck.hasTrack else { return }
        let clamped = min(max(0, frame), deck.frameCount - 1)
        if let loop = deck.loop, !loop.contains(clamped) {
            deck.loop = nil
            deck.activeLoopBeats = nil
        }
        deck.playhead = clamped
        if deck.isPlaying {
            deck.playStartedAt = Date()
        }
        write(deck, to: id)
        do {
            try transport(id, playing: deck.isPlaying)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setLoop(_ id: DeckID, beats: Int) {
        guard beats == 4 || beats == 8 || beats == 16 else { return }
        var deck = state(id)
        guard deck.hasTrack else { return }
        if deck.isPlaying, let frame = audio?.playhead(id) {
            deck.playhead = frame
        }
        guard let grid = deck.beatGrid else {
            errorMessage = "No beat grid on deck \(id.letter) yet. On Decks, tap a tempo or set the BPM."
            return
        }
        if deck.activeLoopBeats == beats {
            deck.activeLoopBeats = nil
            deck.loop = nil
        } else if let loop = grid.loop(containing: deck.playhead, beats: beats, fileLength: deck.frameCount) {
            deck.activeLoopBeats = beats
            deck.loop = loop
            if deck.isPlaying {
                deck.playStartedAt = Date()
            }
        } else {
            errorMessage = "A \(beats)-beat loop doesn't fit in what's left of this track."
            return
        }
        write(deck, to: id)
        guard deck.isPlaying || queued[id] == true else { return }
        do {
            try transport(id, playing: deck.isPlaying)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func nudgeBPM(_ id: DeckID, by delta: Double) {
        var deck = state(id)
        guard deck.hasTrack else { return }
        capturePlayhead(id, into: &deck)
        let next = TempoNudge.apply(bpm: deck.beatGrid?.bpm ?? 120, delta: delta)
        applyBPM(next, to: &deck)
        deck.bpmConfidence = nil
        deck.tapHint = nil
        write(deck, to: id)
        rescheduleIfLive(id)
    }

    func tapTempo(_ id: DeckID) {
        var deck = state(id)
        guard deck.hasTrack else { return }
        if let bpm = deck.tap.registerTap(at: ProcessInfo.processInfo.systemUptime) {
            capturePlayhead(id, into: &deck)
            applyBPM(bpm, to: &deck)
            deck.bpmConfidence = nil
            deck.tapHint = "Tap tempo \(String(format: "%.1f", bpm))"
            write(deck, to: id)
            rescheduleIfLive(id)
        } else {
            deck.tapHint = "Tap again"
            write(deck, to: id)
        }
    }

    func nudgeGrid(_ id: DeckID, milliseconds: Double) {
        shiftGrid(id) { $0.shiftingDownbeat(byMilliseconds: milliseconds) }
    }

    func nudgeGrid(_ id: DeckID, beats: Int) {
        shiftGrid(id) { $0.shiftingDownbeat(byBeats: beats) }
    }

    func setCue(_ id: DeckID) {
        var deck = state(id)
        guard deck.hasTrack else { return }
        capturePlayhead(id, into: &deck)
        deck.cueFrame = deck.playhead
        write(deck, to: id)
    }

    func jumpToCue(_ id: DeckID) {
        guard let cue = state(id).cueFrame else { return }
        update(id) { $0.isPlaying = false }
        seek(id, toFrame: cue)
    }

    func setVolume(_ id: DeckID, _ value: Double) {
        update(id) { $0.volume = min(1, max(0, value)) }
        pushGains()
    }

    func setCrossfader(_ value: Double) {
        crossfader = min(1, max(0, value))
        pushGains()
    }

    func setMaster(_ value: Double) {
        master = min(1, max(0, value))
        pushGains()
    }

    private func finishImport(_ result: Result<TrackLoader.LoadedTrack, Error>, into id: DeckID, token: UUID) {
        guard loadTokens[id] == token else {
            if case .success(let loaded) = result {
                try? FileManager.default.removeItem(at: loaded.fileURL)
            }
            return
        }
        switch result {
        case .failure(let error):
            update(id) { $0.isAnalyzing = false }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        case .success(let loaded):
            var deck = state(id)
            let previous = deck.fileURL
            audio?.stop(id)
            queued[id] = false
            do {
                try requireEngine().attach(deck: id, url: loaded.fileURL, frameCount: loaded.frameCount)
            } catch {
                deck.isAnalyzing = false
                write(deck, to: id)
                errorMessage = error.localizedDescription
                try? FileManager.default.removeItem(at: loaded.fileURL)
                return
            }
            deck.title = loaded.title
            deck.fileURL = loaded.fileURL
            deck.frameCount = loaded.frameCount
            deck.sampleRate = loaded.sampleRate
            deck.waveform = loaded.waveform
            deck.playhead = 0
            deck.isPlaying = false
            deck.isAnalyzing = false
            deck.activeLoopBeats = nil
            deck.loop = nil
            deck.cueFrame = nil
            deck.tap = TapTempo()
            deck.playStartedAt = .distantPast
            if let detection = loaded.detection {
                deck.beatGrid = BeatGrid(
                    bpm: detection.bpm,
                    firstDownbeatFrame: detection.firstDownbeatFrame,
                    sampleRate: loaded.sampleRate
                )
                deck.bpmConfidence = detection.confidence
                deck.tapHint = nil
            } else {
                deck.beatGrid = nil
                deck.bpmConfidence = nil
                deck.tapHint = "No grid — tap a tempo"
            }
            write(deck, to: id)
            if let previous, previous != loaded.fileURL {
                try? FileManager.default.removeItem(at: previous)
            }
            pushGains()
            refreshNowPlaying()
        }
    }

    private func tick() {
        guard !transportLock else { return }
        for id in DeckID.allCases {
            var deck = state(id)
            guard deck.isPlaying else { continue }
            if let frame = audio?.playhead(id) {
                deck.playhead = frame
            }
            let nodePlaying = audio?.isNodePlaying(id) ?? false
            let started = Date().timeIntervalSince(deck.playStartedAt)
            if deck.loop == nil, !nodePlaying, started > 0.45 {
                deck.isPlaying = false
                queued[id] = false
                write(deck, to: id)
                refreshNowPlaying()
                continue
            }
            write(deck, to: id)
        }
    }

    private func transport(_ id: DeckID, playing: Bool) throws {
        let deck = state(id)
        transportLock = true
        defer { transportLock = false }
        try requireEngine().setTransport(
            deck: id,
            frame: deck.playhead,
            loop: deck.loop,
            playing: playing
        )
        queued[id] = true
    }

    private func rescheduleIfLive(_ id: DeckID) {
        let deck = state(id)
        guard deck.isPlaying || queued[id] == true else { return }
        do {
            try transport(id, playing: deck.isPlaying)
            if deck.isPlaying {
                update(id) { $0.playStartedAt = Date() }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func applyBPM(_ bpm: Double, to deck: inout DeckState) {
        if let grid = deck.beatGrid {
            deck.beatGrid = grid.withBPM(bpm)
        } else {
            deck.beatGrid = BeatGrid(bpm: bpm, firstDownbeatFrame: 0, sampleRate: deck.sampleRate)
            deck.bpmConfidence = nil
        }
        rebuildLoop(on: &deck)
    }

    private func shiftGrid(_ id: DeckID, _ change: (BeatGrid) -> BeatGrid) {
        var deck = state(id)
        guard let grid = deck.beatGrid else {
            errorMessage = "Set a tempo first. Then the grid can move."
            return
        }
        capturePlayhead(id, into: &deck)
        deck.beatGrid = change(grid)
        deck.bpmConfidence = nil
        rebuildLoop(on: &deck)
        if deck.isPlaying {
            deck.playStartedAt = Date()
        }
        write(deck, to: id)
        rescheduleIfLive(id)
    }

    private func rebuildLoop(on deck: inout DeckState) {
        guard let beats = deck.activeLoopBeats, let grid = deck.beatGrid else { return }
        deck.loop = grid.loop(containing: deck.playhead, beats: beats, fileLength: deck.frameCount)
        if deck.loop == nil {
            deck.activeLoopBeats = nil
        }
    }

    private func capturePlayhead(_ id: DeckID, into deck: inout DeckState) {
        if deck.isPlaying, let frame = audio?.playhead(id) {
            deck.playhead = frame
        }
    }

    private func remotePause() {
        pausedByRemote = DeckID.allCases.filter { state($0).isPlaying }
        for id in pausedByRemote {
            var deck = state(id)
            capturePlayhead(id, into: &deck)
            audio?.pause(id)
            deck.isPlaying = false
            write(deck, to: id)
        }
        refreshNowPlaying()
    }

    private func remotePlay() {
        let targets = pausedByRemote
        pausedByRemote = []
        for id in targets {
            togglePlay(id)
        }
    }

    private func headphonesUnplugged() {
        for id in DeckID.allCases where state(id).isPlaying {
            var deck = state(id)
            capturePlayhead(id, into: &deck)
            deck.isPlaying = false
            write(deck, to: id)
        }
        pausedByRemote = []
        errorMessage = "The output disconnected, so playback paused."
        refreshNowPlaying()
    }

    private func interruptionBegan() {
        resumeAfterInterruption = DeckID.allCases.filter { state($0).isPlaying }
        for id in resumeAfterInterruption {
            var deck = state(id)
            capturePlayhead(id, into: &deck)
            deck.isPlaying = false
            write(deck, to: id)
        }
        refreshNowPlaying()
    }

    private func interruptionEnded(shouldResume: Bool) {
        let targets = resumeAfterInterruption
        resumeAfterInterruption = []
        guard shouldResume else { return }
        for id in targets {
            togglePlay(id)
        }
    }

    private func refreshNowPlaying() {
        let playing = DeckID.allCases.filter { state($0).isPlaying }
        let title: String
        if playing.isEmpty {
            title = "Deck Mix"
        } else {
            title = playing.map { "\($0.letter) · \(state($0).title)" }.joined(separator: "  ")
        }
        audio?.updateNowPlaying(title: title, playing: !playing.isEmpty)
    }

    private func pushGains() {
        let gains = Crossfader.mix(
            position: crossfader,
            volumeA: deckA.volume,
            volumeB: deckB.volume,
            master: master
        )
        audio?.apply(gains)
    }

    private func requireEngine() throws -> MixerEngine {
        if let audio { return audio }
        let engine = try MixerEngine()
        audio = engine
        return engine
    }

    private func update(_ id: DeckID, _ body: (inout DeckState) -> Void) {
        var deck = state(id)
        body(&deck)
        write(deck, to: id)
    }

    private func write(_ deck: DeckState, to id: DeckID) {
        switch id {
        case .a: deckA = deck
        case .b: deckB = deck
        }
    }

    deinit {
        timer?.invalidate()
    }
}
