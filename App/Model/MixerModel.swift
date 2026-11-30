import Combine
import DeckMixCore
import Foundation
import UIKit

final class MixerModel: ObservableObject {
    @Published private(set) var deckA = DeckState()
    @Published private(set) var deckB = DeckState()
    @Published var selectedDeck: DeckID = .a
    @Published var showImporter = false
    @Published var errorMessage: String?
    @Published private(set) var syncNotes: [DeckID: String] = [:]
    /// Tempo reference. Deck A until something else is playing, or until the user picks one.
    @Published private(set) var tempoMaster: DeckID = .a
    /// The deck whose rate and phase stay locked to `tempoMaster`. Never the master itself.
    @Published private(set) var syncLocked: DeckID?
    @Published var fx1Wet = 0.45
    @Published var fx2Wet = 0.45
    @Published private(set) var assignment: FXAssignment
    @Published private(set) var parameters: [EffectKind: EffectParameters]
    /// Lit LED counts for the pre-fader stereo meters. Updated when a segment changes.
    @Published private(set) var meterA = ChannelMeterLevels()
    @Published private(set) var meterB = ChannelMeterLevels()

    private var audio: MixerEngine?
    private var masterPinned = false
    private var aligning = false
    private var syncNoteTokens: [DeckID: UUID] = [:]
    private var timer: Timer?
    private var didStart = false
    private var queued: [DeckID: Bool] = [:]
    private var loadTokens: [DeckID: UUID] = [:]
    private var pausedByRemote: [DeckID] = []
    private var resumeAfterInterruption: [DeckID] = []
    private var transportLock = false
    private var lastFX1Time = -1.0
    private var lastFX2Time = -1.0
    private var terminateObserver: NSObjectProtocol?
    private var meterEnvA = (left: MeterEnvelope(), right: MeterEnvelope())
    private var meterEnvB = (left: MeterEnvelope(), right: MeterEnvelope())
    private var lastMeterTick = Date()

    private static let fx1KindKey = "t0.fx1.kind"
    private static let fx2KindKey = "t0.fx2.kind"
    /// How long a meter peak segment stays after the bar falls.
    private static let meterHold = 0.7

    init() {
        let defaults = UserDefaults.standard
        assignment = FXMapping.assignment(
            fx1: defaults.string(forKey: Self.fx1KindKey),
            fx2: defaults.string(forKey: Self.fx2KindKey)
        )
        parameters = Dictionary(uniqueKeysWithValues: EffectKind.allCases.map { ($0, $0.defaults) })
    }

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
            pushEQ(.a)
            pushEQ(.b)
            pushFilter(.a)
            pushFilter(.b)
            pushSends()
            pushEffectLevels()
            pushEffectClock(force: true)
            engine.setFXKind(.fx1, assignment.fx1, ramp: false)
            engine.setFXKind(.fx2, assignment.fx2, ramp: false)
        } catch {
            errorMessage = "Audio didn't start. Force-quit t0 and open it again."
        }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        terminateObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.endLiveActivity()
        }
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
            handoffMasterIfStopped(id)
            refreshNowPlaying()
            return
        }
        if deck.loop == nil && deck.playhead >= max(0, deck.frameCount - Int(deck.sampleRate / 8)) {
            deck.playhead = 0
            queued[id] = false
        }
        claimMasterIfUnpinned(id)
        deck.playStartedAt = Date()
        deck.isPlaying = true
        write(deck, to: id)
        if syncLocked == id, tempoMaster != id {
            if engageSync(id) {
                refreshNowPlaying()
                return
            }
            syncLocked = nil
        }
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

    func seek(_ id: DeckID, toFrame frame: Int, startAtHostTime: UInt64? = nil) {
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
            try transport(id, playing: deck.isPlaying, startAtHostTime: startAtHostTime)
        } catch {
            errorMessage = error.localizedDescription
        }
        if !aligning {
            realignLockedDeck(afterChangeTo: id)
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
            errorMessage = "No beat grid on deck \(id.letter). This track didn't show a steady beat."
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
        if deck.isPlaying || queued[id] == true {
            do {
                try transport(id, playing: deck.isPlaying)
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }
        if !aligning {
            realignLockedDeck(afterChangeTo: id)
        }
    }

    func setEQ(_ id: DeckID, band: EQBand, gain: Double) {
        let clamped = ChannelEQ.clamped(gain)
        update(id) { deck in
            switch band {
            case .low: deck.lowGain = clamped
            case .mid: deck.midGain = clamped
            case .high: deck.highGain = clamped
            }
        }
        pushEQ(id)
    }

    func resetEQ(_ id: DeckID, band: EQBand) {
        setEQ(id, band: band, gain: ChannelEQ.unityGainDB)
    }

    func setFilter(_ id: DeckID, position: Double) {
        let clamped = min(1, max(0, position))
        update(id) { $0.filterPosition = clamped }
        pushFilter(id)
    }

    func resetFilter(_ id: DeckID) {
        setFilter(id, position: ChannelFilter.centerPosition)
    }

    func setFX1Send(_ id: DeckID, _ enabled: Bool) {
        update(id) { $0.fx1Send = enabled }
        audio?.setFX1Send(id, enabled: enabled)
    }

    func setFX2Send(_ id: DeckID, _ enabled: Bool) {
        update(id) { $0.fx2Send = enabled }
        audio?.setFX2Send(id, enabled: enabled)
    }

    func setFX1Wet(_ value: Double) {
        fx1Wet = EffectTiming.wet(value)
        audio?.setFX1Wet(fx1Wet)
    }

    func setFX2Wet(_ value: Double) {
        fx2Wet = EffectTiming.wet(value)
        audio?.setFX2Wet(fx2Wet)
    }

    func returnTitle(for slot: FXSlotID) -> String {
        assignment.kind(on: slot)?.title ?? slot.title
    }

    func slot(of kind: EffectKind) -> FXSlotID? {
        assignment.slot(of: kind)
    }

    func parameters(for kind: EffectKind) -> EffectParameters {
        parameters[kind] ?? kind.defaults
    }

    func seconds(for kind: EffectKind) -> Double {
        EffectTiming.seconds(fraction: parameters(for: kind).division, bpm: effectBPM())
    }

    /// Put an effect on a slot, or on neither. The slot it leaves is cleared,
    /// and anything already on the new slot is replaced.
    func assign(_ kind: EffectKind, to slot: FXSlotID?) {
        let next = assignment.assigning(kind, to: slot)
        guard next != assignment else { return }
        let previous = assignment
        assignment = next
        let defaults = UserDefaults.standard
        defaults.set(FXMapping.store(next.fx1), forKey: Self.fx1KindKey)
        defaults.set(FXMapping.store(next.fx2), forKey: Self.fx2KindKey)
        for id in FXSlotID.allCases where previous.kind(on: id) != next.kind(on: id) {
            audio?.setFXKind(id, next.kind(on: id), ramp: true)
            if let assigned = next.kind(on: id) {
                pushFeedback(assigned)
            }
        }
        pushEffectClock(force: true)
    }

    func setFeedback(_ kind: EffectKind, _ value: Double) {
        var current = parameters(for: kind)
        current.feedback = EffectTiming.feedback(value)
        var next = parameters
        next[kind] = current
        parameters = next
        pushFeedback(kind)
    }

    func setDivision(_ kind: EffectKind, _ division: BeatFraction) {
        var current = parameters(for: kind)
        current.division = division
        var next = parameters
        next[kind] = current
        parameters = next
        pushEffectClock(force: true)
    }

    func setVolume(_ id: DeckID, _ value: Double) {
        update(id) { $0.volume = min(1, max(0, value)) }
        pushGains()
    }

    func isMaster(_ id: DeckID) -> Bool { tempoMaster == id }

    func isSyncLocked(_ id: DeckID) -> Bool { syncLocked == id }

    /// The slave can lock. The master is the reference, so its own Sync button does nothing.
    func canSync(_ id: DeckID) -> Bool {
        guard id != tempoMaster else { return false }
        let slave = state(id)
        let master = state(tempoMaster)
        guard slave.hasTrack, master.hasTrack else { return false }
        guard !slave.isAnalyzing, !master.isAnalyzing else { return false }
        guard let slaveGrid = slave.beatGrid, slaveGrid.bpm > 0 else { return false }
        guard let masterGrid = master.beatGrid, masterGrid.bpm > 0 else { return false }
        return true
    }

    func syncNote(_ id: DeckID) -> String? {
        syncNotes[id]
    }

    func makeMaster(_ id: DeckID) {
        guard tempoMaster != id else { return }
        tempoMaster = id
        masterPinned = true
        if syncLocked == id { syncLocked = nil }
        Haptics.tap()
    }

    /// Turn the lock on or off. On locks the rate and the beat phase to the master.
    /// A tempo more than ±16% away, after half and double time, does not lock.
    func toggleSync(_ id: DeckID) {
        if tempoMaster == id { return }
        if syncLocked == id {
            syncLocked = nil
            clearSyncNote(id)
            Haptics.tap()
            return
        }
        guard canSync(id) else { return }
        if engageSync(id) {
            syncLocked = id
            Haptics.tap(.medium)
        }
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
            deck.playbackRate = 1
            clearSyncNote(id)
            audio?.setPlaybackRate(id, rate: 1)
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
                deck.tapHint = nil
            }
            let relock = syncLocked
            if syncLocked == id { syncLocked = nil }
            write(deck, to: id)
            if let relock, relock != id, tempoMaster == id {
                if !engageSync(relock) { syncLocked = nil }
            }
            if let previous, previous != loaded.fileURL {
                try? FileManager.default.removeItem(at: previous)
            }
            pushGains()
            refreshNowPlaying()
        }
    }

    private func tick() {
        updateMeters()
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
                handoffMasterIfStopped(id)
                refreshNowPlaying()
                continue
            }
            write(deck, to: id)
        }
        pushEffectClock(force: false)
    }

    private func transport(_ id: DeckID, playing: Bool, startAtHostTime: UInt64? = nil) throws {
        let deck = state(id)
        transportLock = true
        defer { transportLock = false }
        try requireEngine().setTransport(
            deck: id,
            frame: deck.playhead,
            loop: deck.loop,
            playing: playing,
            rate: deck.playbackRate,
            startAtHostTime: startAtHostTime
        )
        queued[id] = true
    }

    /// Sets the slave's rate and nudges it onto the master's beats.
    /// Returns false when there is no grid or the tempo is more than ±16% away.
    private func engageSync(_ id: DeckID) -> Bool {
        guard id != tempoMaster else { return false }
        var slave = state(id)
        let master = state(tempoMaster)
        guard let slaveGrid = slave.beatGrid, let masterGrid = master.beatGrid else { return false }
        capturePlayhead(id, into: &slave)
        var masterFrame = master.playhead
        var startHost: UInt64?
        if master.isPlaying, let mark = audio?.renderMark(tempoMaster) {
            masterFrame = mark.frame
            // A playing follower is stopped and queued. Aim it at the leader
            // sample that will be coming out of the speakers when this one does.
            if slave.isPlaying {
                let skew = (audio?.playbackLatency(id) ?? 0) - (audio?.playbackLatency(tempoMaster) ?? 0)
                let ahead = SyncClock.scheduleLead + skew
                masterFrame = SyncClock.frame(
                    secondsAfter: ahead,
                    from: mark.frame,
                    sampleRate: masterGrid.sampleRate,
                    rate: max(master.playbackRate, 0.0001)
                )
                startHost = audio?.hostTime(secondsAfter: SyncClock.scheduleLead, from: mark.hostTime)
            }
        } else if master.isPlaying, let live = audio?.playhead(tempoMaster) {
            masterFrame = live
        }
        write(slave, to: id)

        switch MasterSync.lock(
            master: SyncDeck(
                frame: masterFrame,
                bpm: masterGrid.bpm,
                firstDownbeatFrame: masterGrid.firstDownbeatFrame,
                sampleRate: masterGrid.sampleRate,
                rate: max(master.playbackRate, 0.0001)
            ),
            slave: SyncDeck(
                frame: slave.playhead,
                bpm: slaveGrid.bpm,
                firstDownbeatFrame: slaveGrid.firstDownbeatFrame,
                sampleRate: slaveGrid.sampleRate,
                rate: slave.playbackRate
            ),
            slaveFileLength: slave.frameCount,
            loop: slave.loop
        ) {
        case .unavailable:
            return false
        case .outOfRange:
            Haptics.warn()
            showSyncNote(id, "Too far")
            return false
        case .lock(let lock):
            clearSyncNote(id)
            update(id) { $0.playbackRate = lock.rate }
            let already = aligning
            aligning = true
            seek(id, toFrame: lock.alignedFrame, startAtHostTime: state(id).isPlaying ? startHost : nil)
            if !already { aligning = false }
            return true
        }
    }

    private func realignLockedDeck(afterChangeTo id: DeckID) {
        guard let locked = syncLocked, !aligning else { return }
        guard id == locked || id == tempoMaster else { return }
        aligning = true
        defer { aligning = false }
        if !engageSync(locked) {
            syncLocked = nil
        }
    }

    /// The first deck to play becomes the master, unless the user already picked one.
    private func claimMasterIfUnpinned(_ id: DeckID) {
        guard !masterPinned else { return }
        guard tempoMaster == id || !state(tempoMaster).isPlaying else { return }
        guard !state(id.other).isPlaying else { return }
        tempoMaster = id
        if syncLocked == id { syncLocked = nil }
    }

    /// When the master stops and the other deck is still going, that deck takes over.
    private func handoffMasterIfStopped(_ id: DeckID) {
        guard tempoMaster == id, state(id.other).isPlaying else { return }
        tempoMaster = id.other
        masterPinned = false
        if syncLocked == id.other { syncLocked = nil }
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
            title = "t0"
        } else {
            title = playing.map { "\($0.letter) · \(state($0).title)" }.joined(separator: "  ")
        }
        let playingNow = !playing.isEmpty
        audio?.updateNowPlaying(title: title, playing: playingNow)
        let titles = playing.map { state($0).title }.joined(separator: " · ")
        NowPlayingActivity.sync(
            playing: playingNow,
            titles: titles.isEmpty ? "t0" : titles,
            bpm: state(tempoMaster).heardBPMText
        )
    }

    private func endLiveActivity() {
        NowPlayingActivity.end()
    }

    /// Master's effective tempo when it has a grid, otherwise 120.
    func effectBPM() -> Double {
        if let bpm = state(tempoMaster).effectiveBPM, bpm > 0 { return bpm }
        return EffectTiming.fallbackBPM
    }

    private func slotSeconds(_ slot: FXSlotID) -> Double {
        guard let kind = assignment.kind(on: slot) else { return 0 }
        return EffectTiming.seconds(fraction: parameters(for: kind).division, bpm: effectBPM())
    }

    private func pushSends() {
        audio?.setFX1Send(.a, enabled: deckA.fx1Send)
        audio?.setFX1Send(.b, enabled: deckB.fx1Send)
        audio?.setFX2Send(.a, enabled: deckA.fx2Send)
        audio?.setFX2Send(.b, enabled: deckB.fx2Send)
    }

    private func pushEffectLevels() {
        audio?.setFX1Wet(fx1Wet)
        audio?.setFX2Wet(fx2Wet)
        if let kind = assignment.fx1 { pushFeedback(kind) }
        if let kind = assignment.fx2 { pushFeedback(kind) }
    }

    private func pushFeedback(_ kind: EffectKind) {
        guard let slot = assignment.slot(of: kind) else { return }
        let value = parameters(for: kind).feedback
        switch slot {
        case .fx1: audio?.setFX1Feedback(value)
        case .fx2: audio?.setFX2Feedback(value)
        }
    }

    private func pushEffectClock(force: Bool) {
        let fx1Time = slotSeconds(.fx1)
        let fx2Time = slotSeconds(.fx2)
        if !force, abs(fx1Time - lastFX1Time) < 0.001, abs(fx2Time - lastFX2Time) < 0.001 {
            return
        }
        lastFX1Time = fx1Time
        lastFX2Time = fx2Time
        audio?.setEffectTimes(fx1: fx1Time, fx2: fx2Time)
    }

    private func updateMeters() {
        let now = Date()
        let dt = min(0.1, max(0.001, now.timeIntervalSince(lastMeterTick)))
        lastMeterTick = now
        guard let audio else { return }
        let nextA = meterLevels(&meterEnvA, reading: audio.meterReading(.a), dt: dt)
        let nextB = meterLevels(&meterEnvB, reading: audio.meterReading(.b), dt: dt)
        if nextA != meterA { meterA = nextA }
        if nextB != meterB { meterB = nextB }
    }

    private func meterLevels(
        _ envelope: inout (left: MeterEnvelope, right: MeterEnvelope),
        reading: (left: LevelReading, right: LevelReading),
        dt: Double
    ) -> ChannelMeterLevels {
        envelope.left = envelope.left.advanced(measuredLinear: reading.left.drive, dt: dt, holdSeconds: Self.meterHold)
        envelope.right = envelope.right.advanced(measuredLinear: reading.right.drive, dt: dt, holdSeconds: Self.meterHold)
        return ChannelMeterLevels(
            left: LevelMeter.litSegments(position: envelope.left.position),
            leftPeak: LevelMeter.litSegments(position: envelope.left.peak),
            right: LevelMeter.litSegments(position: envelope.right.position),
            rightPeak: LevelMeter.litSegments(position: envelope.right.peak)
        )
    }

    private func pushEQ(_ id: DeckID) {
        let deck = state(id)
        audio?.setEQ(id, low: deck.lowGain, mid: deck.midGain, high: deck.highGain)
    }

    private func pushFilter(_ id: DeckID) {
        let deck = state(id)
        audio?.setFilter(id, position: deck.filterPosition, enabled: true)
    }

    private func pushGains() {
        let gains = ChannelMix.gains(volumeA: deckA.volume, volumeB: deckB.volume)
        audio?.apply(gains)
    }

    private func showSyncNote(_ id: DeckID, _ text: String) {
        let token = UUID()
        syncNoteTokens[id] = token
        var notes = syncNotes
        notes[id] = text
        syncNotes = notes
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            guard let self, self.syncNoteTokens[id] == token else { return }
            self.clearSyncNote(id)
        }
    }

    private func clearSyncNote(_ id: DeckID) {
        syncNoteTokens[id] = nil
        guard syncNotes[id] != nil else { return }
        var notes = syncNotes
        notes[id] = nil
        syncNotes = notes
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
        if let terminateObserver {
            NotificationCenter.default.removeObserver(terminateObserver)
        }
        NowPlayingActivity.end()
    }
}

/// How many LED segments are lit on one channel, plus the held peak segment.
struct ChannelMeterLevels: Equatable {
    var left = 0
    var leftPeak = 0
    var right = 0
    var rightPeak = 0
}
