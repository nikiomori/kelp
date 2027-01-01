import CoreBasics
import Foundation

/// Return, ⇧Return and Tab.
extension PageWriter {
    /// Return: the paragraph's rest goes to a new one, a list goes on, and an empty item or quote ends.
    public func newline(at caret: Int) -> Edit? {
        if let made = under(caret) { return made }
        let index = map.row(at: caret), row = map.rows[index]
        switch row.kind {
        case .object, .source: return nil
        case .code: return codeLine(at: caret, index)
        case .rule:
            let end = lineEnd(caret)
            return Edit(NSRange(location: end, length: 0), "\n\n" + (isFollowed(end) ? "\n" : ""), caret: end + 2)
        case .text, .heading: break
        }
        if row.text.length == 0, row.marker != nil || row.quote > 0, !row.continues { return leave(index) }
        let rows = paragraph(index), whole = words(rows), start = lineStart(map.rows[rows.lowerBound].text.location)
        let lead = lead(rows.lowerBound), next = map.rows[rows.lowerBound].marker == nil ? nil : Self.next(lead)
        if caret <= whole.location, whole.length > 0 {   // a new one above, the caret staying with its words
            let above =
                next == nil
                ? (isPreceded(start) ? Self.blank(lead) + "\n" : "") + lead + "\n" + Self.blank(lead) + "\n"
                : lead.replacing(/\[[xX]\]/, with: "[ ]") + "\n"
            return Edit(NSRange(location: start, length: 0), above, caret: whole.location + above.utf16.count)
        }
        let runs = runs(rows), (left, right) = runs.split(at: runs.offset(of: caret))
        // What the paragraph has after its words stays with the first of them.
        let tail = tail(rows), closing = text.substring(with: tail), isFirst = left.length > 0
        let after = right.written().text + (isFirst ? "" : closing)
        let indent = map.rows[rows.lowerBound].marker == nil ? lead : Self.indent(lead)
        let middle = next.map { "\n" + $0 } ?? "\n" + Self.blank(indent) + "\n" + indent
        let before = left.written().text + (isFirst ? closing : "") + middle
        let end = after.isEmpty && next == nil && isFollowed(NSMaxRange(tail)) ? "\n" + Self.blank(indent) : ""
        return Edit(NSUnionRange(whole, tail), before + after + end, caret: whole.location + before.utf16.count)
    }

    /// The space between two words, also when it's the end of a line.
    private static var gap: Regex<Substring> { /[ \t]*(?:(?:\r\n|\n)[ \t>]*)?/ }

    /// ⇧Return: a line break inside the paragraph. One with a comment stays the one line the comment is about.
    public func lineBreak(at caret: Int) -> Edit? {
        let index = map.row(at: caret), row = map.rows[index]
        guard row.kind == .text, row.text.length > 0, caret > row.text.location, tail(paragraph(index)).length == 0
        else { return newline(at: caret) }
        let rows = paragraph(index), made = "\\\n" + Self.indent(lead(rows.lowerBound))
        let isInCode = styles(at: caret).contains(.code)   // there a `\` would be only a character
        guard isInCode || map.hidden(around: caret) != nil else {
            let after = string(caret, NSMaxRange(words(rows))).prefixMatch(of: Self.gap)?.output.utf16.count ?? 0
            // A list right under the paragraph is kept apart from its new line.
            let isLast = caret + after == NSMaxRange(words(rows)) && lead(rows.lowerBound).isEmpty && isFollowed(caret)
            return Edit(
                NSRange(location: caret, length: after), made + (isLast ? "\n" : ""), caret: caret + made.utf16.count)
        }
        // At the end of bold words their marks close before the break, and the next line goes on in bold.
        var runs = runs(rows)
        let offset = runs.offset(of: caret), styles = runs.styles(at: caret), at = runs.cut(at: offset)
        let after = runs.runs[at...].map(\.words).joined().prefixMatch(of: Self.gap)?.output.utf16.count ?? 0
        runs.remove(NSRange(location: offset, length: after))
        let both = styles.intersection(at < runs.runs.count ? runs.runs[at].styles : [])
        runs.insert(made, at: offset, both.filter { runs.marks[$0].style != .code })
        var edit = edit(words(rows), runs, caret: offset + made.utf16.count)
        let going = styles.map { runs.marks[$0].style }.filter { !$0.isWhole }
        edit.typing = going.isEmpty ? nil : going
        return edit
    }

    /// A new line of code, in as far as the one before. Return on an empty last line leaves the block.
    private func codeLine(at caret: Int, _ index: Int) -> Edit? {
        let row = map.rows[index]
        let lead = string(lineStart(row.text.location), row.text.location)
        if row.text.length == 0, case .code(first: false, last: true) = row.kind {
            let end = NSMaxRange(row.text), close = lineEnd(nextLine(end))
            let fence = string(end, close)
            if fence.contains(/(?:\r\n|\n)[\s>]*(?:`{3}|~{3}|---)/) {
                let from = NSMaxRange(map.rows[index - 1].text), out = fence + "\n\n"
                return Edit(
                    NSRange(location: from, length: close - from), out + (isFollowed(close) ? "\n" : ""),
                    caret: from + out.utf16.count)
            }
        }
        let own = string(row.text.location, caret).prefix { $0 == " " || $0 == "\t" }
        let made = "\n" + lead + own
        return Edit(NSRange(location: caret, length: 0), made, caret: caret + made.utf16.count)
    }

    /// An empty item or quote ends: one list out, or a plain paragraph.
    func leave(_ index: Int) -> Edit? {
        let row = map.rows[index]
        if row.marker != nil, row.depth > 1 { return indent(row.text, out: true) }
        return plain(index)
    }

    /// The paragraph without its marks: no list, heading or quote.
    func plain(_ index: Int) -> Edit {
        let rows = paragraph(index), row = map.rows[rows.lowerBound], start = lineStart(row.text.location)
        let lead = row.marker == nil ? "" : String(lead(rows.lowerBound).prefix { $0 == ">" || $0 == " " })
        let isHeading = if case .heading = row.kind { true } else { false }
        let kept = isHeading ? self.lead(rows.lowerBound) : lead
        let tail = tail(rows), whole = words(rows)
        let above = !isHeading && isPreceded(start) ? Self.blank(kept) + "\n" : ""
        var inside = string(whole.location, NSMaxRange(whole))
        // The paragraph's own lines come out of the quote with it.
        if row.marker == nil, !isHeading { inside = inside.replacing(/(?:\r\n|\n)[ >]+/, with: "\n") }
        // A comment stays with the words it's about.
        if !isHeading, whole.length > 0 { inside += text.substring(with: tail) }
        let below = isFollowed(NSMaxRange(tail)) ? "\n" + Self.blank(kept) : ""
        let caret = start + (above + kept).utf16.count
        // The quote's blank line above it is no quote's now.
        var from = start
        if row.quote > 0, row.marker == nil, !isHeading, start > 0, !isPreceded(start) { from = lineStart(start - 1) }
        let gone = from < start ? "\n" : ""
        return Edit(
            NSRange(location: from, length: NSMaxRange(tail) - from), gone + above + kept + inside + below,
            caret: caret - (start - from) + gone.utf16.count)
    }

    // MARK: Tab

    /// Tab and ⇧Tab: the items `selection` touches go one list in or out, with what's inside them.
    public func indent(_ selection: NSRange, out: Bool) -> Edit? {
        if let made = toCell(after: selection, back: out) { return made }
        let first = map.row(at: selection.location), last = map.row(at: NSMaxRange(selection))
        if case .code = map.rows[first].kind { return nil }
        let stay = Edit(NSRange(location: selection.location, length: 0), "", caret: selection.location)
        guard map.rows[first].marker != nil, let by = step(first, out: out) else {
            var stay = stay
            stay.selection = selection
            return stay
        }
        // What's inside the last item goes with it.
        var end = last
        while end + 1 < map.rows.count,
            map.rows[end + 1].depth > map.rows[last].depth
                || map.rows[end + 1].depth == map.rows[last].depth && map.rows[end + 1].marker == nil
                    && map.rows[last].depth > 0
        { end += 1 }
        let start = lineStart(map.rows[first].text.location), until = lineEnd(NSMaxRange(map.rows[end].text))
        var made = "", at = start, from = selection.location, to = NSMaxRange(selection)
        while at <= until {
            let stop = lineEnd(at), line = string(at, stop),
                next = min(NSMaxRange(text.lineRange(for: NSRange(location: at, length: 0))), text.length)
            let (now, shift) = shifted(line, by)
            made += now + (stop < until ? string(stop, next) : "")
            if at < selection.location || at == start { from += shift }
            if at < NSMaxRange(selection) || at == start { to += shift }
            if stop >= until || next <= at { break }
            at = next
        }
        if let old = made.firstMatch(of: /^[ \t>]*(\d+)[.)]/)?.output.1 {
            let number = String(number(first, in: map.rows[first].depth + (out ? -1 : 1)))
            made.replaceSubrange(old.startIndex..<old.endIndex, with: number)
            from += number.count - old.count
            to += number.count - old.count
        }
        var edit = Edit(NSRange(location: start, length: until - start), made, caret: from)
        edit.selection.length = max(0, to - from)
        return edit
    }

    /// How many columns an item goes in (to the words of the item above it) or out (to its parent's mark); nil when it
    /// can't.
    private func step(_ index: Int, out: Bool) -> Int? {
        let row = map.rows[index], own = column(index)
        let above = map.rows[..<index].indices.reversed()
        if out {
            guard row.depth > 1,
                let parent = above.first(where: { map.rows[$0].marker != nil && map.rows[$0].depth < row.depth })
            else { return nil }
            return -(own - column(parent))
        }
        guard let before = above.first(where: { map.rows[$0].marker != nil && map.rows[$0].depth <= row.depth }),
            map.rows[before].depth == row.depth,
            !above.prefix(while: { $0 > before }).contains(where: { map.rows[$0].depth == 0 })
        else { return nil }
        let lead = lead(before).replacing(/\[[ xX]\][ \t]+$/, with: "")
        return lead.utf16.count - quotes(lead) - own
    }

    /// The number an item gets when it moves to the list `depth` deep: the next one there, or the first.
    func number(_ index: Int, in depth: Int) -> Int {
        guard let above = map.rows[..<index].lastIndex(where: { $0.depth <= depth }), map.rows[above].depth == depth,
            let number = lead(above).firstMatch(of: /(\d+)[.)][ \t]/)?.output.1
        else { return 1 }
        return (Int(number) ?? 0) + 1
    }

    /// The column an item's mark is in, its quotes' marks aside.
    func column(_ index: Int) -> Int {
        let lead = lead(index), from = quotes(lead)
        return lead.dropFirst(from).prefix { $0 == " " || $0 == "\t" }.count
    }
    private func quotes(_ lead: String) -> Int { (lead.prefixMatch(of: /(?: {0,3}> ?)+/)?.output.count) ?? 0 }

    func shifted(_ line: String, _ by: Int) -> (String, Int) {
        let from = quotes(line), rest = line.dropFirst(from)
        guard rest.contains(where: { !$0.isWhitespace }) else { return (line, 0) }
        if by > 0 { return ("\(line.prefix(from))\(String(repeating: " ", count: by))\(rest)", by) }
        let gone = min(-by, rest.prefix { $0 == " " }.count)
        return ("\(line.prefix(from))\(rest.dropFirst(gone))", -gone)
    }
}
