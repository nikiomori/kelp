import Core
import Foundation

// A message's rows as the Markdown they were drawn from, near enough. Rows broken by the window's edge are one
// paragraph again, as Markdown joins them itself.
extension DrawnWords {
    static func markdown(_ rows: [DrawnRow]) -> String {
        // A table's row stands there as it was written until it is whole.
        let end = (rows.lastIndex { $0.isBlank || $0.text.hasPrefix("└") } ?? -1) + 1
        let rows = Array(
            rows[..<(rows[end...].firstIndex { $0.kind != .code && $0.text.hasPrefix("|") } ?? rows.count)])
        var out: [String] = [], index = 0
        /// The list items still open: where the mark of each stands, and where its words do.
        var items: [(mark: Int, words: Int)] = []
        /// What stands before a line that is set in by `blanks`: it is in the items that start left of it.
        func inset(_ blanks: Int) -> String {
            items.removeAll { $0.mark >= blanks }
            return String(repeating: "    ", count: items.count)
        }
        /// Lines that are nobody's continuation.
        func block(_ lines: [String], at blanks: Int = 0) {
            let inset = inset(blanks)
            out += (out.last?.isEmpty == false ? [""] : []) + lines.map { inset + $0 } + [""]
        }
        while index < rows.count {
            let row = rows[index], text = row.text
            if let table = table(rows[index...]) {
                block(table.lines)
                index += table.count
                continue
            }
            index += 1
            let open = index > end   // still written, so a mark of Markdown's may be one that isn't closed yet
            if row.kind == .edge {
                continue
            } else if row.kind == .code {
                let over = index > 1 && rows[index - 2].kind == .edge ? rows[index - 2].text : ""   // ─ swift ────
                let language = over.split(separator: " ").dropFirst().first ?? ""
                var code = [row]
                while let next = rows[index...].firstIndex(where: { !$0.isBlank }), rows[next].kind == .code {
                    code += rows[index...next]
                    index = next + 1
                }
                guard !row.isBlank || code.count > 1 else { continue }   // a line that is still to come
                let blanks = code.filter { !$0.isBlank }.map(\.blanks).min() ?? 0
                let own = min(blanks, items.last { $0.mark < blanks }?.words ?? 0)   // the item's, not the code's
                // Grok sets no code in. What comes after it tells whether it is in the item.
                let next = rows[index...].first { !$0.isBlank && $0.kind != .edge }?.blanks ?? 0
                block(["````" + language] + code.map { $0.dropping(own).text } + ["````"], at: max(blanks, next))
            } else if case .heading(let level) = row.kind {
                block([String(repeating: "#", count: level) + " " + inline(row.words)])
            } else if row.isBlank {
                if out.last?.isEmpty == false { out.append("") }
            } else if text.count > 2, text.allSatisfy({ "─—".contains($0) }) {
                block(["---"])
            } else if let first = text.first(where: { $0 != " " }), "│>".contains(first) {
                let quote = inset(row.blanks) + "> "
                if let last = out.last, !last.isEmpty, !isQuote(last) { out.append("") }
                out.append(quote + inline(row.words.dropping(1).words, open: open))
            } else if let mark = text.firstMatch(of: item.regex) {
                // A list is no more of the paragraph above it, and only one that starts at 1 would show that itself.
                if items.isEmpty, out.last?.isEmpty == false { out.append("") }
                let inset = inset(mark.1.count)
                let sign =
                    "✓☑".contains(mark.2) ? "- [x]" : mark.2 == "☐" ? "- [ ]" : mark.2 == "•" ? "-" : String(mark.2)
                let task = mark.3.map { " " + $0.trimmingCharacters(in: .whitespaces) } ?? ""
                out.append(inset + sign + task + " " + inline(row.dropping(mark.0.count), open: open))
                items.append((mark.1.count, mark.0.count))
            } else {
                // Under a quote it isn't more of that, nor of an item whose words start right of it. Grok's rows go on
                // at the margin.
                let isLeft = items.last.map { (1..<$0.words).contains(row.blanks) } == true
                if let last = out.last, !last.isEmpty, isLeft || isQuote(last) { out.append("") }
                var words = inline(row.words, open: open)
                // What the window's edge broke in two is one again.
                for mark in ["**", "`"] where out.last?.hasSuffix(mark) == true && words.hasPrefix(mark) {
                    out[out.count - 1].removeLast(mark.count)
                    words.removeFirst(mark.count)
                }
                if index > 1, breaksAddress(rows[index - 2], row) {
                    out[out.count - 1] += words
                } else {
                    // Signs alone at the end may still become a mark.
                    let isWord = !row.letters.isEmpty || index < rows.count
                    if isWord, words.first.map("#+->".contains) == true { words = "\\" + words }
                    out.append(out.last?.isEmpty == false ? words : inset(row.blanks) + words)
                }
            }
        }
        // Codex and Grok say a link's address after it.
        return out.joined(separator: "\n").replacing(twice.regex) { "](\($0.1))" }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static let item = HeldRegex(/^( *)([•✓☑☐]|\d+\.)( +\[[ x]\](?= ))?(?: +|$)/)
    private static let twice = HeldRegex(/\]\((\S+?)\)\s+\(\1\)/)

    /// Whether the window's edge broke an address between these rows. One marked as a link has the whole of it on both.
    private static func breaksAddress(_ row: DrawnRow, _ next: DrawnRow) -> Bool {
        guard let last = row.trimmed.pieces.last, let first = next.words.pieces.first else { return false }
        if let link = last.look.link { return first.look.link == link && link.contains(first.text) }
        return row.text.split(separator: " ").last?.hasPrefix("http") == true
            && next.text.split(separator: " ").first?.contains("/") == true
    }

    /// A row's words with Markdown's marks. Its own words that look like one aren't, unless it is still `open`.
    private static func inline(_ row: DrawnRow, open: Bool = false) -> String {
        row.pieces.map { piece in
            guard let from = piece.text.firstIndex(where: { !$0.isWhitespace }),
                let to = piece.text.lastIndex(where: { !$0.isWhitespace })
            else { return piece.text }
            let words = piece.text[from...to], look = piece.look, marks = open ? "\\_<" : "\\`*_[]<"
            var text = look.isCode ? "`\(words)`" : words.map { marks.contains($0) ? "\\\($0)" : "\($0)" }.joined()
            if look.isBold { text = "**\(text)**" }
            if look.isItalic { text = "*\(text)*" }
            if let link = look.link, !link.contains(words) { text = "[\(text)](\(link))" }
            return piece.text.replacingCharacters(in: from...to, with: text)
        }.joined()
    }

    /// The table `rows` start with, and how many of them it takes: in a box, or its first row underlined.
    private static func table(_ rows: ArraySlice<DrawnRow>) -> (lines: [String], count: Int)? {
        let rows = rows.prefix { $0.kind == .table || $0.kind != .code && $0.text.first.map("┌├└│".contains) == true }
        guard rows.first?.text.hasPrefix("┌") == true || rows.contains(where: { $0.text.hasPrefix("━") }) else {
            return nil
        }
        let lines = cells(rows).enumerated().map { index, row in
            row.cells.map { cell in
                cell.reduce("") { text, part in
                    var part = part
                    if index == 0 { for at in part.pieces.indices { part.pieces[at].look.isBold = false } }
                    let more = inline(part).replacingOccurrences(of: "|", with: "\\|")
                    // A file's name is broken before its extension.
                    if text.hasSuffix("`"), more.hasPrefix("`.") { return "\(text.dropLast())\(more.dropFirst())" }
                    return text + (text.isEmpty || more.isEmpty ? "" : " ") + more
                }
            }
        }
        let made = lines.map { "| " + $0.joined(separator: " | ") + " |" }
        guard let head = made.first else { return ([], rows.count) }
        return ([head, "|" + String(repeating: " --- |", count: lines[0].count)] + made.dropFirst(), rows.count)
    }

    /// What stands between the lines of a table, row by row: its cells, each as the parts that are under each other.
    /// Codex has no lines between the cells. The one under a row tells where they are, for the rows that scrolled away
    /// may be of other widths.
    static func cells(_ rows: ArraySlice<DrawnRow>) -> [(at: Int, cells: [[DrawnRow]])] {
        rows.split { $0.isLine }.map { block in
            let next = block.endIndex < rows.endIndex ? block.endIndex : max(rows.startIndex, block.startIndex - 1)
            let line = rows[next].text, isOpen = line.first.map("━─".contains) == true
            let columns = line.ranges(of: strokes.regex).map {
                let from = line.distance(from: line.startIndex, to: $0.lowerBound)
                return from..<from + line[$0].count
            }
            let parts = block.map { row in isOpen ? columns.map { row[cells: $0] } : row.split(at: "│") }
            let count = parts.map(\.count).max() ?? 0
            let cells = (0..<count).map { index in parts.filter { index < $0.count }.map { $0[index].words } }
            return (block.startIndex, cells)
        }
    }
    private static let strokes = HeldRegex(/[━─]+/)
}

extension DrawnRow {
    /// Whether it is a line of a table, or one between two paragraphs.
    var isLine: Bool { text.first.map("┌├└─━".contains) == true }

    /// The part of it in these columns of the screen.
    /// Limit: a character of ambiguous width counts as one.
    fileprivate subscript(cells range: Range<Int>) -> DrawnRow {
        var column = 0, from: Int?, to = 0
        for (index, character) in text.enumerated() {
            if column >= range.lowerBound, column < range.upperBound {
                from = from ?? index
                to = index + 1
            }
            column += Cells.width(character)
        }
        return self[(from ?? 0)..<to]
    }

    /// What stands between `bars`, without the first and the last.
    fileprivate func split(at bar: Character) -> [DrawnRow] {
        let bars = text.enumerated().filter { $0.element == bar }.map(\.offset)
        return zip(bars, bars.dropFirst()).map { self[($0 + 1)..<$1] }
    }
}

/// How text stands in a terminal's columns. Functions, not an extension of `StringProtocol`: that would compile every
/// file of Kelp with a string in it again after any change to Agents.
enum Cells {
    /// How many columns of the screen it takes.
    static func count(_ text: some StringProtocol) -> Int {
        text.utf8.allSatisfy { $0 < 0x80 } ? text.utf8.count : text.reduce(0) { $0 + width($1) }
    }

    /// The part of it in these columns.
    static func cut(_ text: some StringProtocol, _ range: Range<Int>) -> String {
        var column = 0
        return String(
            text.filter { character in
                defer { column += width(character) }
                return range.contains(column)
            })
    }

    /// Two columns for East Asian characters and emoji, one for any other.
    static func width(_ character: Character) -> Int {
        guard let scalar = character.unicodeScalars.first else { return 1 }
        let isWide =
            scalar.properties.isEmojiPresentation || character.unicodeScalars.contains("\u{FE0F}")
            || [
                0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60,
                0xFFE0...0xFFE6, 0x20000...0x3FFFD
            ].contains { $0.contains(scalar.value) }
        return isWide ? 2 : 1
    }
}

/// Whether it is a line of a quote in Markdown.
private func isQuote(_ line: String) -> Bool { line.first { $0 != " " } == ">" }
