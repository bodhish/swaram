import Foundation
import TinyASR

/// Malayalam recognition can skip a short switch to English. Recheck only unassigned
/// intervals in isolation, never replacing or translating the first pass's words.
struct MixedSpeechTranscript {
    private let model: TinyASR.Model
    private var builder = TranscriptBuilder()
    private var previous: Word?

    // TinyASR returns words in delayed batches. Keep up to 90 one-second buffers
    // (5.5 MiB at 16 kHz), skipping any candidate older than that window.
    private var history: [[Float]] = []
    private var frameCount = 0
    private var firstFrame = 0

    init(model: TinyASR.Model) {
        self.model = model
    }

    mutating func retain(_ samples: [Float]) {
        history.append(samples)
        frameCount += samples.count
        if history.count > 90 { firstFrame += history.removeFirst().count }
    }

    mutating func append(_ words: [Word]) throws {
        for word in words {
            try checkGap(before: word)
            builder.append([word])
            previous = word
        }
    }

    mutating func finish() throws -> [TranscriptSegment] {
        if previous != nil { try checkGap(before: nil) }
        return builder.finish()
    }

    private mutating func checkGap(before next: Word?) throws {
        let start = previous?.end ?? 0
        let end = next?.start ?? Double(frameCount) / 16_000
        guard (1.2...8).contains(end - start),
              previous.map(containsEnglish) != true, next.map(containsEnglish) != true else { return }
        let lower = Int(start * 16_000)
        let upper = Int(end * 16_000)
        guard lower >= firstFrame, upper <= frameCount else { return }
        try Task.checkCancellation()
        var samples: [Float] = []
        samples.reserveCapacity(upper - lower)
        var cursor = firstFrame
        for chunk in history {
            let overlap = (lower..<upper).clamped(to: cursor..<(cursor + chunk.count))
            if !overlap.isEmpty {
                samples += chunk[(overlap.lowerBound - cursor)..<(overlap.upperBound - cursor)]
            }
            cursor += chunk.count
            if cursor >= upper { break }
        }
        // Recovery is optional. A failed local re-decode must not lose a successful recording.
        if Self.hasSpeechEnergy(samples), let phrase = try? confirmedPhrase(in: samples) {
            builder.append(phrase, offset: start)
        }
    }

    /// Reject silence and steady noise before asking TinyASR's voice detector to check the gap.
    static func hasSpeechEnergy(_ samples: [Float]) -> Bool {
        // Mean square in 20 ms windows. Require at least 0.24 s above -54 dBFS
        // with clear variation in level relative to the quietest fifth of the gap.
        var powers: [Float] = []
        for index in stride(from: 0, through: samples.count - 320, by: 320) {
            let power = samples[index..<(index + 320)].reduce(Float(0)) { $0 + $1 * $1 }
            powers.append(power / 320)
        }
        guard powers.count >= 12 else { return false }
        powers.sort()
        return powers[powers.count - 12] > max(0.000004, powers[powers.count / 5] * 6)
    }

    private func containsEnglish(_ word: Word) -> Bool {
        word.text.contains { $0.isASCII && $0.isLetter }
    }

    /// Accept only a contiguous phrase with matching first and last words from
    /// normal and greedy decoding. Allow one spelling difference per four words.
    private func confirmedPhrase(in samples: [Float]) throws -> [Word] {
        func decode(beam: UInt32) throws -> [Word] {
            let recognizer = try model.makeFileRecognizer(language: "ml", beamWidth: beam)
            let words = try recognizer.push(samples) + recognizer.finish()
            let phrase = words.drop(while: { !containsEnglish($0) }).prefix { word in
                word.text.allSatisfy { !$0.isLetter || $0.isASCII }
            }
            return Array(phrase)
        }
        func normalized(_ words: [Word]) -> [String] {
            words.map { $0.text.lowercased().filter(\.isLetter) }.filter { !$0.isEmpty }
        }
        let phrase = try decode(beam: 4)
        let proposed = normalized(phrase)
        guard proposed.count >= 2, proposed.joined().count >= 6 else { return [] }
        let confirmation = normalized(try decode(beam: 1))
        guard proposed.count == confirmation.count, proposed.first == confirmation.first,
              proposed.last == confirmation.last,
              zip(proposed, confirmation).filter({ $0 != $1 }).count <= proposed.count / 4 else { return [] }
        return phrase
    }
}
