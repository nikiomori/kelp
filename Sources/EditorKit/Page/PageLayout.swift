import AppKit
import Markdown

/// A Markdown text shown as a page (`CodeEditor.showsPage`): which of its characters aren't shown, and which stand for
/// something of a width of their own. The marks get null glyphs, as folded lines do, so the text, its undo and the find
/// bar don't change. It's used on the main thread only, where the layout manager asks for glyphs.
final class PageLayout: @unchecked Sendable {
    var isOn = false
    /// Whether it's shown as it's written, in the page's look (`CodeEditor.Face.written`): nothing is hidden then.
    var isWritten = false
    /// While several things of it change: it's laid out once, at the end (`EditorTextView.stylePage`).
    var isHeld = false
    /// Whether the page is a field on a page of the app's (`CodeEditor.init(field:)`).
    var isField = false
    /// How high the field's words are (`fitField`): the text view would leave out the room around the last line.
    var fieldHeight: CGFloat = 0
    private(set) var map = PageMap("")
    /// The same with every table closed, and the open one's cells.
    private var closed = PageMap("")
    var grid: PageGrid?
    /// How wide the text's column is.
    var column: CGFloat = 0
    private(set) var length = 0
    private var endsWithBreak = false
    /// Characters with no glyph, top to bottom.
    private(set) var hidden: [NSRange] = []
    /// Characters shown as a gap, top to bottom: a soft line break (a space), the marks of code (the room inside its
    /// ground), the first character of what's drawn whole (nothing).
    private(set) var gaps: [(at: Int, width: CGFloat)] = []
    /// Whether tables, pictures and the like are drawn (`CodeEditor.drawObjects`), and what they came to.
    var draws = false, pictures = PagePictures()
    /// How high each row drawn whole is, by the character that stands for it, top to bottom.
    var heights: [(at: Int, height: CGFloat)] = []
    /// Where a drawn row was opened to be changed; it follows the edits. A table opens to be typed in its cells
    /// (`opensCells`), unless one has what only the reading page draws.
    private(set) var opened: NSRange?
    private var opensCells = false
    /// The last, empty row's line: the layout manager gives it no line of its own. Nil when the page ends with words.
    var lastLine: (indent: CGFloat, before: CGFloat, height: CGFloat, caret: CGFloat)?
    /// What the text's rows were when they were last styled, and what was edited since.
    var styled: PageMap?, styledLength = 0, edited: NSRange?
    /// Styles chosen for what's typed next (⌘B with nothing selected), until the caret moves.
    var typing: [PageMap.Style]?
    /// While a key or a click moves the caret: it stays out of hidden marks. `from`: where a key moves it from.
    var settles = false, from: NSRange?
    /// Whether that key takes it to its line's end (true) or start, which are in the row it's in: for the text view the
    /// line goes on through the marks of the next row.
    var toEnd: Bool?
    /// Whether the selection being made was worked out by the page, so it's right as it is.
    var isPlaced = false
    /// The end that stays while ⇧← and ⇧→ move the other.
    var anchor: Int?
    var look = PageLook()
    /// The box under the pointer, by its row's words.
    var pointedBox: Int?

    static let codeGap: CGFloat = 5   // the ground of code around its words
    private static let cellGap = CGFloat.infinity   // the rest of the line, which only the layout knows

    /// Reads the text again after an edit to `range` (as it is now), `delta` longer.
    func read(_ text: String, edited range: NSRange, _ delta: Int) {
        if let was = edited {
            let end = NSMaxRange(was) > range.location ? max(range.location, NSMaxRange(was) + delta) : NSMaxRange(was)
            edited = NSUnionRange(NSRange(location: min(was.location, end), length: max(0, end - was.location)), range)
        } else {
            edited = range
        }
        if var open = opened {
            if NSMaxRange(range) - delta < open.location {
                open.location += delta
            } else if range.location <= NSMaxRange(open) {
                open.length = max(0, open.length + delta)
            }
            opened = open
        }
        // What's drawn is as high as before until the page is styled: not while an input method composes a letter.
        let end = NSMaxRange(range) - delta
        heights = heights.compactMap { row in
            row.at < range.location ? row : row.at >= end ? (row.at + delta, row.height) : nil
        }
        take(text, closed.read(text as NSString, edited: range, delta, written: isWritten), edited: range)
    }

    /// Reads all of a new text.
    func read(_ text: String) {
        (opened, edited, styled, typing) = (nil, nil, nil, nil)
        take(text, isWritten ? PageMap(written: text) : PageMap(text))
    }

    private func take(_ text: String, _ map: PageMap, edited: NSRange? = nil) {
        closed = map
        openCells(in: text, edited: edited)
        length = text.utf16.count
        endsWithBreak = text.utf16.last == 10
        fit()
    }

    /// Opens a drawn row to be changed; nil closes the one that was open.
    func open(_ row: PageMap.Row?, in text: String) {
        opened = row?.text
        opensCells = row.flatMap { closed.opening($0, in: text)?.isWhole } ?? false
        openCells(in: text)
        fit()
    }

    private func openCells(in text: String, edited: NSRange? = nil) {
        let row = opensCells ? closed.rows.first(where: isOpened) : nil
        map = row.flatMap { closed.opening($0, in: text, edited: edited)?.map } ?? closed
        grid = map.table.flatMap { table in grid.flatMap { PageGrid(table, as: $0) } }
    }

    /// Whether a row is drawn whole now, and not opened.
    func isDrawn(_ row: PageMap.Row) -> Bool {
        guard case .object = row.kind else { return false }
        return !isOpened(row)
    }
    /// Whether a row that would be drawn whole shows its Markdown: it was opened, or nobody draws it.
    func isOpen(_ row: PageMap.Row) -> Bool { isOpened(row) && !hasCells(row) }
    /// Whether a row is the table whose cells are typed in.
    func hasCells(_ row: PageMap.Row) -> Bool { map.table?.range == row.text }
    /// Whether a row that would be drawn whole is changed now, one way or the other.
    func isOpened(_ row: PageMap.Row) -> Bool {
        guard case .object = row.kind else { return false }
        guard draws else { return true }
        guard let opened else { return false }
        return opened.location <= NSMaxRange(row.text) && row.text.location <= NSMaxRange(opened)
    }

    /// Works out what's hidden: the map's marks, and the rows drawn whole.
    func fit() {
        var ranges = map.hidden, gaps = map.joins.map { (at: $0, width: look.space) }
        for row in map.rows {
            if row.text.length == 0 {
                // A line with nothing on it is made by its line break. When that's hidden (the last line of the text,
                // or of a block of code), a gap of no width makes it.
                let isLast = row.text.location == length, at = row.text.location - (isLast ? 1 : 0)
                let isMade = isLast ? length == 0 || endsWithBreak : !map.isHidden(at)
                if !isMade { gaps.append((at, 0)) }
            } else if row.kind == .rule || isDrawn(row) {
                gaps.append((row.text.location, 0))
                ranges.append(NSRange(location: row.text.location + 1, length: row.text.length - 1))
            }
        }
        for span in map.spans where span.style == .code && span.range.location < span.inner.location {
            gaps.append((span.inner.location - 1, Self.codeGap))
            gaps.append((NSMaxRange(span.inner), Self.codeGap))
        }
        gaps += (map.table?.ends ?? []).map { ($0, Self.cellGap) }
        hidden = ranges.sorted { $0.location < $1.location }
        self.gaps = gaps.sorted { $0.at < $1.at }
    }

    func isHidden(_ location: Int) -> Bool {
        let next = hidden.partitionPoint { NSMaxRange($0) <= location }
        return next < hidden.count && hidden[next].location <= location
    }

    /// The first character of a row's words that shows. The marks hidden before it (a row can start with bold words, or
    /// a link) are laid out at the end of the line above.
    func start(of row: PageMap.Row) -> Int {
        var at = row.text.location
        var next = hidden.partitionPoint { NSMaxRange($0) <= at }
        while next < hidden.count, hidden[next].location <= at {
            at = NSMaxRange(hidden[next])
            next += 1
        }
        return at < NSMaxRange(row.text) ? at : row.text.location
    }

    /// The rows in or at the edge of `range`.
    func rows(in range: NSRange) -> Range<Int> {
        let first = map.row(at: range.location)
        return first..<map.row(at: NSMaxRange(range)) + 1
    }

    /// The rows in `range` whole, from the first line of theirs that shows. What's hidden before a row's words is laid
    /// out at the end of the line above, so a change there starts at the row above.
    func whole(_ range: NSRange) -> NSRange {
        let rows = rows(in: range), first = rows.lowerBound, start = start(of: map.rows[first])
        let from = range.location >= start ? start : first > 0 ? self.start(of: map.rows[first - 1]) : 0
        let end = max(NSMaxRange(range), NSMaxRange(map.rows[rows.upperBound - 1].range))
        return NSRange(location: from, length: end - from)
    }

    /// The width of the gap at `location`; nil for any other character.
    func gap(at location: Int) -> CGFloat? {
        let next = gaps.partitionPoint { $0.at < location }
        return next < gaps.count && gaps[next].at == location ? gaps[next].width : nil
    }

    func height(in range: NSRange) -> CGFloat? {
        let next = heights.partitionPoint { $0.at < range.location }
        return next < heights.count && heights[next].at < NSMaxRange(range) ? heights[next].height : nil
    }

    /// The room over and under a line: that of its row, on the row's first and last lines. A paragraph style can't say
    /// it: the layout manager forgets a paragraph's start when its first characters are hidden.
    func room(around line: NSRange) -> (over: CGFloat, under: CGFloat) {
        let index = map.row(at: line.location)
        guard index < map.rows.count else { return (0, 0) }
        let row = map.rows[index], isFirst = line.location <= start(of: row)
        let isLast = NSMaxRange(line) >= NSMaxRange(row.text), pads = PageLook.padding(row, isOpen: isOpen(row))
        let over = look.space(index > 0 ? map.rows[index - 1] : nil, row) + pads.over
        return (isFirst ? over : 0, isLast ? pads.under : 0)
    }

    /// The room over the open table.
    func space(over grid: PageGrid) -> CGFloat {
        let index = map.row(at: grid.table.range.location)
        return index > 0 ? look.space(map.rows[index - 1], map.rows[index]) : 0
    }

    // MARK: Glyphs

    /// The properties of the glyphs for `characters`; nil when all of them are as they were.
    func properties(
        _ given: UnsafePointer<NSLayoutManager.GlyphProperty>, _ characters: UnsafePointer<Int>, _ count: Int
    ) -> [NSLayoutManager.GlyphProperty]? {
        var out: [NSLayoutManager.GlyphProperty]?
        var mark = hidden.partitionPoint { NSMaxRange($0) <= characters[0] }
        var gap = gaps.partitionPoint { $0.at < characters[0] }
        for index in 0..<count {
            let at = characters[index]
            while mark < hidden.count, NSMaxRange(hidden[mark]) <= at { mark += 1 }
            while gap < gaps.count, gaps[gap].at < at { gap += 1 }
            let isGap = gap < gaps.count && gaps[gap].at == at
            guard isGap || mark < hidden.count && hidden[mark].location <= at else { continue }
            if out == nil { out = Array(UnsafeBufferPointer(start: given, count: count)) }
            out?[index] = isGap ? .controlCharacter : .null
        }
        return out
    }

    /// Whether a line can end before `location`. The line breaker sees the hidden address of a link and would end the
    /// line at one of its slashes, with the full stop after the link alone on the next.
    func breaks(before location: Int, in text: NSString) -> Bool {
        var before = location - 1
        while before >= 0 {
            // Past all of what's hidden at once: a closed table can be thousands of characters, each asked about.
            let next = hidden.partitionPoint { NSMaxRange($0) <= before }
            if next < hidden.count, hidden[next].location <= before {
                before = hidden[next].location - 1
            } else if gap(at: before) == Self.codeGap {
                before -= 1
            } else {
                break
            }
        }
        guard before >= 0, before < location - 1 else { return true }
        return gap(at: before) != nil || [9, 10, 32, 45].contains(text.character(at: before))
    }
}

extension EditorTextView {
    // swiftlint:disable function_parameter_count
    public nonisolated func layoutManager(
        _ lm: NSLayoutManager, shouldUse action: NSLayoutManager.ControlCharacterAction,
        forControlCharacterAt location: Int
    ) -> NSLayoutManager.ControlCharacterAction {
        page.isOn && page.gap(at: location) != nil ? .whitespace : action
    }

    public nonisolated func layoutManager(
        _ lm: NSLayoutManager, boundingBoxForControlGlyphAt glyph: Int, for container: NSTextContainer,
        proposedLineFragment line: NSRect, glyphPosition position: NSPoint, characterIndex location: Int
    ) -> NSRect {
        var width = page.gap(at: location) ?? 0
        if width.isInfinite { width = page.grid?.gap(at: location, line: line, position: position) ?? 0 }
        return NSRect(origin: position, size: NSSize(width: width, height: 1))
    }

    public nonisolated func layoutManager(
        _ lm: NSLayoutManager, shouldBreakLineByWordBeforeCharacterAt location: Int
    ) -> Bool {
        guard page.isOn, let text = lm.textStorage?.string else { return true }
        return page.breaks(before: location, in: text as NSString)
    }

    /// A page's line: its text in the middle, and what's drawn whole as high as it is.
    nonisolated func layPageLine(
        _ lm: NSLayoutManager, _ rect: UnsafeMutablePointer<NSRect>, _ used: UnsafeMutablePointer<NSRect>,
        _ baseline: UnsafeMutablePointer<CGFloat>, _ glyphs: NSRange
    ) -> Bool {
        let characters = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let (over, under) = page.room(around: characters)
        if let grid = page.grid,
            grid.lay(
                characters, &rect.pointee, &used.pointee, space: page.space(over: grid), isHidden: page.isHidden)
        {
            centre(lm, characters, used, baseline)
            return true
        }
        rect.pointee.size.height += over + under
        used.pointee.origin.y += over
        baseline.pointee += over
        if let height = page.height(in: characters) {
            rect.pointee.size.height += height - used.pointee.height
            used.pointee.size.height = height
        } else {
            centre(lm, characters, used, baseline)
        }
        return true
    }

    /// The words in the middle of their line.
    nonisolated func centre(
        _ lm: NSLayoutManager, _ characters: NSRange, _ used: UnsafeMutablePointer<NSRect>,
        _ baseline: UnsafeMutablePointer<CGFloat>
    ) {
        guard let storage = lm.textStorage, characters.location < storage.length, used.pointee.height > 0 else {
            return
        }
        let look = storage.attributes(at: characters.location, effectiveRange: nil)
        baseline.pointee -= look[.pageLift] as? CGFloat ?? 0
        // The caret is as high as the used part of a line: as its words, not as the line.
        let caret = min((look[.font] as? NSFont).map(PageLook.caret) ?? .infinity, used.pointee.height)
        used.pointee.origin.y += ((used.pointee.height - caret) / 2).rounded()
        used.pointee.size.height = caret
    }
    // swiftlint:enable function_parameter_count
}

extension NSAttributedString.Key {
    /// How far a row's words stand over the bottom of their line, for the text to be in its middle.
    static let pageLift = NSAttributedString.Key("kelpPageLift")
}
