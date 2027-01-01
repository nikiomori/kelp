import CoreBasics
import Foundation

/// Keys in the open table (`PageMap.table`). A cell's words are written as a paragraph's are, on their own, and stay on
/// one line: a line break typed there is a space, and a bar gets the backslash that keeps it from ending the cell.
extension PageWriter {
    /// The cell whose words `location` is in or at an edge of.
    public func cell(at location: Int) -> PageTable.Cell? { map.table?.cell(at: location) }

    /// The cells with some of their words in `selection`; none when it goes out of the table.
    func cells(in selection: NSRange) -> [PageTable.Cell] {
        guard let table = map.table, selection.location >= table.range.location,
            NSMaxRange(selection) <= NSMaxRange(table.range)
        else { return [] }
        return table.cells.filter { NSIntersectionRange($0.words, selection).length > 0 }
    }

    /// Writes in a cell's own words.
    private func writer(_ cell: PageTable.Cell) -> PageWriter {
        let words = cell.words, by = -words.location, whole = NSRange(location: 0, length: words.length)
        var inside = PageMap()
        inside.rows = [PageMap.Row(range: whole, text: whole, kind: .text)]
        inside.spans = map.spans(in: words).map {
            PageMap.Span(range: $0.range.moved(by), inner: $0.inner.moved(by), style: $0.style)
        }
        inside.hidden = map.hidden.map { NSIntersectionRange($0, words) }.filter { $0.length > 0 }.map { $0.moved(by) }
        return PageWriter(text.substring(with: words), inside, isCell: true)
    }

    /// What `change` does at `caret` in the words of its cell. Nil when it isn't in one; a nil edit is the text view's
    /// own typing.
    func inCell(_ caret: Int, _ change: (PageWriter, Int) -> Edit?) -> Edit?? {
        guard let cell = cell(at: caret) else { return nil }
        let by = cell.words.location
        return .some(change(writer(cell), caret - by).map { $0.moved(by) })
    }

    func typeInCell(_ words: String, at caret: Int, typing: [PageMap.Style]?) -> Edit?? {
        let line = words.replacing(/\s*(?:\r\n|\n)\s*/, with: " ").replacing("|", with: "\\|")
        guard let made = inCell(caret, { $0.type(line, at: $1, typing: typing) }) else { return nil }
        guard made == nil, line != words else { return .some(made) }
        return Edit(NSRange(location: caret, length: 0), line, caret: caret + line.utf16.count)
    }

    /// A selection in the table deleted: the cells stay, without those words.
    func deleteInCells(_ range: NSRange) -> Edit? {
        let cells = cells(in: range)
        guard let first = cells.first, let last = cells.last else {
            let isInside = map.table.map { NSIntersectionRange($0.range, range) == range } == true
            return isInside ? Edit(NSRange(location: range.location, length: 0), "", caret: range.location) : nil
        }
        let whole = NSUnionRange(first.words, last.words)
        var made = text.substring(with: whole) as NSString, caret = whole.location
        for cell in cells.reversed() {
            let part = NSIntersectionRange(cell.words, range).moved(-cell.words.location)
            guard let edit = writer(cell).delete(part) else { continue }
            made =
                made.replacingCharacters(
                    in: edit.range.moved(cell.words.location - whole.location), with: edit.text) as NSString
            caret = edit.selection.location + cell.words.location
        }
        return Edit(whole, made as String, caret: caret)
    }

    /// A selection in one cell, with the styles it cuts through closed.
    func markdownInCell(_ range: NSRange) -> String? {
        guard let cell = cell(at: range.location), NSMaxRange(range) <= NSMaxRange(cell.words) else { return nil }
        return writer(cell).markdown(range.moved(-cell.words.location)).replacing("\\|", with: "|")
    }

    // MARK: From cell to cell

    /// Tab: the end of the next cell's words, and past the last one a new row. ⇧Tab: the cell before.
    func toCell(after selection: NSRange, back: Bool) -> Edit? {
        guard let table = map.table, let place = table.place(at: selection.location) else { return nil }
        guard let next = table.next(place, back: back) else { return back ? stay(in: place) : change(table: .addRow) }
        return stay(in: next)
    }

    /// Return: the cell under, and past the last row the paragraph after the table.
    func under(_ caret: Int) -> Edit? {
        guard let table = map.table, let place = table.place(at: caret) else { return nil }
        if let under = table.beside(place, down: true) { return stay(in: under) }
        let index = map.row(at: table.range.location), end = NSMaxRange(table.range)
        guard index + 1 < map.rows.count, map.rows[index + 1].kind.isWords else {
            return Edit(NSRange(location: end, length: 0), "\n\n" + (isFollowed(end) ? "\n" : ""), caret: end + 2)
        }
        let next = map.rows[index + 1].text.location
        return Edit(NSRange(location: next, length: 0), "", caret: next)
    }

    /// The caret at the end of a cell's words.
    private func stay(in place: PageTable.Place) -> Edit? {
        guard let cell = map.table?[place] else { return nil }
        let end = inside(cell, NSMaxRange(cell.words))
        return Edit(NSRange(location: end, length: 0), "", caret: end)
    }

    private func inside(_ cell: PageTable.Cell, _ location: Int, from: Int? = nil) -> Int {
        let by = cell.words.location
        return writer(cell).settled(location - by, from: from.map { $0 - by }) + by
    }

    /// Where a caret put at `location` in the table stands: in a cell's words. Moved out of one, it goes on to the next
    /// cell, or out of the table.
    func settledInTable(_ location: Int, from: Int?) -> Int? {
        guard let table = map.table else { return nil }
        let index = map.row(at: table.range.location), end = NSMaxRange(table.range)
        guard location >= table.range.location, location <= end || NSLocationInRange(location, map.rows[index].range)
        else { return nil }
        if let cell = table.cell(at: location) {
            let to = inside(cell, location, from: from.flatMap { table.cell(at: $0) == cell ? $0 : nil })
            guard let from, from != location, to == from else { return to }
        }
        guard let from, from != location else {
            guard let cell = table.place(at: min(location, end)).flatMap({ table[$0] }) else { return location }
            return inside(cell, location < cell.words.location ? cell.words.location : NSMaxRange(cell.words))
        }
        if location > from {
            if let next = table.cells.first(where: { $0.words.location >= location }) { return next.words.location }
            return index + 1 < map.rows.count ? map.rows[index + 1].text.location : from
        }
        if let last = table.cells.last(where: { NSMaxRange($0.words) <= location }) {
            return inside(last, NSMaxRange(last.words))
        }
        return index > 0 ? self.end(of: index - 1) : from
    }

    // MARK: Rows and columns

    /// The table with a row or a column added, gone or moved; nil when it can't be. Only the lines that change are
    /// written again.
    public func change(table change: PageTable.Change) -> Edit? {
        guard let table = map.table, let made = table.changed(change, in: text) else { return nil }
        let isItem = map.rows[map.row(at: table.range.location)].marker != nil, string = made.text as NSString
        let new = PageTable(string, NSRange(location: 0, length: string.length), isItem: isItem)
        let end = new?[made.caret].map { NSMaxRange($0.words) } ?? 0
        return Edit(table.range, made.text, caret: table.range.location + end)
    }
}

extension PageWriter.Edit {
    fileprivate func moved(_ by: Int) -> Self {
        var edit = self
        edit.range = range.moved(by)
        edit.selection = selection.moved(by)
        return edit
    }
}

extension PageTable {
    /// Rows are counted with the head as 0, which stays where it is.
    public enum Change: Equatable, Sendable {
        case addRow, addColumn, deleteRow(Place), deleteColumn(Place)
        case moveRow(Place, down: Bool), moveColumn(Place, right: Bool)
    }

    /// The table's text after `change`, and the cell the caret goes to.
    func changed(_ change: Change, in text: NSString) -> (text: String, caret: Place)? {
        var made = lines.map { text.substring(with: $0.range) }
        let caret: Place
        switch change {
        case .addRow:
            made.append(line(1, in: text, emptyRow))
            caret = Place(row: rows.count, column: 0)
        case .deleteRow(let place):
            guard place.row > 0, rows.indices.contains(place.row) else { return nil }
            made.remove(at: place.row + 1)
            caret = Place(row: min(place.row, rows.count - 2), column: place.column)
        case .moveRow(let place, let down):
            let to = place.row + (down ? 1 : -1)
            guard place.row > 0, to > 0, rows.indices.contains(to) else { return nil }
            made.swapAt(place.row + 1, to + 1)
            caret = Place(row: to, column: place.column)
        case .addColumn:
            let rule = lines[1].cells.last.map { $0.words.location > $0.inside.location } == true ? " --- " : "---"
            made = everyLine(in: text) { $0.insert($1 ? rule : rule.replacing("-", with: " "), at: columns) }
            caret = Place(row: 0, column: columns)
        case .deleteColumn(let place):
            guard columns > 1, place.column < columns else { return nil }
            made = everyLine(in: text) { cells, _ in cells.remove(at: place.column) }
            caret = Place(row: place.row, column: min(place.column, columns - 2))
        case .moveColumn(let place, let right):
            let to = place.column + (right ? 1 : -1)
            guard to >= 0, to < columns, place.column < columns else { return nil }
            made = everyLine(in: text) { cells, _ in cells.swapAt(place.column, to) }
            caret = Place(row: place.row, column: to)
        }
        let end = NSMaxRange(lines[0].range)
        let lineBreak = text.substring(with: NSRange(location: end, length: lines[1].range.location - end))
        return (made.joined(separator: lineBreak), caret)
    }

    /// Each line with its cells changed, a short one filled up first. The second argument says it's the line under the
    /// head.
    private func everyLine(in text: NSString, _ change: (inout [String], Bool) -> Void) -> [String] {
        lines.indices.map { index in
            var cells = lines[index].cells.map { text.substring(with: $0.inside) }
            cells += Array(repeating: "  ", count: max(0, columns - cells.count))
            change(&cells, index == 1)
            return line(index, in: text, cells)
        }
    }

    /// The marks line `index` starts with, and `cells` between bars.
    private func line(_ index: Int, in text: NSString, _ cells: [String]) -> String {
        let line = lines[index]
        let lead = NSRange(location: line.range.location, length: line.start - line.range.location)
        return text.substring(with: lead) + "|" + cells.joined(separator: "|") + "|"
    }

    /// Cells for a new row: as wide as the others when the text has its columns lined up.
    private var emptyRow: [String] {
        let widths = lines[0].cells.map(\.inside.length)
        let isLinedUp = lines.allSatisfy { $0.cells.map(\.inside.length) == widths }
        return widths.map { String(repeating: " ", count: isLinedUp ? max(2, $0) : 2) }
    }
}
