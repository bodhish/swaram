import Foundation

/// One reader per recording. The recorder owns the file, and preview reads
/// only complete, newly written PCM frames without changing the recording.
struct RecordingTail: Sendable {
    private let url: URL
    private var nextFrame: UInt64 = 0
    private static let framesPerSecond: UInt64 = 16_000

    init(url: URL) {
        self.url = url
    }

    mutating func read(upTo elapsed: TimeInterval? = nil) throws -> (samples: [Float], skipped: Bool) {
        let file: FileHandle
        do {
            file = try FileHandle(forReadingFrom: url)
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            return ([], false)
        }
        defer { try? file.close() }

        // Recheck the small header on each poll. A writer can replace an
        // open-ended data size on close. Track progress relative to the PCM.
        guard let pcm = try Self.audioData(in: file) else { return ([], false) }
        var end = pcm.frames
        if let elapsed {
            // A preallocated file can be longer than the recorded speech.
            guard elapsed.isFinite, elapsed > 0 else { return ([], false) }
            end = UInt64(min(Double(end), elapsed * Double(Self.framesPerSecond)))
        }
        guard end > nextFrame else { return ([], false) }
        let skipped = end - nextFrame > 8 * Self.framesPerSecond
        let first = skipped ? end - 2 * Self.framesPerSecond : nextFrame
        let count = min(Self.framesPerSecond, end - first)
        try file.seek(toOffset: pcm.offset + first * 2)
        guard let data = try file.read(upToCount: Int(count * 2)), data.count >= 2 else {
            return ([], false)
        }

        let samples = data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            (0..<(bytes.count / 2)).map { frame -> Float in
                let raw = bytes.loadUnaligned(fromByteOffset: frame * 2, as: Int16.self)
                let value = pcm.littleEndian ? Int16(littleEndian: raw) : Int16(bigEndian: raw)
                return Float(value) / 32_768
            }
        }
        nextFrame = first + UInt64(samples.count)
        return (samples, skipped)
    }

    private struct AudioData {
        let offset: UInt64
        let frames: UInt64
        let littleEndian: Bool
    }

    // CAF v1 has an 8-byte file header followed by a mandatory 32-byte
    // description with a 12-byte chunk header. Other chunks can precede audio.
    // All header fields are big-endian, even when samples are little-endian.
    private static func audioData(in file: FileHandle) throws -> AudioData? {
        let length = try file.seekToEnd()
        guard length >= 52 else { return nil }
        try file.seek(toOffset: 0)
        guard let header = try file.read(upToCount: 52), header.count == 52 else { return nil }
        guard header.starts(with: "caff".utf8), header.cafInteger(at: 4, as: UInt16.self) == 1,
              header[8..<12].elementsEqual("desc".utf8),
              header.cafInteger(at: 12, as: UInt64.self) == 32 else { return nil }
        // Preallocation can expose the header before the writer has filled
        // in the format or written the next chunk's four-character code.
        let bits = header.cafInteger(at: 48, as: UInt32.self)
        guard bits != 0 else { return nil }
        guard header.cafInteger(at: 20, as: UInt64.self) == Double(framesPerSecond).bitPattern,
              header[28..<32].elementsEqual("lpcm".utf8),
              header.cafInteger(at: 36, as: UInt32.self) == 2,  // bytes per packet
              header.cafInteger(at: 40, as: UInt32.self) == 1,  // frames per packet
              header.cafInteger(at: 44, as: UInt32.self) == 1,  // channels
              bits == 16 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let flags = header.cafInteger(at: 32, as: UInt32.self)
        guard flags & 1 == 0 else { throw CocoaError(.fileReadCorruptFile) }

        // Skip padding and metadata by seeking. Never scan the whole speech,
        // even if a malformed header describes a large number of tiny chunks.
        var offset: UInt64 = 52
        for _ in 0..<64 {
            guard length - offset >= 12 else { return nil }
            try file.seek(toOffset: offset)
            guard let chunk = try file.read(upToCount: 12), chunk.count == 12 else { return nil }
            guard chunk.cafInteger(at: 0, as: UInt32.self) != 0 else { return nil }
            offset += 12
            let size = chunk.cafInteger(at: 4, as: UInt64.self)
            let available = length - offset
            if chunk.starts(with: "data".utf8) {
                // A size of -1 means data runs to EOF. The four-byte edit
                // count belongs to this chunk but isn't a PCM sample.
                let bytes = size == .max ? available : min(available, size)
                guard bytes >= 4 else { return nil }
                return AudioData(offset: offset + 4, frames: (bytes - 4) / 2, littleEndian: flags & 2 != 0)
            }
            guard size <= available else { return nil }
            offset += size
        }
        throw CocoaError(.fileReadCorruptFile)
    }
}

private extension Data {
    func cafInteger<T: FixedWidthInteger>(at offset: Int, as type: T.Type) -> T {
        withUnsafeBytes { T(bigEndian: $0.loadUnaligned(fromByteOffset: offset, as: type)) }
    }
}
