import Foundation
import Observation

@MainActor @Observable
final class Studio {
    let archive: Archive
    let audio = SpeechAudio()
    let live = LiveTranscript()
    private var visibility = CaptureVisibility()
    private let transcriber: Transcriber
    private let overviewService = OverviewService()
    private(set) var speeches: [Speech] = []
    private(set) var ready = false
    private(set) var importing = false
    private(set) var openFailed = false
    private(set) var processing: UUID?
    private(set) var summarizing: UUID?
    private(set) var progress = 0.0
    var selected: UUID?
    var issue: String?
    @ObservationIgnored private var loading = false
    @ObservationIgnored private var current: (id: UUID, date: Date)?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var summaryTask: Task<Void, Never>?
    @ObservationIgnored private var summaryQueue: [UUID] = []

    init(archive: Archive = Archive(), transcriber: Transcriber = Transcriber()) {
        self.archive = archive
        self.transcriber = transcriber
        audio.onUnexpectedStop = { [weak self] duration in
            self?.finish(duration)
            self?.issue = self?.audio.issue
        }
    }

    func open() async {
        guard !loading, !ready else { return }
        loading = true
        openFailed = false
        defer { loading = false }
        do {
            let result = try await Task.detached(priority: .userInitiated) { [archive] in
                Export.cleanUpAfterRelaunch()
                return try archive.load()
            }.value
            speeches = result.speeches
            if result.unreadableCount > 0 {
                issue = "Couldn’t open \(result.unreadableCount) recording(s). Their files have been kept."
            }
            ready = true
            audio.checkStorage(in: archive.root)
            transcribeNext()
        } catch {
            openFailed = true
            issue = error.localizedDescription
        }
    }

    // An inactive scene (permission sheet, Control Center) is not necessarily
    // backgrounded. Stop the preview there, but leave the audio session alone.
    func setVisibility(_ next: CaptureVisibility) {
        visibility = next
        refreshCapture()
        // Let iOS suspend an in-progress file pass in place. A lock should
        // not discard hours of work. No background task assertion is used.
        if next.background { summaryTask?.cancel() }
        if next.active {
            if ready { audio.checkStorage(in: archive.root) }
            transcribeNext()
        }
    }

    private func refreshCapture() {
        if visibility.shouldPauseRecording && audio.state == .recording {
            audio.pause()
        }
        if visibility.shouldShowLive && audio.state == .recording {
            live.resume { [weak audio] in audio?.elapsed ?? 0 }
        } else {
            live.suspend()
        }
    }

    func record() async {
        guard ready, current == nil, !importing else { return }
        let id = UUID()
        do {
            try archive.prepare(id)
            current = (id, .now)
            // Give the microphone and foreground preview priority over older
            // files. A cancelled full pass remains pending in the archive.
            job?.cancel()
            summaryTask?.cancel()
            let url = archive.recording(id)
            try await audio.start(at: url)
            live.begin(url)
            refreshCapture()
        } catch {
            if !FileManager.default.fileExists(atPath: archive.recording(id).path) {
                try? archive.remove(id)
            }
            current = nil
            transcribeNext()
            issue = error.localizedDescription
        }
    }

    func togglePause() {
        defer { refreshCapture() }
        if audio.state == .recording { audio.pause() }
        else {
            do { try audio.resume() }
            catch { issue = error.localizedDescription }
        }
    }

    func save() { finish(audio.stop()) }

    private func finish(_ seconds: TimeInterval) {
        guard let current else { return }
        self.current = nil
        live.end()
        guard seconds > 0 else {
            transcribeNext()
            issue = Archive.Failure.noAudio.localizedDescription
            return
        }
        let speech = Speech(id: current.id, date: current.date, duration: seconds,
                            audioName: archive.recording(current.id).lastPathComponent)
        // Audio already lives at its permanent URL, independent of transcript state.
        persist(speech)
        showNew(speech)
    }

    func accept(_ result: Result<URL, Error>) async {
        guard !importing, current == nil, ready else { return }
        importing = true
        defer { importing = false }
        do {
            let source = try result.get()
            let imported = try await Task.detached(priority: .userInitiated) { [archive] in
                try archive.importAudio(from: source)
            }.value
            showNew(imported)
        } catch let error as CocoaError where error.code == .userCancelled {
            return
        } catch { issue = error.localizedDescription }
    }

    private func showNew(_ speech: Speech) {
        audio.checkStorage(in: archive.root)
        speeches.insert(speech, at: 0)
        selected = speech.id
        transcribeNext()
    }

    private func persist(_ speech: Speech) {
        do { try archive.write(speech) }
        catch { issue = "Your audio is saved, but changes to the text couldn’t be saved. Check available storage." }
    }

    private func update(_ id: UUID, change: (inout Speech) -> Void) {
        guard let index = speeches.firstIndex(where: { $0.id == id }) else { return }
        change(&speeches[index])
        persist(speeches[index])
    }

    func rename(_ id: UUID, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        update(id) { $0.title = trimmed.isEmpty ? nil : trimmed }
    }

    func correct(_ id: UUID, start: TimeInterval, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let paragraph = speeches.first(where: { $0.id == id })?.paragraphs.firstIndex(where: { $0.start == start })
        else { return }
        update(id) { speech in
            speech.paragraphs[paragraph].text = trimmed
            speech.overview = nil
        }
        regenerateOverview(id)
    }

    func delete(_ id: UUID) {
        do {
            try archive.remove(id)
            audio.checkStorage(in: archive.root)
            if selected == id { selected = nil }
            speeches.removeAll { $0.id == id }
            if processing == id { job?.cancel() }
            if summarizing == id { summaryTask?.cancel() }
            summaryQueue.removeAll { $0 == id }
            UserDefaults.standard.removeObject(forKey: "reader.place." + id.uuidString)
        } catch { issue = error.localizedDescription }
    }

    func retry(_ id: UUID) {
        update(id) { $0.status = .pending }
        transcribeNext()
    }

    // Older recordings are summarized when opened. A cancelled job stays in
    // the queue until capture has finished and the app is active again.
    func requestOverview(_ id: UUID) {
        guard let speech = speeches.first(where: { $0.id == id }),
              speech.status == .ready, speech.overview == nil else { return }
        enqueueOverview(id)
    }

    func regenerateOverview(_ id: UUID) {
        if summarizing == id { summaryTask?.cancel() }
        enqueueOverview(id)
    }

    private func enqueueOverview(_ id: UUID) {
        if !summaryQueue.contains(id) { summaryQueue.append(id) }
        summarizeNext()
    }

    private func summarizeNext() {
        guard summaryTask == nil, current == nil, processing == nil,
              visibility.active, !visibility.background else { return }
        while let id = summaryQueue.first {
            guard let speech = speeches.first(where: { $0.id == id }), speech.status == .ready else {
                summaryQueue.removeFirst()
                continue
            }
            summarizing = id
            summaryTask = Task(priority: .utility) { [weak self, overviewService] in
                let result = try? await overviewService.make(from: speech.paragraphs)
                guard let self else { return }
                if !Task.isCancelled {
                    summaryQueue.removeAll { $0 == id }
                    if let result, let latest = speeches.first(where: { $0.id == id }),
                       latest.status == .ready, latest.paragraphs == speech.paragraphs {
                        update(id) { $0.overview = result }
                    }
                }
                summarizing = nil
                summaryTask = nil
                summarizeNext()
            }
            return
        }
    }

    // Run one full-context pass at a time, including jobs left pending on relaunch.
    private func transcribeNext() {
        guard current == nil, !visibility.background, processing == nil else { return }
        guard let speech = speeches.first(where: { $0.status == .pending }) else {
            summarizeNext()
            return
        }
        summaryTask?.cancel()
        let id = speech.id
        processing = id
        progress = 0
        let url = archive.audio(speech)
        job = Task { [weak self, transcriber] in
            defer {
                self?.processing = nil
                self?.job = nil
                self?.transcribeNext()
            }
            do {
                let result = try await transcriber.analyze(url) { [weak self] fraction in
                    Task { @MainActor in
                        guard let self, self.processing == id else { return }
                        self.progress = max(self.progress, fraction)
                    }
                }
                try Task.checkCancellation()
                self?.update(id) {
                    $0.paragraphs = result.paragraphs
                    $0.waveform = result.waveform
                    $0.overview = nil
                    $0.status = .ready
                }
                self?.requestOverview(id)
            } catch is CancellationError {
                return
            } catch {
                self?.update(id) { $0.status = .failed(error.localizedDescription) }
            }
        }
    }
}

// Only a true background transition can trigger the optional privacy pause.
// Neither a live-text failure nor an inactive scene can stop capture.
struct CaptureVisibility: Equatable {
    var active = true
    var background = false
    var liveEnabled = true
    var backgroundEnabled = true

    var shouldPauseRecording: Bool { background && !backgroundEnabled }
    var shouldShowLive: Bool { active && !background && liveEnabled }
}
