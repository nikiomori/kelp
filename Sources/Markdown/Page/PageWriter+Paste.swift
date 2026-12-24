import Foundation

extension PageWriter {
    /// `pasted` put in at `caret`: its lines after the first get what the row's line starts with, so they stay in its
    /// quote or its item. Whole blocks (a list, a heading) pasted on an empty row take its place.
    public func paste(_ pasted: String, at caret: Int) -> Edit? {
        let index = map.row(at: caret), row = map.rows[index]
        guard !pasted.isEmpty, row.kind.isWords || row.kind.isCode else { return nil }
        var words = pasted.replacing("\r\n", with: "\n")
        guard words.contains("\n") || row.text.length == 0 else { return type(words, at: caret) }
        while words.last == "\n" { words.removeLast() }
        let start = lineStart(row.text.location), lead = row.kind.isCode ? codeLead(row) : lead(index)
        let isBlock = words.prefixMatch(of: /(?:[-*+]|\d{1,9}[.)]|#{1,6}|>)[ \t]|```|~~~|\|/) != nil
        var range = NSRange(location: caret, length: 0), first = "", next = Self.indent(lead)
        if row.kind.isCode {
            next = lead
        } else if row.text.length == 0, isBlock {
            next = String(lead.prefix { $0 == ">" || $0 == " " })
            first = next
            range = NSRange(location: start, length: caret - start)
            if row.marker == nil, isPreceded(start) { first = Self.blank(next) + "\n" + next }
        }
        let lines = words.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { index, line in
            index == 0 ? first + line : line.isEmpty ? Self.blank(next) : next + line
        }
        let made = lines.joined(separator: "\n"), isFollowed = caret == NSMaxRange(row.text) && self.isFollowed(caret)
        let below = !row.kind.isCode && isBlock && isFollowed && row.marker == nil ? "\n" + Self.blank(next) : ""
        return Edit(range, made + below, caret: range.location + made.utf16.count)
    }

    private func codeLead(_ row: PageMap.Row) -> String { string(lineStart(row.text.location), row.text.location) }
}
