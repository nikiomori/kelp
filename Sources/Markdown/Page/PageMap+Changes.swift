import Foundation

extension PageMap {
    /// The styles on some of the words in `range`, an outer one before those inside it.
    public func spans(in range: NSRange) -> [Span] { spans.filter { NSIntersectionRange($0.range, range).length > 0 } }

    /// The part of the text that reads differently than in `old`, `delta` characters shorter: whole rows. Nil when all
    /// of it reads the same, so an edit restyles its own paragraph and not the file.
    public func changed(from old: PageMap, _ delta: Int) -> NSRange? {
        var from = Int.max, to = Int.min
        func compare<Item: Equatable>(
            _ old: [Item], _ new: [Item], _ moved: (Item, Int) -> Item, _ range: (Item) -> NSRange
        ) {
            var head = 0, tail = 0
            let shorter = min(old.count, new.count)
            while head < shorter, old[head] == new[head] { head += 1 }
            while tail < shorter - head, moved(old[old.count - 1 - tail], delta) == new[new.count - 1 - tail] {
                tail += 1
            }
            for item in old[head..<old.count - tail] {   // where it was, as the text is now
                let range = range(item)
                from = min(from, range.location)
                to = max(to, NSMaxRange(range) + delta)
            }
            for item in new[head..<new.count - tail] {
                from = min(from, range(item).location)
                to = max(to, NSMaxRange(range(item)))
            }
        }
        compare(old.rows, rows, { $0.moved($1) }, \.range)
        compare(
            old.spans, spans, { Span(range: $0.range.moved($1), inner: $0.inner.moved($1), style: $0.style) }, \.range)
        compare(old.hidden, hidden, { $0.moved($1) }, { $0 })
        compare(old.joins, joins, { $0 + $1 }, { NSRange(location: $0, length: 1) })
        guard from <= to else { return nil }
        let first = rows[row(at: from)].range, last = rows[row(at: max(from, to))].range
        return NSUnionRange(first, last)
    }
}

extension PageMap.Row {
    fileprivate func moved(_ by: Int) -> Self {
        var row = self
        row.range = range.moved(by)
        row.text = text.moved(by)
        if case .box(let done, let at) = marker { row.marker = .box(done: done, at: at + by) }
        return row
    }

    /// The Markdown of a row drawn whole, by itself: its further lines without the quote marks and spaces they have for
    /// being inside a quote or an item.
    public func source(in text: NSString) -> String {
        let start = text.lineRange(for: NSRange(location: self.text.location, length: 0)).location
        let lead = text.substring(with: NSRange(location: start, length: self.text.location - start))
        let lines = text.substring(with: self.text).split(separator: "\n", omittingEmptySubsequences: false)
        let first = lines.first ?? "",
            indent = lead.isEmpty ? first.prefix { $0 == " " || $0 == ">" }.count : lead.count
        return lines.enumerated().map { index, line in
            var line = index == 0 && !lead.isEmpty ? line : line.dropFirst(0), left = indent
            guard index > 0 || lead.isEmpty else { return String(line) }
            while left > 0, let next = line.first, next == " " || next == ">" && quote > 0 {
                line = line.dropFirst()
                left -= 1
            }
            return String(line)
        }.joined(separator: "\n")
    }
}

extension NSRange {
    fileprivate func moved(_ by: Int) -> NSRange { NSRange(location: location + by, length: length) }
}
