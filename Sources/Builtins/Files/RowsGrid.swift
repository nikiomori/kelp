import AppKit
import DesignKit

/// Rows of text (a CSV's, a chart's numbers) on the databases' grid (`GridTable`): a cell is typed over, the names
/// head the columns, a column of numbers is right-aligned in digits that line up, rows grow with Text size, and the
/// columns' widths are kept by `autosave`. A head's click sorts the rows shown, not `rows`. Cells past the names have
/// columns too, without one. With no columns it says so.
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
    private let editable: Bool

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

    /// Shows `rows`, the names first, keeping the columns when the names are the same.
    func show(_ rows: [[String]]) {
        let names = Self.names(rows)
        if names != table.tableColumns.map(\.title) {
            for column in table.tableColumns.reversed() { table.removeTableColumn(column) }
            for (i, name) in names.enumerated() {
                let column = NSTableColumn(identifier: .init(String(i)))
                column.title = name
                column.width = Metrics.popoverWidth / 2
                column.sortDescriptorPrototype = NSSortDescriptor(key: String(i), ascending: true)
                table.addTableColumn(column)
            }
            table.autosaveTableColumns = table.autosaveName != nil   // after the columns, which it restores
            if table.columnAutoresizingStyle != .noColumnAutoresizing { table.sizeToFit() }
        }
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
    }

    /// Adds an empty row at the end.
    func addRow() {
        rows.append(Array(repeating: "", count: rows.first?.count ?? 1))
        order.append(rows.count - 1)
        table.reloadData()
    }

    /// Deletes the rows shown at `shown`.
    func delete(shown: IndexSet) {
        let gone = Set(shown.compactMap { order.indices.contains($0) ? order[$0] : nil })
        rows = rows.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
        order = Array(rows.indices.dropFirst())
        sort()
        table.reloadData()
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
        let cells = rows[order[row]]
        let cell = table.makeView(withIdentifier: Self.cellId, owner: nil) as? NSTableCellView ?? newCell()
        cell.textField?.stringValue = columnIndex < cells.count ? cells[columnIndex] : ""
        cell.textField?.font = numeric.contains(columnIndex) ? .uiDigits(TextSize.row) : .ui(TextSize.row)
        cell.textField?.alignment = numeric.contains(columnIndex) ? .right : .left
        cell.textField?.tag = columnIndex
        return cell
    }

    private static let cellId = NSUserInterfaceItemIdentifier("rows.cell")
    /// A cell to type over, which the table gives back for another value once it's scrolled out of view.
    private func newCell() -> NSTableCellView {
        // Not `NSTextField(string:)`, which measures the field with its border: most of what a cell took.
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.isEditable = editable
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
        defer { onLeave() }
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
    }
}
