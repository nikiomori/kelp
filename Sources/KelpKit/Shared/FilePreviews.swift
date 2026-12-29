import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Which files are shown as they are though they aren't text (a picture, a PDF, a film, a document), told by their
/// ending. A tab, a server's page and the terminal's card go by it.
package enum FilePreviews {
    package enum Kind {
        /// Never read as text.
        case always
        /// Read as text first, and shown only when it isn't any: a text may have the ending too. A .key is Keynote's
        /// and a private key's, a .ts a film's and TypeScript's, a .pot PowerPoint's and a translation's, and a .xls is
        /// often a web page's table.
        case unlessText
    }

    /// The endings of the pictures AppKit draws.
    package static let pictures: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "avif", "tiff", "tif", "bmp", "svg", "ico", "icns", "psd"
    ]
    /// The endings only a file that isn't text has, and RTF, whose text is no text to read.
    private static let others: Set<String> = [
        "pdf", "mov", "mp4", "m4v", "mp3", "m4a", "wav", "aac", "flac", "aif", "aiff", "ttf", "otf", "ttc",
        "pages", "numbers", "docx", "xlsx", "pptx", "odt", "rtf"
    ]
    /// The kinds this Mac decodes: pictures (a camera's raw ones too), sound and film.
    private static let media = Set(
        (CGImageSourceCopyTypeIdentifiers() as? [String] ?? []) + AVURLAsset.audiovisualTypes().map(\.rawValue))
    /// What the identifiers of the other kinds Quick Look draws begin with: Office, iWork, Illustrator, 3D models.
    private static let drawn = [
        "com.microsoft.word.", "com.microsoft.excel.xl", "com.microsoft.powerpoint.", "org.openxmlformats.",
        "com.apple.iwork.", "com.adobe.illustrator.", "com.pixar.universal-scene-description",
        "public.standard-tesselated-geometry-format"
    ]

    /// How the file named `name` (or at that path) is shown; nil when it is text, or nothing Kelp can show.
    package static func kind(_ name: String) -> Kind? {
        let ending = (name as NSString).pathExtension.lowercased()
        if pictures.contains(ending) || others.contains(ending) { return .always }
        // A .raw is a virtual machine's disk more often than a Panasonic's photo.
        guard ending != "raw", let type = UTType(filenameExtension: ending), !type.conforms(to: .text) else {
            return nil
        }
        let shows =
            media.contains(type.identifier) || type.conforms(to: .font)
            || drawn.contains { type.identifier.hasPrefix($0) }
        return shows ? .unlessText : nil
    }
}
