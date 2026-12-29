import Foundation

/// Reading a text again after an edit: a key on a long page reads the blocks around it, not the page.
extension PageMap {
    /// The map of `text`, which is this one's text after an edit: `edited` is what's new in it, `delta` characters
    /// longer than what was there. It's the map that reading all of the text gives (`init(_:)`, `init(written:)`).
    /// Limit: a page with links defined apart (`[name]: address`) is read whole at each key.
    public func read(_ text: NSString, edited: NSRange, _ delta: Int, written: Bool = false) -> PageMap {
        patched(text, edited, delta, written: written)
            ?? (written ? PageMap(written: text as String) : PageMap(text as String))
    }

    /// Reads from the last block that starts over the edit to the second one that starts under it. When the first of
    /// those two still reads as it did, so does all that follows it. Nil when that can't be told.
    func patched(_ text: NSString, _ edited: NSRange, _ delta: Int, written: Bool) -> PageMap? {
        guard !isTied, let last = rows.last, NSMaxRange(last.range) + delta == text.length else { return nil }
        let past = NSMaxRange(edited), below = rows.firstIndex(past: { $0.range.location + delta >= past })
        let over = (0...row(at: edited.location)).reversed().lazy.compactMap { index in
            start(index, in: text).flatMap { NSMaxRange($0) < edited.location ? (row: index, at: $0.location) : nil }
        }.first
        let under = Array(
            (below..<rows.count).lazy.compactMap { index in
                start(index, in: text, delta).flatMap { $0.location > past ? (row: index, at: $0.location) : nil }
            }.prefix(2))
        let from = over?.at ?? 0, to = under.count == 2 ? rows[under[1].row].range.location + delta : text.length
        // A `---` typed anywhere can end the block a file starts with, unless its own is over the edit.
        if text.hasPrefix("---") {
            guard from > 0, case .code = rows[0].kind else { return nil }
        }
        let part = text.substring(with: NSRange(location: from, length: to - from))
        let read = written ? PageMap(written: part) : PageMap(part)
        guard !read.isTied else { return nil }
        return joined(read, from, over?.row, under.first, delta)
    }

    /// This map with `read`, that of the text's part at `from`, in place of its rows from `over` to `under`.
    private func joined(
        _ read: PageMap, _ from: Int, _ over: Int?, _ under: (row: Int, at: Int)?, _ delta: Int
    ) -> PageMap? {
        let until = under?.at ?? .max, after = under.map { $0.at - delta } ?? .max   // where this map goes on
        var map = PageMap()
        map.rows = rows[..<(over ?? 0)] + read.rows.map { $0.moved(from) }.prefix { $0.text.location < until }
        if let over {   // the blank lines over it are its own
            guard over < map.rows.count else { return nil }
            map.rows[over].range = map.rows[over].range.from(rows[over].range.location)
            map.rows[over].isApart = rows[over].isApart
        }
        if let under {
            guard let now = read.rows.first(where: { $0.text.location + from >= until })?.moved(from) else {
                return nil
            }
            var was = rows[under.row].moved(delta)
            let whole = was.range.from(now.range.location)
            (was.range, was.isApart) = (now.range, now.isApart)
            if !isCounted, case .number = was.marker, case .number = now.marker { was.marker = now.marker }
            guard was == now else { return nil }
            was.range = whole
            map.rows.append(was)
            map.rows += rows[(under.row + 1)...].map { $0.moved(delta) }
        }
        map.spans =
            spans[..<spans.firstIndex(past: { $0.range.location >= from })]
            + read.spans.map { $0.moved(from) }.prefix { $0.range.location < until }
            + spans[spans.firstIndex(past: { $0.range.location >= after })...].map { $0.moved(delta) }
        map.joins =
            joins.prefix { $0 < from } + read.joins.map { $0 + from }.prefix { $0 < until }
            + joins[joins.firstIndex(past: { $0 >= after })...].map { $0 + delta }
        map.hidden = NSRange.joined(
            hidden.cut(0, from) + read.hidden.map { $0.moved(from) }.cut(from, until)
                + hidden.cut(after, .max).map { $0.moved(delta) })
        return map
    }

    /// The first line of a row that starts a block of the text's own, or an item of a list with bullets: how the lines
    /// from there on are read doesn't depend on those over it. Nil for any other row. In `text` it's `delta` further
    /// down than in this map.
    private func start(_ index: Int, in text: NSString, _ delta: Int = 0) -> NSRange? {
        let row = rows[index]
        guard row.quote == 0, !row.continues, row.text.length > 0 else { return nil }
        switch row.marker {
        case .number where isCounted: return nil
        case .bullet, .box, .number: guard row.depth == 1 else { return nil }
        case nil: guard row.depth == 0 else { return nil }
        }
        switch row.kind {
        case .source, .rule, .code(first: false, _): return nil
        default: break
        }
        let top = row.range.location + delta, end = min(NSMaxRange(row.range) + delta, text.length)
        var at = top
        while at < end {
            let next = text.range(of: "\n", options: .literal, range: NSRange(location: at, length: end - at)).location
            let line = NSRange(location: at, length: (next == NSNotFound ? end : next) - at)
            guard
                let first = (at..<NSMaxRange(line)).first(where: { ![9, 13, 32, 62].contains(text.character(at: $0)) })
            else {
                at = NSMaxRange(line) + 1
                continue
            }
            // A byte order mark is skipped where the reading starts, and nowhere else.
            if text.character(at: at) == 0xFEFF { return nil }
            // `1.` alone is words, but counts the items after it. A table can end a paragraph on the lines over it.
            if row.marker == nil, (48...57).contains(text.character(at: first)) { return nil }
            if case .object = row.kind, index > 0, at == top { return nil }
            return line
        }
        return nil
    }
}

extension NSRange {
    /// This range with another start.
    fileprivate func from(_ start: Int) -> NSRange { NSRange(location: start, length: NSMaxRange(self) - start) }
}

extension [NSRange] {
    /// The parts of these ranges between two places.
    fileprivate func cut(_ from: Int, _ to: Int) -> [NSRange] {
        compactMap { range in
            let start = Swift.max(range.location, from), end = Swift.min(NSMaxRange(range), to)
            return start < end ? NSRange(location: start, length: end - start) : nil
        }
    }
}
