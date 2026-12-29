import AppKit
import Core
import DesignKit
import KelpKit

/// Artifacts Overview's pages as the system's table: name, kind, project and when each changed. A click on a heading
/// sorts by it, a second turns the order round; columns keep the widths dragged. Return opens the chosen page, Space
/// shows it in Quick Look, and a right click shows its menu. Rows come in the sources' order (newest first) until a
/// heading is clicked.
@MainActor
final class OverviewTable: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    enum Column: String, CaseIterable {
        case name, kind, project, copy, changed
    }

    let table = KeyTable()
    let scroll = ListScroll()
    private let model: OverviewModel
    private(set) var pages: [OverviewPage] = []
    private var given: [OverviewPage] = []
    var onOpen: (OverviewPage) -> Void = { _ in }
    var menuFor: (OverviewPage, NSMenu) -> Void = { _, _ in }

    init(model: OverviewModel) {
        self.model = model
        super.init()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        table.backgroundColor = .clear
        table.allowsColumnReordering = false
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        for column in Column.allCases { table.addTableColumn(made(column)) }
        table.dataTable(autosave: "ArtifactsOverview")
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(opened)
        table.onReturn = { [weak self] in self?.opened() }
        table.menu = NSMenu()
        table.menu?.delegate = self
        table.setAccessibilityLabel(String(localized: "Pages"))
    }

    private func made(_ column: Column) -> NSTableColumn {
        let made = NSTableColumn(identifier: .init(column.rawValue))
        made.title =
            switch column {
            case .name: String(localized: "Name")
            case .kind: String(localized: "Kind")
            case .project: String(localized: "Project")
            case .copy: String(localized: "Offline Copy")
            case .changed: String(localized: "Changed")
            }
        made.width = column == .name ? 360 : column == .copy ? 90 : column == .changed ? 170 : 130
        made.minWidth = column == .name ? 160 : 70
        // A name sorts from A first, a time from the newest: what a first click on each is after.
        made.sortDescriptorPrototype = NSSortDescriptor(key: column.rawValue, ascending: column != .changed)
        return made
    }

    func show(_ pages: [OverviewPage]) {
        let chosen = selected?.id
        given = pages
        sort()
        if let chosen, let row = self.pages.firstIndex(where: { $0.id == chosen }) {
            table.selectRowIndexes([row], byExtendingSelection: false)
        }
    }

    var selected: OverviewPage? { pages.indices.contains(table.selectedRow) ? pages[table.selectedRow] : nil }

    private func sort() {
        guard let by = table.sortDescriptors.first, let key = by.key, let column = Column(rawValue: key) else {
            return fill(given)
        }
        let model = self.model
        let value: (OverviewPage) -> String = {
            switch column {
            case .name: model.title($0)
            case .kind: Artifacts.Kind(rawValue: $0.item.type).map(ArtifactStart.title) ?? $0.item.type
            case .project: model.projectName($0.repo)
            case .copy: PageCopies.state($0.item)
            case .changed: String(format: "%020.3f", $0.time)
            }
        }
        // A stable sort: pages equal by the column keep the sources' order.
        let sorted = given.enumerated().sorted { a, b in
            let order = value(a.element).localizedStandardCompare(value(b.element))
            if order == .orderedSame { return a.offset < b.offset }
            return (order == .orderedAscending) == by.ascending
        }
        fill(sorted.map(\.element))
    }

    /// Puts `now` in the rows. When they hold these pages already, only what agents do on them can differ, and the rows
    /// in sight stay, with new cells.
    private func fill(_ now: [OverviewPage]) {
        guard now == pages, !now.isEmpty else {
            pages = now
            return table.reloadRows()
        }
        var rows = IndexSet()
        table.enumerateAvailableRowViews { _, row in rows.insert(row) }
        table.reloadData(forRowIndexes: rows, columnIndexes: IndexSet(0..<table.numberOfColumns))
    }
    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) { sort() }

    func numberOfRows(in tableView: NSTableView) -> Int { pages.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, let column = Column(rawValue: id) else { return nil }
        let page = pages[row], item = page.item, app = model.app
        switch column {
        case .name:
            let icon = NSImageView(image: .symbol(ArtifactCells.symbol(item.type)))
            icon.symbolConfiguration = .chrome()
            icon.contentTintColor = .secondaryLabelColor
            let weight: NSFont.Weight = ArtifactSeen.isNew(item, app) ? .semibold : .regular
            let name = NSTextField.label(model.title(page), font: .ui(TextSize.row, weight: weight))
            name.lineBreakMode = .byTruncatingTail
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            var views: [NSView] = [icon, name]
            if item.url != nil, let logo = app.catalog.icon(Session.claudeAgent, size: Metrics.iconSmall) {
                let mark = NSImageView(image: logo)
                mark.toolTip = String(localized: "On claude.ai: opens in your browser")
                views.append(mark)
            }
            if let tags = item.tags, !tags.isEmpty { views.append(TagCapsule.line(tags, styles: model.styles)) }
            if let note = ArtifactActions.note(item, app) {
                views.append(
                    NSTextField.label(
                        note.text, font: .ui(TextSize.caption), color: note.waits ? .textOrange : .secondaryLabelColor))
            }
            let agents = PageAgents.on(item.target, app)
            if !agents.isEmpty {
                let faces = PageAgentsView(app: app)
                faces.show(agents)
                views.append(faces)
            }
            // Each part keeps its own width and the spacer takes the rest: a lone tag stretched over the cell.
            for view in views { view.setContentHuggingPriority(.defaultHigh, for: .horizontal) }
            let cell = NSStackView(views: views + [NSView()])
            cell.spacing = Metrics.gap
            cell.toolTip = item.title
            return cell
        case .kind, .project, .copy, .changed:
            let text: String =
                switch column {
                case .kind: Artifacts.Kind(rawValue: item.type).map(ArtifactStart.title) ?? String(localized: "Page")
                case .project: model.projectName(page.repo)
                case .copy: PageCopies.state(item)
                default:
                    Date(timeIntervalSince1970: page.time).formatted(date: .abbreviated, time: .shortened)
                }
            let label = NSTextField.label(
                text, font: column == .changed ? .uiDigits(TextSize.row) : .ui(TextSize.row),
                color: .secondaryLabelColor)
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return NSStackView(views: [label])   // centred in the row, as the name beside it
        }
    }

    @objc private func opened() {
        let row = table.actedRow
        guard pages.indices.contains(row) else { return }
        onOpen(pages[row])
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard pages.indices.contains(table.clickedRow) else { return }
        menuFor(pages[table.clickedRow], menu)
    }
}

/// The list's scroll view. Behind the grid the table doesn't follow the tab's width, so its columns are fitted to it
/// again when it shows: the first takes what the others leave.
@MainActor
final class ListScroll: NSScrollView {
    override func viewDidUnhide() {
        super.viewDidUnhide()
        guard let table = documentView as? NSTableView, let first = table.tableColumns.first else { return }
        let others = table.tableColumns.dropFirst().reduce(0) { $0 + $1.width }
        let spacing = table.intercellSpacing.width * CGFloat(table.numberOfColumns)
        first.width = max(first.minWidth, contentView.bounds.width - others - spacing)
    }
}
