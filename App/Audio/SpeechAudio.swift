import AVFoundation
import Observation
#if os(iOS)
import UIKit
#endif

private enum AudioFailure: LocalizedError {
    case permission, space, start, foreground, playback, export

    var errorDescription: String? {
        switch self {
        case .permission: "Allow microphone access in Settings to record a speech."
        case .space: "Free up storage before starting a recording."
        case .start: "Couldn’t start recording. Check the microphone and try again."
        case .foreground: "Return to Swaram and tap the microphone to start recording."
        case .playback: "Couldn’t play this recording."
        case .export: "Couldn’t prepare this recording for sharing."
        }
    }
}

/// A paused recorder still needs reset notifications but doesn't need
/// the microphone until the user explicitly resumes.
private final class SpeechAudioSession {
    enum Event { case interruption, reset, outputRemoved }
    private let recording: Bool
    private var active = false
    #if os(iOS)
    private var observers: [NSObjectProtocol] = []
    #endif

    @MainActor
    init(recording: Bool, interrupted: @escaping @MainActor @Sendable (Event) -> Void) throws {
        self.recording = recording
        try activate()
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            MainActor.assumeIsolated { interrupted(.interruption) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { interrupted(.reset) }
        })
        if !recording {
            observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { note in
                guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
                MainActor.assumeIsolated { interrupted(.outputRemoved) }
            })
        }
        #endif
    }

    func activate() throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(recording ? .record : .playback, mode: recording ? .default : .spokenAudio)
        try? session.setPrefersNoInterruptionsFromSystemAlerts(recording)
        try session.setActive(true)
        #endif
        active = true
    }

    func deactivate() throws {
        guard active else { return }
        #if os(iOS)
        try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
        active = false
    }

    deinit {
        #if os(iOS)
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        #endif
        try? deactivate()
    }
}

// While locked, keep checking the recorder and storage without redrawing a
// waveform or scrubber at interactive rates for the entire speech.
@MainActor
private func refreshInterval(_ milliseconds: Int) -> Duration {
    #if os(iOS)
    if UIApplication.shared.applicationState == .background { return .seconds(1) }
    #endif
    return .milliseconds(milliseconds)
}

@MainActor @Observable
final class SpeechAudio: NSObject, AVAudioRecorderDelegate {
    enum State { case idle, requesting, recording, paused }

    private(set) var state: State = .idle
    private(set) var elapsed: TimeInterval = 0
    private(set) var level: Double = 0
    private(set) var levels = [Double](repeating: 0, count: 100)
    private(set) var permissionDenied = false
    private(set) var lowStorageMinutes: Int?
    var issue: String?
    @ObservationIgnored var onUnexpectedStop: ((TimeInterval) -> Void)?

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var session: SpeechAudioSession?
    @ObservationIgnored private var meter: Task<Void, Never>?
    @ObservationIgnored private var request: UUID?

    // Fixed-size PCM frames in a CAF file stay readable without a final packet
    // table if the process exits mid-speech. This also matches the ASR input.
    nonisolated static var recordingSettings: [String: Any] {
        [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000,
         AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
         AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
    }

    // The permission alert can dismiss just before the scene becomes active.
    // Wait briefly for that transition but never carry a start into the background.
    static func waitForForeground(_ state: () -> (active: Bool, background: Bool)) async throws {
        for _ in 0..<40 {
            try Task.checkCancellation()
            let current = state()
            if current.background { break }
            if current.active { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw AudioFailure.foreground
    }

    nonisolated static func mustFinalize(_ state: State, mediaReset: Bool) -> Bool {
        // A paused recorder has already relinquished its session. Ignore
        // delayed inactivity notifications, but never reuse a reset recorder.
        state == .recording || (state == .paused && mediaReset)
    }

    func start(at url: URL) async throws {
        guard state == .idle, url.isFileURL, url.pathExtension.lowercased() == "caf" else {
            throw AudioFailure.start
        }
        issue = nil
        permissionDenied = false
        let id = UUID()
        request = id
        state = .requesting
        defer {
            if request == id {
                request = nil
                state = .idle
            }
        }

        // AVAudioRecorder would truncate a previous recording at the same URL.
        let manager = FileManager.default
        guard !manager.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteFileExists) }
        try Task.checkCancellation()
        let granted = await AVAudioApplication.requestRecordPermission()
        guard request == id else { throw CancellationError() }
        try Task.checkCancellation()
        guard granted else {
            permissionDenied = true
            throw AudioFailure.permission
        }
        #if os(iOS)
        try await Self.waitForForeground {
            let state = UIApplication.shared.applicationState
            return (state == .active, state == .background)
        }
        guard request == id else { throw CancellationError() }
        #endif
        let directory = url.deletingLastPathComponent()
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        guard !manager.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteFileExists) }
        guard checkStorage(in: directory) else { throw AudioFailure.space }

        let audioSession = try SpeechAudioSession(recording: true) { [weak self] event in
            guard let self, Self.mustFinalize(self.state, mediaReset: event == .reset) else { return }
            // An interrupted AVAudioRecorder may have closed its file. Starting
            // it again could overwrite the original. Always finalize it instead.
            self.finishEarly("Recording was interrupted. Start a new recording to continue.")
        }
        let capture = try AVAudioRecorder(url: url, settings: Self.recordingSettings)
        capture.isMeteringEnabled = true
        capture.delegate = self
        do {
            guard capture.prepareToRecord() else { throw AudioFailure.start }
            #if os(iOS)
            try manager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                      ofItemAtPath: url.path)
            #endif
            guard capture.record() else { throw AudioFailure.start }
        } catch {
            capture.stop()
            try? manager.removeItem(at: url)
            throw error
        }
        recorder = capture
        session = audioSession
        elapsed = 0
        levels = Array(repeating: 0, count: levels.count)
        request = nil
        state = .recording
        monitor()
    }

    func pause() {
        guard state == .recording, let recorder else { return }
        guard recorder.isRecording else {
            finishEarly("Recording was interrupted. Start a new recording to continue.")
            return
        }
        elapsed = max(elapsed, recorder.currentTime)
        meter?.cancel()
        level = 0
        state = .paused
        recorder.pause()
        do { try session?.deactivate() }
        catch { finishEarly("Couldn’t pause safely. Start a new recording to continue.") }
    }

    func resume() throws {
        guard state == .paused, let recorder, let session else { return }
        #if os(iOS)
        guard UIApplication.shared.applicationState == .active else { throw AudioFailure.foreground }
        guard AVAudioApplication.shared.recordPermission == .granted else {
            permissionDenied = true
            throw AudioFailure.permission
        }
        permissionDenied = false
        #endif
        guard checkStorage(in: recorder.url.deletingLastPathComponent()) else { throw AudioFailure.space }
        // If another app owns the microphone, activation can throw. Keep the
        // previous file paused so the user can still choose Finish or retry.
        try session.activate()
        guard state == .paused, self.recorder === recorder else { return }
        // Only resume the same paused recorder. Never prepare it again or
        // create a replacement recorder at an existing recording's URL.
        guard recorder.record() else {
            finishEarly("Couldn’t resume. Start a new recording to continue.")
            return
        }
        guard state == .paused, self.recorder === recorder else { return }
        state = .recording
        monitor()
    }

    @discardableResult
    func stop() -> TimeInterval {
        request = nil
        meter?.cancel()
        meter = nil
        if let recorder {
            if recorder.isRecording { elapsed = max(elapsed, recorder.currentTime) }
            recorder.delegate = nil
            recorder.stop()
            if let file = try? AVAudioFile(forReading: recorder.url) {
                elapsed = Double(file.length) / file.processingFormat.sampleRate
            }
        }
        recorder = nil
        session = nil
        level = 0
        state = .idle
        return elapsed
    }

    // One minute of 16 kHz mono 16-bit PCM is 1,920,000 bytes. Leave a
    // reserve for closing the file and writing metadata. Capacity can change.
    nonisolated static func minutesAvailable(bytes: Int64) -> Int {
        Int(max(0, bytes - 2_000_000) / 1_920_000)
    }

    @discardableResult
    func checkStorage(in directory: URL) -> Bool {
        guard let bytes = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage else { return true }
        let minutes = Self.minutesAvailable(bytes: bytes)
        lowStorageMinutes = minutes < 180 ? minutes : nil
        return bytes >= 2_000_000
    }

    private func monitor() {
        meter = Task { [weak self] in
            var checkAt = self?.elapsed ?? 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: refreshInterval(70)) } catch { return }
                guard let self, self.state == .recording, let recorder = self.recorder else { return }
                guard recorder.isRecording else {
                    self.finishEarly("Recording stopped unexpectedly. Check your microphone and storage.")
                    return
                }
                self.elapsed = max(self.elapsed, recorder.currentTime)
                if self.elapsed - checkAt >= 15 {
                    checkAt = self.elapsed
                    guard self.checkStorage(in: recorder.url.deletingLastPathComponent()) else {
                        self.finishEarly("Recording stopped because storage is almost full.")
                        return
                    }
                }
                #if os(iOS)
                // Leave the AVAudioRecorder running when locked. There is no
                // visible meter or live transcript to update in the background.
                if UIApplication.shared.applicationState == .background { continue }
                #endif
                recorder.updateMeters()
                let decibels = Double(recorder.averagePower(forChannel: 0))
                self.level = min(1, max(0, (decibels + 58) / 53))
                self.levels.removeFirst()
                self.levels.append(self.level)
            }
        }
    }

    private func finishEarly(_ message: String) {
        guard recorder != nil else { return }
        let duration = stop()
        issue = message
        onUnexpectedStop?(duration)
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard self?.recorder === recorder else { return }
            self?.finishEarly("Recording stopped unexpectedly. Check your microphone and storage.")
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor [weak self] in
            guard self?.recorder === recorder else { return }
            self?.finishEarly("Couldn’t keep writing audio. Check the available storage.")
        }
    }

    /// Stream to a new, compact sharing copy. Never replace the source or publish a partial export.
    nonisolated static func exportM4A(from source: URL, to destination: URL) async throws {
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        guard input.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
            throw AudioFailure.export
        }
        do {
            let output = try AVAudioFile(forWriting: temporary, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: format.channelCount, AVEncoderBitRateKey: 48_000
            ])
            while input.framePosition < input.length {
                try Task.checkCancellation()
                try input.read(into: buffer)
                guard buffer.frameLength > 0 else { throw AudioFailure.export }
                try output.write(from: buffer)
            }
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: temporary, to: destination)
    }
}

@MainActor @Observable
final class SpeechPlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var position: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var isPlaying = false
    private var playbackRate: Float = 1
    var rate: Float {
        get { playbackRate }
        set {
            playbackRate = min(2, max(0.5, newValue))
            player?.rate = playbackRate
        }
    }
    var issue: String?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var source: URL?
    @ObservationIgnored private var session: SpeechAudioSession?
    @ObservationIgnored private var progress: Task<Void, Never>?

    func load(_ url: URL) throws {
        stop()
        player = nil
        source = nil
        duration = 0
        issue = nil
        let audio = try AVAudioPlayer(contentsOf: url)
        guard audio.duration > 0 else { throw AudioFailure.playback }
        audio.delegate = self
        audio.enableRate = true
        audio.rate = rate
        player = audio
        source = url
        duration = audio.duration
    }

    func play() throws {
        if player == nil, let source {
            let previous = position
            try load(source)
            seek(to: previous)
        }
        guard let player else { throw AudioFailure.playback }
        guard !isPlaying else { return }
        let audioSession = try SpeechAudioSession(recording: false) { [weak self] event in
            guard let self else { return }
            if event == .reset {
                // Recreate the invalidated player on the next explicit Play.
                self.player = nil
                self.endPlayback()
            } else {
                self.pause()
            }
        }
        if position >= duration { seek(to: 0) }
        guard player.play() else { throw AudioFailure.playback }
        session = audioSession
        isPlaying = true
        progress = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: refreshInterval(100)) } catch { return }
                guard let self, self.isPlaying, let player = self.player else { return }
                if player.isPlaying { self.position = player.currentTime }
            }
        }
    }

    func pause() {
        guard isPlaying, let player else { return }
        player.pause()
        position = player.currentTime
        endPlayback()
    }

    func seek(to time: TimeInterval) {
        guard time.isFinite else { return }
        if time >= duration { pause() }
        position = min(duration, max(0, time))
        player?.currentTime = position
    }

    func stop() {
        player?.stop()
        seek(to: 0)
        endPlayback()
    }

    private func endPlayback() {
        progress?.cancel()
        progress = nil
        isPlaying = false
        session = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let audio = self.player, ObjectIdentifier(audio) == id,
                  self.isPlaying, !audio.isPlaying else { return }
            self.endPlayback()
            self.position = flag ? self.duration : audio.currentTime
            if !flag { self.issue = AudioFailure.playback.localizedDescription }
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let id = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let audio = self.player, ObjectIdentifier(audio) == id else { return }
            self.endPlayback()
            self.issue = AudioFailure.playback.localizedDescription
        }
    }
}
