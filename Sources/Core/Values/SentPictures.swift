import Foundation

/// A message and the pictures it begins with, by the paths of their files. kelpd gives them to the agent as pictures,
/// and the chat shows them.
public struct SentPictures: Sendable, Equatable {
    public var files: [String] = [], words: String

    public init(_ message: String) {
        var rest = message[...]
        while let next = rest.prefixMatch(of: Self.path.regex) {
            guard let file = ShellQuote.words(String(next.1)).first, Self.isOne(file) else { break }
            files.append(file)
            rest = rest[next.range.upperBound...]
        }
        words = String(rest)
    }

    /// Whether the file at `path` can go to an agent as a picture: one there is on this Mac, or that Kelp copied to a
    /// server. A site's own ("/logo.png doesn't load") is words. One that `needsCopy` must be on this Mac, where kelpd
    /// makes the copy.
    public static func isOne(_ path: String) -> Bool {
        let isHere = FileManager.default.fileExists(atPath: path)
        return needsCopy(path)
            ? isHere
            : ["png", "jpg", "jpeg", "gif", "webp"].contains((path as NSString).pathExtension.lowercased())
                && (path.hasPrefix("/tmp/kelp-") || isHere)
    }

    /// Whether the picture at `path` is of a kind the Mac reads and agents don't: an iPhone's photo, a scan. They are
    /// given a JPEG or PNG of it.
    public static func needsCopy(_ path: String) -> Bool {
        ["heic", "heif", "avif", "tif", "tiff", "bmp"].contains((path as NSString).pathExtension.lowercased())
    }

    /// As a terminal spells a path (`ShellQuote.escapedPath`), in quotes, and with the "@" of Claude Code's. (?S): only
    /// a plain space ends it, as in `ShellQuote.words`.
    private static let path = HeldRegex(/(?S)@?("\/[^"\n]+"|\/(?:\\.|[^\\\s])+)(?:\s+|$)/)
}
