import Foundation
import Observation

/// A preview is disposable. It never owns the microphone, writes a file, or
/// supplies words to the permanent transcript.
@MainActor @Observable
final class LiveTranscript {
    enum Display: Equatable, Sendable {
        case listening
        case words(LiveText)
        case delayed
        case unavailable
    }

    private(set) var display: Display = .listening
    @ObservationIgnored private var reader: LiveReader?
    @ObservationIgnored private var task: Task<Void, Never>?
    private let resources: URL

    init(resources: URL = Bundle.main.resourceURL ?? Bundle.main.bundleURL) {
        self.resources = resources
    }

    func begin(_ url: URL) {
        end()
        reader = LiveReader(url: url, resources: resources)
    }

    func resume(elapsed: @escaping @MainActor @Sendable () -> TimeInterval) {
        guard task == nil, let reader else { return }
        display = .listening
        task = Task { [weak self] in
            do {
                try await reader.follow(elapsed: elapsed) { [weak self] update in
                    guard !Task.isCancelled, self?.display != update else { return }
                    self?.display = update
                }
            } catch {
                if !Task.isCancelled { self?.display = .unavailable }
            }
        }
    }

    func suspend() {
        task?.cancel()
        task = nil
    }

    func end() {
        suspend()
        reader = nil
        display = .listening
    }
}

/// The frame cursor survives pause and lock. Only the active foreground task
/// retains the model, so there is no background inference or audio backlog.
private actor LiveReader {
    private var tail: RecordingTail
    private let resources: URL

    init(url: URL, resources: URL) {
        tail = RecordingTail(url: url)
        self.resources = resources
    }

    func follow(
        elapsed: @MainActor @Sendable () -> TimeInterval,
        publish: @MainActor @Sendable (LiveTranscript.Display) -> Void
    ) async throws {
        var decoder: LiveDecoder?
        var previous = LiveText()
        var receivedAt = await elapsed()
        var stalled = false

        while !Task.isCancelled {
            let time = await elapsed()
            try Task.checkCancellation()
            let batch = try tail.read(upTo: time)
            if batch.samples.isEmpty {
                // Some devices buffer writes. Continue checking without making
                // the user think that an empty preview means capture stopped.
                if time - receivedAt > 6, !stalled {
                    stalled = true
                    await publish(.delayed)
                }
            } else {
                receivedAt = time
                if batch.skipped {
                    decoder = nil
                    previous = LiveText()
                    await publish(.listening)
                }
                if decoder == nil { decoder = try LiveDecoder(resources: resources) }
                guard let decoder else { return }
                try Task.checkCancellation()
                let text = try autoreleasepool { try decoder.push(batch.samples) }
                if text != previous || stalled {
                    await publish(text == LiveText() ? .listening : .words(text))
                    previous = text
                    stalled = false
                }
            }
            if batch.samples.count < 16_000 {
                try await Task.sleep(for: .milliseconds(180))
            }
        }
    }
}
