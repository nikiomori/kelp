import AppKit
import DesignKit
import SwiftUI

/// One of the Usage tab's tables as the system's table: its header sorts by a click and the other way by a second, its
/// columns keep the widths they are dragged to, and it is as tall as its rows and leaves the wheel to the page. With
/// `selected`, a row can be chosen, which narrows the page to it, and a click on the chosen row goes back to all;
/// without it no row is. With `hovered`, it says which row is under the pointer, which the chart over it lights. The
/// plans' key (`PlanKey`) is one too, unsorted, with a column for the moment the pointer is on in the chart.
struct UsageGroupTable: NSViewRepresentable {
    enum Column: String, CaseIterable {
        case name, owner, project, share, week, tokens, cost, now, pointed, outlook, resets
    }

    /// The rows' names, in the order shown.
    let ids: [String]
    /// The rows' cells in the columns' order, made while the report draws.
    let cells: [String: [AnyView]]
    /// Everything the cells show, in one string: the table is filled again only when it changes.
    let stamp: String
    let nameTitle: String
    /// The name the widths someone dragged are kept under: a view preference of this Mac.
    let autosave: String
    var selected: Binding<String?>?
    @Binding var order: UsageReportView.AgentOrder
    /// The columns, in the order the cells come in.
    var columns: [Column] = [.name, .share, .tokens, .cost]
    /// Titles that change while the table is shown (the pointed moment's), by column. A column's cells are filled again
    /// with its title, whatever the stamp.
    var titles: [Column: String] = [:]
    /// Columns kept out of sight for now (the pointed moment's, while the pointer is off the chart).
    var hidden: Set<Column> = []
    var hovered: Binding<String?>?
    /// False for a table whose order is its own (the plans' key, most in need first).
    var sorts = true

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView { context.coordinator.make(self) }
    func updateNSView(_ scroll: NSScrollView, context: Context) { context.coordinator.show(self) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        let list = context.coordinator.list, rows = list.numberOfRows
        let header = list.headerView?.frame.height ?? 0
        return CGSize(width: proposal.width ?? 0, height: header + (rows > 0 ? list.rect(ofRow: rows - 1).maxY : 0))
    }

    fileprivate func made(_ kind: Column) -> NSTableColumn {
        let column = NSTableColumn(identifier: .init(kind.rawValue))
        column.title = titles[kind] ?? Self.title(kind, name: nameTitle)
        let numeric = [.tokens, .cost, .week, .now, .pointed].contains(kind)
        column.width = Self.width(kind)
        column.minWidth = kind == .name ? 60 : 44
        if numeric { column.headerCell.alignment = .right }
        // A name sorts from A first, a figure from the biggest. A project or an agent isn't sorted by: its name says
        // nothing about a row's size.
        if sorts, let sort = kind == .name ? UsageReportView.AgentSort.agent : .init(rawValue: kind.rawValue) {
            column.sortDescriptorPrototype = NSSortDescriptor(key: sort.rawValue, ascending: !numeric)
        }
        return column
    }

    static func title(_ kind: Column, name: String) -> String {
        switch kind {
        case .name: name
        case .owner: String(localized: "Agent")
        case .project: String(localized: "Project")
        case .share: String(localized: "Share of cost")
        case .week: String(localized: "Of the Week")
        case .tokens: String(localized: "Tokens")
        case .cost: String(localized: "At API prices")
        case .now: String(localized: "Now")
        case .pointed: ""
        case .outlook: String(localized: "At this pace")
        case .resets: String(localized: "Resets")
        }
    }

    private static func width(_ kind: Column) -> CGFloat {
        switch kind {
        case .name: 200
        case .owner, .project: 110
        case .share: 170
        case .tokens, .now: 64
        case .week, .pointed: 100
        case .cost: 124
        case .outlook: 150
        case .resets: 170
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        let list = ToggleTable()
        private var table: UsageGroupTable?
        private var ids: [String] = [], stamp: String?
        private var filling = false

        /// The table in its scroll view, set up as the system's and filled from `table`.
        func make(_ table: UsageGroupTable) -> NSScrollView {
            let scroll = StillScrollView()
            scroll.documentView = list
            scroll.drawsBackground = false
            list.backgroundColor = .clear
            list.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
            for column in table.columns { list.addTableColumn(table.made(column)) }
            list.dataTable(autosave: table.autosave)
            list.dataSource = self
            list.delegate = self
            if table.sorts {
                list.sortDescriptors = [
                    NSSortDescriptor(key: table.order.by.rawValue, ascending: table.order.ascending)
                ]
            }
            list.hovered = { [weak self] row in
                guard let self, let hovered = self.table?.hovered else { return }
                let id = self.ids.indices.contains(row) ? self.ids[row] : nil
                if hovered.wrappedValue != id { hovered.wrappedValue = id }
            }
            show(table)
            return scroll
        }

        func show(_ table: UsageGroupTable) {
            self.table = table
            var retitled = IndexSet()
            for (index, column) in list.tableColumns.enumerated() {
                guard let kind = Column(rawValue: column.identifier.rawValue) else { continue }
                if let title = table.titles[kind], column.title != title {
                    column.title = title
                    retitled.insert(index)
                }
                let hide = table.hidden.contains(kind)
                if column.isHidden != hide { column.isHidden = hide }
            }
            // The text size is the cells' too, and the page draws again with the settings.
            let stamp = "\(TextSize.scale) \(TextSize.design.rawValue) \(table.stamp)"
            if self.stamp != stamp {
                self.stamp = stamp
                ids = table.ids
                filling = true
                list.reloadData()   // its rows draw their own stripes (`QuietRow`)
                filling = false
            } else if !retitled.isEmpty {
                list.reloadData(forRowIndexes: IndexSet(ids.indices), columnIndexes: retitled)
            }
            // The page's choice and the table's are one: a filter cleared elsewhere leaves no row chosen.
            let row = table.selected?.wrappedValue.flatMap { ids.firstIndex(of: $0) } ?? -1
            guard row != list.selectedRow else { return }
            filling = true
            if row >= 0 {
                list.selectRowIndexes([row], byExtendingSelection: false)
            } else {
                list.deselectAll(nil)
            }
            filling = false
        }

        func numberOfRows(in tableView: NSTableView) -> Int { ids.count }
        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { table?.selected != nil }
        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            QuietRow(striped: row % 2 == 1)
        }
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !filling, let selected = table?.selected else { return }
            let chosen = ids.indices.contains(list.selectedRow) ? ids[list.selectedRow] : nil
            if selected.wrappedValue != chosen { selected.wrappedValue = chosen }
        }
        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
            guard let table, let first = tableView.sortDescriptors.first,
                let sort = first.key.flatMap(UsageReportView.AgentSort.init)
            else { return }
            let asked = UsageReportView.AgentOrder(by: sort, ascending: first.ascending)
            if table.order != asked { table.order = asked }
        }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, ids.indices.contains(row),
                let index = table?.columns.firstIndex(where: { $0.rawValue == column.identifier.rawValue }),
                let views = table?.cells[ids[row]], views.indices.contains(index)
            else { return nil }
            if let cell = list.makeView(withIdentifier: column.identifier, owner: nil) as? HostCell {
                cell.host.rootView = views[index]
                return cell
            }
            let cell = HostCell(views[index])
            cell.identifier = column.identifier
            return cell
        }
    }

    /// A table whose chosen row is let go by a click on it, so a project clicked again gives back all of them. It says
    /// which row the pointer is over (-1 for none).
    final class ToggleTable: NSTableView {
        var hovered: (Int) -> Void = { _ in }
        private var tracking: NSTrackingArea?

        override func mouseDown(with event: NSEvent) {
            let before = selectedRow
            super.mouseDown(with: event)   // tracks the click to the mouse's release
            if before >= 0, clickedRow == before { deselectAll(nil) }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self)
            addTrackingArea(area)
            tracking = area
        }
        override func mouseMoved(with event: NSEvent) {
            super.mouseMoved(with: event)
            hovered(row(at: convert(event.locationInWindow, from: nil)))
        }
        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            hovered(-1)
        }
    }

    /// A cell that holds one of the report's SwiftUI views.
    final class HostCell: NSTableCellView {
        let host: NSHostingView<AnyView>
        init(_ view: AnyView) {
            host = NSHostingView(rootView: view)
            super.init(frame: .zero)
            pin(host)
        }
        required init?(coder: NSCoder) { fatalError("not from a nib") }
    }
}
