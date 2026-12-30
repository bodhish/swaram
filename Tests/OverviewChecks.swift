import AVFoundation
import Foundation

/// Integration checks with a synthetic transcript and generated silence.
/// No microphone, speech model, personal recordings or network are needed.
@main @MainActor
enum OverviewChecks {
    static func main() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let archive = Archive(root: root.appending(path: "Speeches"))
        let id = UUID()
        try archive.prepare(id)
        let audio = archive.recording(id)
        try silence(audio)
        let originalAudio = try Data(contentsOf: audio)

        // Freeze the old wire format. Encoding today's Speech would not test migration.
        let json = """
        {
          "id": "\(id.uuidString)", "date": 700000000, "duration": 45,
          "audioName": "audio.caf", "status": {"ready": {}},
          "paragraphs": [
            {"start": 0, "text": "പ്രിയ സുഹൃത്തുക്കളേ, നമസ്കാരം."},
            {"start": 4, "text": "നമ്മുടെ ഗ്രാമത്തിലെ കുട്ടികൾക്കായി ഒരു വായനശാല തുറക്കുകയാണ്."},
            {"start": 9, "text": "വായനശാലയ്ക്ക് ഓരോ മാസവും 25 പുതിയ പുസ്തകങ്ങൾ ലഭിക്കും."},
            {"start": 14, "text": "വായനശാലയിലെ കഥാസമയം ശനിയാഴ്ച രാവിലെ പത്തിന് ആരംഭിക്കും."},
            {"start": 19, "text": "ഓരോ കുട്ടിക്കും ഒരു പുസ്തകം വീട്ടിലേക്ക് കൊണ്ടുപോകാം."},
            {"start": 24, "text": "വായനശാലയിൽ എല്ലാ കുട്ടികൾക്കും പ്രവേശനം സൗജന്യമാണ്."},
            {"start": 29, "text": "പുസ്തകങ്ങളുടെ പട്ടിക Open Library എന്ന വെബ്സൈറ്റിലും കാണാം."},
            {"start": 34, "text": "പുസ്തകങ്ങൾ തിരികെ നൽകാൻ ഒരാഴ്ച സമയം ലഭിക്കും."},
            {"start": 39, "text": "കുട്ടികളുടെ വായനാശീലം വളർത്താൻ മാതാപിതാക്കളുടെ സഹായവും വേണം."}
          ]
        }
        """
        try Data(json.utf8).write(to: archive.metadata(id))
        let studio = Studio(archive: archive)
        await studio.open()
        let legacy = speech(id, in: studio)
        precondition(studio.ready && studio.processing == nil && studio.issue == nil)
        precondition(legacy.status == .ready && legacy.paragraphs.count == 9)
        precondition(legacy.overview == nil && legacy.displayTitle == nil && legacy.originalFilename == nil)
        precondition(legacy.matches("open library") && legacy.matches("കുട്ടികൾ"))
        do {
            let export = try await Export.prepare(.summary, legacy, title: "Draft", source: audio)
            export.discard()
            preconditionFailure("A missing overview must not silently export the transcript")
        } catch CocoaError.fileNoSuchFile {}

        studio.requestOverview(id)
        precondition(studio.summarizing == id)
        studio.setVisibility(CaptureVisibility(active: false, background: true))
        try await waitForQueue(studio)
        precondition(speech(id, in: studio).overview == nil)
        studio.setVisibility(CaptureVisibility())
        try await waitForQueue(studio)
        let first = speech(id, in: studio)
        let old = checkExcerpts(first)
        precondition(first.paragraphs == legacy.paragraphs && first.title == nil)
        precondition(first.displayTitle == old.title && first.matches(old.title))
        studio.requestOverview(id)
        precondition(studio.summarizing == nil, "A cached overview should not regenerate on open")

        // A result generated from the previous transcript must never win a race
        // against a correction. Do all three actions before yielding the main actor.
        let manual = "സ്കൂൾ വാർഷികം"
        let stale = old.passages[0]
        let correction = "വായനശാലയിലെ ബാലവേദിയിൽ വെള്ളിയാഴ്ച വൈകിട്ട് നാടകം അവതരിപ്പിക്കും."
        studio.regenerateOverview(id)
        precondition(studio.summarizing == id)
        studio.rename(id, title: "  " + manual + "  ")
        studio.correct(id, start: stale.start, text: correction)
        precondition(speech(id, in: studio).overview == nil)
        let invalidated = try archive.load()
        precondition(invalidated.speeches.first?.overview == nil)
        try await waitForQueue(studio)
        let edited = speech(id, in: studio)
        let regenerated = checkExcerpts(edited)
        precondition(regenerated != old && !regenerated.text.contains(stale.text))
        precondition(edited.paragraphs.first { $0.start == stale.start }?.text == correction)
        precondition(edited.title == manual && edited.displayTitle == manual)
        precondition(edited.matches("വാർഷികം") && edited.matches("ബാലവേദിയിൽ"))
        precondition(!edited.matches("unrelated words"))
        let remainingAudio = try Data(contentsOf: audio)
        precondition(remainingAudio == originalAudio)
        try await checkExports(edited, title: manual, source: audio)

        // Exercise title and prose search independently of verbatim transcript matches.
        var indexed = edited
        indexed.overview = SpeechOverview(title: "Village Library", source: .apple,
                                          prose: "വായനയുടെ പ്രാധാന്യം", passages: [])
        precondition(indexed.matches("village") && indexed.matches("പ്രാധാന്യം"))
        precondition(indexed.displayTitle == manual)

        // A newly imported filename is the last resort after a manual or suggested title.
        let external = root.appending(path: "SchoolMeeting.caf")
        try originalAudio.write(to: external)
        var imported = try archive.importAudio(from: external)
        imported.status = .ready
        imported.paragraphs = legacy.paragraphs
        try archive.write(imported)
        let reopened = Studio(archive: archive)
        await reopened.open()
        precondition(speech(id, in: reopened) == edited)
        precondition(speech(imported.id, in: reopened).displayTitle == "SchoolMeeting")

        // Deleting the active job must leave the next speech in the queue.
        reopened.selected = id
        reopened.regenerateOverview(id)
        reopened.requestOverview(imported.id)
        precondition(reopened.summarizing == id)
        reopened.delete(id)
        try await waitForQueue(reopened)
        let survivor = speech(imported.id, in: reopened)
        let suggested = checkExcerpts(survivor)
        precondition(survivor.displayTitle == suggested.title && survivor.matches("schoolmeeting"))
        precondition(reopened.selected == nil && !manager.fileExists(atPath: archive.folder(id).path))
        // A rename alone does not cancel the worker. Applying its result must
        // preserve the new name, and clearing the name restores the suggestion.
        reopened.regenerateOverview(imported.id)
        reopened.rename(imported.id, title: manual)
        try await waitForQueue(reopened)
        precondition(speech(imported.id, in: reopened).displayTitle == manual)
        reopened.rename(imported.id, title: "  ")
        precondition(speech(imported.id, in: reopened).displayTitle == suggested.title)
        let final = try archive.load()
        precondition(final.speeches == [survivor] && final.unreadableCount == 0)
        print("Overview passed — legacy storage, excerpts, corrections, titles, search, exports and deletion.")
    }

    private static func speech(_ id: UUID, in studio: Studio) -> Speech {
        guard let speech = studio.speeches.first(where: { $0.id == id }) else {
            preconditionFailure("Missing archived speech")
        }
        return speech
    }

    private static func checkExcerpts(_ speech: Speech) -> SpeechOverview {
        guard let overview = speech.overview else { preconditionFailure("Expected a saved overview") }
        precondition(overview.source == .excerpts && overview.prose == nil)
        precondition(!overview.title.isEmpty && speech.transcript.contains(overview.title))
        precondition(!overview.passages.isEmpty)
        precondition(overview.text.count < speech.transcript.count)
        let times = overview.passages.map(\.start)
        precondition(times == Set(times).sorted())
        for passage in overview.passages {
            precondition(speech.paragraphs.contains { $0.start == passage.start && $0.text.contains(passage.text) })
        }
        return overview
    }

    private static func checkExports(_ speech: Speech, title: String, source: URL) async throws {
        let summary = try await Export.prepare(.summary, speech, title: title, source: source)
        defer { summary.discard() }
        let transcript = try await Export.prepare(.transcript, speech, title: title, source: source)
        defer { transcript.discard() }
        let short = try String(contentsOf: summary.url, encoding: .utf8)
        let full = try String(contentsOf: transcript.url, encoding: .utf8)
        precondition(summary.url.lastPathComponent == title + ".summary.txt")
        precondition(short == title + "\n\n" + speech.overview!.text)
        precondition(full == speech.transcript && !short.contains(full))
    }

    private static func waitForQueue(_ studio: Studio) async throws {
        let deadline = ContinuousClock.now + .seconds(15)
        while studio.summarizing != nil {
            precondition(ContinuousClock.now < deadline, "Overview queue stalled")
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(studio.issue == nil && studio.processing == nil)
    }

    private static func silence(_ url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: SpeechAudio.recordingSettings)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_000)!
        buffer.frameLength = buffer.frameCapacity
        buffer.floatChannelData![0].update(repeating: 0, count: Int(buffer.frameLength))
        for _ in 0..<45 { try file.write(from: buffer) }
    }
}
