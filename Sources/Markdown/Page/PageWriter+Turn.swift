import CoreBasics
import Foundation

/// What the handle's menu does with a block, and "Text ▾" with the paragraphs selected.
extension PageWriter {
    /// What a paragraph can be turned into.
    public enum Shape: Equatable, Hashable, Sendable {
        case text, heading(Int), bullet, number, box, quote, code
    }

    /// The shape the paragraph at `index` has; nil for what's drawn whole. Its first line says it: a further line of an
    /// item has no mark.
    public func shape(_ index: Int) -> Shape? {
        let row = map.rows[paragraph(index).lowerBound]
        switch (row.kind, row.marker) {
        case (.heading(let level), _): return .heading(level)
        case (.code, _): return .code
        case (.text, .bullet): return .bullet
        case (.text, .number): return .number
        case (.text, .box): return .box
        case (.text, nil): return row.quote > 0 ? .quote : .text
        default: return nil
        }
    }

    /// The words of a block that are turned with it: an item's own, not those of the items inside it.
    public func turned(_ block: ClosedRange<Int>) -> NSRange {
        words(map.rows[block.lowerBound].marker != nil ? paragraph(block.lowerBound) : block)
    }

    /// The paragraphs a selection touches, turned into `shape`; nil when there's nothing to turn.
    public func turn(_ selection: NSRange, into shape: Shape) -> Edit? {
        var first = map.row(at: selection.location), last = map.row(at: NSMaxRange(selection))
        if last > first, NSMaxRange(selection) <= map.rows[last].text.location { last -= 1 }
        // A block goes by its first line, wherever in it the selection starts or ends.
        func start(_ row: Int) -> Int { (map.rows[row].kind.isCode ? code(row) : paragraph(row)).lowerBound }
        (first, last) = (start(min(first, last)), start(last))
        var writer = self, selection = selection, isTurned = false
        // From the last to the first: the rows before one keep their places.
        for index in (first...last).reversed() {
            let row = map.rows[index]
            if case .code(first: false, _) = row.kind { continue }
            guard !row.continues, self.shape(index) != nil, writer.shape(index) != shape else { continue }
            guard let made = writer.turned(index, into: shape, selection) else { continue }
            writer = made.writer
            selection = made.selection
            isTurned = true
            if row.marker == nil, Self.mark(shape) != nil, index < last {
                (writer, selection) = writer.joined(index, selection)
            }
        }
        guard isTurned else { return nil }
        let change = Self.change(from: text, to: writer.text)
        return renumbered(change.range, change.made, selection: selection, counts: shape == .number)
    }

    /// The part of a text that's different in another one, and what's there instead.
    static func change(from old: NSString, to new: NSString) -> (range: NSRange, made: String) {
        let most = min(old.length, new.length)
        var above = 0, below = 0
        while above < most, old.character(at: above) == new.character(at: above) { above += 1 }
        while below < most - above,
            old.character(at: old.length - below - 1) == new.character(at: new.length - below - 1)
        {
            below += 1
        }
        // Not between the halves of an emoji, nor of a line's end ("\r\n").
        if above > 0, UTF16.isLeadSurrogate(old.character(at: above - 1)) { above -= 1 }
        if below > 0, UTF16.isTrailSurrogate(old.character(at: old.length - below)) { below -= 1 }
        if below > 0, below < old.length - above, old.character(at: old.length - below) == 10,
            old.character(at: old.length - below - 1) == 13
        {
            below -= 1
        }
        return (
            NSRange(location: above, length: old.length - above - below),
            new.substring(with: NSRange(location: above, length: new.length - above - below))
        )
    }

    /// A paragraph's words in another shape: `lines` is what becomes of them, or of any part from their start.
    private struct Turned {
        var edit: Edit, words: NSRange, lines: (String) -> String
    }

    /// One paragraph turned: first into plain text, then into its shape.
    private func turned(_ index: Int, into shape: Shape, _ selection: NSRange) -> (
        writer: PageWriter, selection: NSRange
    )? {
        let row = map.rows[index]
        // An item turned into another kind stays where it is, with what's inside it.
        if row.marker != nil, row.kind == .text, let mark = Self.mark(shape) {
            return applying(marked(index, mark), selection)
        }
        let rows = paragraph(index)
        var writer = self, selection = selection, words = words(rows), plain: Turned?
        if row.kind.isCode {
            plain = uncoded(index)
        } else if row.marker != nil || row.quote > 0 || row.kind.isHeading {
            let isQuote = row.marker == nil && !row.kind.isHeading
            plain = Turned(edit: self.plain(rows.lowerBound), words: words) {
                isQuote ? $0.replacing(/(?:\r\n|\n)[ >]+/, with: "\n") : $0
            }
        }
        if let plain {
            (writer, selection) = applying(plain, selection)
            // Not by its row: code without words has none now, and a `#` in it is a heading's.
            words = NSRange(
                location: plain.edit.selection.location,
                length: plain.lines(string(plain.words.location, NSMaxRange(plain.words))).utf16.count)
        }
        guard shape != .text else { return (writer, selection) }
        return writer.applying(writer.shaped(words, shape), selection)
    }

    /// Paragraphs that became items stand as one list, without the blank lines there were between them.
    private func joined(_ index: Int, _ selection: NSRange) -> (PageWriter, NSRange) {
        let own = paragraph(index), next = own.upperBound + 1
        guard next < map.rows.count, map.rows[next].marker != nil, map.rows[next].depth == map.rows[index].depth else {
            return (self, selection)
        }
        let from = NSMaxRange(lines(own)), to = lines(next...next).location
        func place(_ at: Int) -> Int { at >= to ? at - (to - from - 1) : min(at, from) }
        let start = place(selection.location)
        return (
            after(NSRange(location: from, length: to - from), "\n"),
            NSRange(location: start, length: place(NSMaxRange(selection)) - start)
        )
    }

    private static func mark(_ shape: Shape) -> String? {
        switch shape {
        case .bullet: "- "
        case .number: "1. "
        case .box: "- [ ] "
        default: nil
        }
    }

    /// The item at `index` with another mark; the lines inside it move with its words.
    private func marked(_ index: Int, _ mark: String) -> Turned {
        let lead = lead(index), at = lineStart(map.rows[index].text.location)
        let indent = String(lead.prefix { $0 == " " || $0 == ">" || $0 == "\t" })
        func width(_ lead: String) -> Int { lead.replacing(/\[[ xX]\][ \t]+$/, with: "").utf16.count }
        let mark = mark == "1. " ? "\(number(index, in: map.rows[index].depth)). " : mark
        let by = width(indent + mark) - width(lead), start = at + lead.utf16.count
        let words = NSRange(location: start, length: NSMaxRange(lines(block(index))) - start)
        func moved(_ words: String) -> String {
            guard by != 0, let first = words.firstIndex(where: \.endsLine) else { return words }
            return words[..<first] + "\n" + shifted(String(words[words.index(after: first)...]), by: by)
        }
        let made = indent + mark + moved(string(start, NSMaxRange(words)))
        let edit = Edit(
            NSRange(location: at, length: NSMaxRange(words) - at), made, caret: at + (indent + mark).utf16.count)
        return Turned(edit: edit, words: words, lines: moved)
    }

    /// A paragraph's words as `shape`, in the item or the quote they are in.
    private func shaped(_ words: NSRange, _ shape: Shape) -> Turned {
        let start = lineStart(words.location), inside = string(words.location, NSMaxRange(words))
        let lead = Self.indent(string(start, words.location))
        let above = isPreceded(start) ? "\n" + lead : ""
        let below = isFollowed(NSMaxRange(words)) ? "\n" + Self.blank(lead) : ""
        var mark = Self.mark(shape) ?? "", close = "", next = ""
        switch shape {
        case .heading(let level): mark = String(repeating: "#", count: level) + " "
        case .quote: (mark, next) = ("> ", "> ")
        case .code: (mark, close) = ("```\n" + lead, "\n" + lead + "```")
        case .number: next = "   "
        case .bullet, .box: next = "  "
        case .text: break
        }
        let isHeading = if case .heading = shape { true } else { false }
        let lines = { (words: String) in
            isHeading
                ? words.replacing(/[ \t]*\\?(?:\r\n|\n)[ \t]*/, with: " ")
                : words.replacing(/(?:\r\n|\n)/, with: "\n").replacing("\n" + lead, with: "\n")
                    .replacing("\n", with: "\n" + lead + next)
        }
        let edit = Edit(
            words, above + mark + lines(inside) + close + below, caret: words.location + (above + mark).utf16.count)
        return Turned(edit: edit, words: words, lines: lines)
    }

    /// A block of code as a paragraph of its own, a line of it to a line. It leaves a quote, and stays in an item.
    private func uncoded(_ index: Int) -> Turned {
        let block = code(index), whole = lines(block), row = map.rows[block.lowerBound]
        let isInside = row.depth > 0 && row.marker == nil && row.quote == 0
        let kept = isInside ? Self.indent(lead(self.block(index).lowerBound)) : ""
        let first = map.rows[block.lowerBound].text, indent = Self.indent(lead(block.lowerBound))
        let words = NSUnionRange(first, map.rows[block.upperBound].text)
        func joined(_ code: String) -> String {
            let lines = code.split(omittingEmptySubsequences: false, whereSeparator: \.endsLine)
                .map { $0.hasPrefix(indent) ? $0.dropFirst(indent.count) : $0 }
                .filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: "\\\n" + kept)
            return String(lines.drop(while: \.isWhitespace))   // four spaces would make it code again
        }
        let above = isPreceded(whole.location) ? "\n" : "", below = isFollowed(NSMaxRange(whole)) ? "\n" : ""
        return Turned(
            edit: Edit(
                whole, above + kept + joined(string(words.location, NSMaxRange(words))) + below,
                caret: whole.location + (above + kept).utf16.count),
            words: words, lines: joined)
    }

    /// The text after a paragraph was turned, and where a selection is in it: at the same words.
    private func applying(_ turned: Turned, _ selection: NSRange) -> (PageWriter, NSRange) {
        let edit = turned.edit
        func place(_ at: Int) -> Int {
            guard at >= edit.range.location else { return at }
            guard at <= NSMaxRange(edit.range) else { return at + edit.text.utf16.count - edit.range.length }
            let before = string(turned.words.location, min(at, NSMaxRange(turned.words)))
            return edit.selection.location + turned.lines(before).utf16.count
        }
        let from = place(selection.location), to = place(NSMaxRange(selection))
        return (after(edit.range, edit.text), NSRange(location: from, length: max(0, to - from)))
    }

    /// The text with `words` in place of `range`, read around them: many paragraphs may turn one after the other.
    private func after(_ range: NSRange, _ words: String) -> PageWriter {
        let whole = text.replacingCharacters(in: range, with: words), length = words.utf16.count
        var map = map
        (map.isTied, map.isCounted) = (false, false)   // where links go and the numbers don't matter until the end
        return PageWriter(
            whole,
            map.read(
                whole as NSString, edited: NSRange(location: range.location, length: length), length - range.length))
    }

    // MARK: Duplicate and delete

    /// The block again, under it, with the caret in the copy.
    public func duplicate(_ block: ClosedRange<Int>) -> Edit {
        let lines = lines(block), words = uncommented(lines.location, NSMaxRange(lines)),
            row = map.rows[block.lowerBound]
        let isTight =
            row.marker != nil && row.quote == 0
            && !(block.upperBound + 1 < map.rows.count
                && map.rows[block.upperBound + 1].marker != nil && map.rows[block.upperBound + 1].isApart)
        let made = (isTight ? "\n" : "\n\n") + words, at = NSMaxRange(lines)
        let caret = at + made.utf16.count - words.utf16.count + row.text.location - lines.location
        return renumbered(NSRange(location: at, length: 0), made, selection: NSRange(location: caret, length: 0))
    }

    /// The block gone, with the caret where the next one is now.
    public func remove(_ block: ClosedRange<Int>) -> Edit {
        let rows = map.rows, lines = lines(block)
        guard block.lowerBound > 0 else {
            guard block.upperBound + 1 < rows.count else {
                return Edit(NSRange(location: 0, length: text.length), "", caret: 0)
            }
            let next = block.upperBound + 1, from = self.lines(next...next).location
            let caret = NSRange(location: rows[next].text.location - from, length: 0)
            return renumbered(NSRange(location: 0, length: from), "", selection: caret)
        }
        let over = NSMaxRange(self.lines(block.lowerBound - 1...block.lowerBound - 1))
        guard block.upperBound + 1 < rows.count else {
            // The file's last line break stays.
            let end = string(NSMaxRange(lines), text.length).isEmpty ? "" : "\n"
            return Edit(
                NSRange(location: over, length: text.length - over), end,
                caret: NSMaxRange(rows[block.lowerBound - 1].text))
        }
        let next = block.upperBound + 1, under = self.lines(next...next).location
        let above = string(over, lines.location), below = string(NSMaxRange(lines), under)
        let isTight = rows[next].marker != nil && rows[block.lowerBound - 1].depth > 0
        let gap = isTight ? (above.count < below.count ? above : below) : (above.count > below.count ? above : below)
        return renumbered(
            NSRange(location: over, length: under - over), gap,
            selection: NSRange(location: over + gap.utf16.count + rows[next].text.location - under, length: 0))
    }
}
