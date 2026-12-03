import Combine
import DeckMixCore
import Foundation
import os
import UIKit

private let syncLog = Logger(subsystem: "com.deckmix.t0", category: "Sync")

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
    /// The non-master deck while its grid can lock to the master. Always-on; there is no Sync button.
    @Published private(set) var syncLocked: DeckID?
    @Published var fx1Wet = 0.45
    @Published var fx2Wet = 0.45
    @Published var fx3Wet = 0.45
    @Published var fx4Wet = 0.45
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
    private var lastFXTime = Array(repeating: -1.0, count: FXSlotID.allCases.count)
    private var terminateObserver: NSObjectProtocol?
    private var meterEnvA = (left: MeterEnvelope(), right: MeterEnvelope())
    private var meterEnvB = (left: MeterEnvelope(), right: MeterEnvelope())
    private var lastMeterTick = Date()
    private var phaseLock = PhaseLockController()
    private var lastPhaseTick = Date()
    private var lastPhaseLog = Date.distantPast
    private var lastSyncedAt = Date.distantPast
    private var loggedInitialLockError = false

    private static func fxKindKey(_ slot: FXSlotID) -> String { "t0.\(slot.rawValue).kind" }
    /// How long a meter peak segment stays after the bar falls.
    private static let meterHold = 0.7

    init() {
        let defaults = UserDefaults.standard
        assignment = FXMapping.assignment(
            fx1: defaults.string(forKey: Self.fxKindKey(.fx1)),
            fx2: defaults.string(forKey: Self.fxKindKey(.fx2)),
            fx3: defaults.string(forKey: Self.fxKindKey(.fx3)),
            fx4: defaults.string(forKey: Self.fxKindKey(.fx4))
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
            for slot in FXSlotID.allCases {
                engine.setFXKind(slot, assignment.kind(on: slot), ramp: false)
            }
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
        if id != tempoMaster, state(id).beatGrid != nil, state(tempoMaster).beatGrid != nil {
            if engageSync(id) {
                syncLocked = id
                refreshNowPlaying()
                return
            }
            syncLocked = nil
            phaseLock.reset()
        } else if id == tempoMaster {
            ensureFollowerSync()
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

        var effectiveStartHost = startAtHostTime
        var sharedMasterStart: (frame: Int, hostTime: UInt64)?
        if !aligning,
           effectiveStartHost == nil,
           id == tempoMaster,
           deck.isPlaying,
           let locked = syncLocked,
           locked != id,
           state(locked).isPlaying,
           let audio {
            let host = audio.hostTime(secondsAfter: SyncClock.scheduleLead, from: audio.referenceHostTime())
            effectiveStartHost = host
            sharedMasterStart = (frame: clamped, hostTime: host)
        }

        do {
            try transport(id, playing: deck.isPlaying, startAtHostTime: effectiveStartHost)
        } catch {
            errorMessage = error.localizedDescription
        }
        if !aligning {
            realignLockedDeck(afterChangeTo: id, forcedMasterStart: sharedMasterStart)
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

        var effectiveStartHost: UInt64?
        var sharedMasterStart: (frame: Int, hostTime: UInt64)?
        if !aligning,
           id == tempoMaster,
           deck.isPlaying,
           let locked = syncLocked,
           locked != id,
           state(locked).isPlaying,
           let audio {
            let host = audio.hostTime(secondsAfter: SyncClock.scheduleLead, from: audio.referenceHostTime())
            effectiveStartHost = host
            sharedMasterStart = (frame: deck.playhead, hostTime: host)
        }

        if deck.isPlaying || queued[id] == true {
            do {
                try transport(id, playing: deck.isPlaying, startAtHostTime: effectiveStartHost)
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }
        if !aligning {
            realignLockedDeck(afterChangeTo: id, forcedMasterStart: sharedMasterStart)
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

    /// EQ flat, filter centered, every send off. The fader, track, and transport stay.
    func resetChannel(_ id: DeckID) {
        Haptics.tap(.light)
        for band in EQBand.allCases {
            setEQ(id, band: band, gain: ChannelEQ.unityGainDB)
        }
        resetFilter(id)
        for slot in FXSlotID.allCases {
            setSend(id, slot, false)
        }
    }

    func setSend(_ id: DeckID, _ slot: FXSlotID, _ enabled: Bool) {
        update(id) { $0.setFXSend(slot, enabled) }
        audio?.setSend(slot, deck: id, enabled: enabled)
    }

    func wet(_ slot: FXSlotID) -> Double {
        switch slot {
        case .fx1: return fx1Wet
        case .fx2: return fx2Wet
        case .fx3: return fx3Wet
        case .fx4: return fx4Wet
        }
    }

    func setWet(_ slot: FXSlotID, _ value: Double) {
        let wet = EffectTiming.wet(value)
        switch slot {
        case .fx1: fx1Wet = wet
        case .fx2: fx2Wet = wet
        case .fx3: fx3Wet = wet
        case .fx4: fx4Wet = wet
        }
        audio?.setWet(slot, wet)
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
        for slot in FXSlotID.allCases {
            defaults.set(FXMapping.store(next.kind(on: slot)), forKey: Self.fxKindKey(slot))
        }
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

    func syncNote(_ id: DeckID) -> String? {
        syncNotes[id]
    }

    func makeMaster(_ id: DeckID) {
        guard tempoMaster != id else { return }
        tempoMaster = id
        masterPinned = true
        syncLocked = nil
        phaseLock.reset()
        clearSyncNote(id)
        update(id) { $0.playbackRate = 1 }
        audio?.setPlaybackRate(id, rate: 1)
        ensureFollowerSync()
        Haptics.tap()
    }

    /// Loads a song already in the library. Tap uses the deck that is not playing.
    func loadLibrary(_ entry: LibraryEntry, into explicit: DeckID? = nil) {
        let deck = explicit ?? preferredDeck()
        selectedDeck = deck
        let token = UUID()
        loadTokens[deck] = token
        update(deck) { $0.isAnalyzing = true }
        Task.detached { [weak self] in
            let result: Result<TrackLoader.LoadedTrack, Error>
            do {
                result = .success(try TrackLoader.loadStored(entry))
            } catch {
                result = .failure(error)
            }
            await MainActor.run { [weak self] in
                self?.finishImport(result, into: deck, token: token)
            }
        }
    }

    func preferredDeck() -> DeckID {
        let a = state(.a).isPlaying
        let b = state(.b).isPlaying
        if a && !b { return .b }
        if b && !a { return .a }
        return .a
    }

    func libraryEntries() -> [LibraryEntry] {
        LibraryIndex.entries()
    }

    private func finishImport(_ result: Result<TrackLoader.LoadedTrack, Error>, into id: DeckID, token: UUID) {
        guard loadTokens[id] == token else {
            if case .success(let loaded) = result {
                let name = loaded.fileURL.lastPathComponent
                let kept = LibraryIndex.entry(id: loaded.libraryID) != nil
                    || LibraryIndex.entries().contains { $0.fileName == name }
                if !kept {
                    try? FileManager.default.removeItem(at: loaded.fileURL)
                }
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
            deck.musicalKey = loaded.keyLabel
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
                let bpmText = String(format: "%.3f", detection.bpm)
                let confText = String(format: "%.3f", detection.confidence)
                let anchorMs = String(format: "%.2f", Double(detection.firstDownbeatFrame) / loaded.sampleRate * 1_000)
                syncLog.info(
                    "loaded deck=\(id.letter, privacy: .public) title=\(loaded.title, privacy: .public) bpm=\(bpmText, privacy: .public) anchorFrame=\(detection.firstDownbeatFrame, privacy: .public) anchorMs=\(anchorMs, privacy: .public) conf=\(confText, privacy: .public) sr=\(loaded.sampleRate, privacy: .public) frames=\(loaded.frameCount, privacy: .public)"
                )
            } else {
                deck.beatGrid = nil
                deck.bpmConfidence = nil
                deck.tapHint = nil
                syncLog.info(
                    "loaded deck=\(id.letter, privacy: .public) title=\(loaded.title, privacy: .public) bpm=nil sr=\(loaded.sampleRate, privacy: .public) frames=\(loaded.frameCount, privacy: .public)"
                )
            }
            syncLocked = nil
            phaseLock.reset()
            write(deck, to: id)
            LibraryIndex.upsert(LibraryEntry(
                id: loaded.libraryID,
                title: loaded.title,
                artist: loaded.artist,
                duration: Double(loaded.frameCount) / loaded.sampleRate,
                bpm: loaded.detection?.bpm,
                confidence: loaded.detection?.confidence,
                firstDownbeatFrame: loaded.detection?.firstDownbeatFrame,
                sampleRate: loaded.sampleRate,
                frameCount: loaded.frameCount,
                keyLabel: loaded.keyLabel,
                fileName: loaded.fileURL.lastPathComponent,
                sourceBytes: loaded.sourceBytes,
                sourceModified: loaded.sourceModified
            ))
            ensureFollowerSync()
            if let previous, previous != loaded.fileURL {
                let name = previous.lastPathComponent
                let kept = LibraryIndex.entries().contains { $0.fileName == name }
                if !kept {
                    try? FileManager.default.removeItem(at: previous)
                }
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
        stepPhaseLock()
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
    private func engageSync(
        _ id: DeckID,
        forcedMasterStart: (frame: Int, hostTime: UInt64)? = nil
    ) -> Bool {
        guard id != tempoMaster else { return false }
        var slave = state(id)
        let master = state(tempoMaster)
        guard let slaveGrid = slave.beatGrid, let masterGrid = master.beatGrid else { return false }
        capturePlayhead(id, into: &slave)
        let masterRate = max(audio?.playbackRate(tempoMaster) ?? master.playbackRate, 0.0001)
        let targetBPM = masterGrid.bpm * masterRate

        // Plan tempo first so the follower's TimePitch unit has its target rate
        // before we sample playback latencies and compute latency skew.
        let tempoMatch: TempoSync.Match
        switch TempoSync.plan(sourceBPM: slaveGrid.bpm, targetEffectiveBPM: targetBPM) {
        case .unavailable:
            return false
        case .outOfRange:
            showSyncNote(id, "Too far", sticky: true)
            if abs(slave.playbackRate - 1) > 0.0001 {
                slave.playbackRate = 1
                write(slave, to: id)
                audio?.setPlaybackRate(id, rate: 1)
            }
            return false
        case .match(let match):
            tempoMatch = match
        }

        clearSyncNote(id)
        slave.playbackRate = tempoMatch.rate
        write(slave, to: id)
        audio?.setPlaybackRate(id, rate: tempoMatch.rate)

        var masterFrame = master.playhead
        var startHost: UInt64?
        var logLeadMs = 0.0
        var logSkewMs = 0.0
        var logMarkFrame = master.playhead
        var logMarkRendered = 0
        var logMarkHost: UInt64 = 0
        var logMarkHostValid = false
        var logMarkPending = false

        if let forced = forcedMasterStart, slave.isPlaying {
            let followerLatency = audio?.playbackLatency(id) ?? 0
            let masterLatency = audio?.playbackLatency(tempoMaster) ?? 0
            let skew = followerLatency - masterLatency
            let masterSchedule = audio?.activeSchedule(tempoMaster) ?? []
            if !masterSchedule.isEmpty, skew >= 0 {
                masterFrame = SyncClock.projectedFrame(
                    secondsAfter: skew,
                    renderedFrames: 0,
                    schedule: masterSchedule,
                    sampleRate: masterGrid.sampleRate,
                    rate: masterRate
                )
            } else {
                masterFrame = forced.frame + SyncClock.frameDelta(
                    seconds: skew,
                    sampleRate: masterGrid.sampleRate,
                    rate: masterRate
                )
            }
            startHost = forced.hostTime
            logSkewMs = skew * 1_000
            if let audio {
                logLeadMs = audio.seconds(from: audio.referenceHostTime(), to: forced.hostTime) * 1_000
            }
            logMarkFrame = forced.frame
            logMarkHost = forced.hostTime
            logMarkHostValid = true
            logMarkPending = true
        } else if master.isPlaying, let audio, let mark = audio.renderMark(tempoMaster) {
            masterFrame = mark.frame
            logMarkFrame = mark.frame
            logMarkRendered = mark.renderedFrames
            logMarkHost = mark.hostTime
            logMarkHostValid = mark.isHostTimeValid
            logMarkPending = mark.isPendingStart
            // A playing follower is stopped and queued. Aim it at the leader
            // sample that will be coming out of the speakers when this one does.
            if slave.isPlaying {
                let ref = audio.referenceHostTime()
                let baseHost = max(ref, mark.hostTime)
                let scheduledHost = audio.hostTime(secondsAfter: SyncClock.scheduleLead, from: baseHost)
                let elapsedFromMark = audio.seconds(from: mark.hostTime, to: scheduledHost)
                let followerLatency = audio.playbackLatency(id)
                let masterLatency = audio.playbackLatency(tempoMaster)
                let skew = followerLatency - masterLatency
                let ahead = elapsedFromMark + skew
                let masterSchedule = audio.activeSchedule(tempoMaster)
                if !masterSchedule.isEmpty {
                    masterFrame = SyncClock.projectedFrame(
                        secondsAfter: ahead,
                        renderedFrames: mark.renderedFrames,
                        schedule: masterSchedule,
                        sampleRate: masterGrid.sampleRate,
                        rate: masterRate
                    )
                } else {
                    masterFrame = mark.frame + SyncClock.frameDelta(
                        seconds: ahead,
                        sampleRate: masterGrid.sampleRate,
                        rate: masterRate
                    )
                }
                startHost = scheduledHost
                logLeadMs = audio.seconds(from: ref, to: scheduledHost) * 1_000
                logSkewMs = skew * 1_000
            }
        } else if master.isPlaying, let live = audio?.playhead(tempoMaster) {
            masterFrame = live
            logMarkFrame = live
        }

        let masterDeck = SyncDeck(
            frame: masterFrame,
            bpm: masterGrid.bpm,
            firstDownbeatFrame: masterGrid.firstDownbeatFrame,
            sampleRate: masterGrid.sampleRate,
            rate: masterRate
        )
        let slaveDeck = SyncDeck(
            frame: slave.playhead,
            bpm: slaveGrid.bpm,
            firstDownbeatFrame: slaveGrid.firstDownbeatFrame,
            sampleRate: slaveGrid.sampleRate,
            rate: tempoMatch.rate
        )
        let nearest = PhaseSync.alignedFrame(
            follower: slaveDeck,
            leader: masterDeck,
            leaderBeatsPerFollowerBeat: tempoMatch.leaderBeatsPerFollowerBeat,
            fileLength: slave.frameCount
        )
        let alignedFrame = PhaseSync.closestEquivalent(
            to: nearest,
            inside: slave.loop,
            near: slave.playhead,
            framesPerBeat: slaveGrid.framesPerBeat
        )

        if let audio {
            let mDiag = audio.latencyDiagnostics(tempoMaster)
            let sDiag = audio.latencyDiagnostics(id)
            let mPhase = String(format: "%.4f", masterGrid.phase(at: masterFrame))
            let sPhase = String(format: "%.4f", slaveGrid.phase(at: alignedFrame))
            let leadText = String(format: "%.2f", logLeadMs)
            let skewText = String(format: "%.2f", logSkewMs)
            let rateText = String(format: "%.5f", tempoMatch.rate)
            let mBpmText = String(format: "%.3f", masterGrid.bpm)
            let sBpmText = String(format: "%.3f", slaveGrid.bpm)
            let mLatText = String(format: "%.2f", mDiag.timePitch * 1_000)
            let sLatText = String(format: "%.2f", sDiag.timePitch * 1_000)
            let outLatText = String(format: "%.2f", sDiag.output * 1_000)
            let ioBufText = String(format: "%.2f", sDiag.ioBuffer * 1_000)
            syncLog.info(
                "engageSync follower=\(id.letter, privacy: .public) master=\(self.tempoMaster.letter, privacy: .public) playing=\(slave.isPlaying, privacy: .public)/\(master.isPlaying, privacy: .public) mBPM=\(mBpmText, privacy: .public) sBPM=\(sBpmText, privacy: .public) mAnchor=\(masterGrid.firstDownbeatFrame, privacy: .public) sAnchor=\(slaveGrid.firstDownbeatFrame, privacy: .public) rate=\(rateText, privacy: .public) markFrame=\(logMarkFrame, privacy: .public) markRendered=\(logMarkRendered, privacy: .public) markHost=\(logMarkHost, privacy: .public) hostValid=\(logMarkHostValid, privacy: .public) pending=\(logMarkPending, privacy: .public) startHost=\(startHost ?? 0, privacy: .public) leadMs=\(leadText, privacy: .public) skewMs=\(skewText, privacy: .public) mPitchLatMs=\(mLatText, privacy: .public) sPitchLatMs=\(sLatText, privacy: .public) outLatMs=\(outLatText, privacy: .public) ioBufMs=\(ioBufText, privacy: .public) masterTarget=\(masterFrame, privacy: .public) followerOld=\(slave.playhead, privacy: .public) followerTarget=\(alignedFrame, privacy: .public) mPhase=\(mPhase, privacy: .public) sPhase=\(sPhase, privacy: .public)"
            )
        }

        phaseLock.reset()
        lastPhaseTick = Date()
        lastSyncedAt = Date()
        loggedInitialLockError = false

        let already = aligning
        aligning = true
        seek(id, toFrame: alignedFrame, startAtHostTime: state(id).isPlaying ? startHost : nil)
        if !already { aligning = false }
        return true
    }

    private func stepPhaseLock() {
        let now = Date()
        let dt = now.timeIntervalSince(lastPhaseTick)
        lastPhaseTick = now
        guard let followerID = syncLocked, followerID != tempoMaster, !aligning else { return }
        guard now.timeIntervalSince(lastSyncedAt) >= SyncClock.scheduleLead + 0.08 else { return }
        let master = state(tempoMaster)
        let follower = state(followerID)
        guard master.isPlaying, follower.isPlaying,
              let masterGrid = master.beatGrid,
              let followerGrid = follower.beatGrid,
              let audio,
              let mMark = audio.renderMark(tempoMaster),
              let fMark = audio.renderMark(followerID),
              !mMark.isPendingStart,
              !fMark.isPendingStart else {
            return
        }

        let masterRate = max(audio.playbackRate(tempoMaster), 0.0001)
        guard case .match(let match) = TempoSync.plan(
            sourceBPM: followerGrid.bpm,
            targetEffectiveBPM: masterGrid.bpm * masterRate
        ) else {
            return
        }
        if abs(match.rate - follower.playbackRate) > 1e-6 {
            update(followerID) { $0.playbackRate = match.rate }
        }

        let commonHost = max(mMark.hostTime, fMark.hostTime)
        let mLatency = audio.playbackLatency(tempoMaster)
        let fLatency = audio.playbackLatency(followerID)
        let maxLatency = max(mLatency, fLatency)
        let mAdvance = audio.seconds(from: mMark.hostTime, to: commonHost) + (maxLatency - mLatency)
        let fAdvance = audio.seconds(from: fMark.hostTime, to: commonHost) + (maxLatency - fLatency)

        let appliedFollowerRate = max(audio.playbackRate(followerID), 0.0001)
        let mSchedule = audio.activeSchedule(tempoMaster)
        let fSchedule = audio.activeSchedule(followerID)
        let mFrame = mSchedule.isEmpty
            ? mMark.frame + SyncClock.frameDelta(seconds: mAdvance, sampleRate: masterGrid.sampleRate, rate: masterRate)
            : SyncClock.projectedFrame(
                secondsAfter: mAdvance,
                renderedFrames: mMark.renderedFrames,
                schedule: mSchedule,
                sampleRate: masterGrid.sampleRate,
                rate: masterRate
            )
        let fFrame = fSchedule.isEmpty
            ? fMark.frame + SyncClock.frameDelta(seconds: fAdvance, sampleRate: followerGrid.sampleRate, rate: appliedFollowerRate)
            : SyncClock.projectedFrame(
                secondsAfter: fAdvance,
                renderedFrames: fMark.renderedFrames,
                schedule: fSchedule,
                sampleRate: followerGrid.sampleRate,
                rate: appliedFollowerRate
            )

        let errorSeconds = PhaseSync.phaseErrorSeconds(
            follower: SyncDeck(
                frame: fFrame,
                bpm: followerGrid.bpm,
                firstDownbeatFrame: followerGrid.firstDownbeatFrame,
                sampleRate: followerGrid.sampleRate,
                rate: match.rate
            ),
            leader: SyncDeck(
                frame: mFrame,
                bpm: masterGrid.bpm,
                firstDownbeatFrame: masterGrid.firstDownbeatFrame,
                sampleRate: masterGrid.sampleRate,
                rate: masterRate
            ),
            leaderBeatsPerFollowerBeat: match.leaderBeatsPerFollowerBeat
        )

        let adjusted = phaseLock.adjustedRate(baseRate: match.rate, phaseErrorSeconds: errorSeconds, dt: dt)
        if abs(adjusted - appliedFollowerRate) > 1e-4 {
            audio.setPlaybackRate(followerID, rate: adjusted)
        }

        if !loggedInitialLockError || now.timeIntervalSince(lastPhaseLog) >= 1.0 {
            loggedInitialLockError = true
            lastPhaseLog = now
            let errMs = String(format: "%.2f", errorSeconds * 1_000)
            let baseText = String(format: "%.5f", match.rate)
            let appliedText = String(format: "%.5f", adjusted)
            let trimText = String(format: "%.5f", phaseLock.integralTrim)
            syncLog.info(
                "phaseLock follower=\(followerID.letter, privacy: .public) errMs=\(errMs, privacy: .public) baseRate=\(baseText, privacy: .public) appliedRate=\(appliedText, privacy: .public) iTrim=\(trimText, privacy: .public) mFrame=\(mFrame, privacy: .public) fFrame=\(fFrame, privacy: .public)"
            )
        }
    }

    private func realignLockedDeck(
        afterChangeTo id: DeckID,
        forcedMasterStart: (frame: Int, hostTime: UInt64)? = nil
    ) {
        guard let locked = syncLocked, !aligning else { return }
        guard id == locked || id == tempoMaster else { return }
        aligning = true
        defer { aligning = false }
        if !engageSync(locked, forcedMasterStart: id == tempoMaster ? forcedMasterStart : nil) {
            syncLocked = nil
            phaseLock.reset()
        }
    }

    /// The first deck to play becomes the master, unless the user already picked one.
    private func claimMasterIfUnpinned(_ id: DeckID) {
        guard !masterPinned else { return }
        guard tempoMaster == id || !state(tempoMaster).isPlaying else { return }
        guard !state(id.other).isPlaying else { return }
        tempoMaster = id
        syncLocked = nil
        phaseLock.reset()
    }

    /// When the master stops and the other deck is still going, that deck takes over.
    private func handoffMasterIfStopped(_ id: DeckID) {
        guard tempoMaster == id, state(id.other).isPlaying else { return }
        tempoMaster = id.other
        masterPinned = false
        syncLocked = nil
        phaseLock.reset()
        ensureFollowerSync()
    }

    private func capturePlayhead(_ id: DeckID, into deck: inout DeckState) {
        if deck.isPlaying, audio?.isNodePlaying(id) == true, let frame = audio?.playhead(id) {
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
        for id in DeckID.allCases {
            for slot in FXSlotID.allCases {
                audio?.setSend(slot, deck: id, enabled: state(id).fxSend(slot))
            }
        }
    }

    private func pushEffectLevels() {
        for slot in FXSlotID.allCases {
            audio?.setWet(slot, wet(slot))
            if let kind = assignment.kind(on: slot) {
                pushFeedback(kind)
            }
        }
    }

    private func pushFeedback(_ kind: EffectKind) {
        guard let slot = assignment.slot(of: kind) else { return }
        audio?.setFeedback(slot, parameters(for: kind).feedback)
    }

    private func pushEffectClock(force: Bool) {
        let times = FXSlotID.allCases.map { slotSeconds($0) }
        if !force, zip(times, lastFXTime).allSatisfy({ abs($0 - $1) < 0.001 }) {
            return
        }
        lastFXTime = times
        audio?.setEffectTimes(times)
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

    /// Keeps the other deck locked to the master. No grid means original speed.
    private func ensureFollowerSync() {
        let follower = tempoMaster.other
        guard state(follower).hasTrack else {
            syncLocked = nil
            phaseLock.reset()
            return
        }
        guard state(follower).beatGrid != nil, state(tempoMaster).beatGrid != nil else {
            syncLocked = nil
            phaseLock.reset()
            clearSyncNote(follower)
            if state(follower).beatGrid == nil, abs(state(follower).playbackRate - 1) > 0.0001 {
                update(follower) { $0.playbackRate = 1 }
                audio?.setPlaybackRate(follower, rate: 1)
            }
            return
        }
        if engageSync(follower) {
            syncLocked = follower
        } else {
            syncLocked = nil
            phaseLock.reset()
        }
    }

    private func showSyncNote(_ id: DeckID, _ text: String, sticky: Bool = false) {
        let token = UUID()
        syncNoteTokens[id] = token
        var notes = syncNotes
        notes[id] = text
        syncNotes = notes
        guard !sticky else { return }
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
