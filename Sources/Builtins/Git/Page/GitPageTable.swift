// The Git page's table of commits: the graph and the words in one column, then who, when and the hash.
import AppKit
import Core
import DesignKit
import KelpKit

extension GitPageController: NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    /// The most lanes a row draws, however wide the page: past them the lines share the last one.
    static let mostLanes = 16

    enum Column: String, CaseIterable {
        case commit, author, date, hash

        var title: String {
            switch self {
            case .commit: String(localized: "Commit")
            case .author: String(localized: "Author")
            case .date: String(localized: "Date")
            case .hash: String(localized: "Hash")
            }
        }
        var width: CGFloat {
            switch self {
            case .commit: 400
            case .author: 110
            case .date: 64
            case .hash: 72
            }
        }
    }

    func setUpTable() {
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        table.backgroundColor = .clear
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.allowsColumnReordering = false   // the first column carries the graph
        for kind in Column.allCases {
            let column = NSTableColumn(identifier: .init(kind.rawValue))
            column.title = kind.title
            column.width = TextSize.of(kind.width)
            column.minWidth = TextSize.of(kind == .commit ? 200 : 48)
            if kind == .commit { column.headerCell = IndentedHeaderCell(textCell: kind.title) }
            if kind == .date || kind == .hash { column.headerCell.alignment = .right }
            table.addTableColumn(column)
        }
        table.dataTable(autosave: "GitPageCommits")
        table.intercellSpacing.height = 0   // a line runs from row to row with no gap
        table.setAccessibilityLabel(String(localized: "History"))
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(opened)
        table.onReturn = { [weak self] in self?.opened() }
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
    }

    /// The graph takes the lanes its rows need, up to a third of the column, so the words keep theirs.
    func fitLanes() {
        guard let column = table.tableColumns.first else { return }
        let room = Int((column.width / 3 - GraphView.inset * 2) / GraphView.step) + 1
        let fit = min(widest, Self.mostLanes, max(1, room))
        guard fit != lanes else { return }
        lanes = fit
        (column.headerCell as? IndentedHeaderCell)?.indent = graphWidth
        table.headerView?.needsDisplay = true
        table.reloadData(
            forRowIndexes: IndexSet(integersIn: 0..<table.numberOfRows), columnIndexes: [0])
    }
    private var graphWidth: CGFloat { lanes == 0 ? 0 : GraphView.width(lanes: lanes) }

    func numberOfRows(in tableView: NSTableView) -> Int { commits.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { tableView.listRowView() }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard commits.indices.contains(row), let column, let kind = Column(rawValue: column.identifier.rawValue)
        else { return nil }
        if row >= commits.count - 30 { DispatchQueue.main.async { [weak self] in self?.readMore() } }
        let commit = commits[row]
        if kind == .commit {
            let cell =
                table.makeView(withIdentifier: column.identifier, owner: nil) as? CommitLineCell
                ?? CommitLineCell(column.identifier)
            cell.show(commit, lanes: lanes, width: graphWidth, isHead: isHead(commit), remotes: remotes)
            return cell
        }
        let cell =
            table.makeView(withIdentifier: column.identifier, owner: nil) as? FactCell
            ?? FactCell(column.identifier, mono: kind == .hash, trailing: kind != .author)
        switch kind {
        case .author, .commit: cell.label.stringValue = commit.author
        case .date:
            cell.label.stringValue = CommitCell.relative(commit.date)
            cell.toolTip = Date(timeIntervalSince1970: commit.date).formatted(date: .abbreviated, time: .shortened)
        case .hash: cell.label.stringValue = String(commit.hash.prefix(7))
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { details.show(selected, in: folder) }

    /// A double click or Return opens all of the commit's changes in one tab, as in the panel.
    @objc func opened() {
        guard commits.indices.contains(table.actedRow) else { return }
        actions?.act(.open, on: commits[table.actedRow])
    }
    /// ⌘C on the chosen commit copies its hash, as its menu says.
    @objc func copy(_ sender: Any?) {
        if let commit = selected { copyText(commit.hash) }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard commits.indices.contains(table.clickedRow) else { return }
        actions?.addItems(commits[table.clickedRow], to: menu)
    }
}

/// The header over the commits' words, which start after the graph.
private final class IndentedHeaderCell: NSTableHeaderCell {
    var indent: CGFloat = 0
    override func drawInterior(withFrame frame: NSRect, in view: NSView) {
        super.drawInterior(
            withFrame: NSRect(
                x: frame.minX + indent, y: frame.minY, width: max(0, frame.width - indent), height: frame.height),
            in: view)
    }
}

/// A commit on one line: its graph, its branches and tags, and its words.
final class CommitLineCell: NSTableCellView {
    let graph = GraphView(), words = NSTextField(labelWithString: "")
    private let line = NSStackView()
    private var badges: [NSView] = [], width: NSLayoutConstraint?

    init(_ id: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = id
        words.lineBreakMode = .byTruncatingTail
        words.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        words.setContentHuggingPriority(.init(1), for: .horizontal)
        line.spacing = Metrics.gapWide
        line.addArrangedSubview(words)
        for view in [graph, line] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let width = graph.widthAnchor.constraint(equalToConstant: 0)
        self.width = width
        NSLayoutConstraint.activate([
            graph.leadingAnchor.constraint(equalTo: leadingAnchor), graph.topAnchor.constraint(equalTo: topAnchor),
            graph.bottomAnchor.constraint(equalTo: bottomAnchor), width,
            line.leadingAnchor.constraint(equalTo: graph.trailingAnchor, constant: Metrics.lineGap),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ commit: GraphCommit, lanes: Int, width graphWidth: CGFloat, isHead: Bool, remotes: Set<String>) {
        graph.commit = commit
        graph.isHead = isHead
        graph.most = max(1, lanes)
        graph.isHidden = lanes == 0
        graph.needsDisplay = true
        width?.constant = graphWidth
        words.stringValue = commit.title ?? commit.subject
        words.font = .ui(TextSize.row, weight: isHead ? .medium : .regular)
        toolTip = words.stringValue
        badges.forEach { $0.removeFromSuperview() }
        badges = CommitCell.badges(commit.refs, remotes: remotes, ink: commit.ink)
        for (place, badge) in badges.enumerated() { line.insertArrangedSubview(badge, at: place) }
    }
}

/// A fact of the commit in a column of its own, in grey.
private final class FactCell: NSTableCellView {
    let label = NSTextField(labelWithString: "")
    init(_ id: NSUserInterfaceItemIdentifier, mono: Bool, trailing: Bool) {
        super.init(frame: .zero)
        identifier = id
        label.font = mono ? .uiMono(TextSize.caption) : .uiDigits(TextSize.row)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.alignment = trailing ? .right : .natural
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}
