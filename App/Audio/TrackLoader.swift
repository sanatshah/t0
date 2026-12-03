import AVFoundation
import DeckMixCore
import Foundation
import UniformTypeIdentifiers

enum TrackLoader {
    static let maximumDuration: Double = 30 * 60

    static var contentTypes: [UTType] {
        var types: [UTType] = [.mp3, .mpeg4Audio, .wav, .aiff]
        if let m4a = UTType("com.apple.m4a-audio") {
            types.append(m4a)
        }
        return types
    }

    struct LoadedTrack {
        let title: String
        let artist: String?
        let fileURL: URL
        let frameCount: Int
        let sampleRate: Double
        let waveform: Waveform
        let detection: BeatAnalysis.Detection?
        let keyLabel: String?
        let libraryID: String
        let sourceBytes: Int
        let sourceModified: TimeInterval
    }

    struct Fingerprint {
        let id: String
        let byteCount: Int
        let modified: TimeInterval
    }

    /// Copy isn't separate from convert: the picked URL is read while its
    /// security scope is held, and the only file we keep is the 44.1 kHz CAF
    /// in Documents/Tracks. The scope is released before this returns.
    static func load(from pickedURL: URL) throws -> LoadedTrack {
        let scoped = pickedURL.startAccessingSecurityScopedResource()
        defer {
            if scoped { pickedURL.stopAccessingSecurityScopedResource() }
        }

        let source: AVAudioFile
        do {
            source = try AVAudioFile(forReading: pickedURL)
        } catch {
            throw TrackLoadError.unreadable
        }
        let sourceRate = source.processingFormat.sampleRate
        guard sourceRate > 0, source.length > 0 else { throw TrackLoadError.empty }
        if Double(source.length) / sourceRate > maximumDuration {
            throw TrackLoadError.tooLong
        }

        let fingerprint = try fingerprint(of: pickedURL)
        let meta = metadata(of: pickedURL)
        let rawTitle = pickedURL.deletingPathExtension().lastPathComponent
        let title = meta.title?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? (rawTitle.isEmpty ? "Track" : rawTitle)
        let destination = try LibraryIndex.tracksDirectory().appendingPathComponent("\(fingerprint.id).caf")

        if let cached = LibraryIndex.entry(id: fingerprint.id),
           cached.sourceBytes == fingerprint.byteCount,
           FileManager.default.fileExists(atPath: destination.path),
           let reused = try? storedTrack(at: destination, entry: cached, title: title, artist: meta.artist) {
            return reused
        }

        var succeeded = false
        defer {
            if !succeeded {
                try? FileManager.default.removeItem(at: destination)
            }
        }

        guard let format = AVAudioFormat(standardFormatWithSampleRate: MixerEngine.sampleRate, channels: 2) else {
            throw TrackLoadError.convertFailed
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        let frameCount = try convert(source, to: destination, format: format)
        guard frameCount > 0 else { throw TrackLoadError.empty }

        let analyzed = try analyze(url: destination, frameCount: frameCount, sampleRate: format.sampleRate)
        let key = MusicalKey.detect(samples: analyzed.mono, sampleRate: format.sampleRate)
        succeeded = true
        return LoadedTrack(
            title: title,
            artist: meta.artist,
            fileURL: destination,
            frameCount: frameCount,
            sampleRate: format.sampleRate,
            waveform: analyzed.waveform,
            detection: analyzed.detection,
            keyLabel: key?.label,
            libraryID: fingerprint.id,
            sourceBytes: fingerprint.byteCount,
            sourceModified: fingerprint.modified
        )
    }

    /// A track already copied into Documents, using analysis saved from an earlier load.
    static func loadStored(_ entry: LibraryEntry) throws -> LoadedTrack {
        guard let url = LibraryIndex.fileURL(for: entry) else { throw TrackLoadError.unreadable }
        return try storedTrack(at: url, entry: entry, title: entry.title, artist: entry.artist)
    }

    static func fingerprint(of url: URL) throws -> Fingerprint {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let bytes = values.fileSize ?? 0
        let modified = values.contentModificationDate?.timeIntervalSince1970 ?? 0
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let prefix = try handle.read(upToCount: 256 * 1024) ?? Data()
        var hash: UInt64 = 14_695_981_039_346_656_037
        func mix(_ byte: UInt8) {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        for byte in prefix { mix(byte) }
        var size = UInt64(bytes)
        var stamp = modified.bitPattern
        for _ in 0..<8 {
            mix(UInt8(size & 0xff))
            size >>= 8
            mix(UInt8(stamp & 0xff))
            stamp >>= 8
        }
        return Fingerprint(id: String(hash, radix: 16), byteCount: bytes, modified: modified)
    }

    private static func metadata(of url: URL) -> (title: String?, artist: String?) {
        let asset = AVURLAsset(url: url)
        let ready = DispatchSemaphore(value: 0)
        asset.loadValuesAsynchronously(forKeys: ["commonMetadata"]) {
            ready.signal()
        }
        _ = ready.wait(timeout: .now() + 1.5)
        let items = asset.commonMetadata
        let title = items.first { $0.commonKey == .commonKeyTitle }?.stringValue
        let artist = items.first { $0.commonKey == .commonKeyArtist }?.stringValue
        return (
            title?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty,
            artist?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        )
    }

    private static func storedTrack(at url: URL, entry: LibraryEntry, title: String, artist: String?) throws -> LoadedTrack {
        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        let frames = Int(file.length)
        guard rate > 0, frames > 0 else { throw TrackLoadError.empty }
        let waveform = try waveform(url: url, frameCount: frames)
        let detection: BeatAnalysis.Detection?
        if let bpm = entry.bpm, let anchor = entry.firstDownbeatFrame {
            detection = BeatAnalysis.Detection(bpm: bpm, firstDownbeatFrame: anchor, confidence: entry.confidence ?? 0)
        } else {
            detection = nil
        }
        return LoadedTrack(
            title: title,
            artist: artist,
            fileURL: url,
            frameCount: frames,
            sampleRate: rate,
            waveform: waveform,
            detection: detection,
            keyLabel: entry.keyLabel,
            libraryID: entry.id,
            sourceBytes: entry.sourceBytes,
            sourceModified: entry.sourceModified
        )
    }

    private static func waveform(url: URL, frameCount: Int) throws -> Waveform {
        let analyzed = try analyze(url: url, frameCount: frameCount, sampleRate: MixerEngine.sampleRate, detectBeats: false)
        return analyzed.waveform
    }

    private static func convert(_ source: AVAudioFile, to destinationURL: URL, format: AVAudioFormat) throws -> Int {
        let destination = try AVAudioFile(
            forWriting: destinationURL,
            settings: format.settings,
            commonFormat: format.commonFormat,
            interleaved: format.isInterleaved
        )
        guard let converter = AVAudioConverter(from: source.processingFormat, to: format) else {
            throw TrackLoadError.convertFailed
        }
        let inputCapacity: AVAudioFrameCount = 8_192
        guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: inputCapacity) else {
            throw TrackLoadError.convertFailed
        }
        let ratio = format.sampleRate / source.processingFormat.sampleRate
        let outputCapacity = AVAudioFrameCount((Double(inputCapacity) * max(ratio, 1)).rounded(.up)) + 1_024
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: outputCapacity) else {
            throw TrackLoadError.convertFailed
        }

        while source.framePosition < source.length {
            let remaining = source.length - source.framePosition
            let toRead = min(inputCapacity, AVAudioFrameCount(remaining))
            try source.read(into: inputBuffer, frameCount: toRead)
            try pump(converter, input: inputBuffer, output: outputBuffer, endOfStream: false, into: destination)
        }

        inputBuffer.frameLength = 0
        for _ in 0..<8 {
            let status = try pump(converter, input: inputBuffer, output: outputBuffer, endOfStream: true, into: destination)
            if status == .endOfStream || status == .error {
                break
            }
        }
        return Int(destination.length)
    }

    @discardableResult
    private static func pump(
        _ converter: AVAudioConverter,
        input: AVAudioPCMBuffer,
        output: AVAudioPCMBuffer,
        endOfStream: Bool,
        into destination: AVAudioFile
    ) throws -> AVAudioConverterOutputStatus {
        var error: NSError?
        var provided = false
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if endOfStream {
                outStatus.pointee = .endOfStream
                return nil
            }
            if provided {
                outStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return input
        }
        if status == .error {
            throw error ?? TrackLoadError.convertFailed
        }
        if output.frameLength > 0 {
            try destination.write(from: output)
        }
        return status
    }

    private static func analyze(url: URL, frameCount: Int, sampleRate: Double, detectBeats: Bool = true) throws -> (waveform: Waveform, detection: BeatAnalysis.Detection?, mono: [Float]) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let channels = Int(format.channelCount)
        let buckets = min(1_400, max(300, frameCount / 400))
        var accumulator = WaveformAccumulator(totalFrames: frameCount, buckets: buckets)
        let analysisCap = min(frameCount, Int(sampleRate * 90))
        var analysis: [Float] = []
        analysis.reserveCapacity(analysisCap)

        let chunk: AVAudioFrameCount = 16_384
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
            throw TrackLoadError.convertFailed
        }
        file.framePosition = 0
        while file.framePosition < file.length {
            let toRead = min(chunk, AVAudioFrameCount(file.length - file.framePosition))
            try file.read(into: buffer, frameCount: toRead)
            let mono = monoSamples(from: buffer, channels: channels)
            accumulator.add(mono)
            if analysis.count < analysisCap {
                let room = analysisCap - analysis.count
                analysis.append(contentsOf: mono.prefix(room))
            }
        }
        let detection = detectBeats ? BeatAnalysis.detect(samples: analysis, sampleRate: sampleRate) : nil
        return (accumulator.finish().normalized(), detection, analysis)
    }

    private static func monoSamples(from buffer: AVAudioPCMBuffer, channels: Int) -> [Float] {
        let frames = Int(buffer.frameLength)
        guard frames > 0, channels > 0 else { return [] }
        var mono = [Float](repeating: 0, count: frames)
        if let planes = buffer.floatChannelData {
            for frame in 0..<frames {
                var sum: Float = 0
                for channel in 0..<channels {
                    sum += planes[channel][frame]
                }
                mono[frame] = sum / Float(channels)
            }
            return mono
        }
        let list = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        guard let raw = list.first?.mData?.assumingMemoryBound(to: Float.self) else { return mono }
        for frame in 0..<frames {
            var sum: Float = 0
            for channel in 0..<channels {
                sum += raw[frame * channels + channel]
            }
            mono[frame] = sum / Float(channels)
        }
        return mono
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}

enum TrackLoadError: LocalizedError {
    case empty
    case tooLong
    case unreadable
    case convertFailed

    var errorDescription: String? {
        switch self {
        case .empty:
            return "That file has no audio in it."
        case .tooLong:
            return "t0 keeps a 44.1 kHz copy of each track. This one is over 30 minutes, which is past the v1 limit."
        case .unreadable:
            return "That file couldn't be read. If it's in iCloud, open it in Files, wait until it finishes downloading, then pick it again."
        case .convertFailed:
            return "That file didn't convert. t0 plays mp3, m4a, wav, and aiff."
        }
    }
}
