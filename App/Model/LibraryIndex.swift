import AVFoundation
import Foundation

/// One song the app has copied into its own Tracks folder, with any analysis saved for it.
struct LibraryEntry: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var artist: String?
    var duration: Double
    var bpm: Double?
    var confidence: Double?
    var firstDownbeatFrame: Int?
    var sampleRate: Double
    var frameCount: Int
    var keyLabel: String?
    var fileName: String
    var sourceBytes: Int
    var sourceModified: TimeInterval
}

/// JSON catalog in Application Support. The key is a hash of the source file's
/// size, modification date, and the start of its bytes, so a second pick of the
/// same file can reuse the analysis. The app can also list CAF files it already
/// stores, which is the only audio it can see without a new permission.
enum LibraryIndex {
    private static let lock = NSLock()
    private static var cached: [LibraryEntry]?

    static func tracksDirectory() throws -> URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let directory = documents.appendingPathComponent("Tracks", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func fileURL(for entry: LibraryEntry) -> URL? {
        guard let directory = try? tracksDirectory() else { return nil }
        let url = directory.appendingPathComponent(entry.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func entry(id: String) -> LibraryEntry? {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked().first { $0.id == id }
    }

    static func entries() -> [LibraryEntry] {
        lock.lock()
        defer { lock.unlock() }
        var records = loadLocked().filter { fileURL(for: $0) != nil }
        let known = Set(records.map(\.fileName))
        if let directory = try? tracksDirectory(),
           let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) {
            for name in names where name.hasSuffix(".caf") && !known.contains(name) {
                let url = directory.appendingPathComponent(name)
                guard let file = try? AVAudioFile(forReading: url) else { continue }
                let rate = file.processingFormat.sampleRate
                let frames = Int(file.length)
                guard rate > 0, frames > 0 else { continue }
                records.append(LibraryEntry(
                    id: "file-\(name)",
                    title: url.deletingPathExtension().lastPathComponent,
                    artist: nil,
                    duration: Double(frames) / rate,
                    bpm: nil,
                    confidence: nil,
                    firstDownbeatFrame: nil,
                    sampleRate: rate,
                    frameCount: frames,
                    keyLabel: nil,
                    fileName: name,
                    sourceBytes: 0,
                    sourceModified: 0
                ))
            }
        }
        return records.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    static func upsert(_ entry: LibraryEntry) {
        lock.lock()
        defer { lock.unlock() }
        var records = loadLocked()
        if let index = records.firstIndex(where: { $0.id == entry.id }) {
            records[index] = entry
        } else {
            records.append(entry)
        }
        cached = records
        saveLocked(records)
    }

    private static func storeURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("t0", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("library.json")
    }

    private static func loadLocked() -> [LibraryEntry] {
        if let cached { return cached }
        let url = storeURL()
        guard let data = try? Data(contentsOf: url),
              let records = try? JSONDecoder().decode([LibraryEntry].self, from: data) else {
            cached = []
            return []
        }
        cached = records
        return records
    }

    private static func saveLocked(_ records: [LibraryEntry]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: storeURL(), options: .atomic)
    }
}
