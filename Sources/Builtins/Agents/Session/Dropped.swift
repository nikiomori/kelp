import AppKit
import Core
import KelpKit
import TerminalKit
import UniformTypeIdentifiers

/// What is dropped or pasted into a chat, as its message takes it: files, and the words beside them. What Kelp saves of
/// it goes where a terminal saves a pasted picture, in the temporary folder, which macOS empties.
@MainActor
struct Dropped {
    var files: [String] = [], words: String?

    /// `inTerminal`: an agent has only the path there, and may read no kind but PNG and JPEG.
    init(_ pb: NSPasteboard, inTerminal: Bool) {
        files = pb.fileURLs.map(Self.kept)
        guard files.isEmpty else { return }
        let words = pb.words ?? ""
        // A picture off a page comes with its address. With any other words it is only a picture of them, as of a
        // spreadsheet's cells.
        if words.isEmpty || pb.availableType(from: [.URL]) != nil, let picture = Self.picture(pb, inTerminal) {
            files = [picture]
            return
        }
        if words != pb.string(forType: .string) { files = Self.inside(pb) }
        self.words = words.isEmpty ? nil : words
    }

    /// Takes what is dropped on a message: its files, and its words or a link's address. False when there is neither.
    @MainActor static func take(
        _ pb: NSPasteboard, inTerminal: Bool, files put: @escaping @MainActor ([String]) -> Void,
        words insert: (String) -> Void, failed: @escaping @MainActor () -> Void
    ) -> Bool {
        if receive(pb, put, failed) { return true }
        let given = Dropped(pb, inTerminal: inTerminal)
        put(given.files)
        // A link says its address, not its words.
        let words = given.files.isEmpty ? NSURL(from: pb)?.absoluteString ?? given.words : given.words
        if let words { insert(words) }
        return !given.files.isEmpty || words != nil
    }

    /// Takes the files that a program writes only once they are dropped (Photos, Mail): each goes in when it is there.
    /// A browser promises a file too, beside the picture itself.
    /// Limit: nothing shows meanwhile, and a photo that is only in iCloud takes a while.
    @MainActor private static func receive(
        _ pb: NSPasteboard, _ put: @escaping @MainActor ([String]) -> Void, _ failed: @escaping @MainActor () -> Void
    ) -> Bool {
        guard pb.availableType(from: [.fileURL, .URL]) == nil,
            let promised = pb.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver],
            !promised.isEmpty, let folder = Self.folder()
        else { return false }
        PaneView.receive(promised, folder) { if let file = $0 { put([file.path]) } else { failed() } }
        return true
    }

    /// Takes the files or the image pasted into a chat's field; false for words, which the field takes itself.
    @MainActor static func paste(_ pb: NSPasteboard, _ put: ([String]) -> Void) -> Bool {
        if let long = HostDrop.savedText(pb) {
            put([long])
            return true
        }
        let given = Dropped(pb, inTerminal: false)
        put(given.files)
        return !given.files.isEmpty && given.words == nil
    }

    /// The picture there, saved as it is: a photo weighs ten times as much as a PNG, and kelpd makes the copy for an
    /// agent that doesn't read its kind. macOS offers a TIFF of any picture, so that comes last.
    private static func picture(_ pb: NSPasteboard, _ inTerminal: Bool) -> String? {
        let kinds: [UTType] = inTerminal ? [.png, .jpeg] : [.png, .jpeg, .gif, .webP, .heic, .tiff]
        for kind in kinds {
            guard let bytes = pb.data(forType: .init(kind.identifier)) else { continue }
            let file = place.appendingPathExtension(for: kind)
            return HostDrop.log.attempt("saving a picture") { try bytes.write(to: file) }.map { file.path }
        }
        return TerminalPaste.savedImage(pb)
    }

    /// The files in the words of Notes and TextEdit, by their names.
    private static func inside(_ pb: NSPasteboard) -> [String] {
        guard let rich = pb.data(forType: .rtfd).flatMap({ NSAttributedString(rtfd: $0, documentAttributes: nil) })
        else { return [] }
        var files: [String] = []
        rich.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rich.length)) { held, _, _ in
            guard let file = (held as? NSTextAttachment)?.fileWrapper, let bytes = file.regularFileContents,
                let url = Self.file(named: file.preferredFilename ?? "Picture.png")
            else { return }
            HostDrop.log.attempt("saving a file out of words") { try bytes.write(to: url) }.map {
                files.append(url.path)
            }
        }
        return files
    }

    /// macOS takes a screenshot's file away soon after its thumbnail was dropped, so it is copied at once.
    private static func kept(_ file: URL) -> String {
        guard file.path.contains("/TemporaryItems/"), let copy = Self.file(named: file.path) else { return file.path }
        let isCopied: Void? = HostDrop.log.attempt("keeping a file macOS takes away") {
            try FileManager.default.copyItem(at: file, to: copy)
        }
        return isCopied == nil ? file.path : copy.path
    }

    /// Where a file of that name goes: alone in a new folder, because two may have one name. Another program chose the
    /// name, so only its last part counts.
    static func file(named name: String) -> URL? {
        folder()?.appendingPathComponent((name as NSString).lastPathComponent)
    }

    /// A new folder of Kelp's own, for files that keep their names.
    static func folder() -> URL? {
        let folder = place
        return HostDrop.log.attempt("making a folder for a dropped file") {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        }.map { folder }
    }

    /// By this name an agent isn't told of what is there as a file of the user's (`LiveSession.words`).
    private static var place: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("kelp-\(UUID().uuidString.prefix(8))")
    }
}
