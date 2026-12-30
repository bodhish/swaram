import Foundation

/// Simulate process exit by dropping the last reference to a share without
/// calling discard(). All tests run in a private synthetic temporary root.
@main
enum ExportPrivacyChecks {
    static func main() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let source = root.appending(path: "source.caf")
        let bytes = Data("synthetic audio".utf8)
        try bytes.write(to: source)
        let speech = Speech(id: UUID(), date: .now, duration: 1, audioName: "source.caf",
                            paragraphs: [TranscriptSegment(start: 0, text: "നമസ്കാരം")], imported: true)
        func orphan(in directory: URL) async throws -> URL {
            try await Export.prepare(.transcript, speech, title: "Draft", source: source,
                                     temporaryDirectory: directory).url
        }
        func exists(_ file: URL) -> Bool { manager.fileExists(atPath: file.path) }

        let title = String(repeating: "ക്ലാസ് 👨‍👩‍👧‍👦 ", count: 50)
        let active = try await Export.prepare(.audio, speech, title: title, source: source, temporaryDirectory: root)
        let folder = active.url.deletingLastPathComponent()
        let namespace = folder.deletingLastPathComponent()
        let name = active.url.deletingPathExtension().lastPathComponent
        precondition(title.hasPrefix(name) && !name.isEmpty && active.url.lastPathComponent.utf8.count <= 255)
        let files = try manager.contentsOfDirectory(atPath: folder.path)
        precondition(files.count == 2 && !files.contains { $0.hasPrefix(".") })
        let marker = files.first { $0 != active.url.lastPathComponent }!
        let owner = try String(contentsOf: folder.appending(path: marker), encoding: .utf8)
        precondition(owner == folder.lastPathComponent)

        let abandoned = try await orphan(in: root)
        let partial = try await orphan(in: root)
        let partialFolder = partial.deletingLastPathComponent()
        try manager.moveItem(at: partial, to: partialFolder.appending(path: "\(UUID()).m4a"))
        Export.cleanUpAfterRelaunch(in: root)
        precondition(!exists(abandoned.deletingLastPathComponent()) && !exists(partialFolder))
        let sharedBytes = try Data(contentsOf: active.url)
        precondition(sharedBytes == bytes)
        active.discard()
        active.discard()
        precondition(!exists(folder))

        let hidden = try await Export.prepare(.transcript, speech, title: "  .\u{fe0f}../secret", source: source,
                                              temporaryDirectory: root)
        precondition(hidden.url.lastPathComponent == "Swaram.txt")
        hidden.discard()
        let oddSource = root.appending(path: "clip." + String(repeating: "x", count: 100))
        try bytes.write(to: oddSource)
        let imported = try await Export.prepare(.audio, speech, title: title, source: oddSource,
                                                temporaryDirectory: root)
        precondition(imported.url.lastPathComponent.utf8.count <= 255 && imported.url.pathExtension == "audio")
        imported.discard()
        do {
            _ = try await Export.prepare(.summary, speech, title: "Draft", source: source, temporaryDirectory: root)
            preconditionFailure("Export without a summary unexpectedly succeeded")
        } catch CocoaError.fileNoSuchFile {}
        let remaining = try manager.contentsOfDirectory(atPath: namespace.path)
        precondition(remaining.isEmpty)

        // Never claim unrelated folders, even with similar names or a marker
        // from another folder. Never follow a directory or marker symlink.
        let other = try await orphan(in: root.appending(path: "other"))
        let otherFolder = other.deletingLastPathComponent()
        let alias = namespace.appending(path: otherFolder.lastPathComponent)
        try manager.createSymbolicLink(at: alias, withDestinationURL: otherFolder)
        let fake = namespace.appending(path: "Swaram-\(UUID())")
        try manager.createDirectory(at: fake, withIntermediateDirectories: false)
        let unrelated = fake.appending(path: "Important.txt")
        try bytes.write(to: unrelated)
        let withExtra = try await orphan(in: root)
        let extra = withExtra.deletingLastPathComponent().appending(path: "Personal.txt")
        try bytes.write(to: extra)
        Export.cleanUpAfterRelaunch(in: root)
        precondition(exists(unrelated) && exists(other) && exists(extra))
        let fakeMarker = fake.appending(path: marker)
        try Data(owner.utf8).write(to: fakeMarker)
        Export.cleanUpAfterRelaunch(in: root)
        precondition(exists(unrelated))
        try manager.removeItem(at: fakeMarker)
        let target = root.appending(path: "marker-target")
        try Data(fake.lastPathComponent.utf8).write(to: target)
        try manager.createSymbolicLink(at: fakeMarker, withDestinationURL: target)
        Export.cleanUpAfterRelaunch(in: root)
        precondition(exists(unrelated) && exists(target) && exists(other))
        let original = try Data(contentsOf: source)
        precondition(original == bytes)
        print("Export privacy checks passed")
    }
}
