import AVFoundation
import DeckMixCore
import Foundation
import MediaPlayer
import UIKit

/// Two player nodes summed by one mixer node, then the engine's main output.
/// Whatever route iOS is using — phone, wired, Bluetooth — is the only output.
final class MixerEngine {
    static let sampleRate: Double = 44_100

    let engine = AVAudioEngine()
    let playerA = AVAudioPlayerNode()
    let playerB = AVAudioPlayerNode()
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

    init() throws {
        try session.setCategory(.playback, mode: .default, options: [])
        try? session.setPreferredIOBufferDuration(0.005)
        try session.setActive(true)

        engine.attach(playerA)
        engine.attach(playerB)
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

    /// Stop, queue the schedule, and optionally start. Calling this is what
    /// makes a seek or a new loop audible. The looping piece is one buffer
    /// built by `LoopBufferPlan` and scheduled with `.loops`, so once it is
    /// playing the wrap is the node repeating samples, not a timer.
    func setTransport(deck: DeckID, frame: Int, loop: SampleRange?, playing: Bool) throws {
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

    /// Frames rendered since `setTransport`, mapped back onto the source file.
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
        playerA.volume = gains.deckA
        playerB.volume = gains.deckB
        mix.outputVolume = gains.master
    }

    func updateNowPlaying(title: String, playing: Bool) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "Deck Mix",
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
    }

    private func connect(_ format: AVAudioFormat) {
        engine.connect(playerA, to: mix, fromBus: 0, toBus: 0, format: format)
        engine.connect(playerB, to: mix, fromBus: 0, toBus: 1, format: format)
        engine.connect(mix, to: engine.mainMixerNode, format: format)
        connectedFormat = format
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
