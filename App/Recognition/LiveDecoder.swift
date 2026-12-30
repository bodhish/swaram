import Foundation
import TinyASR

struct LiveText: Equatable, Sendable {
    var confirmed: String = ""
    var partial: String = ""
}

/// Owned by a single recording worker. This is a rolling preview only. The
/// completed recording gets a separate, full-context transcription.
final class LiveDecoder {
    private let model: TinyASR.Model
    private var stream: StreamingRecognizer
    private var framesSinceCommit = 0
    private var captions = LiveCaptions()

    init(resources: URL) throws {
        let model = try TinyASR.Model(
            asrURL: resources.appendingPathComponent("ta-te-kn-ml.tzf"),
            vadURL: resources.appendingPathComponent("silero_vad.onnx"),
            threads: 2
        )
        self.model = model
        stream = try model.makeStreamingRecognizer(language: "ml", lowCPU: true)
    }

    func push(_ samples: [Float]) throws -> LiveText {
        let events = try stream.push(samples)
        framesSinceCommit += samples.count
        if events.contains(where: { $0.type == "commit" }) { framesSinceCommit = 0 }
        captions.consume(events)

        // TinyASR trims its PCM on sentence commits. Prolonged silence or
        // undecodable input can otherwise keep growing the native buffer.
        // Wait for an empty draft if possible, and never replay audio.
        if framesSinceCommit >= 16_000 * 90 ||
            (framesSinceCommit >= 16_000 * 45 && captions.text.partial.isEmpty) {
            _ = try finish()
            stream = try model.makeStreamingRecognizer(language: "ml", lowCPU: true)
            framesSinceCommit = 0
        }
        return captions.text
    }

    func finish() throws -> LiveText {
        captions.consume(try stream.finish(), finished: true)
        return captions.text
    }
}

struct LiveCaptions {
    private static let wordLimit = 32
    private static let characterLimit = 300
    private var recent: [Word] = []
    private var draft: [Word] = []
    private(set) var text = LiveText()

    mutating func consume(_ events: [RecognitionEvent], finished: Bool = false) {
        guard !events.isEmpty || finished else { return }
        for event in events {
            switch event.type {
            case "partial":
                // Both arrays describe the current hypothesis. They supersede
                // the entire previous draft, including when they are empty.
                draft = Array(((event.open ?? []) + (event.tail ?? [])).suffix(Self.wordLimit))
            case "commit", "replace":
                if event.type == "replace" { recent.removeAll(keepingCapacity: true) }
                recent.append(contentsOf: event.words ?? [])
                recent = Array(recent.suffix(Self.wordLimit))
                draft.removeAll(keepingCapacity: true)
            default:
                break
            }
        }
        if finished { draft.removeAll() }
        let partial = Self.render(draft, limit: Self.characterLimit)
        let remaining = Self.characterLimit - partial.count - (partial.isEmpty ? 0 : 1)
        let confirmed = Self.render(Array(recent.suffix(Self.wordLimit - draft.count)), limit: remaining)
        text = LiveText(confirmed: confirmed, partial: partial)
    }

    private static func render(_ words: [Word], limit: Int) -> String {
        guard limit > 0 else { return "" }
        let rendered = Word.render(words)
        guard rendered.count > limit else { return rendered }
        // Clip by extended grapheme cluster, keeping Malayalam vowel marks
        // together. Prefer to start the visible excerpt on a whole word.
        let tail = rendered.suffix(limit)
        if rendered[rendered.index(before: tail.startIndex)] == " " { return String(tail) }
        if let boundary = tail.firstIndex(of: " ") {
            return String(tail[tail.index(after: boundary)...])
        }
        return String(tail)
    }
}
