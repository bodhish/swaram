import AVFoundation
import Foundation

@main @MainActor
enum ArchiveChecks {
    static func main() async throws {
        let unlocked = CaptureVisibility()
        let inactive = CaptureVisibility(active: false, backgroundEnabled: false)
        let locked = CaptureVisibility(active: false, background: true)
        let optedOut = CaptureVisibility(active: false, background: true, backgroundEnabled: false)
        precondition(unlocked.shouldShowLive && !unlocked.shouldPauseRecording)
        precondition(!inactive.shouldShowLive && !inactive.shouldPauseRecording)
        precondition(!locked.shouldShowLive && !locked.shouldPauseRecording)
        precondition(!optedOut.shouldShowLive && optedOut.shouldPauseRecording)
        precondition(!CaptureVisibility(liveEnabled: false).shouldShowLive)
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let archive = Archive(root: root.appending(path: "Speeches"))
        let resources = URL(fileURLWithPath: "App/Resources")
        let id = UUID()
        try archive.prepare(id)
        let original = archive.recording(id)
        let source = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0) }
        if let file = source {
            try manager.copyItem(at: file, to: original)
        } else {
            try silence(original)
        }
        let audio = try Data(contentsOf: original)
        // An interrupted recording has permanent audio but no metadata.
        let found = try archive.load()
        precondition(found.speeches.count == 1 && found.speeches.first?.id == id)
        precondition(found.speeches[0].status == .pending)
        let missing = Studio(archive: archive, transcriber: Transcriber(resources: root))
        missing.setVisibility(locked)
        await missing.open()
        precondition(missing.processing == nil && missing.speeches.first?.status == .pending)
        missing.setVisibility(unlocked)
        await waitForJobs(missing)
        guard case .failed = missing.speeches[0].status else { fatalError("Expected model error") }
        let stayed = try Data(contentsOf: original)
        precondition(stayed == audio)

        let studio = Studio(archive: archive, transcriber: Transcriber(resources: resources))
        await studio.open()
        studio.retry(id)
        // Another import can be queued while a retry is in progress.
        await studio.accept(.success(original))
        await waitForJobs(studio)
        precondition(studio.issue == nil && studio.speeches.count == 2)
        let imported = studio.speeches[0]
        precondition(studio.selected == imported.id && imported.id != id)
        if source != nil {
            precondition(studio.speeches.allSatisfy { $0.status == .ready && !$0.transcript.isEmpty })
            guard let wave = imported.waveform else { fatalError("No waveform") }
            precondition(wave.count == 88 && wave.allSatisfy { (0...1).contains($0) } && wave.max() == 1)
            let start = imported.paragraphs[0].start
            studio.correct(imported.id, start: start, text: "നമസ്കാരം. Welcome!")
            precondition(studio.speeches[0].matches("നമസ്കാരം"))
            precondition(studio.speeches[0].matches("welcome"))
            precondition(studio.speeches[0].paragraphs.first?.start == start)
        } else {
            guard case .failed = imported.status else { fatalError("Expected silence") }
        }
        studio.rename(imported.id, title: "  പ്രസംഗം  ")
        let reopened = try archive.load()
        precondition(reopened.speeches == studio.speeches && reopened.unreadableCount == 0)
        let edited = reopened.speeches[0]
        precondition(edited.title == "പ്രസംഗം")
        let text = try await Export.prepare(.transcript, edited, title: "../malayalam:export", source: original)
        let saved = try String(contentsOf: text.url, encoding: .utf8)
        precondition(saved == edited.transcript && text.url.pathExtension == "txt")
        text.discard()
        let exported = try await Export.prepare(.audio, edited, title: "Record", source: archive.audio(edited))
        let unchanged = try Data(contentsOf: exported.url)
        precondition(exported.url.pathExtension == "caf" && unchanged == audio)
        exported.discard()
        let m4a = try await Export.prepare(.audio, found.speeches[0], title: "പ്രസംഗം", source: original)
        let duration = try archive.duration(m4a.url)
        precondition(abs(duration - edited.duration) < 0.25 && m4a.url.pathExtension == "m4a")
        m4a.discard()

        // Destroy only the test sidecar and ensure the source remains recoverable.
        try Data("invalid".utf8).write(to: archive.metadata(id))
        let recovery = try archive.load()
        precondition(recovery.speeches.count == 2 && recovery.speeches.last?.status == .pending)
        precondition(manager.fileExists(atPath: archive.folder(id).appending(path: "previous.json").path))
        studio.delete(imported.id)
        precondition(!manager.fileExists(atPath: archive.folder(imported.id).path))
        let final = try Data(contentsOf: original)
        precondition(final == audio && studio.selected == nil)
        let bad = root.appending(path: "broken.m4a")
        try Data("bad audio".utf8).write(to: bad)
        await studio.accept(.success(bad))
        precondition(studio.issue != nil && studio.speeches.count == 1)
        precondition(manager.fileExists(atPath: bad.path))
        print("Archive passed — recovery, failure, retry, queue, import, persistence, export and deletion.")
    }

    private static func silence(_ url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: SpeechAudio.recordingSettings)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 32_000)!
        buffer.frameLength = buffer.frameCapacity
        buffer.floatChannelData![0].update(repeating: 0, count: Int(buffer.frameLength))
        try file.write(from: buffer)
    }

    private static func waitForJobs(_ studio: Studio) async {
        let deadline = ContinuousClock.now + .seconds(90)
        while studio.processing != nil {
            precondition(ContinuousClock.now < deadline, "Queue did not drain")
            try? await Task.sleep(for: .milliseconds(60))
        }
    }
}
