import AppKit
import Core
import DesignKit

/// Rows of text (a CSV's, a chart's numbers) on the databases' grid (`GridTable`): a cell is typed over, the names
/// head the columns, a column of numbers is right-aligned in digits that line up, rows grow with Text size, and the
/// columns' widths are kept by `autosave`. A head's click sorts the rows shown, not `rows`. Cells past the names have
/// columns too, without one. With no columns it says so. What ⌘F looks for (`RowsFind`) is marked in the cells.
@MainActor
final class RowsGrid: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    let table = GridTable(), scroll = NSScrollView(), area = NSView()
    private let empty = EmptyStateView()
    /// The rows, the names first.
    private(set) var rows: [[String]] = []
    /// The rows in the order shown: indexes into `rows`, never the names'.
    private(set) var order: [Int] = []
    /// The columns of numbers, by index.
    private var numeric = Set<Int>()
    /// Called when a cell got another value, with its place in `rows` and its row as it was.
    var onEdit: (_ value: String, _ row: Int, _ column: Int, _ was: [String]) -> Void = { _, _, _, _ in }
    /// Called when a cell typed in was left, with another value (after `onEdit`) or without.
    var onLeave: () -> Void = {}
    /// Called when a cell, the rows or the order they are shown in are others.
    var onRows: () -> Void = {}
    /// The words marked in every cell that has them, and the match among them marked more strongly.
    private var marked = "", strong: RowsMatch?
    /// Whether anything was ever marked, so a cell used again may still hold a mark.
    private var hasMarked = false
    /// Whether a cell can be typed over. The cells on show follow it once the rows are shown again.
    var editable: Bool

    /// `fits`: the columns share the grid's width (a sheet), rather than keeping their own and scrolling (a tab).
    init(autosave: String?, fits: Bool = false, editable: Bool = true) {
        self.editable = editable
        super.init()
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = false
        table.columnAutoresizingStyle = fits ? .uniformColumnAutoresizingStyle : .noColumnAutoresizing
        table.gridStyleMask = []   // the rows draw the columns' lines (GridRowView)
        table.style = .plain
        table.rowHeight = TextSize.of(Metrics.row)
        table.autosaveName = autosave
        scroll.documentView = table
        scroll.automaticallyAdjustsContentInsets = false   // under the tab's bars, not the window's title
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        area.pin(scroll)
        empty.place(in: area)
    }

    /// Shows `rows`, the names first. The columns keep their widths, and the rows their order.
    func show(_ rows: [[String]]) {
        let names = Self.names(rows)
        if names != table.tableColumns.map(\.title) { placeColumns(names) }
        self.rows = rows
        // Limit: a column is of numbers by its first rows, as looking through a million takes the main thread.
        numeric = Set(
            names.indices.filter { column in
                let cells = rows.dropFirst().prefix(1000).compactMap {
                    column < $0.count && !$0[column].isEmpty ? $0[column] : nil
                }
                return !cells.isEmpty && cells.allSatisfy { Self.number($0) != nil }
            })
        for (i, column) in table.tableColumns.enumerated() {
            column.headerCell.alignment = numeric.contains(i) ? .right : .left
        }
        order = Array(rows.indices.dropFirst())
        sort()
        table.reloadData()
        empty.show(
            names.isEmpty ? String(localized: "No Columns") : nil, symbol: "tablecells",
            text: String(localized: "Its first line names the columns, separated by commas."))
        onRows()
    }

    /// Names the columns `names`. A column comes or goes at the table's end, as widths are kept by a column's place:
    /// the widths of those past the one that did, and the order when it is by one of them, move to where they are now.
    /// Limit: a column put in beside one of the same name is taken for the later of the two.
    private func placeColumns(_ names: [String]) {
        let was = table.tableColumns.map(\.title), widths = table.tableColumns.map(\.width)
        let start = zip(was, names).prefix { $0 == $1 }.count
        let past = zip(was.dropFirst(start).reversed(), names.dropFirst(start).reversed()).prefix { $0 == $1 }.count
        /// Where a column of `from` columns is among `to`; nil when it isn't one of them.
        func moved(_ column: Int, from: Int, to: Int) -> Int? {
            column >= from - past ? column + to - from : column < to - past ? column : nil
        }
        for (index, name) in names.enumerated() {
            if index >= was.count {
                let made = NSTableColumn(identifier: .init(String(index)))
                made.sortDescriptorPrototype = NSSortDescriptor(key: String(index), ascending: true)
                table.addTableColumn(made)
            }
            let column = table.tableColumns[index]
            column.title = name
            // Once it is in the table, which keeps a width when it changes.
            column.width = moved(index, from: names.count, to: was.count).map { widths[$0] } ?? Metrics.popoverWidth / 2
        }
        for column in table.tableColumns.dropFirst(names.count).reversed() { table.removeTableColumn(column) }
        table.headerView?.needsDisplay = true
        if table.columnAutoresizingStyle != .noColumnAutoresizing { table.sizeToFit() }
        // After the columns, which it restores, and once: again it would put the widths kept back.
        if !table.autosaveTableColumns { table.autosaveTableColumns = table.autosaveName != nil }
        guard !was.isEmpty, let by = table.sortDescriptors.first, let column = by.key.flatMap(Int.init) else { return }
        let now = moved(column, from: was.count, to: names.count)
        guard now != column else { return }
        table.sortDescriptors = now.map { [NSSortDescriptor(key: String($0), ascending: by.ascending)] } ?? []
    }

    /// The columns' names, and an empty one for each column past them that has something in it.
    private nonisolated static func names(_ rows: [[String]]) -> [String] {
        let names = rows.first ?? []
        let wide = rows.lazy.filter { $0.count > names.count }.compactMap { $0.lastIndex { !$0.isEmpty } }.max() ?? 0
        return names + Array(repeating: "", count: max(0, wide + 1 - names.count))
    }

    /// The number a cell holds. "nan" and "inf", which Swift reads as numbers, are words here.
    private nonisolated static func number(_ cell: String) -> Double? {
        Double(cell).flatMap { $0.isFinite ? $0 : nil }
    }

    /// Whether a cell is being typed in.
    var isTyping: Bool {
        ((table.window?.firstResponder as? NSTextView)?.delegate as? NSTextField)?.delegate === self
    }

    /// Changes cell `column` of row `row` (an index into `rows`).
    func set(_ value: String, row: Int, column: Int) {
        guard rows.indices.contains(row) else { return }
        while rows[row].count <= column { rows[row].append("") }
        rows[row][column] = value
        onRows()
    }

    /// The rows chosen as text to paste into a spreadsheet or a message, in the order shown: every column, a tab
    /// between cells, and a cell with a tab, a quote or a line break in quotes.
    var chosenText: String {
        let chosen = table.selectedRowIndexes.filter { order.indices.contains($0) }.map { rows[order[$0]] }
        let columns = 0..<table.numberOfColumns
        let whole = chosen.map { row in columns.map { $0 < row.count ? row[$0] : "" } }
        return String(DataRows.write(whole, separator: "\t").dropLast())   // the last row's line break
    }

    /// Adds an empty row at the end, chosen and in view.
    func addRow() {
        rows.append(Array(repeating: "", count: rows.first?.count ?? 1))
        order.append(rows.count - 1)
        table.reloadData()
        table.scrollRowToVisible(order.count - 1)
        table.selectRowIndexes([order.count - 1], byExtendingSelection: false)
        onRows()
    }

    /// Deletes the rows shown at `shown`.
    func delete(shown: IndexSet) {
        let gone = Set(shown.compactMap { order.indices.contains($0) ? order[$0] : nil })
        rows = rows.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
        order = Array(rows.indices.dropFirst())
        sort()
        table.reloadData()
        onRows()
    }

    /// Keeps what is being typed in a cell, when the grid is read before the cell is left.
    func commit() { if isTyping { table.window?.makeFirstResponder(table) } }

    /// Puts the rows shown in the order of the head clicked: numbers, then words, and empty cells last either way.
    private func sort() {
        guard let by = table.sortDescriptors.first, let column = by.key.flatMap(Int.init) else { return }
        let cells = rows.map { column < $0.count ? $0[column] : "" }, numbers = cells.map { Self.number($0) }
        order.sort { a, b in
            if cells[a].isEmpty || cells[b].isEmpty { return !cells[a].isEmpty }
            let (first, second) = by.ascending ? (a, b) : (b, a)
            return switch (numbers[first], numbers[second]) {
            case (let one?, let other?): one < other
            case (nil, nil): cells[first].localizedStandardCompare(cells[second]) == .orderedAscending
            case (let one, _): one != nil
            }
        }
    }

    func numberOfRows(in _: NSTableView) -> Int { order.count }

    func tableView(_ tableView: NSTableView, rowViewForRow _: Int) -> NSTableRowView? { GridRowView() }

    /// Draws stripes only where there are rows, none past the last one, as the databases' grid does.
    func tableView(_: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        rowView.backgroundColor = row % 2 == 1 ? NSColor.alternatingContentBackgroundColors.last ?? .clear : .clear
    }

    func tableView(_: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let columnIndex = column.flatMap({ Int($0.identifier.rawValue) }), order.indices.contains(row) else {
            return nil
        }
        let cell = table.makeView(withIdentifier: Self.cellId, owner: nil) as? NSTableCellView ?? newCell()
        if let field = cell.textField { fill(field, shown: row, column: columnIndex) }
        return cell
    }

    private func fill(_ field: NSTextField, shown: Int, column: Int) {
        let cells = rows[order[shown]]
        if hasMarked { field.attributedStringValue = NSAttributedString() }
        field.stringValue = column < cells.count ? cells[column] : ""
        field.font = numeric.contains(column) ? .uiDigits(TextSize.row) : .ui(TextSize.row)
        field.alignment = numeric.contains(column) ? .right : .left
        field.tag = column
        field.isEditable = editable
        if !marked.isEmpty { mark(field, shown: shown, column: column) }
    }

    // MARK: marks

    /// Marks every match of `words` in the cells, and `match` more strongly; no words, no marks.
    func mark(_ words: String, at match: RowsMatch?) {
        (marked, strong) = (words, match)
        hasMarked = hasMarked || !words.isEmpty
        fillCells()
    }

    /// Fills the cells on screen again where they are, all but one typed in, which a reload would take the typing from.
    private func fillCells() {
        table.enumerateAvailableRowViews { [self] _, shown in
            guard order.indices.contains(shown) else { return }
            for column in table.tableColumns.indices {
                let cell = table.view(atColumn: column, row: shown, makeIfNecessary: false) as? NSTableCellView
                guard let field = cell?.textField, field.currentEditor() == nil else { continue }
                fill(field, shown: shown, column: column)
            }
        }
    }

    private func mark(_ field: NSTextField, shown: Int, column: Int) {
        let ranges = RowsMatch.ranges(of: marked, in: field.stringValue)
        guard !ranges.isEmpty else { return }
        let style = NSMutableParagraphStyle()   // styled text ignores the field's own
        style.alignment = field.alignment
        style.lineBreakMode = .byTruncatingTail
        let text = NSMutableAttributedString(
            string: field.stringValue, attributes: [.font: field.font ?? .ui(TextSize.row), .paragraphStyle: style])
        for range in ranges {
            let isStrong = strong?.row == order[shown] && strong?.column == column && strong?.range == range
            text.addAttribute(
                .backgroundColor, value: isStrong ? NSColor.findHighlightColor : .foundMatch, range: range)
            // Dark text on the find colour, as a diff's matches have.
            if isStrong { text.addAttribute(.foregroundColor, value: NSColor.black, range: range) }
        }
        field.attributedStringValue = text
    }

    // MARK: cells

    private static let cellId = NSUserInterfaceItemIdentifier("rows.cell")
    /// A cell to type over, which the table gives back for another value once it's scrolled out of view.
    private func newCell() -> NSTableCellView {
        // Not `NSTextField(string:)`, which measures the field with its border: most of what a cell took.
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.lineBreakMode = .byTruncatingTail
        field.delegate = self
        // The cell holds the field in its middle: a field that fills the row draws its text at the row's top.
        let cell = NSTableCellView()
        cell.identifier = Self.cellId
        cell.textField = field
        field.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
            field.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func controlTextDidEndEditing(_ note: Notification) {
        guard let field = note.object as? NSTextField else { return }
        defer {
            onLeave()
            // The typing took the cell's marks off; they are back once the cell is left.
            if !marked.isEmpty { Task { [weak self] in self?.fillCells() } }
        }
        let shown = table.row(for: field), value = field.stringValue, column = field.tag
        guard order.indices.contains(shown) else { return }
        let row = order[shown], was = rows[row]
        guard value != (column < was.count ? was[column] : "") else { return }   // clicked in and out
        set(value, row: row, column: column)
        onEdit(value, row, column, was)
    }

    func tableView(_: NSTableView, sortDescriptorsDidChange _: [NSSortDescriptor]) {
        commit()   // the cell typed in shows another row next
        table.deselectAll(nil)   // so does a chosen row, and Delete would take that one
        sort()
        table.refillRows()
        onRows()
    }
}
