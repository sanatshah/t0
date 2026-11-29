import AVFoundation
import DeckMixCore
import Foundation
import MediaPlayer
import UIKit

/// Each deck is player → time pitch → EQ → fader → main mix (dry).
/// The fader also fans out, post-fader, into per-deck send mixers for echo
/// and delay. Those sends sum into one effect each, and the effect returns
/// land on later buses of the main mix. Nothing feeds an effect back into a
/// deck, so the graph has no cycle. Turning a send down stops new audio from
/// entering that effect; the unit itself keeps running, so the tail rings out.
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
    private var connectedFormat: AVAudioFormat?
    private let session = AVAudioSession.sharedInstance()
    private var echoSendOn = (a: false, b: false)
    private var delaySendOn = (a: false, b: false)
    private var echoWetLevel: Float = 0.45
    private var delayWetLevel: Float = 0.45

    init() throws {
        try session.setCategory(.playback, mode: .default, options: [])
        try? session.setPreferredIOBufferDuration(0.005)
        try session.setActive(true)

        pitchA.pitch = 0
        pitchB.pitch = 0
        configure(eqA)
        configure(eqB)
        configureEcho(echo)
        configureDelay(delay)
        engine.attach(playerA)
        engine.attach(playerB)
        engine.attach(pitchA)
        engine.attach(pitchB)
        engine.attach(eqA)
        engine.attach(eqB)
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
        engine.prepare()
        try engine.start()

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(handleInterruption), name: AVAudioSession.interruptionNotification, object: session)
        center.addObserver(self, selector: #selector(handleRouteChange), name: AVAudioSession.routeChangeNotification, object: session)
        installRemoteCommands()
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
        case .b:
            fileB = playback
            readerB = reader
            lengthB = frameCount
            scheduleB = []
        }
    }

    func stop(_ deck: DeckID) {
        node(deck).stop()
        setSchedule([], for: deck)
    }

    /// Playback rate for one deck. 1 is original speed. Pitch is forced back to 0
    /// so a tempo change does not also transpose the track.
    func setPlaybackRate(_ deck: DeckID, rate: Double) {
        let unit = timePitch(deck)
        let clamped = min(32, max(1.0 / 32.0, rate))
        unit.pitch = 0
        unit.rate = Float(clamped)
    }

    /// Stop, queue the schedule, and optionally start. Calling this is what
    /// makes a seek or a new loop audible. The looping piece is one buffer
    /// built by `LoopBufferPlan` and scheduled with `.loops`, so once it is
    /// playing the wrap is the node repeating samples, not a timer.
    /// The loop is still a whole number of source beats; `rate` only changes
    /// how fast those samples are pulled through the time-pitch unit.
    func setTransport(deck: DeckID, frame: Int, loop: SampleRange?, playing: Bool, rate: Double) throws {
        setPlaybackRate(deck, rate: rate)
        guard let file = playbackFile(deck), let reader = readerFile(deck) else { return }
        let length = storedLength(deck)
        guard length > 0 else { return }
        let segments = PlaybackSchedule.segments(from: frame, fileLength: length, loop: loop)
        let player = node(deck)
        player.stop()
        for segment in segments {
            if segment.loops {
                let region = SampleRange(startFrame: segment.startFrame, lengthFrames: segment.lengthFrames)
                let buffer = try loopBuffer(reader: reader, region: region, offset: segment.loopOffset)
                player.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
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
            }
        }
        setSchedule(segments, for: deck)
        guard playing, !segments.isEmpty else { return }
        if !engine.isRunning {
            try session.setActive(true)
            try engine.start()
        }
        player.play()
    }

    func pause(_ deck: DeckID) {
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
        mix.outputVolume = gains.master
    }

    /// Shelf and mid gains in decibels, already in the −26…+6 range the knobs use.
    func setEQ(_ deck: DeckID, low: Double, mid: Double, high: Double) {
        let unit = eq(deck)
        unit.bands[0].gain = Float(ChannelEQ.clamped(low))
        unit.bands[1].gain = Float(ChannelEQ.clamped(mid))
        unit.bands[2].gain = Float(ChannelEQ.clamped(high))
    }

    func setEchoSend(_ deck: DeckID, enabled: Bool) {
        switch deck {
        case .a: echoSendOn.a = enabled
        case .b: echoSendOn.b = enabled
        }
        applyEffectGains()
    }

    func setDelaySend(_ deck: DeckID, enabled: Bool) {
        switch deck {
        case .a: delaySendOn.a = enabled
        case .b: delaySendOn.b = enabled
        }
        applyEffectGains()
    }

    /// Wet return level, 0...1. The dry deck path is not turned down.
    func setEchoWet(_ value: Double) {
        echoWetLevel = Float(EffectTiming.wet(value))
        applyEffectGains()
    }

    func setDelayWet(_ value: Double) {
        delayWetLevel = Float(EffectTiming.wet(value))
        applyEffectGains()
    }

    /// `value` is 0...1. The unit wants percent.
    func setEchoFeedback(_ value: Double) {
        echo.feedback = Float(EffectTiming.feedback(value) * 100)
    }

    func setDelayFeedback(_ value: Double) {
        delay.feedback = Float(EffectTiming.feedback(value) * 100)
    }

    func setEffectTimes(echo echoTime: Double, delay delayTime: Double) {
        echo.delayTime = clampedDelay(echoTime)
        delay.delayTime = clampedDelay(delayTime)
    }

    private func clampedDelay(_ seconds: Double) -> TimeInterval {
        let value = seconds.isFinite ? seconds : EffectTiming.minimumSeconds
        return min(EffectTiming.maximumSeconds, max(EffectTiming.minimumSeconds, value))
    }

    func updateNowPlaying(title: String, playing: Bool) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "t0",
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
    }

    private func connect(_ format: AVAudioFormat) {
        engine.connect(playerA, to: pitchA, format: format)
        engine.connect(pitchA, to: eqA, format: format)
        engine.connect(eqA, to: faderA, format: format)
        engine.connect(faderA, to: [
            AVAudioConnectionPoint(node: mix, bus: 0),
            AVAudioConnectionPoint(node: echoSendA, bus: 0),
            AVAudioConnectionPoint(node: delaySendA, bus: 0),
        ], fromBus: 0, format: format)

        engine.connect(playerB, to: pitchB, format: format)
        engine.connect(pitchB, to: eqB, format: format)
        engine.connect(eqB, to: faderB, format: format)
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
        echoReturn.outputVolume = echoWetLevel
        delayReturn.outputVolume = delayWetLevel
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
        engine.disconnectNodeOutput(playerA)
        engine.disconnectNodeOutput(playerB)
        engine.disconnectNodeOutput(pitchA)
        engine.disconnectNodeOutput(pitchB)
        engine.disconnectNodeOutput(eqA)
        engine.disconnectNodeOutput(eqB)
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
        engine.prepare()
        if wasRunning {
            try engine.start()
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
