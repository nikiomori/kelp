import Foundation

/// TeX math in Markdown, as GitHub reads it: `$…$` inline, `$$…$$` displayed, `` $`…`$ `` and ```` ```math ```` blocks.
/// Formulas are taken out before cmark parses, because its emphasis and escapes would eat `_`, `*` and `\`. Each is
/// left as a mark of private-use characters that cmark keeps as they are, and is put back as `<span class='kelp-math'>`
/// with its TeX as text. `MarkdownHTML.math` draws them in the page with the bundled KaTeX.
/// Limit: code is skipped when fenced or in backticks, not when indented by four spaces.
public struct MarkdownMath {
    /// Also not before a letter, `_` or `{`: an agent writes of "$HOME/$USER" more than it sets a formula in a word.
    private let sparesNames: Bool
    public init(sparingNames: Bool = false) { sparesNames = sparingNames }
    public private(set) var formulas: [(tex: String, display: Bool)] = []
    /// The two ways a formula opens at `` $` `` or `$$`, made once a page and only for a page with one: a regex literal
    /// is parsed again each time it's evaluated.
    private lazy var backticked = /\$`([^`]+)`\$/
    private lazy var displayed = /\$\$(.+?)\$\$/

    /// Returns `md` with each formula replaced by a mark. A `$$` block keeps its line count (blank lines after its
    /// mark) for `marking`.
    public mutating func takeOut(_ md: String) -> String {
        guard md.contains("$") else { return md }
        var out = "", fence: Substring?
        let lines = md.split(separator: "\n", omittingEmptySubsequences: false)
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.drop { $0 == " " }
            if let open = fence {
                if trimmed.hasPrefix(open) { fence = nil }
            } else if let marker = ["```", "~~~"].first(where: trimmed.hasPrefix) {
                fence = trimmed.prefix { $0 == marker.first }
            } else if trimmed.hasPrefix("$$"), let end = blockEnd(lines, from: index) {
                let indent = line.prefix { $0 == " " }
                let tex = lines[index...end].joined(separator: "\n").drop { $0 == " " }.dropFirst(2)
                out += indent + mark(String(tex.dropLast(2)), display: true)
                out += String(repeating: "\n", count: end - index + 1)
                index = end + 1
                continue
            } else {
                out += inline(line)
                out += "\n"
                index += 1
                continue
            }
            out += line + "\n"
            index += 1
        }
        return String(out.dropLast())
    }

    /// Returns the line on which a `$$` block opened on `start` closes. That is a line ending with `$$`, either the
    /// same line past the opening, or a line before a blank line. A `$$` mid-line is inline.
    private func blockEnd(_ lines: [Substring], from start: Int) -> Int? {
        let first = lines[start].drop { $0 == " " }.dropFirst(2).trimmingCharacters(in: .whitespaces)
        if first.contains("$$") { return first.count > 2 && first.hasSuffix("$$") ? start : nil }
        for index in lines.indices.dropFirst(start + 1) {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            if line.isEmpty { return nil }
            if line.hasSuffix("$$") { return index }
        }
        return nil
    }

    /// Takes out one line's inline formulas. Code spans and `\$` stay as they are. Text between formulas is copied a
    /// run at a time.
    private mutating func inline(_ line: Substring) -> String {
        guard line.contains("$") else { return String(line) }
        let chars = Array(line)
        var out = "", i = 0, copied = 0
        while i < chars.count {
            switch chars[i] {
            case "\\":
                i += 2
            case "`":
                let run = chars[i...].prefix { $0 == "`" }.count
                i = codeEnd(chars, from: i + run, run: run) ?? i + run
            case "$":
                guard let (tex, display, next) = formula(chars, at: i) else {
                    i += 1
                    continue
                }
                out += String(chars[copied..<i]) + mark(tex, display: display)
                (i, copied) = (next, next)
            default:
                i += 1
            }
        }
        return out + String(chars[copied...])
    }

    /// Returns the index just past the run of `run` backticks that closes a code span opened before `start`.
    private func codeEnd(_ chars: [Character], from start: Int, run: Int) -> Int? {
        var index = start
        while index < chars.count {
            guard chars[index] == "`" else {
                index += 1
                continue
            }
            let length = chars[index...].prefix { $0 == "`" }.count
            if length == run { return index + length }
            index += length
        }
        return nil
    }

    /// Reads a formula opening at `chars[start]` (a `$`): its TeX, whether it is `$$`, and where the text goes on.
    /// `$…$` opens before a non-space and closes after a non-space, not before a digit, so "$5 and $6" stays money.
    /// Only `` $` `` and `$$` open the first two ways, so a price tries no regex.
    private mutating func formula(_ chars: [Character], at start: Int) -> (String, Bool, Int)? {
        guard start + 1 < chars.count else { return nil }
        let next = chars[start + 1]
        if next == "`", let match = String(chars[start...]).prefixMatch(of: backticked) {
            return (String(match.1), false, start + match.0.count)
        }
        if next == "$", let match = String(chars[start...]).prefixMatch(of: displayed) {
            return (String(match.1), true, start + match.0.count)
        }
        guard !next.isWhitespace, let end = inlineEnd(chars, from: start), !chars[end - 1].isWhitespace else {
            return nil
        }
        return (String(chars[(start + 1)..<end]), false, end + 1)
    }

    /// Where a `$…$` opened at `start` closes: the next `$` not escaped by `\`, if something is between them and no
    /// digit follows it, nor what a shell's name begins with if those are spared.
    private func inlineEnd(_ chars: [Character], from start: Int) -> Int? {
        var index = start + 1
        while index < chars.count {
            switch chars[index] {
            case "\\" where index + 1 < chars.count:
                index += 2
            case "\\":
                return nil
            case "$":
                guard index > start + 1, index + 1 < chars.count else { return index > start + 1 ? index : nil }
                let next = chars[index + 1]
                let digit = next.unicodeScalars.first?.properties.numericType == .decimal
                return digit || sparesNames && (next.isLetter || "_{".contains(next)) ? nil : index
            default:
                index += 1
            }
        }
        return nil
    }

    private mutating func mark(_ tex: String, display: Bool) -> String {
        formulas.append((tex, display))
        return "\u{E000}\(formulas.count - 1)\u{E001}"
    }

    /// Returns `html` with each mark replaced by its formula, with the TeX as text. The span uses single quotes, so a
    /// mark in an attribute (an image's alt) stays text.
    func putBack(_ html: String) -> String {
        guard !formulas.isEmpty else { return html }
        return html.replacing(/\x{E000}(\d+)\x{E001}/) { match in
            guard let index = Int(match.1), index < formulas.count else { return "" }
            let (tex, display) = formulas[index]
            return Self.span(tex, display: display)
        }
    }

    static func span(_ tex: String, display: Bool) -> String {
        "<span class='kelp-math\(display ? " kelp-math-display" : "")'>\(MarkdownHTML.esc(tex))</span>"
    }
}
