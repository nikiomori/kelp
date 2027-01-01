import AppKit
import CoreBasics
import Markdown

/// The open table of a page as it's laid out: each cell's words are lines of the text itself, put side by side, so the
/// caret, undo, find and input methods are the text view's own. The rows' heights come from the layout.
/// It's used on the main thread only, as the layout manager is.
final class PageGrid {
    /// The room beside a cell's words, and over and under them: a row is as high as in the table drawn whole.
    static let side: CGFloat = 13, line: CGFloat = 1
    /// The room kept under the table for the strip that adds a row.
    static let under: CGFloat = 12
    /// The narrowest a column gets for its own words, and one with no words yet.
    static let leastColumn: CGFloat = 44, emptyColumn: CGFloat = 120
    /// A cell of so many characters stays on one line, as in the table drawn whole.
    static let shortCell = 24

    let table: PageTable
    /// The columns' left sides in the text's column, and the last one's right side.
    let edges: [CGFloat]
    private let cells: [(words: NSRange, place: PageTable.Place)], ends: Set<Int>
    /// The row being laid out: where it starts, and how high it is so far.
    private var row = (top: CGFloat(0), height: CGFloat(0))
    private(set) var heights: [CGFloat]
    /// How wide the gap after each cell's words came to: what its line has left.
    private var filled: [Int: CGFloat] = [:]

    private let sizes: PageSizes
    /// How high a line of words is, and the room over and under them.
    var high: CGFloat { sizes.line }
    var over: CGFloat { sizes.cell }

    init(_ table: PageTable, left: CGFloat, widths: [CGFloat], sizes: PageSizes) {
        self.table = table
        self.sizes = sizes
        edges = widths.reduce(into: [left]) { $0.append($0[$0.count - 1] + $1) }
        cells = table.places.compactMap { place in table[place].map { ($0.words, place) } }
        ends = Set(table.ends)
        heights = Array(repeating: sizes.line + 2 * sizes.cell + Self.line, count: table.rows.count)
    }

    /// The same columns for a table as it reads now, until they're worked out again (`fitGrid`). It's laid out in
    /// between, and at the places of before other words would be taken for a cell's. Nil when it has more or fewer.
    convenience init?(_ table: PageTable, as was: PageGrid) {
        guard was.edges.count == table.columns + 1 else { return nil }
        self.init(table, left: was.edges[0], widths: zip(was.edges.dropFirst(), was.edges).map(-), sizes: was.sizes)
        if was.heights.count == heights.count { heights = was.heights }
    }

    /// The columns' widths. `steps`: what they'd take with every cell on one line, with the long ones wrapped, and with
    /// each word on a line. The first there's `room` for, and what's left over it is shared by how much each could use,
    /// as on a web page.
    /// Limit: with no room for any the widest columns give way and break their words. A page can't scroll sideways.
    static func widths(_ steps: [[CGFloat]], room: CGFloat) -> [CGFloat] {
        guard steps[0].reduce(0, +) > room else { return steps[0] }
        for (more, less) in zip(steps, steps.dropFirst()) where less.reduce(0, +) <= room {
            let left = room - less.reduce(0, +), part = min(1, left / max(1, more.reduce(0, +) - room + left))
            return zip(more, less).map { ($1 + ($0 - $1) * part).rounded(.down) }
        }
        return widths(steps[steps.count - 1], room: room)
    }
    private static func widths(_ natural: [CGFloat], room: CGFloat) -> [CGFloat] {
        var left = room, open = natural.count, most = CGFloat.infinity
        for width in natural.sorted() {
            let share = (left / CGFloat(open)).rounded(.down)
            guard width <= share else {
                most = share
                break
            }
            left -= width
            open -= 1
        }
        return natural.map { min($0, most) }
    }

    // MARK: Lines

    /// The first cell that isn't over before `location`.
    private func cell(from location: Int) -> (words: NSRange, place: PageTable.Place)? {
        let next = cells.partitionPoint { NSMaxRange($0.words) < location }
        return next < cells.count && location >= table.range.location ? cells[next] : nil
    }

    /// Whether the character at `location` only stands for the rest of its cell's line.
    func isEnd(_ location: Int) -> Bool { ends.contains(location) }

    /// Where a line that starts at `location` can be, across.
    func span(at location: Int) -> (x: CGFloat, width: CGFloat)? {
        guard let column = cell(from: location)?.place.column else { return nil }
        let left = edges[column] + Self.line + Self.side
        return (left, max(1, edges[column + 1] - Self.side - left))
    }

    /// The width of the gap at the end of a cell's words: the rest of the line, so the next cell starts a new one.
    func gap(at location: Int, line: NSRect, position: NSPoint) -> CGFloat {
        guard let cell = cell(from: location), let span = span(at: cell.words.location) else { return 0 }
        let width = cell.words.length == 0 ? span.width : max(0, line.maxX - position.x)
        filled[location] = width
        return width
    }

    /// Puts a line of the table where it goes. False: it isn't one.
    /// `space`: the room over the table.
    func lay(
        _ characters: NSRange, _ rect: inout NSRect, _ used: inout NSRect, space: CGFloat, isHidden: (Int) -> Bool
    ) -> Bool {
        guard characters.location >= table.range.location, NSLocationInRange(characters.location, table.range),
            let cell = cell(from: characters.location)
        else { return false }
        let end = NSMaxRange(cell.words), place = cell.place
        guard cell.words.location < NSMaxRange(characters),
            (characters.location..<NSMaxRange(characters)).contains(
                where: { !isHidden($0) })
        else {   // bars and spaces the typesetter gave a line of their own
            rect.size.height = 0
            used.size.height = 0
            return true
        }
        // A cell that starts with hidden marks (a bold word) can have them on the line before.
        let isFirst = !(min(cell.words.location, characters.location)..<characters.location).contains { !isHidden($0) }
        let isLast = NSMaxRange(characters) > end
        if isFirst {
            if place.column == 0 { row = (rect.minY + (place.row == 0 ? space : 0), high) }
            used.origin.y += row.top + over - rect.minY
            rect.origin.y = row.top + over
        }
        row.height = max(row.height, rect.minY + high - row.top - over)
        let shift = shift(place.column, words: used.width - (isLast ? filled[end] ?? 0 : 0), line: rect.width)
        rect.origin.x += shift
        used.origin.x += shift
        rect.size.height = high
        if place.column == table.rows[place.row].count - 1, isLast || end == NSMaxRange(characters) {
            heights[place.row] = row.height + 2 * over + Self.line
            let isWhole = place.row == table.rows.count - 1
            rect.size.height = row.top + heights[place.row] + (isWhole ? Self.under : 0) - rect.minY
        }
        return true
    }

    private func shift(_ column: Int, words: CGFloat, line: CGFloat) -> CGFloat {
        switch table.sides[column] {
        case .left: 0
        case .center: (max(0, line - words) / 2).rounded()
        case .right: max(0, line - words)
        }
    }

    // MARK: Places

    /// The table's box, from the top its first line has.
    func frame(top: CGFloat) -> NSRect {
        NSRect(x: edges[0], y: top, width: edges[edges.count - 1] - edges[0], height: heights.reduce(0, +))
    }

    func frame(of place: PageTable.Place, top: CGFloat) -> NSRect {
        let y = top + heights.prefix(place.row).reduce(0, +)
        return NSRect(
            x: edges[place.column], y: y, width: edges[place.column + 1] - edges[place.column],
            height: heights[place.row])
    }

    /// The cell at a point of the text's column, or the nearest one to it.
    func place(at point: NSPoint, top: CGFloat) -> PageTable.Place? {
        var y = top, row = 0
        while row + 1 < heights.count, point.y >= y + heights[row] {
            y += heights[row]
            row += 1
        }
        let column = max(0, (edges.firstIndex { $0 > point.x } ?? edges.count) - 1)
        guard !table.rows[row].isEmpty else { return nil }
        return PageTable.Place(row: row, column: min(column, table.rows[row].count - 1))
    }
}

/// What the layout manager is asked about the cells: it looks for places by lines one under another, and these are side
/// by side.
extension EditorLayoutManager {
    var grid: PageGrid? { page.flatMap { $0.isOn ? $0.grid : nil } }

    /// The top of the open table in the text's column.
    var gridTop: CGFloat? { gridTop(isAsked: false) }

    /// `isAsked`: by the layout manager while it lays lines out. Only the lines it has can be looked at then, as asking
    /// for more would ask again.
    private func gridTop(isAsked: Bool) -> CGFloat? {
        guard let grid, let first = grid.table.rows[0].first else { return nil }
        let line = lineFragmentRect(
            forGlyphAt: glyphIndexForCharacter(at: shown(from: first.words.location)), effectiveRange: nil,
            withoutAdditionalLayout: isAsked)
        return line.isEmpty ? nil : line.minY - grid.over
    }

    /// Past the hidden marks at `location`: those a cell starts with can be on the line of the cell before.
    private func shown(from location: Int) -> Int {
        var at = location
        while page?.isHidden(at) == true { at += 1 }
        return at
    }

    /// The glyph under a point of the table, and how much of it is before the point; nil outside of the table.
    func cellGlyph(at point: NSPoint) -> (glyph: Int, part: CGFloat)? {
        guard let grid, let top = gridTop else { return nil }
        let frame = grid.frame(top: top)
        guard point.y >= frame.minY, point.y < frame.maxY,
            let cell = grid.place(at: point, top: top).flatMap({ grid.table[$0] })
        else { return nil }
        let first = glyphIndexForCharacter(at: cell.words.location)
        let last = glyphIndexForCharacter(at: NSMaxRange(cell.words))
        var line = NSRange(), rect = lineFragmentRect(forGlyphAt: first, effectiveRange: &line)
        while NSMaxRange(line) <= last, point.y >= rect.minY + grid.high {
            rect = lineFragmentRect(forGlyphAt: NSMaxRange(line), effectiveRange: &line)
        }
        var found = (glyph: max(first, line.location), part: CGFloat(0))
        for glyph in found.glyph..<max(found.glyph, min(NSMaxRange(line), last + 1))
        where !propertyForGlyph(at: glyph).contains(.null) {
            let x = rect.minX + location(forGlyphAt: glyph).x
            guard x <= point.x else { break }
            guard glyph < last else { return (last, 0) }
            let width = boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainers[0]).width
            found = (glyph, width > 0 ? min(1, (point.x - x) / width) : 0)
        }
        return found
    }

    /// The glyphs in `rect`, with all of the rows it touches.
    func withRows(_ glyphs: NSRange, in rect: NSRect) -> NSRange {
        guard let grid, let top = gridTop(isAsked: true) else { return glyphs }
        let frame = grid.frame(top: top)
        guard rect.maxY > frame.minY, rect.minY < frame.maxY,
            let first = grid.place(at: NSPoint(x: 0, y: rect.minY), top: top),
            let last = grid.place(at: NSPoint(x: CGFloat.infinity, y: rect.maxY - 1), top: top),
            let from = grid.table[.init(row: first.row, column: 0)], let to = grid.table[last]
        else { return glyphs }
        let start = glyphIndexForCharacter(at: from.words.location)
        let end = min(numberOfGlyphs, glyphIndexForCharacter(at: NSMaxRange(to.words)) + 1)
        let rows = NSRange(location: start, length: max(0, end - start))
        return glyphs.length > 0 ? NSUnionRange(glyphs, rows) : rows
    }

    /// What to fill for the characters in `range`, which come to `rects` in the text view: in the open table its cells
    /// (`cellGrounds`), and of the rest what's over the table and under it.
    func grounds(_ rects: [NSRect], of range: NSRange) -> [NSRect] {
        guard let grid, let top = gridTop, NSIntersectionRange(range, grid.table.range).length > 0,
            let origin = firstTextView?.textContainerOrigin
        else { return rects }
        let from = grid.frame(top: top).minY + origin.y, to = grid.frame(top: top).maxY + PageGrid.under + origin.y
        var grounds = cellGrounds(range).map { $0.offsetBy(dx: origin.x, dy: origin.y) }
        if range.location < grid.table.range.location {
            grounds += rects.filter { $0.minY < from }.map {
                NSRect(x: $0.minX, y: $0.minY, width: $0.width, height: min($0.maxY, from) - $0.minY)
            }
        }
        if NSMaxRange(range) > NSMaxRange(grid.table.range) + 1 {   // past the table's own line break
            grounds += rects.filter { $0.maxY > to }.map {
                NSRect(x: $0.minX, y: max($0.minY, to), width: $0.width, height: $0.maxY - max($0.minY, to))
            }
        }
        return grounds
    }

    /// The ground of what's selected in the table: its words, line by line, and all of a cell the selection goes past.
    /// Every line of the text would be filled to its end, over the cells beside it.
    func cellGrounds(_ range: NSRange) -> [NSRect] {
        guard let grid, let top = gridTop else { return [] }
        return grid.table.places.flatMap { place -> [NSRect] in
            guard let words = grid.table[place]?.words, range.location <= NSMaxRange(words),
                NSMaxRange(range) >= words.location
            else { return [] }
            let isPast = range.location < words.location || NSMaxRange(range) > NSMaxRange(words)
            if isPast, NSIntersectionRange(range, words) == words {
                let frame = grid.frame(of: place, top: top), line = PageGrid.line
                return [
                    NSRect(x: frame.minX + line, y: frame.minY, width: frame.width - line, height: frame.height - line)
                ]
            }
            return lines(of: NSIntersectionRange(range, words), high: grid.high)
        }
    }
    private func lines(of words: NSRange, high: CGFloat) -> [NSRect] {
        let glyphs = glyphRange(forCharacterRange: words, actualCharacterRange: nil)
        var lines: [NSRect] = [], at = glyphs.location
        while at < NSMaxRange(glyphs) {
            var line = NSRange()
            let whole = lineFragmentRect(forGlyphAt: at, effectiveRange: &line)
            let part = NSRange(location: at, length: min(NSMaxRange(line), NSMaxRange(glyphs)) - at)
            let rect = boundingRect(forGlyphRange: part, in: textContainers[0])
            lines.append(NSRect(x: rect.minX, y: whole.minY, width: rect.width, height: high))
            at = NSMaxRange(part)
        }
        return lines
    }

    /// Where a caret in a cell stands. The layout manager would put one at a cell's start after the cell before.
    func cellCaret(at location: Int) -> NSRect? {
        guard let grid, grid.table.cell(at: location) != nil else { return nil }
        return caret(at: shown(from: location))
    }

    /// Where a page's caret stands before a line break and before a row's first word. The layout manager would put one
    /// halfway to a break that's hidden, and, as the marks a row starts with are in the line above, at the end of that.
    func rowCaret(at location: Int) -> NSRect? {
        guard let page, page.isOn, let text = textStorage?.mutableString, location < text.length else { return nil }
        if [10, 13].contains(text.character(at: location)) { return caret(at: location) }
        guard location == page.map.rows[page.map.row(at: location)].text.location else { return nil }
        return caret(at: shown(from: location))
    }
    private func caret(at location: Int) -> NSRect {
        let end = location >= (textStorage?.length ?? 0),
            glyph = glyphIndexForCharacter(at: location - (end ? 1 : 0))
        var rect = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let used = lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        rect.origin.x +=
            end
            ? boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainers[0]).maxX - rect.minX
            : self.location(forGlyphAt: glyph).x
        return NSRect(x: rect.minX, y: used.minY, width: 0, height: used.height)
    }
}
