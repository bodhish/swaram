import Darwin
import Foundation

struct Export: Identifiable, Sendable {
    let url: URL
    var id: URL { url }

    // All copies, including the share sheet's completion handler, retain this
    // lock. A crash releases it automatically even if cleanup never ran.
    private let lease: FileHandle
    private static let namespace = "SwaramExports"
    private static let marker = "Swaram-share-lock"
    private static let sweepOnce: Void = cleanUpAfterRelaunch(in: FileManager.default.temporaryDirectory)

    enum Kind { case transcript, summary, audio }

    static func cleanUpAfterRelaunch() {
        _ = sweepOnce
    }

    static func cleanUpAfterRelaunch(in temporaryDirectory: URL) {
        let root = temporaryDirectory.appending(path: namespace)
        guard isDirectory(root), let folders = contents(root) else { return }
        for folder in folders {
            let name = folder.lastPathComponent
            guard let id = UUID(uuidString: String(name.dropFirst("Swaram-".count))),
                  name == "Swaram-\(id)", isDirectory(folder) else { continue }
            let markerURL = folder.appending(path: marker)
            let fd = open(markerURL.path, O_RDONLY | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { continue }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            // An interrupted AAC conversion leaves its UUID.m4a in place of
            // the final file. Refuse unfamiliar folders with extra contents.
            guard (try? handle.read(upToCount: 64)) == Data(name.utf8),
                  let payloads = contents(folder)?.filter({ $0.lastPathComponent != marker }),
                  payloads.count <= 1 else { continue }
            if let payload = payloads.first, unlink(payload.path) != 0 { continue }
            unlink(markerURL.path)
            rmdir(folder.path)
        }
    }

    static func prepare(
        _ kind: Kind, _ speech: Speech, title: String, source: URL,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) async throws -> Export {
        try Task.checkCancellation()
        let manager = FileManager.default
        let root = temporaryDirectory.appending(path: namespace)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        guard isDirectory(root) else { throw CocoaError(.fileWriteNoPermission) }
        let folder = root.appending(path: "Swaram-\(UUID())")
        try manager.createDirectory(at: folder, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        let markerURL = folder.appending(path: marker)
        let fd = open(markerURL.path, O_RDWR | O_CREAT | O_EXCL | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            rmdir(folder.path)
            throw CocoaError(.fileWriteNoPermission)
        }
        let lease = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let convert = speech.imported != true && source.pathExtension == "caf"
        let suffix: String
        switch kind {
        case .transcript: suffix = "txt"
        case .summary: suffix = "summary.txt"
        case .audio:
            let ext = source.pathExtension
            let safe = (1...24).contains(ext.utf8.count) && ext.allSatisfy { $0.isLetter || $0.isNumber }
            suffix = convert ? "m4a" : (safe ? ext : "audio")
        }
        let file = folder.appending(component: filename(title), directoryHint: .notDirectory).appendingPathExtension(suffix)
        let export = Export(url: file, lease: lease)
        do {
            try lease.write(contentsOf: Data(folder.lastPathComponent.utf8))
            switch kind {
            case .transcript:
                try speech.transcript.write(to: file, atomically: false, encoding: .utf8)
            case .summary:
                guard let overview = speech.overview else { throw CocoaError(.fileNoSuchFile) }
                try (title + "\n\n" + overview.text).write(to: file, atomically: false, encoding: .utf8)
            case .audio:
                if convert {
                    try await SpeechAudio.exportM4A(from: source, to: file)
                } else {
                    try manager.copyItem(at: source, to: file)
                }
            }
            try Task.checkCancellation()
            return export
        } catch {
            export.discard()
            throw error
        }
    }

    func discard() {
        let folder = url.deletingLastPathComponent()
        let markerURL = folder.appending(path: Self.marker)
        var held = stat()
        var current = stat()
        guard Self.isDirectory(folder.deletingLastPathComponent()), Self.isDirectory(folder),
              fstat(lease.fileDescriptor, &held) == 0, lstat(markerURL.path, &current) == 0,
              held.st_dev == current.st_dev, held.st_ino == current.st_ino else { return }
        if unlink(url.path) == 0 || errno == ENOENT {
            unlink(markerURL.path)
            rmdir(folder.path)
        }
    }

    private static func contents(_ folder: URL) -> [URL]? {
        try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    private static func filename(_ title: String) -> String {
        var name = ""
        // Count bytes without splitting Malayalam graphemes. Leave room for
        // the extension, and reject directory separators and hidden names.
        for character in title {
            let invalid = character.isNewline || character.unicodeScalars.contains {
                $0 == "/" || $0 == ":" || $0 == "\\" || $0.properties.generalCategory == .control
            }
            let part = invalid ? " " : String(character)
            if name.utf8.count + part.utf8.count > 180 { break }
            name += part
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return trimmed.isEmpty || trimmed.unicodeScalars.first == "." ? "Swaram" : trimmed
    }
}
