import Foundation
import AVFoundation

struct Speech: Identifiable, Codable, Equatable, Sendable {
    enum Status: Codable, Equatable, Sendable {
        case pending
        case ready
        case failed(String)
    }

    let id: UUID
    let date: Date
    let duration: TimeInterval
    let audioName: String
    var title: String?
    var status: Status = .pending
    var paragraphs: [TranscriptSegment] = []
    var waveform: [Double]?
    var imported: Bool?
    var originalFilename: String?
    var overview: SpeechOverview?

    // A typed title always survives a new summary, including for legacy imports.
    var displayTitle: String? { title ?? overview?.title ?? originalFilename }
    var transcript: String { paragraphs.map(\.text).joined(separator: "\n\n") }

    func matches(_ query: String) -> Bool {
        query.isEmpty || (title?.localizedStandardContains(query) ?? false)
            || (originalFilename?.localizedStandardContains(query) ?? false)
            || (overview?.title.localizedStandardContains(query) ?? false)
            || (overview?.prose?.localizedStandardContains(query) ?? false)
            || paragraphs.contains { $0.text.localizedStandardContains(query) }
    }
}

/// Each recording is independently recoverable. The audio file is authoritative
/// even if iOS terminates the app before it can finish writing speech.json.
struct Archive: Sendable {
    let root: URL
    private var manager: FileManager { .default }

    init(root: URL = URL.applicationSupportDirectory.appending(path: "Swaram/Speeches")) {
        self.root = root
    }

    func folder(_ id: UUID) -> URL { root.appending(path: id.uuidString, directoryHint: .isDirectory) }
    func recording(_ id: UUID) -> URL { folder(id).appending(path: "audio.caf") }
    func audio(_ speech: Speech) -> URL { folder(speech.id).appending(path: speech.audioName) }
    func metadata(_ id: UUID) -> URL { folder(id).appending(path: "speech.json") }

    enum Failure: LocalizedError {
        case lowSpace, unreadable, noAudio
        var errorDescription: String? {
            switch self {
            case .lowSpace: return "Storage is nearly full. Free some space and try again."
            case .unreadable: return "This audio file couldn’t be opened. Try a WAV, M4A or MP3 file."
            case .noAudio: return "The recording was empty. Please try again."
            }
        }
    }

    func prepare(_ id: UUID, minimumBytes: Int64 = 20_000_000) throws {
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        #if os(iOS)
        if let available = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, available < minimumBytes {
            throw Failure.lowSpace
        }
        #endif
        try manager.createDirectory(at: folder(id), withIntermediateDirectories: false)
        #if os(iOS)
        try manager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                  ofItemAtPath: folder(id).path)
        #endif
    }

    func write(_ speech: Speech) throws {
        try JSONEncoder().encode(speech).write(to: metadata(speech.id), options: .atomic)
    }

    func remove(_ id: UUID) throws {
        try manager.removeItem(at: folder(id))
    }

    func duration(_ url: URL) throws -> TimeInterval {
        let file = try AVAudioFile(forReading: url)
        let duration = Double(file.length) / file.processingFormat.sampleRate
        guard duration > 0, duration.isFinite else { throw Failure.noAudio }
        return duration
    }

    /// Stage imports under a temporary name so an interrupted copy is never
    /// mistaken for a newly recorded speech when the library reopens.
    func importAudio(from source: URL) throws -> Speech {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let info = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true else { throw Failure.unreadable }
        let id = UUID()
        try prepare(id, minimumBytes: Int64(info.fileSize ?? 0) + 5_000_000)
        do {
            let temp = folder(id).appending(path: "copy").appendingPathExtension(source.pathExtension)
            try manager.copyItem(at: source, to: temp)
            guard let seconds = try? duration(temp) else { throw Failure.unreadable }
            let file = folder(id).appending(path: "audio").appendingPathExtension(source.pathExtension)
            try manager.moveItem(at: temp, to: file)
            let title = source.deletingPathExtension().lastPathComponent
            let speech = Speech(id: id, date: .now, duration: seconds,
                                audioName: file.lastPathComponent, imported: true, originalFilename: title)
            try write(speech)
            return speech
        } catch {
            try? remove(id)
            throw error
        }
    }

    func load() throws -> (speeches: [Speech], unreadableCount: Int) {
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let folders = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        var speeches: [Speech] = []
        var unreadable = 0
        for directory in folders {
            guard let id = UUID(uuidString: directory.lastPathComponent) else { continue }
            if let data = try? Data(contentsOf: metadata(id)),
               let item = try? JSONDecoder().decode(Speech.self, from: data),
               item.id == id, item.audioName.hasPrefix("audio."), !item.audioName.contains("/"),
               manager.fileExists(atPath: audio(item).path) {
                speeches.append(item)
                continue
            }
            // Only recover our own finalized audio name. Leave damaged files in
            // place for manual recovery and keep the rest of the archive usable.
            guard let files = try? manager.contentsOfDirectory(at: folder(id), includingPropertiesForKeys: nil)
            else { unreadable += 1; continue }
            guard let url = files.first(where: { $0.lastPathComponent.hasPrefix("audio.") }) else {
                if files.contains(metadata(id)) { unreadable += 1 }
                else if files.allSatisfy({ $0.lastPathComponent.hasPrefix("copy.") }) { try? remove(id) }
                continue
            }
            guard let seconds = try? duration(url) else { unreadable += 1; continue }
            let date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .now
            let recovered = Speech(id: id, date: date, duration: seconds, audioName: url.lastPathComponent)
            if manager.fileExists(atPath: metadata(id).path) {
                try? manager.copyItem(at: metadata(id), to: folder(id).appending(path: "previous.json"))
            }
            try? write(recovered)
            speeches.append(recovered)
        }
        return (speeches.sorted { $0.date > $1.date }, unreadable)
    }
}
