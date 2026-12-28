import AppKit
import Core
import DesignKit
import KelpKit

/// The rows of the chosen list as a table, as Notion's: each task on one line with its facts in columns (Status,
/// Agent, Files, Edited), under the headings of its groups, which fold. A click shows the task's page beside the
/// table (`TaskPeek`), and a click on a group's name shows the group's; Return does the same, ⌘Return ticks the task,
/// ⇧Return hands it to the last agent, ⌫ removes the chosen ones (asking first), and a right click shows its menu.
/// Files dropped on a row are kept with its task. While a page shows beside it, the table narrows to the names.
@MainActor
final class TaskTable: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    enum Row {
        case heading(Section)
        case task(TaskRow)
        var id: String {
            switch self {
            case .heading(let section): "# " + section.title
            case .task(let row): row.id
            }
        }
    }
    /// A group's heading: its title, its open tasks, and the group's own page when it is one (`TaskGroup`).
    struct Section {
        var title: String, open: Int, page: TaskPage?, rows: [TaskRow]
        /// The tasks of the group an agent proposed and the person hasn't taken yet.
        var proposals: [TaskRow] { rows.filter { $0.task.proposed == true && $0.task.state == .open } }
    }
    enum Column: String, CaseIterable {
        case name, status, agent, files, edited
        var title: String {
            switch self {
            case .name: String(localized: "Name")
            case .status: String(localized: "Status")
            case .agent: String(localized: "Agent")
            case .files: String(localized: "Files")
            case .edited: String(localized: "Edited")
            }
        }
    }
    let table = KeyTable()
    let scroll = NSScrollView()
    private let model: TasksModel
    private(set) var rows: [Row] = []
    /// What a click or Return opens beside the table, and what a dropped file is kept with.
    var onOpen: (TaskPeek.Target) -> Void = { _ in }
    /// The one task chosen now, as ↑ ↓ move: the page beside the table follows it.
    var onChoose: (TaskRow?) -> Void = { _ in }

    init(model: TasksModel) {
        self.model = model
        super.init()
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(String(localized: "Tasks"))
        table.menu = NSMenu()
        table.menu?.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.doubleAction = #selector(doubleClicked)
        table.allowsMultipleSelection = true   // ⌘/⇧-click: several lines, to group (⌥⌘G), close or cancel at once
        table.onReturn = { [weak self] in
            guard let self, let row = chosen else { return }
            let flags = table.returnModifiers
            if flags == .command {
                TaskActions.toggle(model.app, row)
            } else if flags == .shift {
                TaskActions.run(model.app, row)
            } else {
                onOpen(.task(row.id))
            }
        }
        table.onDelete = { [weak self] in
            guard let self else { return }
            let gone = selected.filter(TaskActions.removable)
            guard !gone.isEmpty else { return NSSound.beep() }
            let app = model.app
            Task {
                await TaskActions.remove(
                    app, gone, question: gone.count == 1 ? nil : String(localized: "Remove \(gone.count) tasks?"))
            }
        }
        lay()
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
    }

    /// The columns under their names, the facts as wide as their longest word and the name taking the rest.
    private func lay() {
        table.style = .plain
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.floatsGroupRows = false
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        let font = NSFont.ui(TextSize.caption)
        func width(_ words: [String]) -> CGFloat {
            (words.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0).rounded(.up)
                + 2 * Metrics.gapWide
        }
        let statuses: [TaskStatus] = [.toDo, .proposed, .working, .asks, .failed, .review, .inPR, .done, .cancelled]
        for column in Column.allCases {
            let made = NSTableColumn(identifier: .init(column.rawValue))
            let title = IndentedHeaderCell(textCell: column.title)
            title.indent = column == .name ? Metrics.inset : Metrics.gapWide   // as its rows' cells
            title.font = font
            made.headerCell = title
            switch column {
            case .name: made.resizingMask = .autoresizingMask
            case .status: made.width = width([column.title] + statuses.map(\.word))
            case .agent: made.width = width([column.title])
            case .files: made.width = width([column.title])
            // Its time, or ▶ and ⋯ under the pointer.
            case .edited: made.width = max(width([column.title]), 2 * Metrics.iconButton + Metrics.insetTrailing)
            }
            if column != .name { made.resizingMask = [] }
            table.addTableColumn(made)
        }
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
    }

    /// Shows only the names (a page beside the table) or every column.
    var namesOnly = false {
        didSet {
            for column in table.tableColumns where column.identifier.rawValue != Column.name.rawValue {
                column.isHidden = namesOnly
            }
        }
    }

    func show(_ sections: [(title: String, rows: [TaskRow])]) {
        let chosen = Set(selected.map(\.id)), was = rows.map(\.id)
        rows = sections.flatMap { s -> [Row] in
            let group = s.rows.first.map(\.page).flatMap { $0.group == true ? $0 : nil }
            let section = Section(
                title: s.title, open: s.rows.count { $0.task.state == .open }, page: group, rows: s.rows)
            return [.heading(section)] + (model.folded.contains(s.title) ? [] : s.rows.map(Row.task))
        }
        table.refillRows(was: was, now: rows.map(\.id))
        let again = IndexSet(rows.indices.filter { task(at: $0).map { chosen.contains($0.id) } ?? false })
        table.selectRowIndexes(again, byExtendingSelection: false)
    }

    var chosen: TaskRow? { task(at: table.clickedRow >= 0 ? table.clickedRow : table.selectedRow) }
    /// The chosen lines, in the list's order.
    var selected: [TaskRow] { table.selectedRowIndexes.compactMap(task(at:)) }
    func task(at index: Int) -> TaskRow? {
        guard rows.indices.contains(index), case .task(let row) = rows[index] else { return nil }
        return row
    }
    private func section(at index: Int) -> Section? {
        guard rows.indices.contains(index), case .heading(let section) = rows[index] else { return nil }
        return section
    }

    /// A click on a task shows its page; on a heading's chevron it folds the group, and on a group's name it shows the
    /// group's page.
    @objc private func clicked() {
        let at = table.clickedRow
        if let row = task(at: at) { return onOpen(.task(row.id)) }
        guard let section = section(at: at) else { return }
        let heading = table.view(atColumn: 0, row: at, makeIfNecessary: false) as? TaskHeading
        let point = heading.map { $0.convert(table.window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil) }
        if let page = section.page, let point, !(heading?.onChevron(point) ?? false) {
            onOpen(.group(page.path))
        } else {
            fold(section.title)
        }
    }
    @objc private func doubleClicked() { task(at: table.clickedRow).map { TaskActions.open(model.app, $0) } }

    private func fold(_ title: String) {
        if model.folded.contains(title) { model.folded.remove(title) } else { model.folded.insert(title) }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let app = model.app
        if let section = section(at: table.clickedRow) { return TaskActions.fill(menu, app, section) }
        guard let row = task(at: table.clickedRow) else { return }
        let many = selected
        guard many.count > 1, table.selectedRowIndexes.contains(table.clickedRow) else {
            return TaskActions.fill(menu, app, row)
        }
        // Several chosen: what is done to all of them at once. Handing them to an agent at once isn't offered (it
        // would be a queue): group them first.
        menu.add(String(localized: "Make a Group of \(many.count)…"), key: "g") { TaskActions.group(app, many) }
            .keyEquivalentModifierMask = [.option, .command]
        menu.addItem(.separator())
        menu.add(String(localized: "Mark \(many.count) as Done")) { for r in many { TaskActions.set(app, r, .done) } }
        menu.add(String(localized: "Cancel \(many.count) Tasks")) {
            for r in many { TaskActions.set(app, r, .cancelled) }
        }
    }

    // Files dropped on a task's row are kept with the task.
    func tableView(
        _ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
        proposedDropOperation operation: NSTableView.DropOperation
    ) -> NSDragOperation {
        guard task(at: row)?.task.state == .open, info.draggingSource == nil else { return [] }
        tableView.setDropRow(row, dropOperation: .on)
        return .copy
    }
    func tableView(
        _ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
        dropOperation operation: NSTableView.DropOperation
    ) -> Bool {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        guard let task = task(at: row), !urls.isEmpty else { return false }
        TaskActions.attach(model.app, to: task, urls.map(\.path))
        return true
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        onChoose(table.selectedRowIndexes.count == 1 ? task(at: table.selectedRow) : nil)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { section(at: row) != nil }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        section(at: row) == nil ? table.listRowView() : ListRowView(lights: { _ in false })
    }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { task(at: row) != nil }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard let section = section(at: row) else { return TextSize.of(Metrics.rowMenu) }
        return TextSize.of(Metrics.rowSection) + (section.proposals.isEmpty ? 0 : TextSize.of(Metrics.row))
    }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .heading(let section):
            return TaskHeading(model.app, section, open: !model.folded.contains(section.title))
        case .task(let task):
            let kind = column.flatMap { Column(rawValue: $0.identifier.rawValue) } ?? .name
            return TaskTableCells.cell(kind, task, model: model, in: table)
        }
    }
}
