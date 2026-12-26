import AppKit

extension NSPasteboard {
    /// The files on the pasteboard: copied, or carried by a drag (from Finder or the Files panel).
    package var fileURLs: [URL] {
        readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
}
