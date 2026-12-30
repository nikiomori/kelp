import AppKit

extension NSPasteboard {
    /// The files on the pasteboard: copied, or carried by a drag (from Finder or the Files panel).
    package var fileURLs: [URL] {
        readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    /// The words on the pasteboard, without the sign that Notes and TextEdit put where a picture stands in them, and
    /// with one of the spaces round it.
    package var words: String? { string(forType: .string)?.replacing(/\ \u{FFFC}(?=\ )|\u{FFFC}/, with: "") }
}

extension NSPasteboard.PasteboardType {
    /// What a chat's message takes of a drag: files, also those a program writes only then (Photos), pictures, words.
    package static let toAMessage: [Self] =
        [.fileURL, .URL, .png, .tiff, .pdf, .string] + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) }
}
