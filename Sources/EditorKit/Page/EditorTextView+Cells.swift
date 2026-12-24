import AppKit
import DesignKit
import Markdown

/// A page's table while it's typed in: its columns, the caret from cell to cell, and the menu of its rows and columns.
/// What the keys change is `PageWriter`'s, as anywhere on a page.
extension EditorTextView {
    private var editorLayout: EditorLayoutManager? { layoutManager as? EditorLayoutManager }

    /// Works out the open table's columns from its words and the room there is, and lays it out whole: a row's place
    /// comes from the one over it.
    func fitGrid() {
        guard let table = page.map.table, let storage = textStorage else { return }
        let row = page.map.rows[page.map.row(at: table.range.location)], left = page.look.indent(row)
        var steps = Array(repeating: Array(repeating: PageGrid.leastColumn, count: table.columns), count: 3)
        var isEmpty = Array(repeating: true, count: table.columns)
        for place in table.places {
            guard let words = table[place]?.words, words.length > 0 else { continue }
            isEmpty[place.column] = false
            for (step, width) in widths(of: words, in: storage).enumerated() {
                let width = width + 2 * PageGrid.side + PageGrid.line
                steps[step][place.column] = max(steps[step][place.column], width)
            }
        }
        for column in isEmpty.indices where isEmpty[column] { steps[0][column] = PageGrid.emptyColumn }
        let widths = PageGrid.widths(steps, room: tableRoom(left: left))
        page.grid = PageGrid(table, left: left, widths: widths, sizes: page.look.sizes)
        fitContainer()
        relayOut(table.range)
        layoutManager?.ensureLayout(forCharacterRange: table.range)
    }

    /// How wide a table can be, drawn whole or open: past the page's column, to the pane's right side.
    func tableRoom(left: CGFloat) -> CGFloat {
        let most = bounds.width - textContainerInset.width
        return min(max(PageLook.column, most - PageLook.codePadding), most) - left - PageGrid.line - PageStrip.room
    }

    /// How wide words are as they show: on one line, wrapped if they're many, and each on a line (`PageGrid.widths`).
    private func widths(of words: NSRange, in storage: NSTextStorage) -> [CGFloat] {
        let shown = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: words))
        var gaps: CGFloat = 0
        for at in stride(from: NSMaxRange(words) - 1, through: words.location, by: -1) {
            let gap = page.gap(at: at)
            gaps += gap ?? 0
            guard gap != nil || page.isHidden(at) else { continue }
            shown.deleteCharacters(in: NSRange(location: at - words.location, length: 1))
        }
        let whole = shown.size().width.rounded(.up) + gaps + 1, text = shown.string
        guard let longest = text.split(separator: " ").max(by: { $0.count < $1.count }), longest.count < text.count
        else { return [whole, whole, whole] }
        let word = shown.attributedSubstring(from: NSRange(longest.startIndex..<longest.endIndex, in: text))
        let least = min(whole, word.size().width.rounded(.up) + gaps + 1)
        return [whole, text.count > PageGrid.shortCell ? least : whole, least]
    }

    /// The box of the open table, and of its cell at a place.
    var gridFrame: NSRect? {
        guard let grid = page.grid, let top = editorLayout?.gridTop else { return nil }
        return inView(grid.frame(top: top))
    }
    func cellFrame(_ place: PageTable.Place) -> NSRect? {
        guard let grid = page.grid, let top = editorLayout?.gridTop else { return nil }
        return inView(grid.frame(of: place, top: top))
    }
    private func inView(_ rect: NSRect) -> NSRect {
        rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    /// The cell at a point of the view, if the open table is there.
    func cell(at point: NSPoint) -> PageTable.Place? {
        guard let grid = page.grid, let top = editorLayout?.gridTop, gridFrame?.contains(point) == true else {
            return nil
        }
        let origin = textContainerOrigin
        return grid.place(at: NSPoint(x: point.x - origin.x, y: point.y - origin.y), top: top)
    }

    // MARK: Going in

    /// The caret in a cell of the table just opened: where it is already, or where a key moved it to from `from`. ↑ and
    /// ↓ take it to the cell over or under it, ← to the last one and → to the first.
    func enterTable(from: Int?) {
        guard let table = page.map.table, let first = table.places.first, let last = table.places.last else { return }
        let range = selectedRange(), isUnder = from.map { $0 > NSMaxRange(table.range) } ?? false
        guard range.length > 0 || table.cell(at: range.location) == nil else { return }
        if range.length > 0 { return settleCaret() }
        guard let cell = table[isUnder ? last : first], let caret = from.map({ caretRect(at: $0) }) else {
            return put(NSRange(location: table[first]?.words.location ?? range.location, length: 0))
        }
        let edge = isUnder ? NSMaxRange(cell.words) : cell.words.location
        guard !page.isPlaced, let editorLayout, let container = textContainer else {
            return put(NSRange(location: edge, length: 0))
        }
        let point = NSPoint(x: caret.minX - textContainerOrigin.x, y: editorLayout.cellCaret(at: edge)?.midY ?? 0)
        put(NSRange(location: editorLayout.place(at: point, in: container), length: 0))
    }

    /// Opens something drawn whole for a click at `point`: a table's caret goes to the cell clicked.
    func open(_ object: (row: PageMap.Row, picture: PagePicture?, frame: NSRect), at point: NSPoint) {
        window?.makeFirstResponder(self)
        let onScreen = object.frame.minY - visibleRect.minY
        open(object.row)
        // What was open above it has closed: what was clicked stays under the pointer.
        let top = (gridFrame ?? lineRect(at: object.row.text.location)).minY - onScreen
        if abs(top - visibleRect.minY) > page.look.sizes.line { scroll(NSPoint(x: visibleRect.minX, y: top)) }
        guard let frame = gridFrame, let editorLayout, let container = textContainer else {
            return setSelectedRange(NSRange(location: object.row.text.location, length: 0))
        }
        // The columns are a little wider than they were drawn.
        let x = frame.minX + (point.x - object.frame.minX) * frame.width / max(1, object.frame.width)
        let origin = textContainerOrigin, at = NSPoint(x: x - origin.x, y: point.y - origin.y)
        setSelectedRange(NSRange(location: editorLayout.place(at: at, in: container), length: 0))
        settleCaret()
    }

    // MARK: Keys

    /// ↑ and ↓ in a table: a line of the cell, then the cell over or under it, then out of the table. Beside something
    /// drawn whole they go into it.
    func stepLine(_ selector: Selector) -> Bool {
        let isDown = selector == #selector(moveDown(_:)), range = selectedRange()
        guard isDown || selector == #selector(moveUp(_:)) else { return false }
        let from = isDown ? NSMaxRange(range) : range.location
        guard let table = page.map.table, let editorLayout, let container = textContainer,
            table.cell(at: from) != nil
        else { return stepToDrawn(from, down: isDown) }
        guard let place = table.place(at: from), let cell = table[place], let caret = editorLayout.cellCaret(at: from),
            let edge = editorLayout.cellCaret(at: isDown ? NSMaxRange(cell.words) : cell.words.location)
        else { return false }
        var point = NSPoint(x: caret.minX, y: caret.midY + (isDown ? page.look.sizes.line : -page.look.sizes.line))
        if abs(edge.midY - caret.midY) < 1 {   // on the cell's last line, or its first
            guard let next = table.beside(place, down: isDown).flatMap({ table[$0] }) else {
                leaveTable(down: isDown, x: caret.minX + textContainerOrigin.x)
                return true
            }
            let line = editorLayout.cellCaret(at: isDown ? next.words.location : NSMaxRange(next.words))
            point.y = line?.midY ?? point.y
        }
        put(NSRange(location: editorLayout.place(at: point, in: container), length: 0))
        return true
    }

    private func leaveTable(down: Bool, x: CGFloat) {
        guard let table = page.map.table else { return }
        let index = page.map.row(at: table.range.location) + (down ? 1 : -1)
        guard page.map.rows.indices.contains(index) else { return }
        let row = page.map.rows[index], line = lineRect(at: down ? row.text.location : NSMaxRange(row.text))
        page.from = selectedRange()
        let at = page.isDrawn(row) ? nil : characterIndexForInsertion(at: NSPoint(x: x, y: line.midY))
        put(NSRange(location: at ?? row.text.location, length: 0))
        page.from = nil
    }

    /// The line of what's drawn whole has no width: from the middle of a longer one the text view would go past it.
    private func stepToDrawn(_ from: Int, down: Bool) -> Bool {
        let index = page.map.row(at: from), row = page.map.rows[index], next = index + (down ? 1 : -1)
        guard page.map.rows.indices.contains(next), page.isDrawn(page.map.rows[next]),
            abs(lineRect(at: from).minY - lineRect(at: down ? NSMaxRange(row.text) : row.text.location).minY) < 1
        else { return false }
        page.from = selectedRange()
        put(NSRange(location: page.map.rows[next].text.location, length: 0))
        page.from = nil
        return true
    }

    /// The caret at the start or the end of its line, which in a table is a line of its cell.
    func stepToEdge(_ selector: Selector) -> Bool {
        guard let (isEnd, extends) = Self.lineEdges[selector], let lm = layoutManager else { return false }
        let range = selectedRange(), from = isEnd ? NSMaxRange(range) : range.location
        guard let cell = writer.cell(at: from) else { return false }
        var glyphs = NSRange()
        lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: min(from, length - 1)), effectiveRange: &glyphs)
        let line = NSIntersectionRange(lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil), cell.words)
        var to = isEnd ? NSMaxRange(line) : line.location
        if line.length == 0 { to = from }
        // Past the space a line breaks at, the caret would be on the next one.
        if isEnd, to < NSMaxRange(cell.words) { to -= 1 }
        let anchor = extends ? (isEnd ? range.location : NSMaxRange(range)) : to
        put(NSRange(location: min(anchor, to), length: abs(anchor - to)))
        return true
    }
    private static let lineEdges: [Selector: (isEnd: Bool, extends: Bool)] = [
        #selector(moveToBeginningOfLine(_:)): (false, false), #selector(moveToEndOfLine(_:)): (true, false),
        #selector(moveToLeftEndOfLine(_:)): (false, false), #selector(moveToRightEndOfLine(_:)): (true, false),
        #selector(moveToBeginningOfParagraph(_:)): (false, false), #selector(moveToEndOfParagraph(_:)): (true, false),
        #selector(moveToBeginningOfLineAndModifySelection(_:)): (false, true),
        #selector(moveToEndOfLineAndModifySelection(_:)): (true, true),
        #selector(moveToLeftEndOfLineAndModifySelection(_:)): (false, true),
        #selector(moveToRightEndOfLineAndModifySelection(_:)): (true, true),
        #selector(moveToBeginningOfParagraphAndModifySelection(_:)): (false, true),
        #selector(moveToEndOfParagraphAndModifySelection(_:)): (true, true)
    ]

    /// Selects `range` out of hidden marks, with it on screen.
    private func put(_ range: NSRange) {
        let (settles, isPlaced) = (page.settles, page.isPlaced)
        (page.settles, page.isPlaced) = (true, false)
        setSelectedRange(range)
        (page.settles, page.isPlaced) = (settles, isPlaced)
        scrollRangeToVisible(selectedRange())
    }

    /// Where an input method puts its window: at the caret, also at a cell's start.
    public override func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard page.isOn, let window, let caret = editorLayout?.cellCaret(at: range.location) else {
            return super.firstRect(forCharacterRange: range, actualRange: actualRange)
        }
        actualRange?.pointee = range
        return window.convertToScreen(convert(inView(caret), to: nil))
    }

    // MARK: Rows and columns

    /// Changes the open table's rows or columns.
    func change(table change: PageTable.Change) {
        make(writer.change(table: change))
        window?.makeFirstResponder(self)
    }

    /// What can be done with the row and the column of a cell. What can't is there too, in grey.
    func addCellItems(to menu: NSMenu, for place: PageTable.Place) {
        let writer = writer, was = string
        func add(_ title: String, _ change: PageTable.Change) {
            let item = menu.add(title) { [weak self] in
                guard let self, string == was else { return NSSound.beep() }
                self.change(table: change)
            }
            if writer.change(table: change) == nil { item.action = nil }
        }
        menu.addItem(.separator())
        add(String(localized: "Move Row Up"), .moveRow(place, down: false))
        add(String(localized: "Move Row Down"), .moveRow(place, down: true))
        add(String(localized: "Move Column Left"), .moveColumn(place, right: false))
        add(String(localized: "Move Column Right"), .moveColumn(place, right: true))
        menu.addItem(.separator())
        add(String(localized: "Delete Row"), .deleteRow(place))
        add(String(localized: "Delete Column"), .deleteColumn(place))
    }
}

extension EditorLayoutManager {
    /// Where a caret put at a point stands: before the character there, or after it past its middle.
    fileprivate func place(at point: NSPoint, in container: NSTextContainer) -> Int {
        var part: CGFloat = 0
        let at = characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: &part)
        guard part > 1 / 2, let text = textStorage?.string as NSString?, at < text.length else { return at }
        return NSMaxRange(text.rangeOfComposedCharacterSequence(at: at))
    }
}
