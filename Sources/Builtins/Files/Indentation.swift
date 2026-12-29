import Foundation

/// How a file is indented, as the editor's status bar says it: tabs, or spaces in steps of `n`.
enum Indentation: Equatable, Sendable {
    case tabs, spaces(Int)

    /// Detects the indentation from the file's first lines. It is tabs when more lines start with a tab than with
    /// spaces. Otherwise it is the step by which the indent most often changes from one line to the next (the smaller
    /// step when two are equally common). It is not how deep most lines are, because a long function's body all at 8 is
    /// still indented by 4. Returns nil when nothing is indented.
    static func detect(_ text: String) -> Indentation? {
        var tabs = 0, indented = 0, lines = 0, last = 0, steps: [Int: Int] = [:]
        // Read bytes and stop at the 2000th line, because splitting all of a 5 MB file into Characters took 80 ms of
        // the main thread.
        let bytes = text.utf8
        var index = bytes.startIndex
        while index < bytes.endIndex, lines < 2000 {
            // \n, \r (\r\n leaves an empty line), VT, FF
            let end = bytes[index...].firstIndex { (10...13).contains($0) } ?? bytes.endIndex
            let line = bytes[index..<end]
            index = end < bytes.endIndex ? bytes.index(after: end) : end
            guard !line.isEmpty else { continue }
            lines += 1
            if line.first == 9 {
                tabs += 1
                continue
            }
            let spaces = line.prefix { $0 == 32 }.count
            guard spaces < line.count else { continue }   // a line of only spaces says nothing
            if spaces > 0 { indented += 1 }
            if [2, 3, 4, 8].contains(abs(spaces - last)) { steps[abs(spaces - last), default: 0] += 1 }
            last = spaces
        }
        if tabs > indented { return .tabs }
        guard indented > 0 else { return nil }
        let best = steps.max { ($0.value, -$0.key) < ($1.value, -$1.key) }
        return .spaces(best?.key ?? 4)
    }

    /// Returns `text` with each line's leading whitespace rewritten in this indentation, at the same depth, counting
    /// `tabSize` columns to a level.
    func applied(to text: String, tabSize: Int) -> String {
        text.components(separatedBy: "\n").map { line -> String in   // not split(), which takes "\r\n" as one Character
            let lead = line.prefix { $0 == " " || $0 == "\t" }
            let columns = lead.reduce(0) { $1 == "\t" ? $0 + tabSize - $0 % tabSize : $0 + 1 }
            let indent: String
            switch self {
            case .tabs:
                indent =
                    String(repeating: "\t", count: columns / tabSize) + String(repeating: " ", count: columns % tabSize)
            case .spaces: indent = String(repeating: " ", count: columns)
            }
            return indent + line.dropFirst(lead.count)
        }.joined(separator: "\n")
    }

    /// Returns the text as Save tidies it: without spaces and tabs at line ends (`trim`), and with a newline after the
    /// last line (`finalNewline`).
    static func cleaned(_ text: String, trim: Bool, finalNewline: Bool) -> String {
        var out =
            !trim
            ? text
            : text.components(separatedBy: "\n").map { line -> String in
                var trimmed = Substring(line)
                let cr = trimmed.last == "\r"
                if cr { trimmed = trimmed.dropLast() }
                while trimmed.last == " " || trimmed.last == "\t" { trimmed = trimmed.dropLast() }
                return cr ? trimmed + "\r" : String(trimmed)
            }.joined(separator: "\n")
        if finalNewline, !out.isEmpty, out.utf8.last != 10 { out += "\n" }   // "\r\n" is no `hasSuffix("\n")`
        return out
    }
}
