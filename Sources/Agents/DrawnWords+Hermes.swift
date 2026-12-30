import Core
import Foundation

// Hermes' message: its lines under its name, each printed over the field once it is finished, without most of
// Markdown's marks. The terminal joins the rows that it broke itself (`SaidOnScreen`).

extension DrawnWords {
    /// `ink` is the colour of its words, which tells them once the name scrolled away.
    static func hermes(_ screen: [DrawnRow], _ ink: inout String?) -> Part? {
        guard let field = HermesField(screen.map(\.text)) else { return nil }
        // The agents and commands it has at work stand right over the field, on a ground of their own.
        let screen = screen[..<field.line].reversed().drop { $0.looks.first?.ground != nil }.reversed() as [DrawnRow]
        let name = screen.indices.last { at in
            // All of it looks alike, and like the line over it. Of the user's words only the sign before them does.
            let looks = screen[at].looks, above = at > 0 ? screen[at - 1] : nil
            guard let first = looks.first, first.isBold, looks.allSatisfy({ $0 == first }) else { return false }
            return screen[at].text.hasPrefix("╭─ ")
                || above?.text == HermesField.bar && above?.looks.first?.ink == first.ink
        }
        // At a stop it says so there first, in no colour, and then the words it had ready.
        let below = screen.dropFirst(name.map { $0 + 1 } ?? 0)
            .filter { !$0.text.hasPrefix("⚡ ") || $0.looks.first?.ink != nil }
        // Of a turn stopped before it said a word it says that itself.
        guard below.first(where: { !$0.isBlank })?.text.hasPrefix("Operation interrupted") != true else { return nil }
        if name != nil { ink = below.first { !$0.isBlank }?.looks.first?.ink }
        return Part(below.prefix { $0.isBlank || $0.looks.first?.ink == ink }.reversed(), begins: name != nil)
    }

    /// Its lines with the marks that tell what they are. A line around code is a blank row there, or the language.
    /// Limit: code without a language is known by the two blank rows on each side of it, which other words may have.
    static func unmarked(_ rows: [DrawnRow]) -> [DrawnRow] {
        var out = rows, blanks = 0, code: Int?   // how far in the code stands
        for (at, row) in rows.enumerated() {
            guard !row.isBlank else {
                blanks += 1
                continue
            }
            let words = row.words, over = blanks
            blanks = 0
            if let inset = code, over != 3 {
                let isOver = over == 2 && !words.text.contains(Self.python.regex) || over > 3
                code = isOver || over == 1 && row.blanks < inset ? nil : inset
            } else if over == 2 || code != nil {
                if code != nil { out[at - 1] = DrawnRow(pieces: [.init(text: "─")], kind: .edge) }   // more code
                code = row.blanks
            }
            if code != nil {
                out[at].kind = .code
            } else if languages.contains(words.text), at + 1 == rows.count || !rows[at + 1].isBlank {
                (out[at], code) = (DrawnRow(pieces: [.init(text: "─ \(words.text) ─")], kind: .edge), row.blanks)
            } else if words.text.hasPrefix("- ") || words.text.hasPrefix("* ") || words.text.hasPrefix("+ ") {
                let mark = DrawnRow.Piece(text: String(repeating: " ", count: row.blanks) + "•")
                out[at].pieces = [mark] + words.dropping(1).pieces
            }
        }
        return out
    }
    /// Its functions stand two blank rows apart.
    private static let python = HeldRegex(/^(?:(?:async def|def|class|if __name__)\ |@\w)/)
    private static let languages: Set<String> = [
        "bash", "c", "cpp", "csharp", "css", "diff", "go", "html", "java", "javascript", "js", "json", "jsx", "kotlin",
        "markdown", "md", "php", "py", "python", "ruby", "rust", "scss", "sh", "shell", "sql", "swift", "text", "toml",
        "ts", "tsx", "typescript", "xml", "yaml", "yml", "zsh"
    ]
}
