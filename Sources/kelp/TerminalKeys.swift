import Foundation

/// Keys by name as the bytes a terminal sends for them, for `kelp terminal key <session> esc ctrl+c up enter`.
enum TerminalKeys {
    static let named: [String: String] = [
        "esc": "\u{1B}", "escape": "\u{1B}", "enter": "\r", "return": "\r", "tab": "\t", "shift+tab": "\u{1B}[Z",
        "backspace": "\u{7F}", "delete": "\u{1B}[3~", "space": " ", "up": "\u{1B}[A", "down": "\u{1B}[B",
        "right": "\u{1B}[C", "left": "\u{1B}[D", "home": "\u{1B}[H", "end": "\u{1B}[F", "pageup": "\u{1B}[5~",
        "pagedown": "\u{1B}[6~"
    ]

    /// The bytes of one key: a name (any case), `ctrl+` a letter or `[ \ ]`, `alt+` a key, or one character as itself.
    /// Nil for what isn't a key. Limit: arrows are sent as in a shell's normal mode, which full-screen programs also
    /// read.
    static func bytes(_ key: String) -> String? {
        if key.count == 1 { return key }
        let name = key.lowercased()
        if let bytes = named[name] { return bytes }
        if name.hasPrefix("alt+") { return bytes(String(key.dropFirst(4))).map { "\u{1B}" + $0 } }
        guard name.hasPrefix("ctrl+"), name.count == 6, let c = name.last?.asciiValue else { return nil }
        switch c {
        case 97...122: return String(UnicodeScalar(c & 0x1F))   // ctrl+a … ctrl+z
        case 91, 92, 93: return String(UnicodeScalar(c - 64))   // ctrl+[ (esc), ctrl+\, ctrl+]
        default: return nil
        }
    }
}
