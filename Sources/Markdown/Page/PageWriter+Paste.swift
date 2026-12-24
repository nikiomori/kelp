import Foundation

extension PageWriter {
    /// `pasted` put in at `caret`. Its first line goes on with the words there, and the lines after it get what the
    /// row's line starts with, so they stay in its quote or its item. Whole blocks (a list, a heading) take the place
    /// of an empty row, and at a row's end they start under it.
    public func paste(_ pasted: String, at caret: Int) -> Edit? {
        if cell(at: caret) != nil { return type(pasted.trimmingCharacters(in: .newlines), at: caret) }
        let index = map.row(at: caret), row = map.rows[index]
        guard !pasted.isEmpty, row.kind.isWords || row.kind.isCode else { return nil }
        var words = pasted.replacing("\r\n", with: "\n")
        guard words.contains("\n") || row.text.length == 0 else { return type(words, at: caret) }
        while words.last == "\n" { words.removeLast() }
        guard !row.kind.isCode else {
            let lead = string(lineStart(row.text.location), row.text.location)
            return lines(words, NSRange(location: caret, length: 0), first: "", next: lead, block: lead)
        }
        let lead = lead(index), block = String(lead.prefix { $0 == ">" || $0 == " " }),
            start = lineStart(row.text.location)
        let isBlock = words.prefixMatch(of: /(?:[-*+]|\d{1,9}[.)]|#{1,6}|>)[ \t]|```|~~~|\|/) != nil
        let rows = paragraph(index), end = NSMaxRange(row.text)
        guard isBlock, row.text.length == 0 || index == rows.upperBound && caret >= settled(end) else {
            return lines(
                words, NSRange(location: caret, length: 0), first: "", next: Self.indent(lead), block: block)
        }
        let blank = Self.blank(block)
        let below = isFollowed(end) && (row.marker == nil || !Self.isItem(words[...])) ? "\n" + blank : ""
        guard row.text.length == 0 else {
            let isNext = row.marker != nil && Self.isItem(words[...])
            return lines(
                words, NSRange(location: NSMaxRange(tail(rows)), length: 0),
                first: "\n" + (isNext ? "" : blank + "\n") + block, next: block, block: block, below)
        }
        let first = row.marker == nil && isPreceded(start) ? blank + "\n" + block : block
        return lines(
            words, NSRange(location: start, length: caret - start), first: first, next: block, block: block, below)
    }

    /// The lines of a paste: `first` before the first and `next` before the others, until one is a list's item: that
    /// and what follows start as a `block` does there.
    private func lines(
        _ words: String, _ range: NSRange, first: String, next: String, block: String, _ below: String = ""
    ) -> Edit {
        var next = next, made = first
        for (index, line) in words.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if index > 0 {
                if Self.isItem(line) { next = block }
                made += "\n" + (line.isEmpty ? Self.blank(next) : next)
            }
            made += line
        }
        return Edit(range, made + below, caret: range.location + made.utf16.count)
    }

    private static func isItem(_ line: Substring) -> Bool {
        line.prefixMatch(of: /(?:[-*+]|\d{1,9}[.)])[ \t]/) != nil
    }
}
