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
        let fileURL: URL
        let frameCount: Int
        let sampleRate: Double
        let waveform: Waveform
        let detection: BeatAnalysis.Detection?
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

        let destination = try tracksDirectory().appendingPathComponent(storageName(for: pickedURL))
        var succeeded = false
        defer {
            if !succeeded {
                try? FileManager.default.removeItem(at: destination)
            }
        }

        guard let format = AVAudioFormat(standardFormatWithSampleRate: MixerEngine.sampleRate, channels: 2) else {
            throw TrackLoadError.convertFailed
        }
        let frameCount = try convert(source, to: destination, format: format)
        guard frameCount > 0 else { throw TrackLoadError.empty }

        let analyzed = try analyze(url: destination, frameCount: frameCount, sampleRate: format.sampleRate)
        succeeded = true
        let rawTitle = pickedURL.deletingPathExtension().lastPathComponent
        return LoadedTrack(
            title: rawTitle.isEmpty ? "Track" : rawTitle,
            fileURL: destination,
            frameCount: frameCount,
            sampleRate: format.sampleRate,
            waveform: analyzed.waveform,
            detection: analyzed.detection
        )
    }

    private static func storageName(for url: URL) -> String {
        let raw = url.deletingPathExtension().lastPathComponent
        let cleaned = raw.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" || scalar == " " {
                return Character(scalar)
            }
            return "-"
        }
        let base = String(cleaned).trimmingCharacters(in: .whitespaces)
        let trimmed = String(base.prefix(40))
        let stem = trimmed.isEmpty ? "track" : trimmed
        return "\(stem)-\(UUID().uuidString.prefix(6)).caf"
    }

    private static func tracksDirectory() throws -> URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let directory = documents.appendingPathComponent("Tracks", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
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

    private static func analyze(url: URL, frameCount: Int, sampleRate: Double) throws -> (waveform: Waveform, detection: BeatAnalysis.Detection?) {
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
        let detection = BeatAnalysis.detect(samples: analysis, sampleRate: sampleRate)
        return (accumulator.finish().normalized(), detection)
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
            return "Deck Mix keeps a 44.1 kHz copy of each track. This one is over 30 minutes, which is past the v1 limit."
        case .unreadable:
            return "That file couldn't be read. If it's in iCloud, open it in Files, wait until it finishes downloading, then pick it again."
        case .convertFailed:
            return "That file didn't convert. Deck Mix plays mp3, m4a, wav, and aiff."
        }
    }
}
