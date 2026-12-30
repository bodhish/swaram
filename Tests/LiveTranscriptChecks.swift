import AVFoundation

// Exercise the same polling and streaming path as the recording screen without
// requesting microphone permission or reading any recordings in the library.
@main @MainActor
enum LiveTranscriptChecks {
    @MainActor final class Clock {
        var seconds = 0.0
        var reads = 0
        func time() -> TimeInterval {
            reads += 1
            return seconds
        }
    }

    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let resources = URL(fileURLWithPath: "App/Resources")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let output = root.appending(path: "progress.caf")
        let live = LiveTranscript(resources: resources)
        let clock = Clock()
        live.begin(output)
        live.resume { clock.time() }
        try await Task.sleep(for: .milliseconds(220))
        // A delayed first write should not kill the preview.
        clock.seconds = 7
        try await waitUntil { live.display == .delayed }
        live.end()
        precondition(live.display == .listening)
        precondition(SpeechAudio.minutesAvailable(bytes: 2_000_000) == 0)
        precondition(SpeechAudio.minutesAvailable(bytes: 347_600_000) == 180)

        let source = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0) }
        let input = try source.map { try AVAudioFile(forReading: $0) }
        let audio = try AVAudioFile(forWriting: output, settings: SpeechAudio.recordingSettings)
        let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 3_200)!
        func writePacket() throws {
            if let input {
                if input.framePosition == input.length { input.framePosition = 0 }
                try input.read(into: buffer)
            } else {
                buffer.frameLength = buffer.frameCapacity
                buffer.floatChannelData![0].update(repeating: 0, count: 3_200)
            }
            try audio.write(from: buffer)
            clock.seconds += Double(buffer.frameLength) / 16_000
        }
        clock.seconds = 0
        live.begin(output)
        live.resume { clock.time() }
        // Newly written PCM becomes visible without finalizing this file.
        var updates = Set<String>()
        for _ in 0..<22 {
            try writePacket()
            try await Task.sleep(for: .milliseconds(140))
            if case .words(let text) = live.display { updates.insert(text.confirmed + text.partial) }
        }
        if source != nil {
            precondition(updates.count > 1 && updates.contains { text in
                text.unicodeScalars.contains { (0x0D00...0x0D7F).contains($0.value) }
            })
        } else { precondition(live.display == .listening) }

        // While the view isn't active only the writer advances.
        live.suspend()
        let frozen = live.display
        try await Task.sleep(for: .milliseconds(240))
        let polls = clock.reads
        for _ in 0..<120 { try writePacket() }
        try await Task.sleep(for: .milliseconds(410))
        precondition(live.display == frozen && clock.reads == polls)
        live.resume { clock.time() }
        for _ in 0..<17 {
            try writePacket()
            try await Task.sleep(for: .milliseconds(120))
        }
        precondition(clock.reads > polls)
        if source != nil {
            guard case .words = live.display else { fatalError("Live text did not resume") }
        }
        live.end()
        let size = audio.length
        // A bad model path must only affect the optional preview.
        let broken = LiveTranscript(resources: root)
        broken.begin(output)
        broken.resume { clock.time() }
        try await waitUntil { broken.display == .unavailable }
        try writePacket()
        precondition(audio.length > size && live.display == .listening)
        broken.end()
        withExtendedLifetime(audio) {}
        print("Live pipeline passed — \(updates.count) drafts before background, no polling while suspended, resume and missing model.")
    }

    private static func waitUntil(_ test: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !test() {
            precondition(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(70))
        }
    }
}
