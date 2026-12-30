import AVFoundation

// Run with App/Audio/*.swift. All input is synthetic, including the open CAF writer.
@main
enum RecordingTailChecks {
    static func main() throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }

        try incrementalWriter(directory.appendingPathComponent("growing.caf"))
        try partialWrites(directory.appendingPathComponent("partial.caf"))
        try sparseSpeech(directory.appendingPathComponent("hours.caf"))
        print("Recording preview passed — incremental CAF, partial frames, header rewrite, clock limit and late join.")
    }

    private static func expectEmpty(_ read: (samples: [Float], skipped: Bool)) {
        precondition(read.samples.isEmpty && !read.skipped)
    }

    private static func incrementalWriter(_ url: URL) throws {
        var tail = RecordingTail(url: url)
        let clock = ContinuousClock()
        var time = Duration.zero
        do {
            let writer = try AVAudioFile(forWriting: url, settings: SpeechAudio.recordingSettings,
                                         commonFormat: .pcmFormatInt16, interleaved: true)
            try expectEmpty(tail.read())
            let buffer = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 1_600)!
            buffer.frameLength = buffer.frameCapacity
            for tick in 0..<100 {
                let values = buffer.int16ChannelData![0]
                for index in 0..<1_600 {
                    values[index] = Int16(truncatingIfNeeded: tick * 1_600 + index)
                }
                try writer.write(from: buffer)
                let start = clock.now
                let result = try tail.read()
                time += start.duration(to: clock.now)
                // Each 100 ms write should be available on the very next poll.
                precondition(!result.skipped && result.samples.count == 1_600)
                for index in result.samples.indices {
                    precondition(result.samples[index] == Float(values[index]) / 32_768)
                }
                try expectEmpty(tail.read())
            }
        }
        try expectEmpty(tail.read()) // Writer rewrites the data length on close.
        print("100 reads of 100 ms each took \(time) in total.")
    }

    private static func header(littleEndian: Bool) -> Data {
        var data = Data("caff".utf8)
        data.append(contentsOf: [0, 1, 0, 0])
        data.append(contentsOf: "desc".utf8)
        data.appendInteger(UInt64(32))
        data.appendInteger(Double(16_000).bitPattern)
        data.append(contentsOf: "lpcm".utf8)
        for field: UInt32 in [littleEndian ? 2 : 0, 2, 1, 1, 16] { data.appendInteger(field) }
        // A decoy inside padding catches readers that search for "data".
        data.append(contentsOf: "free".utf8)
        data.appendInteger(UInt64(5))
        data.append(contentsOf: "data!".utf8)
        data.append(contentsOf: "data".utf8)
        data.appendInteger(UInt64.max)
        data.appendInteger(UInt32(7))
        return data
    }

    private static func partialWrites(_ url: URL) throws {
        var tail = RecordingTail(url: url)
        try expectEmpty(tail.read()) // Recorder hasn't created the file yet.
        try Data().write(to: url)
        try expectEmpty(tail.read())
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        let prefix = header(littleEndian: false)
        try file.write(contentsOf: prefix.prefix(40))
        try expectEmpty(tail.read())
        try file.truncate(atOffset: 4_096)
        try expectEmpty(tail.read())
        try file.seek(toOffset: 40)
        try file.write(contentsOf: prefix[40..<52])
        try expectEmpty(tail.read())
        try file.truncate(atOffset: 52)
        try file.seekToEnd()
        try file.write(contentsOf: prefix[52..<(prefix.count - 2)])
        try expectEmpty(tail.read())
        try file.write(contentsOf: prefix.suffix(2))
        try file.write(contentsOf: [0x80])
        try expectEmpty(tail.read())
        try file.write(contentsOf: [0x00, 0x40, 0x00, 0xff])
        let first = try tail.read()
        precondition(first.samples == [-1, 0.5])
        try expectEmpty(tail.read())
        try file.write(contentsOf: [0xff])
        let second = try tail.read()
        precondition(second.samples == [-1 / Float(32_768)])

        // Finalize the chunk and append non-audio metadata.
        try file.seek(toOffset: UInt64(prefix.count - 12))
        var length = Data()
        length.appendInteger(UInt64(4 + 6))
        try file.write(contentsOf: length)
        try file.seekToEnd()
        var extra = Data("free".utf8)
        extra.appendInteger(UInt64(2))
        extra.append(contentsOf: [0, 0])
        try file.write(contentsOf: extra)
        try expectEmpty(tail.read())
        var fresh = RecordingTail(url: url)
        let complete = try fresh.read()
        precondition(complete.samples == first.samples + second.samples)
    }

    private static func sparseSpeech(_ url: URL) throws {
        let prefix = header(littleEndian: true)
        try prefix.write(to: url)
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        let seconds = 6 * 60 * 60
        // Sparse hole between the start and the final two seconds.
        try file.seek(toOffset: UInt64(prefix.count + (seconds - 2) * 32_000))
        for value: Int16 in [8_192, 16_384] {
            try Array(repeating: value.littleEndian, count: 16_000).withUnsafeBytes {
                try file.write(contentsOf: $0)
            }
        }
        var paused = RecordingTail(url: url)
        try expectEmpty(paused.read(upTo: 0))
        let start = try paused.read(upTo: 0.25)
        precondition(!start.skipped && start.samples.count == 4_000)
        try expectEmpty(paused.read(upTo: 0.25))
        try expectEmpty(paused.read(upTo: 0.125))
        let resumed = try paused.read(upTo: 0.5)
        precondition(!resumed.skipped && resumed.samples.count == 4_000)

        var new = RecordingTail(url: url)
        let late = try new.read()
        let afterSuspension = try paused.read(upTo: Double(seconds))
        precondition(late.skipped && afterSuspension.skipped)
        precondition(late.samples == Array(repeating: Float(0.25), count: 16_000))
        precondition(afterSuspension.samples == late.samples)
        let last = try paused.read(upTo: Double(seconds))
        precondition(!last.skipped && last.samples == Array(repeating: Float(0.5), count: 16_000))
        try expectEmpty(paused.read())
    }
}

private extension Data {
    mutating func appendInteger<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}
