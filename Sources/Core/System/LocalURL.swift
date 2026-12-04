import Foundation

/// A page this Mac serves, as a dev server prints it. The host ends where a port, a path, a query or the end of the
/// word begins, because the page opens by itself, and `localhost@mail.example` or `localhost.evil.tld` belong to
/// another host.
public enum LocalURL {
    // swiftlint:disable:next force_try
    public static let regex = try! NSRegularExpression(
        pattern: #"https?://(localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1?\])(:\d+)?(?=[/?#\s\x1b'"]|$)[^\s\x1b'"]*"#)

    /// The first such page in `text`, with 0.0.0.0 and [::] read as localhost.
    public static func first(in text: String) -> String? {
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
            let range = Range(match.range, in: text)
        else { return nil }
        return String(text[range]).replacingOccurrences(of: "0.0.0.0", with: "localhost").replacingOccurrences(
            of: "[::]", with: "localhost")
    }
}
