import Foundation

/// Quotes words for a shell or for an agent's prompt so they come out as written.
public enum ShellQuote {
    /// Escapes a path dropped into an agent's prompt with backslashes, which shells and agents (Claude Code, Codex) all
    /// read. Claude strips only one pair of quotes, so the POSIX `'…'\''…'` form would leak into the path. Ghostty does
    /// the same. A name with a newline in it can't press Return there (`plainLine`).
    public static func escapedPath(_ path: String) -> String {
        var out = ""
        for char in path.plainLine {
            if "\\ ()[]{}<>\"'`!#$&;|*?".contains(char) { out.append("\\") }
            out.append(char)
        }
        return out
    }

    /// Quotes one shell word in single quotes (`'…'\''…'`), for commands Kelp writes itself. The shell expands nothing
    /// inside.
    public static func word(_ word: String) -> String {
        "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Writes a basic string the way both TOML and JSON write one, for text with no control characters.
    public static func doubleQuoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Splits a command line the way a shell would. Whitespace separates words (not the narrow space macOS puts in a
    /// screenshot's name, "9.41 AM"), '…' is taken as it is, "…" allows \" and \\ inside, and \ escapes the one
    /// character after it.
    public static func words(_ text: String) -> [String] {
        var words: [String] = [], word = "", quote: Character?, escaped = false, started = false
        for c in text {
            if escaped {
                word.append(c)
                escaped = false
            } else if c == "\\" && quote != "'" {
                escaped = true
            } else if let open = quote {
                if c == open { quote = nil } else { word.append(c) }
            } else if c == "\"" || c == "'" {
                quote = c
                started = true
            } else if c.isWhitespace, c.isASCII {
                if started || !word.isEmpty { words.append(word) }
                word = ""
                started = false
            } else {
                word.append(c)
            }
        }
        if started || !word.isEmpty { words.append(word) }
        return words
    }
}
