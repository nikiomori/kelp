import AppKit
import Core
import KelpKit
import TerminalKit
import os

/// What a drop or a paste of files types into a session whose project is on a host. A file of a remote project is
/// typed as its path there (`TerminalPaths.onHost`). A file from this Mac is copied to the host first (`host.paste`),
/// then its path there is typed. Nothing is typed until every copy is there, and nothing at all when one fails (the
/// call's banner says why).
enum HostDrop {
    static let log = Logger.kelp("paste")
    /// Whether `path` goes to the host before it is typed: a file on this Mac, not one in a remote project's folder.
    /// Limit: a folder keeps its path here; only files are copied.
    static func copies(_ path: String, remotes: Remotes = Remotes(home: Paths.root)) -> Bool {
        var folder: ObjCBool = false
        return remotes.containing(path) == nil && FileManager.default.fileExists(atPath: path, isDirectory: &folder)
            && !folder.boolValue
    }

    /// The text that types `paths` in their order, or nil when the copy failed. `copy` copies files from this Mac to
    /// the host and returns their paths there.
    @MainActor static func typed(
        _ paths: [String], remotes: Remotes = Remotes(home: Paths.root), copy: ([String]) async -> [String]?
    ) async -> String? {
        var sent: [String] = []
        for path in paths where !sent.contains(path) && copies(path, remotes: remotes) { sent.append(path) }
        var there: [String: String] = [:]
        if !sent.isEmpty {
            guard let got = await copy(sent), got.count == sent.count else { return nil }
            there = Dictionary(uniqueKeysWithValues: zip(sent, got))
        }
        return TerminalPaste.paths(paths.map { there[$0] ?? remotes.containing($0)?.remotePath ?? $0 })
    }

    /// Text too long for a chat's field, in a file of its own that goes with the message. nil for any other paste, and
    /// when it can't be written: it goes in as text then.
    static func savedText(_ pb: NSPasteboard) -> String? {
        guard pb.fileURLs.isEmpty, let text = pb.string(forType: .string), text.utf8.count > 32 << 10 else {
            return nil
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "pasted-\(UUID().uuidString.prefix(8)).txt")
        do {
            try Data(text.utf8).write(to: url)
            return url.path
        } catch {
            log.error("a long paste not saved: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The pasteboard's image as a PNG in this Mac's temporary folder, named as it will be on the host. It stays there,
    /// as an image pasted into a terminal on this Mac does.
    static func savedImage(_ pb: NSPasteboard) -> String? {
        guard let png = TerminalPaste.data(pb, mime: "image/png") else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString.prefix(8).lowercased() + ".png")
        return Self.log.attempt("saving a pasted image") { try png.write(to: url) }.map { url.path }
    }
}
