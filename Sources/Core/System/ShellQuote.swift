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

extension String {
    /// The text as one plain line, for a file's name or what a program says on its way into a prompt, a tab's title or
    /// a notification: control characters (a newline, a return, an escape) become spaces, and the invisible marks that
    /// turn the text's direction (U+200E, U+200F, U+202A–U+202E, U+2066–U+2069) go. So it can't press Return in an
    /// agent's prompt, or make a title read other than it is.
    public var plainLine: String {
        String(
            String.UnicodeScalarView(
                unicodeScalars.compactMap { scalar -> Unicode.Scalar? in
                    switch scalar.value {
                    case 0..<0x20, 0x7F...0x9F: " "
                    case 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: nil
                    default: scalar
                    }
                }))
    }

    /// The text without what nobody can see in it, for words the user reads before an agent gets them: control
    /// characters (a tab and a new line stay), the marks that turn the text's direction, and characters without a shape
    /// (zero-width spaces, tags, variation selectors). What joins letters and emoji stays.
    public var visible: String {
        String(
            String.UnicodeScalarView(
                unicodeScalars.filter { scalar in
                    switch scalar.value {
                    case 0x09, 0x0A, 0x200C, 0x200D, 0xFE0F: true
                    default:
                        scalar.properties.generalCategory != .control
                            && !scalar.properties.isDefaultIgnorableCodePoint
                    }
                }))
    }
}
