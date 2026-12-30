import Foundation

/// ⌫, ⌦ and a selection deleted. Marks go with the last of their words, and stay around those that are left.
extension PageWriter {
    /// ⌫ at `caret`. At a paragraph's start it takes the paragraph's marks off, then joins it to the one above.
    public func backspace(at caret: Int) -> Edit? {
        if let made = inCell(caret, { $0.backspace(at: $1) }) { return made }
        let index = map.row(at: caret), row = map.rows[index]
        switch row.kind {
        case .source, .object: return nil
        case .rule: return remove(index)
        case .code where caret <= row.text.location: return backspaceInCode(index)
        case .code: return nil
        case .text, .heading: break
        }
        guard caret <= row.text.location else {
            guard let from = visible(before: caret, row) else { return stay(caret) }
            let gone = NSRange(location: from, length: caret - from)
            let isPlain = map.hidden(around: caret) == nil && map.hidden(around: from) == nil
            return isPlain ? nil : delete(gone)
        }
        if row.continues {
            return delete(
                NSRange(
                    location: NSMaxRange(map.rows[index - 1].text), length: caret - NSMaxRange(map.rows[index - 1].text)
                ))
        }
        if row.marker != nil, row.depth > 1 { return indent(NSRange(location: caret, length: 0), out: true) }
        let isHeading = if case .heading = row.kind { true } else { false }
        if row.marker != nil || row.quote > 0 || isHeading { return plain(index) }
        guard index > 0 else { return stay(caret) }
        switch map.rows[index - 1].kind {
        case .text, .heading: return join(index - 1, index)
        case .rule: return remove(index - 1, caret: caret)
        case .code, .object, .source:
            guard row.text.length == 0 else { return stay(caret) }
            return moved(remove(index), to: NSMaxRange(map.rows[index - 1].text))
        }
    }

    /// ⌦ at `caret`; at a paragraph's end the next one joins it.
    public func deleteForward(at caret: Int) -> Edit? {
        if let made = inCell(caret, { $0.deleteForward(at: $1) }) { return made }
        let index = map.row(at: caret), row = map.rows[index]
        if row.kind.isCode, caret == NSMaxRange(row.text) {   // never the closing fence
            guard case .code(_, last: false) = row.kind else { return stay(caret) }
            return moved(backspaceInCode(index + 1), to: caret)
        }
        guard row.kind.isWords else { return nil }
        guard caret >= NSMaxRange(row.text) else {
            var from = caret
            while let hidden = map.hidden.first(where: { NSLocationInRange(from, $0) }) { from = NSMaxRange(hidden) }
            guard from < NSMaxRange(row.text) else { return stay(caret) }
            let to = NSMaxRange(text.rangeOfComposedCharacterSequence(at: from))
            let isPlain = map.hidden(around: caret) == nil && map.hidden(around: to) == nil
            return isPlain ? nil : delete(NSRange(location: caret, length: to - caret))
        }
        guard index + 1 < map.rows.count else { return stay(caret) }
        let next = map.rows[index + 1]
        if next.continues { return delete(NSRange(location: caret, length: next.text.location - caret)) }
        if next.kind == .text || next.kind.isHeading { return join(index, index + 1) }
        return row.text.length == 0 ? moved(remove(index), to: caret) : stay(caret)
    }

    private func stay(_ caret: Int) -> Edit { Edit(NSRange(location: caret, length: 0), "", caret: caret) }

    /// Where the character shown before `caret` starts, with the backslash that keeps it from being a mark.
    private func visible(before caret: Int, _ row: PageMap.Row) -> Int? {
        var at = caret
        while at > row.text.location {
            if let hidden = map.hidden.first(where: { $0.location < at && at <= NSMaxRange($0) }) {
                at = hidden.location
                continue
            }
            let from = text.rangeOfComposedCharacterSequence(at: at - 1).location
            if from > 0, text.substring(with: NSRange(location: from - 1, length: 2)) == "\r\n" { return from - 1 }
            let escape = NSRange(location: from - 1, length: 1)
            return from > row.text.location && map.hidden.contains(escape) && text.character(at: from - 1) == 92
                ? from - 1 : from
        }
        return nil
    }

    /// The first line of code: an empty block goes, and nothing joins a block to what's above it.
    private func backspaceInCode(_ index: Int) -> Edit {
        let row = map.rows[index], isEmpty = row.text.length == 0
        guard case .code(first: true, let last) = row.kind else {
            let before = NSMaxRange(map.rows[index - 1].text)
            return Edit(NSRange(location: before, length: row.text.location - before), "", caret: before)
        }
        guard last, isEmpty else { return stay(row.text.location) }
        let start = lineStart(max(0, lineStart(row.text.location) - 1)),
            end = lineEnd(nextLine(NSMaxRange(row.text)))
        return Edit(NSRange(location: start, length: end - start), "", caret: start)
    }

    /// Two paragraphs as one, in the first one's place.
    private func join(_ first: Int, _ second: Int) -> Edit {
        let above = paragraph(first), below = paragraph(second)
        var runs = runs(above), other = self.runs(below)
        let offset = runs.length
        if isOneLine(above) { other.join() }
        runs.append(other)
        return merged(above, below, runs, caret: offset)
    }

    /// A heading is one line, and so is what a comment is about.
    private func isOneLine(_ rows: ClosedRange<Int>) -> Bool {
        map.rows[rows.lowerBound].kind.isHeading || tail(rows).length > 0
    }

    /// The paragraphs from `above` to `below` as one with the words `runs`. What the first one has after its words is
    /// kept, or else the last one's comment.
    private func merged(_ above: ClosedRange<Int>, _ below: ClosedRange<Int>, _ runs: PageRuns, caret: Int) -> Edit {
        var made = edit(NSUnionRange(words(above), NSUnionRange(words(below), tail(below))), runs, caret: caret)
        let closing = text.substring(with: tail(above)), isText = map.rows[below.upperBound].kind == .text
        made.text += closing.isEmpty && isText ? text.substring(with: tail(below)) : closing
        return made
    }

    /// A row gone, with the blank line before it.
    private func remove(_ index: Int, caret: Int? = nil) -> Edit {
        let row = map.rows[index], range = row.range
        let isLast = index == map.rows.count - 1
        // The last one takes the line break before it instead of its own.
        let from = isLast && index > 0 ? blockClose(index - 1) : range.location
        let gone = NSRange(location: from, length: NSMaxRange(range) - from)
        let next = isLast ? NSMaxRange(range) : map.rows[index + 1].text.location
        return Edit(gone, "", caret: (caret ?? next) - gone.length)
    }

    /// A selection deleted: what's left of its first and last paragraphs is one paragraph.
    public func delete(_ range: NSRange) -> Edit? {
        if let made = deleteInCells(range) { return made }
        var first = map.row(at: range.location), last = map.row(at: NSMaxRange(range))
        var from = max(range.location, map.rows[first].text.location), to = NSMaxRange(range)
        // Up to a paragraph's start: that one isn't touched.
        if last > first, !map.rows[last].continues, to <= map.rows[last].text.location {
            last -= 1
            to = NSMaxRange(map.rows[last].text)
        }
        to = max(from, min(to, NSMaxRange(map.rows[last].text)))
        if from > NSMaxRange(map.rows[first].text), first < last {
            first += 1
            from = map.rows[first].text.location
        }
        if first == 0, last == map.rows.count - 1, from <= map.rows[0].text.location,
            to >= NSMaxRange(map.rows[last].text), last > 0
        {
            return Edit(NSRange(location: 0, length: text.length), "", caret: 0)
        }
        let above = paragraph(first), below = paragraph(last)
        guard map.rows[first].kind.isWords, map.rows[last].kind.isWords else { return cut(first, last, from, to) }
        var runs = runs(above)
        let offset = runs.offset(of: from)
        if above == below {
            runs.remove(NSRange(location: offset, length: runs.offset(of: to) - offset))
            // A comment with no words before it would be a block of its own; after a box it's still the item's.
            if runs.length == 0, map.rows[first].kind == .text, map.rows[above.lowerBound].marker?.isBox != true {
                return edit(NSUnionRange(words(above), tail(above)), runs, caret: offset)
            }
            return edit(words(above), runs, caret: offset)
        }
        var other = self.runs(below)
        runs.remove(NSRange(location: offset, length: runs.length - offset))
        other.remove(NSRange(location: 0, length: other.offset(of: to)))
        if isOneLine(above) { other.join() }
        runs.append(other)
        return merged(above, below, runs, caret: offset)
    }

    /// A selection that starts or ends in code, or on what's drawn whole: the block keeps what's left of it, and what's
    /// only touched goes.
    private func cut(_ first: Int, _ last: Int, _ from: Int, _ to: Int) -> Edit? {
        let top = map.rows[first], bottom = map.rows[last]
        if first == last {
            // A part of what's drawn is selected only while it's open as its Markdown: that part goes, as in any text.
            let isWhole = from <= top.text.location && to >= NSMaxRange(top.text)
            guard top.kind == .rule || top.kind.isObject && isWhole else { return nil }
            return remove(first)
        }
        let block = blockEnd(first), sameBlock = top.kind.isCode && last <= block
        if sameBlock { return nil }
        var start = from, above = "", below = "", end = to
        switch top.kind {
        case .text, .heading:
            var runs = runs(paragraph(first))
            let offset = runs.offset(of: from)
            runs.remove(NSRange(location: offset, length: runs.length - offset))
            start = words(paragraph(first)).location
            above = runs.written().text
        case .code(let isFirst, _) where !(isFirst && from <= top.text.location):
            above = string(NSMaxRange(map.rows[block].text), blockClose(block))   // its closing fence
        default: start = blockStart(first)
        }
        let caret = start + (top.kind.isWords ? above.utf16.count : 0)
        switch bottom.kind {
        case .text, .heading:
            var runs = runs(paragraph(last))
            runs.remove(NSRange(location: 0, length: runs.offset(of: to)))
            end = NSMaxRange(words(paragraph(last)))
            let left = runs.written().text, row = map.rows[paragraph(last).lowerBound].text.location
            below = left.isEmpty ? "" : string(lineStart(row), row) + left
        case .code(_, let isLast) where !(isLast && to >= NSMaxRange(bottom.text)):
            var row = last
            while case .code(false, _) = map.rows[row].kind { row -= 1 }
            below = string(blockStart(row), map.rows[row].text.location)   // its opening fence
        default: end = blockClose(blockEnd(last))
        }
        let isApart = start < from || !above.isEmpty || top.kind.isWords
        let made = above + (isApart && !below.isEmpty ? "\n\n" : "") + below
        return Edit(NSRange(location: start, length: end - start), made, caret: caret)
    }

    /// Where a row's own lines start (a block of code's fence, not the blank line before it), its block's last row, and
    /// where that one's lines end.
    private func blockStart(_ index: Int) -> Int {
        var row = index
        while case .code(false, _) = map.rows[row].kind, row > 0 { row -= 1 }
        var at = map.rows[row].range.location
        while at < map.rows[row].text.location, lineEnd(at) == at { at = nextLine(at) }
        return at
    }
    private func blockEnd(_ index: Int) -> Int {
        var row = index
        while case .code(_, false) = map.rows[row].kind, row + 1 < map.rows.count { row += 1 }
        return row
    }
    func blockClose(_ index: Int) -> Int {
        let row = map.rows[index], end = NSMaxRange(row.text)
        guard case .code = row.kind, end < NSMaxRange(row.range) else { return lineEnd(end) }
        let close = lineEnd(nextLine(end))
        return string(end, close).contains(/(?:\r\n|\n)[\s>]*(?:`{3}|~{3}|---)/) ? close : lineEnd(end)
    }
}

extension PageMap.Marker {
    var isBox: Bool { if case .box = self { true } else { false } }
}

extension PageMap.Kind {
    var isHeading: Bool { if case .heading = self { true } else { false } }
    var isCode: Bool { if case .code = self { true } else { false } }
    var isObject: Bool { if case .object = self { true } else { false } }
    /// A paragraph or a heading: words in styles.
    public var isWords: Bool { self == .text || isHeading }
}
