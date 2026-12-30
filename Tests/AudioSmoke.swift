import AVFoundation

// Standalone macOS smoke test. Uses only generated silence. No microphone access.
@main
enum AudioSmoke {
    @MainActor
    static func main() async throws {
        let manager = FileManager.default
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--interrupted" {
            let url = URL(fileURLWithPath: CommandLine.arguments[2])
            let writer = try AVAudioFile(forWriting: url, settings: SpeechAudio.recordingSettings)
            let buffer = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 16_000)!
            buffer.frameLength = buffer.frameCapacity
            buffer.floatChannelData![0].update(repeating: 0, count: 16_000)
            for _ in 0..<240 { try writer.write(from: buffer) }
            // Simulate a process exit without letting the writer finalize the file.
            withExtendedLifetime(writer) { _exit(0) }
        }

        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }
        let source = directory.appendingPathComponent("speech.caf")
        let output = directory.appendingPathComponent("share.m4a")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = ["--interrupted", source.path]
        try process.run()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)

        let recovered = try AVAudioFile(forReading: source)
        precondition(recovered.fileFormat.sampleRate == 16_000 && recovered.fileFormat.channelCount == 1)
        precondition(recovered.length >= 239 * 16_000)

        // The permission sheet may briefly leave the scene inactive. A real
        // background transition must abort the start, even if it later returns.
        var returning = [(false, false), (true, false)]
        try await SpeechAudio.waitForForeground { returning.removeFirst() }
        precondition(returning.isEmpty)
        var leaving = [(false, false), (false, true), (true, false)]
        do {
            try await SpeechAudio.waitForForeground { leaving.removeFirst() }
            preconditionFailure("A pending permission request must not start in the background")
        } catch {
            precondition(leaving.count == 1)
        }
        let cancelled = Task { @MainActor in
            try await SpeechAudio.waitForForeground { (true, false) }
        }
        cancelled.cancel()
        do {
            try await cancelled.value
            preconditionFailure("A cancelled start must never proceed")
        } catch is CancellationError {}

        // An inactive session can receive late notifications. A media reset,
        // however, invalidates the recorder even during an intentional pause.
        precondition(!SpeechAudio.mustFinalize(.idle, mediaReset: true))
        precondition(!SpeechAudio.mustFinalize(.requesting, mediaReset: false))
        precondition(SpeechAudio.mustFinalize(.recording, mediaReset: false))
        precondition(SpeechAudio.mustFinalize(.recording, mediaReset: true))
        precondition(!SpeechAudio.mustFinalize(.paused, mediaReset: false))
        precondition(SpeechAudio.mustFinalize(.paused, mediaReset: true))

        let recorder = SpeechAudio()
        do {
            try await recorder.start(at: source)
            preconditionFailure("Existing audio must never be overwritten")
        } catch CocoaError.fileWriteFileExists {}
        precondition(recorder.state == .idle)

        let player = SpeechPlayer()
        try player.load(source)
        precondition(abs(player.duration - 240) < 1)
        player.seek(to: -30)
        precondition(player.position == 0)
        player.seek(to: 95)
        player.rate = 1.5
        precondition(player.position == 95 && player.rate == 1.5)
        player.rate = 3
        player.seek(to: .infinity)
        precondition(player.rate == 2 && player.position == 95)
        player.seek(to: 600)
        precondition(player.position == player.duration)
        player.stop()
        precondition(player.position == 0 && !player.isPlaying)

        try await SpeechAudio.exportM4A(from: source, to: output)
        try player.load(output)
        precondition(abs(player.duration - 240) < 1)
        do {
            try await SpeechAudio.exportM4A(from: source, to: output)
            preconditionFailure("Existing export must never be overwritten")
        } catch CocoaError.fileWriteFileExists {}
        let files = try manager.contentsOfDirectory(atPath: directory.path)
        precondition(Set(files) == [source.lastPathComponent, output.lastPathComponent])
        print("Audio passed — start and interruption rules, CAF recovery, overwrite protection, seek, rate and M4A export.")
    }
}
