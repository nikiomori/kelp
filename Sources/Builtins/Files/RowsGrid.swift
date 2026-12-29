import AppKit
import Core
import DesignKit
import EditorKit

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
    /// Where the values of the column last sorted by come.
    private var places = RowsOrder()
    /// A long column's order on its way, found off the main thread. The rows stay where they are until then.
    private(set) var sorting: (column: Int, task: Task<Void, Never>)? { didSet { oldValue?.task.cancel() } }
    /// Whether that order came while a cell was typed in: the rows move once the cell is left.
    private var sortsWhenLeft = false
    /// Whether the rows of a tie stay as they are shown, as after a click on a head. Else they are as in the file.
    private var keepsTies = false
    /// Whether the columns are being placed: the head they are sorted by moves too, and the rows come after.
    private var isPlacing = false
    /// Called when a cell got another value, with its place in `rows` and its row as it was.
    var onEdit: (_ value: String, _ row: Int, _ column: Int, _ was: [String]) -> Void = { _, _, _, _ in }
    /// Called when the cell typed in was left, with another value (after `onEdit`) or without, for no other cell.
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
        let names = Self.names(rows), isSame = names == table.tableColumns.map(\.title), was = self.rows, shown = order
        if !isSame { placeColumns(names) }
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
        keepsTies = false
        if !sort() { order = Self.kept(shown, of: was, in: rows) }
        if isSame { refill() } else { table.reloadData() }
        empty.show(
            names.isEmpty ? String(localized: "No Columns") : nil, symbol: "tablecells",
            text: String(localized: "Its first line names the columns, separated by commas."))
        onRows()
    }

    /// The order `shown` of the rows `was`, for `rows`, which they are now: each stays where it is, and those put in
    /// come last. While none is shown yet it's empty: a table that opens sorted stays blank rather than show twice.
    private static func kept(_ shown: [Int], of was: [[String]], in rows: [[String]]) -> [Int] {
        guard !shown.isEmpty else { return [] }
        let past = NextEdit.shared(Array(was.dropFirst()), Array(rows.dropFirst()))?.end ?? 0, new = was.count - past
        return shown.compactMap { moved($0, from: was.count, to: rows.count, past: past) }
            + Array(new..<max(new, rows.count - past))
    }

    /// Where an item of `from` is among `to`, some put in or taken out before the last `past` of them; nil if it went.
    private static func moved(_ index: Int, from: Int, to: Int, past: Int) -> Int? {
        index >= from - past ? index + to - from : index < to - past ? index : nil
    }

    /// Names the columns `names`. A column comes or goes at the table's end, as widths are kept by a column's place:
    /// the widths of those past the one that did, and the order when it is by one of them, move to where they are now.
    /// Limit: a column put in beside one of the same name is taken for the later of the two.
    private func placeColumns(_ names: [String]) {
        isPlacing = true
        defer { isPlacing = false }
        let was = table.tableColumns.map(\.title), widths = table.tableColumns.map(\.width)
        let past = NextEdit.shared(was, names)?.end ?? 0
        for (index, name) in names.enumerated() {
            if index >= was.count {
                let made = NSTableColumn(identifier: .init(String(index)))
                made.sortDescriptorPrototype = NSSortDescriptor(key: String(index), ascending: true)
                table.addTableColumn(made)
            }
            let column = table.tableColumns[index]
            column.title = name
            // Once it is in the table, which keeps a width when it changes.
            let old = Self.moved(index, from: names.count, to: was.count, past: past)
            column.width = old.map { widths[$0] } ?? Metrics.popoverWidth / 2
        }
        for column in table.tableColumns.dropFirst(names.count).reversed() { table.removeTableColumn(column) }
        table.headerView?.needsDisplay = true
        if table.columnAutoresizingStyle != .noColumnAutoresizing { table.sizeToFit() }
        // After the columns, which it restores, and once: again it would put the widths kept back.
        if !table.autosaveTableColumns { table.autosaveTableColumns = table.autosaveName != nil }
        guard !was.isEmpty, let by = table.sortDescriptors.first, let column = by.key.flatMap(Int.init) else { return }
        let now = Self.moved(column, from: was.count, to: names.count, past: past)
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
    nonisolated static func number(_ cell: String) -> Double? {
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

    /// The indexes in `rows` of the rows shown at `shown`.
    func indexes(shown: IndexSet) -> IndexSet {
        IndexSet(shown.compactMap { order.indices.contains($0) ? order[$0] : nil }.sorted())
    }

    /// The rows at `indexes` in `rows`, those there are.
    func rows(at indexes: IndexSet) -> [[String]] { indexes.compactMap { rows.indices.contains($0) ? rows[$0] : nil } }

    /// Adds an empty row at the end, chosen and in view.
    func addRow() {
        if order.isEmpty { order = Array(rows.indices.dropFirst()) }   // it was blank until sorted
        rows.append(Array(repeating: "", count: rows.first?.count ?? 1))
        order.append(rows.count - 1)
        table.reloadData()
        table.scrollRowToVisible(order.count - 1)
        table.selectRowIndexes([order.count - 1], byExtendingSelection: false)
        onRows()
    }

    /// Deletes the rows at `gone` in `rows`. The others stay in the order they are shown in.
    func delete(_ gone: IndexSet) {
        let gone = Set(gone)
        var left: [[String]] = [], now: [Int?] = []
        for (index, row) in rows.enumerated() {
            now.append(gone.contains(index) ? nil : left.count)
            if !gone.contains(index) { left.append(row) }
        }
        rows = left
        order = order.compactMap { now[$0] }
        refill()
        onRows()
    }

    /// Fills the rows on screen again where they are. None stays chosen, as another row may be in its place now, and
    /// the next ⌫ would delete that one.
    private func refill() {
        table.deselectAll(nil)
        table.refillRows()
    }

    /// Keeps what is being typed in a cell, when the grid is read before the cell is left.
    func commit() { if isTyping { table.window?.makeFirstResponder(table) } }

    /// Puts `order` in that of the head clicked. Returns false, and leaves it, while a long column's is on its way.
    private func sort() -> Bool {
        sortsWhenLeft = false
        let by = table.sortDescriptors.first, column = by?.key.flatMap(Int.init)
        if sorting?.column != column { sorting = nil }
        guard let by, let column else { return true }
        let cells = rows.map { column < $0.count ? $0[column] : "" }
        if places.sort(&order, by: cells, ascending: by.ascending) {
            sorting = nil
            return true
        }
        // One on its way isn't started over, as a file written again and again would never be sorted. The rows that
        // came since find their places once it is there.
        guard sorting == nil else { return false }
        let known = places
        let task = Task { [weak self] in
            let found = await known.placing(cells)
            guard !Task.isCancelled, let self else { return }
            (places, sorting) = (found, nil)
            if isTyping { sortsWhenLeft = true } else { showSorted(isFound: true) }
        }
        sorting = (column, task)
        return false
    }

    /// Sorts the rows shown. One chosen stays so and in view, wherever it is from then on. A table that was blank until
    /// an order is found shows its rows then in any case: written anew all the time, it would stay blank.
    private func showSorted(isFound: Bool = false) {
        commit()   // the cell typed in shows another row next
        let shown = order, chosen = indexes(shown: table.selectedRowIndexes)
        let isInView = Range(table.rows(in: table.visibleRect)).map(table.selectedRowIndexes.intersects) ?? false
        if !keepsTies { order = Array(rows.indices.dropFirst()) }
        guard sort() || isFound && shown.isEmpty else { return order = shown }
        refill()
        if !chosen.isEmpty {
            let now = IndexSet(order.indices.filter { chosen.contains(order[$0]) })
            table.selectRowIndexes(now, byExtendingSelection: false)
            if isInView, let first = now.first { table.scrollRowToVisible(first) }
        }
        onRows()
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
        defer { left() }
        let shown = table.row(for: field), value = field.stringValue, column = field.tag
        guard order.indices.contains(shown) else { return }
        let row = order[shown], was = rows[row]
        guard value != (column < was.count ? was[column] : "") else { return }   // clicked in and out
        set(value, row: row, column: column)
        onEdit(value, row, column, was)
    }

    /// Esc leaves a cell too, and tells of it nowhere else.
    func control(_: NSControl, textView _: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(NSResponder.cancelOperation(_:)) { left() }
        return false
    }

    /// A cell was left. What waited for that goes on once the keys are where they go next, unless that's another cell.
    private func left() {
        Task { [weak self] in
            guard let self else { return }
            if !marked.isEmpty { fillCells() }   // the typing took the cell's marks off
            guard !isTyping else { return }
            onLeave()
            if sortsWhenLeft { showSorted() }
        }
    }

    func tableView(_: NSTableView, sortDescriptorsDidChange _: [NSSortDescriptor]) {
        guard !isPlacing else { return }
        table.deselectAll(nil)
        keepsTies = !order.isEmpty
        showSorted()
    }
}
