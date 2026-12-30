import AVFoundation
import Foundation
import os
import TinyASR

/// After the models directory, use plain audio paths, --malayalam <path> for a
/// Malayalam-only fixture or --mixed <path> for the English phrases checked below.
@main
struct RecognitionChecks {
    static func main() async throws {
        try checkParagraphs()
        checkNoiseRejection()
        let args = CommandLine.arguments
        let resources = URL(fileURLWithPath: args.dropFirst().first ?? "App/Resources")
        let service = Transcriber(resources: resources)
        let silence = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).caf")
        defer { try? FileManager.default.removeItem(at: silence) }
        try writeSilence(to: silence)
        do {
            _ = try await service.transcribe(silence) { _ in }
            preconditionFailure("Silence should be reported as no speech")
        } catch TranscriptionError.noSpeech {}
        let cancelled = Task {
            try await service.transcribe(silence) { fraction in
                if fraction > 0 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            _ = try await cancelled.value
            preconditionFailure("Cancelled recognition returned a result")
        } catch is CancellationError {}

        var inputs = args.dropFirst(2).makeIterator()
        while let argument = inputs.next() {
            let isMixed = argument == "--mixed"
            let isMalayalam = argument == "--malayalam"
            guard let path = isMixed || isMalayalam ? inputs.next() : argument else {
                preconditionFailure("A fixture path is required after \(argument)")
            }
            let url = URL(fileURLWithPath: path)
            let updates = OSAllocatedUnfairLock(initialState: [Double]())
            let segments = try await service.transcribe(url) { value in
                updates.withLock { $0.append(value) }
            }
            let progress = updates.withLock { $0 }
            precondition(progress.first == 0 && progress.last == 1)
            precondition(progress == progress.sorted())
            precondition(zip(segments, segments.dropFirst()).allSatisfy { $0.start < $1.start })
            precondition(segments.allSatisfy { $0.start >= 0 && !$0.text.isEmpty })
            precondition(segments.contains { segment in
                segment.text.unicodeScalars.contains { (0x0D00...0x0D7F).contains($0.value) }
            }, "Expected Malayalam script")
            let text = segments.map(\.text).joined(separator: " ")
            if isMixed {
                precondition(text.localizedCaseInsensitiveContains("Welcome to the annual meeting"))
                precondition(text.localizedCaseInsensitiveContains("Thank you very much"))
            } else if isMalayalam {
                let model = try TinyASR.Model(
                    asrURL: resources.appendingPathComponent("ta-te-kn-ml.tzf"),
                    vadURL: resources.appendingPathComponent("silero_vad.onnx"), threads: 2
                )
                let original = try model.transcribe(fileURL: url, language: "ml")
                precondition(text == Word.render(original), "Unchanged Malayalam expected")
            }
            print("Recognized \(segments.count) timed passages in \(url.lastPathComponent)")
        }
        print("Recognition checks passed")
    }

    private static func checkNoiseRejection() {
        precondition(!MixedSpeechTranscript.hasSpeechEnergy([Float](repeating: 0, count: 32_000)))
        let steady = (0..<32_000).map { Float(sin(Double($0) * 0.3) * 0.05) }
        precondition(!MixedSpeechTranscript.hasSpeechEnergy(steady))
        var click = [Float](repeating: 0, count: 32_000)
        click[1_000] = 1
        precondition(!MixedSpeechTranscript.hasSpeechEnergy(click))
    }

    private static func writeSilence(to url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let audio = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_000)!
        buffer.frameLength = buffer.frameCapacity
        buffer.floatChannelData![0].update(repeating: 0, count: Int(buffer.frameLength))
        try audio.write(from: buffer)
    }

    private static func checkParagraphs() throws {
        let data = Data("""
        [
          {"text":"ഒരു","start":0.2,"end":1},
          {"text":"കഥ","start":1,"end":1.5},
          {"text":".","start":1.5,"end":1.6,"join":true},
          {"text":"നമസ്കാരം!","start":4,"end":13},
          {"text":"സുഹൃത്തുക്കളേ","start":13,"end":34},
          {"text":"നന്ദി.","start":34,"end":35}
        ]
        """.utf8)
        let words = try JSONDecoder().decode([Word].self, from: data)
        var builder = TranscriptBuilder()
        for word in words { builder.append([word]) }
        let segments = builder.finish()
        precondition(segments.map(\.text) == ["ഒരു കഥ.", "നമസ്കാരം!", "സുഹൃത്തുക്കളേ", "നന്ദി."])
        precondition(segments.map(\.start) == [0.2, 4, 13, 34])
        let saved = try JSONEncoder().encode(segments)
        let loaded = try JSONDecoder().decode([TranscriptSegment].self, from: saved)
        precondition(segments == loaded)
    }
}
