import Core
import Foundation

/// Why a program ended with an error, in its own words.
public enum ExitReason {
    /// The line of its last screen that says so. One that ended as it started printed little else, so without a line
    /// that names an error or what it couldn't do, its first will do. Later only its very last line counts: those above
    /// may be about other errors, in the conversation they belong to.
    public static func line(on screen: String, startedUp: Bool) -> String? {
        let lines = screen.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.contains(where: \.isLetter) }
        func names(_ line: String) -> Bool { line.prefixMatch(of: error.regex) != nil }
        let said =
            startedUp
            ? lines.last.flatMap { names($0) ? $0 : nil }
            : lines.first(where: names) ?? lines.first { $0.prefixMatch(of: unable.regex) != nil } ?? lines.first
        return said.map { String($0.prefix(200)) }
    }

    /// What stands in its place when the program said nothing.
    public static func unsaid(_ code: Int) -> String { "Ended with an error (exit code \(code))" }

    /// "Error: …", "TypeError: …", "Fatal error: …", "✗ error[E12] …".
    private static let error = HeldRegex(/\W*\w*?\s?(error|fatal|panic)/.ignoresCase())
    /// "Unable to connect to …", under a greeting.
    private static let unable = HeldRegex(/\W*(unable to|failed to|could ?n[o'’]t|can(not|['’]t))\s/.ignoresCase())
}
