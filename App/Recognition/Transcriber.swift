import AVFoundation
import Foundation
import TinyASR

struct TranscriptSegment: Codable, Equatable, Identifiable, Sendable {
    var start: TimeInterval
    var text: String
    var id: TimeInterval { start }
}

enum TranscriptionError: LocalizedError {
    case noSpeech
    case missingModels

    var errorDescription: String? {
        switch self {
        case .noSpeech:
            return "No speech was detected. Your audio is still saved."
        case .missingModels:
            return "The Malayalam speech model is missing from this app."
        }
    }
}

actor Transcriber {
    private let resources: URL

    init(resources: URL = Bundle.main.resourceURL ?? Bundle.main.bundleURL) {
        self.resources = resources
    }

    func transcribe(
        _ url: URL,
        progress: @Sendable (Double) -> Void
    ) throws -> [TranscriptSegment] {
        try analyze(url, progress: progress).paragraphs
    }

    func analyze(
        _ url: URL,
        progress: @Sendable (Double) -> Void
    ) throws -> (paragraphs: [TranscriptSegment], waveform: [Double]) {
        try Task.checkCancellation()
        progress(0)
        let reader = try SpeechAudioReader(url)
        let asr = resources.appendingPathComponent("ta-te-kn-ml.tzf")
        let vad = resources.appendingPathComponent("silero_vad.onnx")
        guard [asr, vad].allSatisfy({ FileManager.default.isReadableFile(atPath: $0.path) }) else {
            throw TranscriptionError.missingModels
        }
        let model = try TinyASR.Model(asrURL: asr, vadURL: vad, threads: 2)
        // One file recognizer keeps context across chunks without retaining the whole recording.
        let recognizer = try model.makeFileRecognizer(language: "ml")
        var transcript = MixedSpeechTranscript(model: model)
        var peaks = SpeechEnvelope(duration: reader.duration)
        var lastProgress = 0.0
        while !reader.finished {
            try Task.checkCancellation()
            try autoreleasepool {
                let samples = try reader.read()
                if !samples.isEmpty {
                    peaks.append(samples)
                    transcript.retain(samples)
                    try transcript.append(recognizer.push(samples))
                }
            }
            let fraction = min(0.99, reader.fractionRead)
            if fraction >= lastProgress + 0.01 {
                progress(fraction)
                lastProgress = fraction
            }
        }
        try Task.checkCancellation()
        try transcript.append(recognizer.finish())
        let segments = try transcript.finish()
        try Task.checkCancellation()
        guard !segments.isEmpty else { throw TranscriptionError.noSpeech }
        progress(1)
        return (segments, peaks.normalized)
    }
}

// Compute a small preview while ASR reads the file. Keep just one power value
// per column even for an hours-long speech. No second audio scan is needed.
private struct SpeechEnvelope {
    private var energy = [Double](repeating: 0, count: 88)
    private var counts = [Int](repeating: 0, count: 88)
    private var position = 0
    private let framesPerColumn: Double

    init(duration: Double) { framesPerColumn = max(1, duration * 16_000 / 88) }

    mutating func append(_ samples: [Float]) {
        for index in stride(from: 0, to: samples.count, by: 16) {
            let column = min(energy.count - 1, Int(Double(position + index) / framesPerColumn))
            let sample = Double(samples[index])
            guard sample.isFinite else { continue }
            energy[column] += sample * sample
            counts[column] += 1
        }
        position += samples.count
    }

    var normalized: [Double] {
        let levels = zip(energy, counts).map { sqrt($0 / Double(max(1, $1))) }
        let peak = max(0.0001, levels.max() ?? 0)
        return levels.map { pow($0 / peak, 0.72) }
    }
}

/// Convert a second at a time, preserving sample-rate conversion state between reads.
private final class SpeechAudioReader {
    private let file: AVAudioFile
    private let converter: AVAudioConverter
    private let input: AVAudioPCMBuffer
    private let output: AVAudioPCMBuffer
    private(set) var finished = false

    var duration: Double { Double(file.length) / file.processingFormat.sampleRate }

    var fractionRead: Double {
        Double(file.framePosition) / Double(max(file.length, 1))
    }

    init(_ url: URL) throws {
        let file = try AVAudioFile(forReading: url)
        let source = file.processingFormat
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let converter = AVAudioConverter(from: source, to: format),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 8_192),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000) else {
            throw AudioFileError.unsupportedFormat
        }
        if source.channelCount > 1 { converter.downmix = true }
        self.file = file
        self.converter = converter
        self.input = input
        self.output = output
    }

    func read() throws -> [Float] {
        output.frameLength = 0
        // AVAudioConverter invokes its @Sendable input block synchronously on this call.
        // Both the buffer and the error are isolated to the actor for its duration.
        nonisolated(unsafe) let buffer = input
        nonisolated(unsafe) var readError: Error?
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { [file] requested, state in
            guard file.framePosition < file.length, readError == nil else {
                state.pointee = .endOfStream
                return nil
            }
            do {
                try file.read(into: buffer, frameCount: min(requested, buffer.frameCapacity))
                if buffer.frameLength > 0 {
                    state.pointee = .haveData
                    return buffer
                }
            } catch {
                readError = error
            }
            state.pointee = .endOfStream
            return nil
        }
        if let readError { throw readError }
        if let conversionError { throw conversionError }
        finished = status == .endOfStream
        guard finished || (status == .haveData && output.frameLength > 0),
              let channel = output.floatChannelData?[0] else {
            throw AudioFileError.conversionFailed
        }
        // AAC and resampling may introduce small peaks outside TinyASR's accepted range.
        return UnsafeBufferPointer(start: channel, count: Int(output.frameLength))
            .map { min(max($0, -1), 1) }
    }
}

/// Keep only the current paragraph's word timings. The saved transcript needs just its start.
struct TranscriptBuilder {
    private var segments: [TranscriptSegment] = []
    private var pending: [Word] = []
    private var start: TimeInterval = 0
    private var lastEnd: TimeInterval = 0

    mutating func append(_ words: [Word], offset: TimeInterval = 0) {
        for word in words {
            let position = offset + word.start
            if let last = pending.last, word.join != true, position > start {
                let elapsed = position - start
                let pause = position - lastEnd
                let sentenceEnded = last.text.last.map { ".!?…।".contains($0) } ?? false
                if pause >= 1.5 || (elapsed >= 8 && sentenceEnded) || elapsed >= 20 || pending.count >= 36 {
                    flush()
                }
            }
            if pending.isEmpty { start = position }
            lastEnd = offset + word.end
            pending.append(word)
        }
    }

    mutating func finish() -> [TranscriptSegment] {
        flush()
        return segments
    }

    private mutating func flush() {
        guard !pending.isEmpty else { return }
        let text = Word.render(pending).trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            segments.append(TranscriptSegment(start: start, text: text))
        }
        pending.removeAll(keepingCapacity: true)
    }
}
