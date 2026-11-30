import AVFoundation
import DeckMixCore
import Foundation
import MediaPlayer
import os
import UIKit

private struct FilterSmooth {
    var side: ChannelFilter.Side = .bypass
    var cutoff = 1_000.0
    var resonance = 0.0
    var bandwidth = ChannelFilter.resonanceBandwidth
}

private let syncLog = Logger(subsystem: "com.deckmix.t0", category: "Sync")

/// A player position and the host time at which that position was rendered.
struct RenderMark {
    var frame: Int
    var renderedFrames: Int
    var hostTime: UInt64
    var isHostTimeValid: Bool
    var isPendingStart: Bool
}

/// Each deck is player → time pitch → EQ → filter → fader → main mix (dry).
/// The filter sits before the fader, so it is in the post-fader FX sends too.
/// A tap on each filter output is the pre-fader channel meter.
/// The fader fans out into per-deck send mixers. FX1 is the first effect chain
/// and FX2 is the second. Each slot can run echo or delay; the unit stays, and
/// only its tone changes. The returns land on later buses of the main mix.
/// Nothing feeds an effect back into a deck, so the graph has no cycle.
/// Turning a send down stops new audio from entering that effect; the unit
/// itself keeps running, so the tail rings out.
/// Whatever route iOS is using — phone, wired, Bluetooth — is the only output.
final class MixerEngine {
    static let sampleRate: Double = 44_100

    let engine = AVAudioEngine()
    let playerA = AVAudioPlayerNode()
    let playerB = AVAudioPlayerNode()
    /// Time stretch after each player. `rate` changes tempo; `pitch` stays at 0
    /// so sync does not chipmunk the track. ±16% is well inside this unit's range.
    let pitchA = AVAudioUnitTimePitch()
    let pitchB = AVAudioUnitTimePitch()
    /// Tone control sits before the deck fader, so a cut is not undone by the volume.
    let eqA = AVAudioUnitEQ(numberOfBands: 3)
    let eqB = AVAudioUnitEQ(numberOfBands: 3)
    /// Xone-style filter: two poles each way, plus a resonance peak. Bypassed at center.
    let filterA = AVAudioUnitEQ(numberOfBands: 5)
    let filterB = AVAudioUnitEQ(numberOfBands: 5)
    let faderA = AVAudioMixerNode()
    let faderB = AVAudioMixerNode()
    /// One mixer per send so a channel can leave the effect without cutting the other channel or the tail.
    let echoSendA = AVAudioMixerNode()
    let echoSendB = AVAudioMixerNode()
    let delaySendA = AVAudioMixerNode()
    let delaySendB = AVAudioMixerNode()
    let echoBus = AVAudioMixerNode()
    let delayBus = AVAudioMixerNode()
    let echo = AVAudioUnitDelay()
    let delay = AVAudioUnitDelay()
    let echoReturn = AVAudioMixerNode()
    let delayReturn = AVAudioMixerNode()
    let mix = AVAudioMixerNode()

    var onRemotePlay: (() -> Void)?
    var onRemotePause: (() -> Void)?
    var onRouteLost: (() -> Void)?
    var onInterruptionBegan: (() -> Void)?
    var onInterruptionEnded: ((Bool) -> Void)?

    private var fileA: AVAudioFile?
    private var fileB: AVAudioFile?
    private var readerA: AVAudioFile?
    private var readerB: AVAudioFile?
    private var lengthA = 0
    private var lengthB = 0
    private var scheduleA: [ScheduledSegment] = []
    private var scheduleB: [ScheduledSegment] = []
    private var scheduledStartA: RenderMark?
    private var scheduledStartB: RenderMark?
    private var appliedRateA = 1.0
    private var appliedRateB = 1.0
    private var connectedFormat: AVAudioFormat?
    private let session = AVAudioSession.sharedInstance()
    private var echoSendOn = (a: false, b: false)
    private var delaySendOn = (a: false, b: false)
    private var fx1Ramp = SlotRamp(kind: .echo, wet: 0.45)
    private var fx2Ramp = SlotRamp(kind: .delay, wet: 0.45)
    private let probeA = MeterProbe()
    private let probeB = MeterProbe()
    private var smoothTimer: Timer?
    private var eqTargetA = (low: 0.0, mid: 0.0, high: 0.0)
    private var eqTargetB = (low: 0.0, mid: 0.0, high: 0.0)
    private var eqNowA = (low: 0.0, mid: 0.0, high: 0.0)
    private var eqNowB = (low: 0.0, mid: 0.0, high: 0.0)
    private var filterGoalA = (position: ChannelFilter.centerPosition, enabled: true)
    private var filterGoalB = (position: ChannelFilter.centerPosition, enabled: true)
    private var filterNowA = FilterSmooth()
    private var filterNowB = FilterSmooth()

    init() throws {
        try session.setCategory(.playback, mode: .default, options: [])
        try? session.setPreferredIOBufferDuration(0.005)
        try session.setActive(true)

        pitchA.pitch = 0
        pitchB.pitch = 0
        configure(eqA)
        configure(eqB)
        configureFilter(filterA)
        configureFilter(filterB)
        configureEcho(echo)
        configureDelay(delay)
        engine.attach(playerA)
        engine.attach(playerB)
        engine.attach(pitchA)
        engine.attach(pitchB)
        engine.attach(eqA)
        engine.attach(eqB)
        engine.attach(filterA)
        engine.attach(filterB)
        engine.attach(faderA)
        engine.attach(faderB)
        engine.attach(echoSendA)
        engine.attach(echoSendB)
        engine.attach(delaySendA)
        engine.attach(delaySendB)
        engine.attach(echoBus)
        engine.attach(delayBus)
        engine.attach(echo)
        engine.attach(delay)
        engine.attach(echoReturn)
        engine.attach(delayReturn)
        engine.attach(mix)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 2) else {
            throw EngineError.unexpectedFormat
        }
        connect(format)
        installMeterTaps()
        engine.prepare()
        try engine.start()
        startSmoothing()

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(handleInterruption), name: AVAudioSession.interruptionNotification, object: session)
        center.addObserver(self, selector: #selector(handleRouteChange), name: AVAudioSession.routeChangeNotification, object: session)
        installRemoteCommands()
    }

    deinit {
        smoothTimer?.invalidate()
        removeMeterTaps()
    }

    func attach(deck: DeckID, url: URL, frameCount: Int) throws {
        let playback = try AVAudioFile(forReading: url)
        let reader = try AVAudioFile(forReading: url)
        let format = playback.processingFormat
        guard format.commonFormat == .pcmFormatFloat32, format.channelCount == 2, format.sampleRate > 0 else {
            throw EngineError.unexpectedFormat
        }
        node(deck).stop()
        try adopt(format)
        switch deck {
        case .a:
            fileA = playback
            readerA = reader
            lengthA = frameCount
            scheduleA = []
            scheduledStartA = nil
        case .b:
            fileB = playback
            readerB = reader
            lengthB = frameCount
            scheduleB = []
            scheduledStartB = nil
        }
    }

    func stop(_ deck: DeckID) {
        node(deck).stop()
        timePitch(deck).reset()
        setSchedule([], for: deck)
        setScheduledStart(nil, for: deck)
    }

    /// Playback rate for one deck. 1 is original speed. Pitch is forced back to 0
    /// so a tempo change does not also transpose the track.
    func setPlaybackRate(_ deck: DeckID, rate: Double) {
        let unit = timePitch(deck)
        let clamped = min(32, max(1.0 / 32.0, rate))
        unit.pitch = 0
        unit.rate = Float(clamped)
        switch deck {
        case .a: appliedRateA = clamped
        case .b: appliedRateB = clamped
        }
    }

    func playbackRate(_ deck: DeckID) -> Double {
        deck == .a ? appliedRateA : appliedRateB
    }

    func activeSchedule(_ deck: DeckID) -> [ScheduledSegment] {
        schedule(for: deck)
    }

    /// Stop, queue the schedule, and optionally start. Calling this is what
    /// makes a seek or a new loop audible. The looping piece is one buffer
    /// built by `LoopBufferPlan` and scheduled with `.loops`, so once it is
    /// playing the wrap is the node repeating samples, not a timer.
    /// The loop is still a whole number of source beats; `rate` only changes
    /// how fast those samples are pulled through the time-pitch unit.
    ///
    /// Segments are always scheduled with `at: nil` (player timeline 0) and any
    /// future start host time is passed to `player.play(at:)` so `playerTime`
    /// starts at 0 on the scheduled host time rather than offset by the lead.
    func setTransport(
        deck: DeckID,
        frame: Int,
        loop: SampleRange?,
        playing: Bool,
        rate: Double,
        startAtHostTime: UInt64? = nil
    ) throws {
        guard let file = playbackFile(deck), let reader = readerFile(deck) else { return }
        let length = storedLength(deck)
        guard length > 0 else { return }
        let segments = PlaybackSchedule.segments(from: frame, fileLength: length, loop: loop)
        let player = node(deck)
        player.stop()
        timePitch(deck).reset()
        setPlaybackRate(deck, rate: rate)
        setScheduledStart(nil, for: deck)

        var firstSegmentLength = 0
        for segment in segments {
            if segment.loops {
                let region = SampleRange(startFrame: segment.startFrame, lengthFrames: segment.lengthFrames)
                let buffer = try loopBuffer(reader: reader, region: region, offset: segment.loopOffset)
                player.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
                if firstSegmentLength == 0 { firstSegmentLength = segment.lengthFrames }
            } else {
                guard segment.lengthFrames > 0 else { continue }
                guard segment.lengthFrames <= Int(UInt32.max) else { throw EngineError.sliceTooBig }
                player.scheduleSegment(
                    file,
                    startingFrame: AVAudioFramePosition(segment.startFrame),
                    frameCount: AVAudioFrameCount(segment.lengthFrames),
                    at: nil,
                    completionHandler: nil
                )
                if firstSegmentLength == 0 { firstSegmentLength = segment.lengthFrames }
            }
        }
        setSchedule(segments, for: deck)
        guard playing, !segments.isEmpty else { return }
        if !engine.isRunning {
            try session.setActive(true)
            try engine.start()
        }
        if firstSegmentLength > 0 {
            player.prepare(withFrameCount: AVAudioFrameCount(min(8_192, firstSegmentLength)))
        }
        if let startAtHostTime {
            let now = currentHostTime()
            let ref = referenceHostTime()
            let leadFromNowMs = String(format: "%.2f", seconds(from: now, to: startAtHostTime) * 1_000)
            let leadFromRefMs = String(format: "%.2f", seconds(from: ref, to: startAtHostTime) * 1_000)
            let rateText = String(format: "%.5f", rate)
            let pitchLatMs = String(format: "%.2f", timePitch(deck).latency * 1_000)
            syncLog.info(
                "playAt deck=\(deck.letter, privacy: .public) frame=\(frame, privacy: .public) rate=\(rateText, privacy: .public) startHost=\(startAtHostTime, privacy: .public) nowHost=\(now, privacy: .public) leadNowMs=\(leadFromNowMs, privacy: .public) leadRefMs=\(leadFromRefMs, privacy: .public) pitchLatMs=\(pitchLatMs, privacy: .public)"
            )
            setScheduledStart(
                RenderMark(
                    frame: frame,
                    renderedFrames: 0,
                    hostTime: startAtHostTime,
                    isHostTimeValid: true,
                    isPendingStart: true
                ),
                for: deck
            )
            player.play(at: AVAudioTime(hostTime: startAtHostTime))
        } else {
            player.play()
        }
    }

    /// Where the player had rendered, and the host time of that render.
    /// While a future `play(at:)` start is pending (`playerTime < 0`), returns
    /// that scheduled start mark so sync calls during the lead window stay exact.
    func renderMark(_ deck: DeckID) -> RenderMark? {
        let schedule = schedule(for: deck)
        guard !schedule.isEmpty else { return nil }
        let player = node(deck)
        if let nodeTime = player.lastRenderTime,
           let playerTime = player.playerTime(forNodeTime: nodeTime),
           playerTime.sampleTime >= 0 {
            setScheduledStart(nil, for: deck)
            let rendered = Int(playerTime.sampleTime)
            let frame = PlayheadMapper.sourceFrame(renderedFrames: rendered, schedule: schedule)
            if nodeTime.isHostTimeValid {
                return RenderMark(
                    frame: frame,
                    renderedFrames: rendered,
                    hostTime: nodeTime.hostTime,
                    isHostTimeValid: true,
                    isPendingStart: false
                )
            }
            if let fallback = mix.lastRenderTime, fallback.isHostTimeValid {
                return RenderMark(
                    frame: frame,
                    renderedFrames: rendered,
                    hostTime: fallback.hostTime,
                    isHostTimeValid: false,
                    isPendingStart: false
                )
            }
            return RenderMark(
                frame: frame,
                renderedFrames: rendered,
                hostTime: currentHostTime(),
                isHostTimeValid: false,
                isPendingStart: false
            )
        }
        return scheduledStart(for: deck)
    }

    func currentHostTime() -> UInt64 {
        mach_absolute_time()
    }

    /// Current render-timeline host time: at least `mach_absolute_time()`, and
    /// at least `mix.lastRenderTime.hostTime` (which leads wall time by output
    /// latency on Bluetooth/AirPods routes).
    func referenceHostTime() -> UInt64 {
        let now = currentHostTime()
        if let mixTime = mix.lastRenderTime, mixTime.isHostTimeValid {
            return max(now, mixTime.hostTime)
        }
        return now
    }

    func hostTime(secondsAfter seconds: Double, from hostTime: UInt64) -> UInt64 {
        let lead = seconds.isFinite ? max(0, seconds) : 0
        return hostTime &+ AVAudioTime.hostTime(forSeconds: lead)
    }

    func seconds(from start: UInt64, to end: UInt64) -> Double {
        if end >= start {
            return AVAudioTime.seconds(forHostTime: end - start)
        }
        return -AVAudioTime.seconds(forHostTime: start - end)
    }

    /// Delay from a deck's player to the mix, so a restarted follower can be
    /// aimed at the leader sample that will be heard with it.
    func playbackLatency(_ deck: DeckID) -> Double {
        timePitch(deck).latency + eq(deck).latency + channelFilter(deck).latency
    }

    func latencyDiagnostics(_ deck: DeckID) -> (
        timePitch: Double,
        eq: Double,
        filter: Double,
        presentation: Double,
        output: Double,
        ioBuffer: Double
    ) {
        (
            timePitch: timePitch(deck).latency,
            eq: eq(deck).latency,
            filter: channelFilter(deck).latency,
            presentation: timePitch(deck).outputPresentationLatency,
            output: session.outputLatency,
            ioBuffer: session.ioBufferDuration
        )
    }

    func pause(_ deck: DeckID) {
        setScheduledStart(nil, for: deck)
        node(deck).pause()
    }

    func resume(_ deck: DeckID) throws {
        if !engine.isRunning {
            try session.setActive(true)
            try engine.start()
        }
        node(deck).play()
    }

    func isNodePlaying(_ deck: DeckID) -> Bool {
        node(deck).isPlaying
    }

    /// Source frame the player has reached since `setTransport`.
    ///
    /// `sampleTime` counts frames the player has rendered. The time-pitch unit
    /// pulls those frames faster or slower when `rate` isn't 1, so this stays a
    /// position in the file and is not scaled again here.
    func playhead(_ deck: DeckID) -> Int? {
        let schedule = schedule(for: deck)
        guard !schedule.isEmpty else { return nil }
        let player = node(deck)
        guard let nodeTime = player.lastRenderTime,
              let playerTime = player.playerTime(forNodeTime: nodeTime),
              playerTime.sampleTime >= 0 else {
            return nil
        }
        return PlayheadMapper.sourceFrame(renderedFrames: Int(playerTime.sampleTime), schedule: schedule)
    }

    func apply(_ gains: MixGains) {
        playerA.volume = 1
        playerB.volume = 1
        faderA.outputVolume = gains.deckA
        faderB.outputVolume = gains.deckB
        mix.outputVolume = 1
    }

    /// Shelf and mid gains in decibels. Applied on a short ramp so the bands don't zipper.
    func setEQ(_ deck: DeckID, low: Double, mid: Double, high: Double) {
        let target = (
            low: ChannelEQ.clamped(low),
            mid: ChannelEQ.clamped(mid),
            high: ChannelEQ.clamped(high)
        )
        switch deck {
        case .a: eqTargetA = target
        case .b: eqTargetB = target
        }
    }

    /// `position` 0 is full low-pass, 0.5 is bypass, 1 is full high-pass.
    /// `enabled` is the channel's filter-assign switch. Off is fully bypassed.
    func setFilter(_ deck: DeckID, position: Double, enabled: Bool) {
        let goal = (position: min(1, max(0, position)), enabled: enabled)
        switch deck {
        case .a: filterGoalA = goal
        case .b: filterGoalB = goal
        }
    }

    func setFX1Send(_ deck: DeckID, enabled: Bool) {
        switch deck {
        case .a: echoSendOn.a = enabled
        case .b: echoSendOn.b = enabled
        }
        applyEffectGains()
    }

    func setFX2Send(_ deck: DeckID, enabled: Bool) {
        switch deck {
        case .a: delaySendOn.a = enabled
        case .b: delaySendOn.b = enabled
        }
        applyEffectGains()
    }

    /// Wet return level, 0...1. The dry deck path is not turned down.
    func setFX1Wet(_ value: Double) {
        fx1Ramp.wet = Float(EffectTiming.wet(value))
        applyEffectGains()
    }

    func setFX2Wet(_ value: Double) {
        fx2Ramp.wet = Float(EffectTiming.wet(value))
        applyEffectGains()
    }

    /// `value` is 0...1. The unit wants percent.
    func setFX1Feedback(_ value: Double) {
        echo.feedback = Float(EffectTiming.feedback(value) * 100)
    }

    func setFX2Feedback(_ value: Double) {
        delay.feedback = Float(EffectTiming.feedback(value) * 100)
    }

    func setEffectTimes(fx1: Double, fx2: Double) {
        echo.delayTime = clampedDelay(fx1)
        delay.delayTime = clampedDelay(fx2)
    }

    /// `ramp` ducks the return, changes the slot's tone, then brings the return back.
    /// Nil clears the slot and leaves the return down. Pass false at launch.
    func setFXKind(_ slot: FXSlotID, _ kind: EffectKind?, ramp: Bool) {
        switch slot {
        case .fx1:
            updateKind(kind, ramp: &fx1Ramp, unit: echo, returnNode: echoReturn, animated: ramp)
        case .fx2:
            updateKind(kind, ramp: &fx2Ramp, unit: delay, returnNode: delayReturn, animated: ramp)
        }
    }

    /// Latest pre-fader levels. Safe to call from the main thread.
    func meterReading(_ deck: DeckID) -> (left: LevelReading, right: LevelReading) {
        deck == .a ? probeA.read() : probeB.read()
    }

    private func clampedDelay(_ seconds: Double) -> TimeInterval {
        let value = seconds.isFinite ? seconds : EffectTiming.minimumSeconds
        return min(EffectTiming.maximumSeconds, max(EffectTiming.minimumSeconds, value))
    }

    func updateNowPlaying(title: String, playing: Bool) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "t0",
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
        if let image = UIImage(named: "AppMark") {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func connect(_ format: AVAudioFormat) {
        engine.connect(playerA, to: pitchA, format: format)
        engine.connect(pitchA, to: eqA, format: format)
        engine.connect(eqA, to: filterA, format: format)
        engine.connect(filterA, to: faderA, format: format)
        engine.connect(faderA, to: [
            AVAudioConnectionPoint(node: mix, bus: 0),
            AVAudioConnectionPoint(node: echoSendA, bus: 0),
            AVAudioConnectionPoint(node: delaySendA, bus: 0),
        ], fromBus: 0, format: format)

        engine.connect(playerB, to: pitchB, format: format)
        engine.connect(pitchB, to: eqB, format: format)
        engine.connect(eqB, to: filterB, format: format)
        engine.connect(filterB, to: faderB, format: format)
        engine.connect(faderB, to: [
            AVAudioConnectionPoint(node: mix, bus: 1),
            AVAudioConnectionPoint(node: echoSendB, bus: 0),
            AVAudioConnectionPoint(node: delaySendB, bus: 0),
        ], fromBus: 0, format: format)

        engine.connect(echoSendA, to: echoBus, fromBus: 0, toBus: 0, format: format)
        engine.connect(echoSendB, to: echoBus, fromBus: 0, toBus: 1, format: format)
        engine.connect(echoBus, to: echo, format: format)
        engine.connect(echo, to: echoReturn, format: format)
        engine.connect(echoReturn, to: mix, fromBus: 0, toBus: 2, format: format)

        engine.connect(delaySendA, to: delayBus, fromBus: 0, toBus: 0, format: format)
        engine.connect(delaySendB, to: delayBus, fromBus: 0, toBus: 1, format: format)
        engine.connect(delayBus, to: delay, format: format)
        engine.connect(delay, to: delayReturn, format: format)
        engine.connect(delayReturn, to: mix, fromBus: 0, toBus: 3, format: format)

        engine.connect(mix, to: engine.mainMixerNode, format: format)
        connectedFormat = format
        playerA.volume = 1
        playerB.volume = 1
        applyEffectGains()
    }

    private func applyEffectGains() {
        echoSendA.outputVolume = echoSendOn.a ? 1 : 0
        echoSendB.outputVolume = echoSendOn.b ? 1 : 0
        delaySendA.outputVolume = delaySendOn.a ? 1 : 0
        delaySendB.outputVolume = delaySendOn.b ? 1 : 0
        if fx1Ramp.phase == .idle {
            fx1Ramp.gain = fx1Ramp.kind == nil ? 0 : fx1Ramp.wet
            echoReturn.outputVolume = fx1Ramp.gain
        }
        if fx2Ramp.phase == .idle {
            fx2Ramp.gain = fx2Ramp.kind == nil ? 0 : fx2Ramp.wet
            delayReturn.outputVolume = fx2Ramp.gain
        }
    }

    private func updateKind(
        _ kind: EffectKind?,
        ramp: inout SlotRamp,
        unit: AVAudioUnitDelay,
        returnNode: AVAudioMixerNode,
        animated: Bool
    ) {
        if kind == ramp.kind, ramp.pending == nil, !ramp.clearing, ramp.phase == .idle { return }
        if let kind, kind == ramp.pending, !ramp.clearing { return }
        let silent = ramp.wet <= 0.001
        if !animated || silent {
            ramp.kind = kind
            ramp.pending = nil
            ramp.clearing = false
            ramp.phase = .idle
            ramp.step = 0
            if let kind {
                applyTone(kind, to: unit)
                ramp.gain = ramp.wet
            } else {
                ramp.gain = 0
            }
            returnNode.outputVolume = ramp.gain
            return
        }
        if kind == nil {
            ramp.pending = nil
            ramp.clearing = true
            if ramp.phase != .down {
                ramp.phase = .down
                ramp.step = 0
            }
            return
        }
        if kind == ramp.kind, ramp.phase == .down, ramp.pending == nil {
            ramp.clearing = false
            ramp.phase = .up
            ramp.step = 0
            return
        }
        ramp.clearing = false
        ramp.pending = kind
        if ramp.phase != .down {
            ramp.phase = .down
            ramp.step = 0
        }
    }

    private func stepFXRamps() {
        stepRamp(&fx1Ramp, unit: echo, returnNode: echoReturn)
        stepRamp(&fx2Ramp, unit: delay, returnNode: delayReturn)
    }

    private func stepRamp(_ ramp: inout SlotRamp, unit: AVAudioUnitDelay, returnNode: AVAudioMixerNode) {
        switch ramp.phase {
        case .idle:
            ramp.gain = ramp.kind == nil ? 0 : ramp.wet
        case .down:
            ramp.step += 1
            let progress = min(1, Float(ramp.step) / Float(SlotRamp.downSteps))
            ramp.gain = ramp.wet * (1 - progress)
            if ramp.step >= SlotRamp.downSteps {
                if ramp.clearing {
                    ramp.kind = nil
                    ramp.clearing = false
                    ramp.pending = nil
                    ramp.phase = .idle
                    ramp.step = 0
                    ramp.gain = 0
                } else if let pending = ramp.pending {
                    ramp.kind = pending
                    applyTone(pending, to: unit)
                    ramp.pending = nil
                    ramp.phase = .up
                    ramp.step = 0
                    ramp.gain = 0
                } else {
                    ramp.phase = .up
                    ramp.step = 0
                    ramp.gain = 0
                }
            }
        case .up:
            ramp.step += 1
            let progress = min(1, Float(ramp.step) / Float(SlotRamp.upSteps))
            ramp.gain = ramp.wet * progress
            if ramp.step >= SlotRamp.upSteps {
                ramp.phase = .idle
                ramp.gain = ramp.wet
            }
        }
        returnNode.outputVolume = ramp.gain
    }

    /// Echo is the damped repeat. Delay is the clean one. The delay time and
    /// feedback stay where the slot left them.
    private func applyTone(_ kind: EffectKind, to unit: AVAudioUnitDelay) {
        switch kind {
        case .echo:
            unit.lowPassCutoff = 2_200
        case .delay:
            unit.lowPassCutoff = 14_000
        }
    }

    private func configureEcho(_ unit: AVAudioUnitDelay) {
        unit.wetDryMix = 100
        unit.feedback = 70
        unit.lowPassCutoff = 2_200
        unit.delayTime = EffectTiming.seconds(fraction: .half, bpm: EffectTiming.fallbackBPM)
    }

    private func configureDelay(_ unit: AVAudioUnitDelay) {
        unit.wetDryMix = 100
        unit.feedback = 35
        unit.lowPassCutoff = 14_000
        unit.delayTime = EffectTiming.seconds(fraction: .quarter, bpm: EffectTiming.fallbackBPM)
    }

    private func configure(_ eq: AVAudioUnitEQ) {
        eq.globalGain = 0
        let low = eq.bands[0]
        low.filterType = .lowShelf
        low.frequency = Float(EQBand.low.frequency)
        low.gain = 0
        low.bypass = false

        let mid = eq.bands[1]
        mid.filterType = .parametric
        mid.frequency = Float(EQBand.mid.frequency)
        mid.bandwidth = Float(EQBand.mid.bandwidth)
        mid.gain = 0
        mid.bypass = false

        let high = eq.bands[2]
        high.filterType = .highShelf
        high.frequency = Float(EQBand.high.frequency)
        high.gain = 0
        high.bypass = false
    }

    /// Two low-pass poles and two high-pass poles, plus one resonance peak.
    /// Everything starts bypassed so center (and filter-assign off) is transparent.
    private func configureFilter(_ unit: AVAudioUnitEQ) {
        unit.globalGain = 0
        for index in 0..<2 {
            let band = unit.bands[index]
            band.filterType = .lowPass
            band.frequency = 1_000
            band.bandwidth = 1
            band.gain = 0
            band.bypass = true
        }
        for index in 2..<4 {
            let band = unit.bands[index]
            band.filterType = .highPass
            band.frequency = 1_000
            band.bandwidth = 1
            band.gain = 0
            band.bypass = true
        }
        let peak = unit.bands[4]
        peak.filterType = .parametric
        peak.frequency = 1_000
        peak.bandwidth = Float(ChannelFilter.resonanceBandwidth)
        peak.gain = 0
        peak.bypass = true
    }

    private func startSmoothing() {
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.stepSmoothing()
        }
        RunLoop.main.add(timer, forMode: .common)
        smoothTimer = timer
    }

    /// Glide EQ gains and filter cutoff toward the knobs. Mode changes (bypass,
    /// low-pass, high-pass) apply immediately so the center detent is silent.
    private func stepSmoothing() {
        glideEQ(&eqNowA, toward: eqTargetA)
        glideEQ(&eqNowB, toward: eqTargetB)
        writeEQ(eqA, gains: eqNowA)
        writeEQ(eqB, gains: eqNowB)
        glideFilter(&filterNowA, toward: filterGoalA)
        glideFilter(&filterNowB, toward: filterGoalB)
        writeFilter(filterA, state: filterNowA)
        writeFilter(filterB, state: filterNowB)
        stepFXRamps()
    }

    private func glideEQ(_ now: inout (low: Double, mid: Double, high: Double), toward target: (low: Double, mid: Double, high: Double)) {
        approach(&now.low, target.low)
        approach(&now.mid, target.mid)
        approach(&now.high, target.high)
    }

    private func glideFilter(_ now: inout FilterSmooth, toward goal: (position: Double, enabled: Bool)) {
        let curve = goal.enabled
            ? ChannelFilter.curve(forPosition: goal.position)
            : ChannelFilter.curve(forPosition: ChannelFilter.centerPosition)
        if curve.side != now.side {
            now.side = curve.side
            now.cutoff = curve.cutoffHz
        } else {
            approachLog(&now.cutoff, curve.cutoffHz)
        }
        approach(&now.resonance, curve.resonanceGainDB)
        now.bandwidth = curve.resonanceBandwidth
    }

    private func writeEQ(_ unit: AVAudioUnitEQ, gains: (low: Double, mid: Double, high: Double)) {
        unit.globalGain = 0
        let values = [gains.low, gains.mid, gains.high]
        for index in 0..<3 {
            let band = unit.bands[index]
            band.bypass = false
            band.gain = Float(values[index])
        }
    }

    private func writeFilter(_ unit: AVAudioUnitEQ, state: FilterSmooth) {
        unit.globalGain = 0
        let lowPass = state.side == .lowPass
        let highPass = state.side == .highPass
        let hz = Float(min(20_000, max(20, state.cutoff)))
        for index in 0..<2 {
            let band = unit.bands[index]
            band.frequency = hz
            band.bandwidth = 1
            band.bypass = !lowPass
        }
        for index in 2..<4 {
            let band = unit.bands[index]
            band.frequency = hz
            band.bandwidth = 1
            band.bypass = !highPass
        }
        let peak = unit.bands[4]
        peak.frequency = hz
        peak.bandwidth = Float(state.bandwidth)
        peak.gain = Float(state.resonance)
        peak.bypass = state.side == .bypass || state.resonance < 0.2
    }

    private func approach(_ value: inout Double, _ target: Double) {
        value += (target - value) * 0.38
        if abs(target - value) < 0.04 { value = target }
    }

    private func approachLog(_ value: inout Double, _ target: Double) {
        let safeTarget = max(target, 1)
        let safeValue = max(value, 1)
        let next = exp(log(safeValue) + (log(safeTarget) - log(safeValue)) * 0.38)
        if abs(next - safeTarget) / safeTarget < 0.012 {
            value = safeTarget
        } else {
            value = next
        }
    }

    private func adopt(_ format: AVAudioFormat) throws {
        if let connectedFormat,
           connectedFormat.sampleRate == format.sampleRate,
           connectedFormat.channelCount == format.channelCount,
           connectedFormat.commonFormat == format.commonFormat,
           connectedFormat.isInterleaved == format.isInterleaved {
            return
        }
        let wasRunning = engine.isRunning
        engine.stop()
        removeMeterTaps()
        engine.disconnectNodeOutput(playerA)
        engine.disconnectNodeOutput(playerB)
        engine.disconnectNodeOutput(pitchA)
        engine.disconnectNodeOutput(pitchB)
        engine.disconnectNodeOutput(eqA)
        engine.disconnectNodeOutput(eqB)
        engine.disconnectNodeOutput(filterA)
        engine.disconnectNodeOutput(filterB)
        engine.disconnectNodeOutput(faderA)
        engine.disconnectNodeOutput(faderB)
        engine.disconnectNodeOutput(echoSendA)
        engine.disconnectNodeOutput(echoSendB)
        engine.disconnectNodeOutput(delaySendA)
        engine.disconnectNodeOutput(delaySendB)
        engine.disconnectNodeOutput(echoBus)
        engine.disconnectNodeOutput(delayBus)
        engine.disconnectNodeOutput(echo)
        engine.disconnectNodeOutput(delay)
        engine.disconnectNodeOutput(echoReturn)
        engine.disconnectNodeOutput(delayReturn)
        engine.disconnectNodeOutput(mix)
        connect(format)
        installMeterTaps()
        engine.prepare()
        if wasRunning {
            try engine.start()
        }
    }

    private func installMeterTaps() {
        guard let format = connectedFormat else { return }
        installMeterTap(on: filterA, probe: probeA, format: format)
        installMeterTap(on: filterB, probe: probeB, format: format)
    }

    private func removeMeterTaps() {
        filterA.removeTap(onBus: 0)
        filterB.removeTap(onBus: 0)
    }

    /// Post-EQ, post-filter, pre-fader. The block only stores two levels.
    private func installMeterTap(on node: AVAudioNode, probe: MeterProbe, format: AVAudioFormat) {
        node.removeTap(onBus: 0)
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let data = buffer.floatChannelData else { return }
            let frames = Int(buffer.frameLength)
            guard frames > 0 else { return }
            let channels = Int(buffer.format.channelCount)
            let left = LevelMeter.measure(samples: data[0], count: frames)
            let right = channels > 1 ? LevelMeter.measure(samples: data[1], count: frames) : left
            probe.store(left: left, right: right)
        }
    }

    private func loopBuffer(reader: AVAudioFile, region: SampleRange, offset: Int) throws -> AVAudioPCMBuffer {
        let slices = LoopBufferPlan.slices(loop: region, offset: offset)
        let total = slices.reduce(0) { $0 + $1.lengthFrames }
        guard total > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: reader.processingFormat, frameCapacity: AVAudioFrameCount(total)) else {
            throw EngineError.unreadableSlice
        }
        var cursor = 0
        for slice in slices where slice.lengthFrames > 0 {
            guard let chunk = AVAudioPCMBuffer(pcmFormat: reader.processingFormat, frameCapacity: AVAudioFrameCount(slice.lengthFrames)) else {
                throw EngineError.unreadableSlice
            }
            reader.framePosition = AVAudioFramePosition(slice.startFrame)
            try reader.read(into: chunk, frameCount: AVAudioFrameCount(slice.lengthFrames))
            guard Int(chunk.frameLength) == slice.lengthFrames else { throw EngineError.unreadableSlice }
            try write(chunk, into: buffer, at: cursor)
            cursor += slice.lengthFrames
        }
        buffer.frameLength = AVAudioFrameCount(cursor)
        return buffer
    }

    private func write(_ chunk: AVAudioPCMBuffer, into buffer: AVAudioPCMBuffer, at offset: Int) throws {
        let frames = Int(chunk.frameLength)
        let channels = Int(chunk.format.channelCount)
        if let sourcePlanes = chunk.floatChannelData, let destinationPlanes = buffer.floatChannelData {
            for channel in 0..<channels {
                (destinationPlanes[channel] + offset).update(from: sourcePlanes[channel], count: frames)
            }
            return
        }
        guard chunk.format.isInterleaved, buffer.format.isInterleaved, chunk.format.commonFormat == .pcmFormatFloat32 else {
            throw EngineError.unexpectedFormat
        }
        let sourceList = UnsafeMutableAudioBufferListPointer(chunk.mutableAudioBufferList)
        let destinationList = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        guard let source = sourceList.first?.mData?.assumingMemoryBound(to: Float.self),
              let destination = destinationList.first?.mData?.assumingMemoryBound(to: Float.self) else {
            throw EngineError.unexpectedFormat
        }
        destination.advanced(by: offset * channels).update(from: source, count: frames * channels)
    }

    private func node(_ deck: DeckID) -> AVAudioPlayerNode {
        deck == .a ? playerA : playerB
    }

    private func timePitch(_ deck: DeckID) -> AVAudioUnitTimePitch {
        deck == .a ? pitchA : pitchB
    }

    private func eq(_ deck: DeckID) -> AVAudioUnitEQ {
        deck == .a ? eqA : eqB
    }

    private func channelFilter(_ deck: DeckID) -> AVAudioUnitEQ {
        deck == .a ? filterA : filterB
    }

    private func playbackFile(_ deck: DeckID) -> AVAudioFile? {
        deck == .a ? fileA : fileB
    }

    private func readerFile(_ deck: DeckID) -> AVAudioFile? {
        deck == .a ? readerA : readerB
    }

    private func storedLength(_ deck: DeckID) -> Int {
        deck == .a ? lengthA : lengthB
    }

    private func schedule(for deck: DeckID) -> [ScheduledSegment] {
        deck == .a ? scheduleA : scheduleB
    }

    private func setSchedule(_ schedule: [ScheduledSegment], for deck: DeckID) {
        switch deck {
        case .a: scheduleA = schedule
        case .b: scheduleB = schedule
        }
    }

    private func scheduledStart(for deck: DeckID) -> RenderMark? {
        deck == .a ? scheduledStartA : scheduledStartB
    }

    private func setScheduledStart(_ mark: RenderMark?, for deck: DeckID) {
        switch deck {
        case .a: scheduledStartA = mark
        case .b: scheduledStartB = mark
        }
    }

    private func installRemoteCommands() {
        UIApplication.shared.beginReceivingRemoteControlEvents()
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            self?.dispatch { $0.onRemotePlay?() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            self?.dispatch { $0.onRemotePause?() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.dispatch { engine in
                if engine.playerA.isPlaying || engine.playerB.isPlaying {
                    engine.onRemotePause?()
                } else {
                    engine.onRemotePlay?()
                }
            }
            return .success
        }
    }

    private func dispatch(_ body: @escaping (MixerEngine) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            body(self)
        }
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            dispatch { $0.onInterruptionBegan?() }
            return
        }
        let optionRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionRaw).contains(.shouldResume)
        dispatch { engine in
            try? engine.session.setActive(true)
            if !engine.engine.isRunning {
                try? engine.engine.start()
            }
            engine.onInterruptionEnded?(shouldResume)
        }
    }

    @objc private func handleRouteChange(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
              reason == .oldDeviceUnavailable else { return }
        dispatch { engine in
            engine.playerA.pause()
            engine.playerB.pause()
            engine.onRouteLost?()
        }
    }
}

enum EngineError: LocalizedError {
    case unexpectedFormat
    case unreadableSlice
    case sliceTooBig

    var errorDescription: String? {
        switch self {
        case .unexpectedFormat:
            return "The converted track wasn't in the format the mixer expected. Try another file."
        case .unreadableSlice:
            return "Couldn't read the loop out of that track."
        case .sliceTooBig:
            return "That section of the track is too long to schedule."
        }
    }
}

/// Duck the return, change the effect, then rise. About 50 ms down and 70 ms up at 60 fps.
private struct SlotRamp {
    enum Phase {
        case idle
        case down
        case up
    }

    static let downSteps = 3
    static let upSteps = 4

    var kind: EffectKind?
    var wet: Float
    var gain: Float
    var pending: EffectKind?
    var clearing = false
    var phase: Phase = .idle
    var step = 0

    init(kind: EffectKind?, wet: Float) {
        self.kind = kind
        self.wet = wet
        self.gain = kind == nil ? 0 : wet
    }
}

/// Latest RMS and peak for one deck. The audio tap writes it; the main thread reads it.
private final class MeterProbe: @unchecked Sendable {
    private struct State: Sendable {
        var left = LevelReading.silence
        var right = LevelReading.silence
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())

    func store(left: LevelReading, right: LevelReading) {
        lock.withLock { state in
            state.left = left
            state.right = right
        }
    }

    func read() -> (left: LevelReading, right: LevelReading) {
        lock.withLock { ($0.left, $0.right) }
    }
}
