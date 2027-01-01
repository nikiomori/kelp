import CoreBasics
import Foundation

/// Bold, links and the like put on a selection, boxes ticked, and where the caret can stand.
extension PageWriter {
    /// Puts `style` on the selection's words, or takes it off when all of them have it. With no selection, what's typed
    /// next has it or not (`typing` is what it would have now).
    public func toggle(_ style: PageMap.Style, _ selection: NSRange, typing: [PageMap.Style]? = nil) -> Edit? {
        let index = map.row(at: selection.location)
        guard selection.length > 0 else {
            guard map.rows[index].kind.isWords || cell(at: selection.location) != nil else { return nil }
            let now = typing ?? styles(at: selection.location)
            let next = now.contains(style) ? now.filter { $0 != style } : now + [style]
            return Edit(NSRange(location: selection.location, length: 0), "", caret: selection.location, typing: next)
        }
        let parts = parts(selection)
        let isOn = !parts.allSatisfy { part in
            var runs = part.runs
            let first = runs.cut(at: part.range.location), last = max(first, runs.cut(at: NSMaxRange(part.range)))
            return runs.runs[first..<last].allSatisfy { run in
                run.words.allSatisfy(\.isWhitespace) || runs.has(style, in: run)
            }
        }
        return set(style, isOn, parts)
    }

    /// Makes the selection a link to `address`; with nil, words again.
    public func link(_ selection: NSRange, to address: String?) -> Edit? {
        let address = cells(in: selection).isEmpty ? address : address?.replacing("|", with: "%7C")
        return set(.link(address ?? ""), address != nil, parts(selection))
    }

    /// The link `location` is in, or at the edge of.
    public func link(at location: Int) -> PageMap.Span? {
        map.spans.last { span in
            guard case .link = span.style else { return false }
            return span.range.location <= location && location <= NSMaxRange(span.range)
        }
    }

    /// The styles of what's typed at `location`.
    public func styles(at location: Int) -> [PageMap.Style] {
        let index = map.row(at: location), cell = cell(at: location)
        guard map.rows[index].kind.isWords || cell != nil else { return [] }
        let runs = cell.map { PageRuns(text, map, $0.words) } ?? runs(paragraph(index))
        return runs.styles(at: location).map { runs.marks[$0].style }
    }

    /// The box at `location` (its `[`) ticked, or not.
    public func tick(at location: Int, _ isDone: Bool, caret: Int) -> Edit {
        Edit(NSRange(location: location + 1, length: 1), isDone ? "x" : " ", caret: caret)
    }

    private struct Part {
        /// The paragraph's words in the text, and the part of them that's selected (counted in the words).
        var words: NSRange, runs: PageRuns, range: NSRange
    }

    /// The selection, paragraph by paragraph, without the spaces at its ends.
    private func parts(_ selection: NSRange) -> [Part] {
        var parts: [Part] = [], index = map.row(at: selection.location), wholes = cells(in: selection).map(\.words)
        let isInTable = !wholes.isEmpty
        while !isInTable, index < map.rows.count, map.rows[index].range.location < NSMaxRange(selection) {
            let rows = paragraph(index)
            index = rows.upperBound + 1
            if map.rows[rows.lowerBound].kind.isWords { wholes.append(words(rows)) }
        }
        for whole in wholes {
            let runs = PageRuns(text, map, whole), all = runs.runs.map(\.words).joined() as NSString
            var from = runs.offset(of: max(selection.location, whole.location))
            var to = runs.offset(of: min(NSMaxRange(selection), NSMaxRange(whole)))
            while from < to, [9, 10, 13, 32].contains(all.character(at: from)) { from += 1 }
            while to > from, [9, 10, 13, 32].contains(all.character(at: to - 1)) { to -= 1 }
            if to > from {
                parts.append(Part(words: whole, runs: runs, range: NSRange(location: from, length: to - from)))
            }
        }
        return parts
    }

    private func set(_ style: PageMap.Style, _ isOn: Bool, _ parts: [Part]) -> Edit? {
        guard let first = parts.first, let last = parts.last else { return nil }
        var made = "", at = first.words.location, from = 0, to = 0
        for (index, part) in parts.enumerated() {
            var runs = part.runs
            runs.set(style, isOn, in: part.range)
            made += string(at, part.words.location)
            // A code style can add or drop backslashes, so the end is counted from the end.
            let left = part.runs.length - NSMaxRange(part.range), end = runs.length - left
            if index == 0 { from = made.utf16.count + runs.written(caret: part.range.location).caret }
            let written = runs.written(caret: end)
            to = made.utf16.count + written.caret
            made += written.text
            at = NSMaxRange(part.words)
        }
        let start = first.words.location
        var edit = Edit(NSRange(location: start, length: NSMaxRange(last.words) - start), made, caret: start + from)
        edit.selection.length = max(0, to - from)
        return edit
    }

    // MARK: The caret

    /// Where a caret put at `location` stands: never among hidden marks. At a mark it stands before it, right after the
    /// character shown there, so what's typed goes on like that character. `from` is where it was, to go past a mark.
    public func settled(_ location: Int, from: Int? = nil) -> Int {
        if let place = settledInTable(location, from: from) { return place }
        let index = map.row(at: location), row = map.rows[index]
        guard row.kind.isWords || row.kind.isCode || row.kind == .rule else { return location }
        if location < row.text.location {
            // In the marks before a paragraph: back to the one above when that's the way it goes, else to its words.
            guard let from, from > location, from <= NSMaxRange(row.range), from >= row.text.location, index > 0 else {
                return row.text.location
            }
            return end(of: index - 1)
        }
        let end = NSMaxRange(row.text)
        if row.kind == .rule {
            let isLeaving = from == row.text.location && location > row.text.location && index + 1 < map.rows.count
            return isLeaving ? map.rows[index + 1].text.location : row.text.location
        }
        if location > end {
            guard let from, from == end, index + 1 < map.rows.count else { return end }
            return map.rows[index + 1].text.location
        }
        guard let mark = map.hidden(around: location), mark.location < location, mark.location >= row.text.location
        else {
            return location
        }
        guard from == mark.location else { return mark.location }
        let next = NSMaxRange(mark)
        // Code's end is a place of its own: → leaves the code, for what's typed next to be words.
        if map.spans.contains(where: { $0.style == .code && NSMaxRange($0.inner) == mark.location }) { return next }
        guard next < end else { return index + 1 < map.rows.count ? map.rows[index + 1].text.location : mark.location }
        return NSMaxRange(text.rangeOfComposedCharacterSequence(at: next))
    }

    func end(of index: Int) -> Int {
        let row = map.rows[index], end = NSMaxRange(row.text)
        if row.kind == .rule { return row.text.location }
        guard row.kind.isWords, let mark = map.hidden(around: end), mark.location < end else { return end }
        return max(mark.location, row.text.location)
    }

    // MARK: Copying

    /// The Markdown of a selection, every style it cuts through closed.
    public func markdown(_ range: NSRange) -> String {
        if let words = markdownInCell(range) { return words }
        let first = map.row(at: range.location), last = map.row(at: NSMaxRange(range))
        guard map.rows[first].kind.isWords, map.rows[last].kind.isWords else {
            return text.substring(with: range)
        }
        let above = paragraph(first), below = paragraph(last)
        var runs = runs(above)
        let from = runs.offset(of: range.location)
        if above == below {
            let to = runs.offset(of: NSMaxRange(range))
            runs.remove(NSRange(location: to, length: runs.length - to))
            runs.remove(NSRange(location: 0, length: from))
            return runs.written().text
        }
        var end = self.runs(below)
        let to = end.offset(of: NSMaxRange(range))
        end.remove(NSRange(location: to, length: end.length - to))
        runs.remove(NSRange(location: 0, length: from))
        let start = words(above).location
        return (from == 0 ? string(lineStart(start), start) : "") + runs.written().text
            + uncommented(NSMaxRange(words(above)), words(below).location) + end.written().text
    }

    /// A part of the text without the comments its paragraphs end with: each is about the one line it's on, so a copy
    /// doesn't take it.
    func uncommented(_ from: Int, _ to: Int) -> String {
        var out = "", at = from
        for index in map.row(at: from)...map.row(at: to) where map.rows[index].kind == .text {
            let comment = tail(index...index)
            guard comment.length > 0, comment.location >= at, NSMaxRange(comment) <= to else { continue }
            out += string(at, comment.location)
            at = NSMaxRange(comment)
        }
        return out + string(at, to)
    }
}
