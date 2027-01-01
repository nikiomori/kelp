import CoreBasics
import Foundation

/// Blocks: what the handle in the margin takes. An item with all that's inside it, a quote, a block of code, a
/// paragraph; a heading with its section when it moves.
extension PageWriter {
    public func block(_ index: Int, moves: Bool = false) -> ClosedRange<Int> {
        let rows = map.rows, row = rows[index]
        if row.quote > 0 {
            var first = index, last = index
            while first > 0, isOneQuote(first - 1, first) { first -= 1 }
            while last + 1 < rows.count, isOneQuote(last, last + 1) { last += 1 }
            return first...last
        }
        if row.depth > 0 {
            var first = index
            while first > 0, rows[first].marker == nil || rows[first].depth > row.depth { first -= 1 }
            return first...inside(first)
        }
        if case .heading(let level) = row.kind, moves {
            let next = rows[(index + 1)...].firstIndex { $0.quote == 0 && $0.depth == 0 && $0.kind.level ?? 7 <= level }
            return index...(next ?? rows.count) - 1
        }
        return row.kind.isCode ? code(index) : paragraph(index)
    }

    /// The lines of the block of code that `index` is one of, without what else its item or quote has.
    func code(_ index: Int) -> ClosedRange<Int> {
        var first = index, last = index
        while case .code(false, _) = map.rows[first].kind { first -= 1 }
        while case .code(_, false) = map.rows[last].kind { last += 1 }
        return first...last
    }

    /// The last row inside the item at `index`.
    private func inside(_ index: Int) -> Int {
        let rows = map.rows, depth = rows[index].depth
        var last = index
        while last + 1 < rows.count,
            rows[last + 1].depth > depth || rows[last + 1].depth == depth && rows[last + 1].marker == nil
        {
            last += 1
        }
        return last
    }

    private func isOneQuote(_ above: Int, _ below: Int) -> Bool {
        map.rows[below].isOneQuote(with: map.rows[above], in: text)
    }

    /// The lines a block is on, without the blank ones around it.
    func lines(_ block: ClosedRange<Int>) -> NSRange {
        var from = map.rows[block.lowerBound].range.location
        while from < map.rows[block.lowerBound].text.location, lineEnd(from) == from { from = nextLine(from) }
        let last = map.rows[block.upperBound]
        let to = last.kind.isHeading ? NSMaxRange(tail(paragraph(block.upperBound))) : blockClose(block.upperBound)
        return NSRange(location: from, length: max(from, to) - from)
    }

    /// The block's Markdown, without the indent of the list it's in.
    public func markdown(of block: ClosedRange<Int>) -> String {
        let lines = lines(block), by = map.rows[block.lowerBound].depth > 0 ? column(block.lowerBound) : 0
        return shifted(uncommented(lines.location, NSMaxRange(lines)), by: -by)
    }

    /// The blocks a selection touches, whole: side by side, as far out as the outermost of them.
    public func blocks(_ selection: NSRange) -> ClosedRange<Int> {
        let rows = map.rows, first = map.row(at: selection.location)
        var last = map.row(at: NSMaxRange(selection))
        if last > first, NSMaxRange(selection) <= rows[last].text.location { last -= 1 }
        let top = block(first, moves: first == last)
        guard !top.contains(last) else { return top }
        var from = top.lowerBound, to = block(last)
        while rows[from].depth > rows[to.lowerBound].depth, let out = parent(from) { from = out }
        while rows[to.lowerBound].depth > rows[from].depth, let out = parent(to.lowerBound) { to = block(out) }
        return min(from, to.lowerBound)...max(to.upperBound, top.upperBound)
    }
    /// The item a row is inside of, or the row the list it's in starts at.
    private func parent(_ index: Int) -> Int? {
        let depth = map.rows[index].depth
        return map.rows[..<index].lastIndex { $0.marker != nil && $0.depth < depth }
    }

    // MARK: Moving

    /// ⌥↑ and ⌥↓: the blocks selected, or the one the caret is in, go past their neighbour. Nil when there's none.
    public func move(_ selection: NSRange, down: Bool) -> Edit? {
        let rows = map.rows, block = blocks(selection)
        let row = rows[block.lowerBound], level = max(1, row.depth)
        if down {
            let next = block.upperBound + 1
            guard next < rows.count, rows[next].depth == row.depth || level == 1 else { return nil }
            let isSection = row.kind.level != nil && rows[next].kind.level == row.kind.level
            return move(block, before: self.block(next, moves: isSection).upperBound + 1, selection: selection)
        }
        var above = block.lowerBound - 1
        guard above >= 0, rows[above].depth >= row.depth || level == 1 else { return nil }
        if let own = row.kind.level, row.depth == 0,
            let heading = rows[...above].lastIndex(where: {
                $0.depth == 0 && $0.quote == 0 && $0.kind.level ?? 7 <= own
            }),
            rows[heading].kind.level == own
        {
            above = heading
        } else if rows[above].depth > 0 {
            while rows[above].marker == nil || rows[above].depth > level { above -= 1 }
        } else {
            above = self.block(above).lowerBound
        }
        return move(block, before: above, selection: selection)
    }

    /// Where a block can land: before a row (or after the last), and how deep in the lists there an item can go.
    /// Without a block, where a new one can.
    public func landings(for block: ClosedRange<Int>? = nil) -> [(row: Int, depths: ClosedRange<Int>)] {
        let rows = map.rows, isItem = block.map { rows[$0.lowerBound].marker != nil && rows[$0.lowerBound].quote == 0 }
        return (0...rows.count).compactMap { at in
            if let block, block.contains(at), at > block.lowerBound { return nil }
            let below = at < rows.count ? rows[at] : nil
            if let below {
                if below.continues || below.depth > 0 && below.marker == nil { return nil }
                if case .code(first: false, _) = below.kind { return nil }
                if at > 0, isOneQuote(at - 1, at) { return nil }
            }
            guard let block, isItem == true else { return below?.depth ?? 0 <= 1 ? (at, 0...0) : nil }
            // The rows over it, as they are without the block.
            let above = at == block.upperBound + 1 ? block.lowerBound - 1 : at - 1
            let least = max(1, below?.depth ?? 1), most = above >= 0 ? rows[above].depth : 0
            return (at, least...max(least, most))
        }
    }

    /// The block at `block` moved before the row `to`; an item goes `depth` lists deep there.
    public func move(_ block: ClosedRange<Int>, before to: Int, depth: Int? = nil, selection: NSRange) -> Edit? {
        let rows = map.rows
        let isUp = to <= block.lowerBound
        let by = depth.map { indent(to: $0, before: to, except: block) - column(block.lowerBound) } ?? 0
        if to >= block.lowerBound, to <= block.upperBound + 1 {
            // It stays in its place, and only its depth changes.
            guard by != 0 else { return nil }
            let own = lines(block), made = shifted(string(own.location, NSMaxRange(own)), by: by)
            return renumbered(own, made, selection: moved(selection, own, to: own.location, by: by))
        }
        let other = isUp ? to...block.lowerBound - 1 : block.upperBound + 1...to - 1
        let (upper, lower) = isUp ? (other, block) : (block, other)
        let a = lines(upper), b = lines(lower)
        let over = upper.lowerBound > 0 ? lines(upper.lowerBound - 1...upper.lowerBound - 1) : nil
        let under = lower.upperBound + 1 < rows.count ? lines(lower.upperBound + 1...lower.upperBound + 1) : nil
        let from = over.map(NSMaxRange) ?? 0, until = under?.location ?? text.length
        let isLoose = (max(1, upper.lowerBound)...min(rows.count - 1, lower.upperBound + 1)).contains {
            rows[$0].marker != nil && rows[$0 - 1].depth > 0 && rows[$0].isApart
        }
        func gap(_ above: Int?, _ below: Int?, _ now: String) -> String {
            guard let above, let below else { return now }
            if rows[below].marker != nil, rows[above].depth > 0 { return isLoose ? "\n\n" : "\n" }
            if now.filter(\.endsLine).count > 1 { return now }
            return rows[above].kind.isHeading || rows[above].kind == .source && rows[below].kind == .source
                ? now : "\n\n"
        }
        func written(_ lines: NSRange, _ isMoving: Bool) -> String {
            let words = string(lines.location, NSMaxRange(lines))
            return isMoving && by != 0 ? shifted(words, by: by) : words
        }
        var made = gap(over == nil ? nil : upper.lowerBound - 1, lower.lowerBound, string(from, a.location))
        let lowerAt = from + made.utf16.count
        made += written(b, isUp) + gap(lower.upperBound, upper.lowerBound, string(NSMaxRange(a), b.location))
        let upperAt = from + made.utf16.count
        made += written(a, !isUp)
        made += gap(upper.upperBound, under == nil ? nil : lower.upperBound + 1, string(NSMaxRange(b), until))
        let own = isUp ? b : a
        return renumbered(
            NSRange(location: from, length: until - from), made,
            selection: moved(selection, own, to: isUp ? lowerAt : upperAt, by: by))
    }

    /// The column an item `depth` lists deep starts at, before the row `at`: that of the items it joins.
    private func indent(to depth: Int, before at: Int, except block: ClosedRange<Int>) -> Int {
        let rows = map.rows
        if at < rows.count, !block.contains(at), rows[at].marker != nil, rows[at].depth == depth { return column(at) }
        var above = at - 1
        while above >= 0,
            block.contains(above) || rows[above].depth > depth || rows[above].marker == nil && rows[above].depth > 0
        {
            above -= 1
        }
        return above >= 0 && rows[above].depth == depth ? column(above) : 0
    }

    func shifted(_ lines: String, by: Int) -> String {
        // Not split(), which takes "\r\n" as one Character: here its "\r" stays the line's last.
        lines.components(separatedBy: "\n").map { shifted($0, by).0 }.joined(separator: "\n")
    }

    /// Where a selection in the block at `own` is once the block is at `to`, its lines `by` columns further in.
    private func moved(_ selection: NSRange, _ own: NSRange, to: Int, by: Int) -> NSRange {
        let lines = string(own.location, NSMaxRange(own)).components(separatedBy: "\n")
        func place(_ at: Int) -> Int {
            var at = min(max(at - own.location, 0), own.length), before = 0, shift = 0
            for line in lines where before <= at {
                shift += by == 0 ? 0 : shifted(line, by).1
                before += line.utf16.count + 1
            }
            at = max(0, at + shift)
            return to + at
        }
        let from = place(selection.location)
        return NSRange(location: from, length: max(0, place(NSMaxRange(selection)) - from))
    }

    /// `made` in place of `range`, with the numbers of the lists there in order again. A list starts at a number one
    /// did before, or at 1. One written 1. 1. 1. stays so, unless it `counts`.
    func renumbered(_ range: NSRange, _ made: String, selection: NSRange, counts: Bool = false) -> Edit {
        var edit = Edit(range, made, caret: 0)
        edit.selection = selection
        let whole = text.replacingCharacters(in: range, with: made), end = range.location + made.utf16.count
        let new = PageWriter(whole, PageMap(whole)), starts = Set(numbers().compactMap(\.first?.number)).union([1])
        var changes: [(at: NSRange, number: String)] = []
        for list in new.numbers() where list[list.count - 1].at.location >= range.location {
            let least = list.map(\.number).min() ?? 1, start = starts.contains(least) ? least : 1
            // Further down, only what was cut off a list.
            if list[0].at.location > end, start == least { continue }
            if list.count > 1, !counts, Set(list.map(\.number)).count == 1, start == least { continue }
            for (index, item) in list.enumerated()
            where item.number != start + index && item.at.location >= range.location {
                changes.append((item.at, String(start + index)))
            }
        }
        guard !changes.isEmpty else { return edit }
        let all = whole as NSString, last = changes.map { NSMaxRange($0.at) }.max() ?? end
        // The lists' items after the part moved are written again too.
        let more = max(0, last - end)
        var words = made + all.substring(with: NSRange(location: end, length: more))
        for change in changes.sorted(by: { $0.at.location > $1.at.location }) {
            let at = NSRange(location: change.at.location - range.location, length: change.at.length)
            words = (words as NSString).replacingCharacters(in: at, with: change.number)
            if change.at.location < edit.selection.location {
                edit.selection.location += change.number.utf16.count - change.at.length
            }
        }
        edit.range.length += more
        edit.text = words
        return edit
    }
}

extension PageWriter {
    /// The numbered lists, each with its items' numbers and where they are.
    private func numbers() -> [[(at: NSRange, number: Int)]] {
        var open: [Int: [(at: NSRange, number: Int)]] = [:], closed: [[(at: NSRange, number: Int)]] = []
        func close(_ depth: Int) { open.removeValue(forKey: depth).map { closed.append($0) } }
        for (index, row) in map.rows.enumerated() {
            for depth in open.keys where depth > row.depth { close(depth) }
            guard let marker = row.marker else { continue }
            let lead = lead(index)
            // A box can have a number too.
            guard marker != .bullet, let digits = lead.firstMatch(of: /(\d+)[.)][ \t]+(?:\[[ xX]\][ \t]*)?$/),
                let number = Int(digits.output.1)
            else {
                close(row.depth)
                continue
            }
            let at = lineStart(row.text.location) + lead[..<digits.range.lowerBound].utf16.count
            open[row.depth, default: []].append(
                (NSRange(location: at, length: digits.output.1.utf16.count), number))
        }
        return closed + open.values
    }
}

extension PageMap.Row {
    /// Whether the row is in the same quote as the one over it: every line between them has its mark.
    public func isOneQuote(with above: PageMap.Row, in text: NSString) -> Bool {
        guard above.quote > 0, quote > 0 else { return false }
        let from = NSMaxRange(above.text), between = NSRange(location: from, length: max(0, self.text.location - from))
        return text.substring(with: between).components(separatedBy: "\n").dropFirst()
            .allSatisfy { $0.contains(">") }
    }
}

extension PageMap.Kind {
    var level: Int? { if case .heading(let level) = self { level } else { nil } }
}
