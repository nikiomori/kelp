// The Git page's table of branches: the name with its newest commit's subject, then how far it is from main, its
// remote, its worktree and when it last changed.
import AppKit
import Core
import DesignKit
import KelpKit

extension BranchesPlace: NSTableViewDataSource, NSTableViewDelegate {
    enum Column: String, CaseIterable {
        case branch, ahead, behind, remote, worktree, changed

        func title(base: String) -> String {
            switch self {
            case .branch: String(localized: "Branch")
            case .ahead: String(localized: "Not in \(base)")
            case .behind: String(localized: "Behind")
            case .remote: String(localized: "Remote")
            case .worktree: String(localized: "Worktree")
            case .changed: String(localized: "Changed")
            }
        }
        var width: CGFloat {
            switch self {
            case .branch: 400
            case .ahead: 80
            case .behind: 72
            case .remote: 82
            case .worktree: 112
            case .changed: 58
            }
        }
        var trailing: Bool { [.ahead, .behind, .changed].contains(self) }
    }

    func setUpTable() {
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        table.backgroundColor = .clear
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        for kind in Column.allCases {
            let column = NSTableColumn(identifier: .init(kind.rawValue))
            column.title = kind.title(base: "main")
            column.width = TextSize.of(kind.width)
            column.minWidth = TextSize.of(kind == .branch ? 200 : 48)
            if kind.trailing { column.headerCell.alignment = .right }
            table.addTableColumn(column)
        }
        table.dataTable(autosave: "GitPageBranches")
        table.setAccessibilityLabel(String(localized: "Branches"))
        table.dataSource = self
        table.delegate = self
    }

    /// The header says the project's base branch, which isn't always main.
    func nameColumns(base: String) {
        for column in table.tableColumns {
            if let kind = Column(rawValue: column.identifier.rawValue) { column.title = kind.title(base: base) }
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { tableView.listRowView() }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard shown.indices.contains(row), let column, let kind = Column(rawValue: column.identifier.rawValue)
        else { return nil }
        let branch = shown[row]
        if kind == .branch {
            let cell =
                table.makeView(withIdentifier: column.identifier, owner: nil) as? BranchNameCell
                ?? BranchNameCell(column.identifier)
            cell.show(branch)
            return cell
        }
        let cell =
            table.makeView(withIdentifier: column.identifier, owner: nil) as? BranchFactCell
            ?? BranchFactCell(column.identifier, trailing: kind.trailing)
        let (words, faint) = Self.fact(kind, of: branch)
        cell.label.stringValue = words
        cell.label.textColor = faint ? .tertiaryLabelColor : kind == .ahead ? .labelColor : .secondaryLabelColor
        cell.toolTip =
            kind == .changed
            ? Date(timeIntervalSince1970: branch.date).formatted(date: .abbreviated, time: .shortened)
            : kind == .worktree ? branch.worktree : nil
        return cell
    }

    /// What a column says of a branch, and whether it is in the faintest grey: no commits main lacks.
    static func fact(_ kind: Column, of branch: BranchRow) -> (String, Bool) {
        let none = ("—", false)
        switch kind {
        case .branch: return (branch.name, false)
        case .ahead: return branch.ahead > 0 ? (branch.ahead.formatted(), false) : ("—", true)
        case .behind: return (branch.behind.formatted(), false)
        case .remote:
            guard let upstream = branch.upstream else { return none }
            let remote = String(upstream.prefix { $0 != "/" })
            return branch.gone == true
                ? (String(localized: "deleted"), false) : (String(localized: "on \(remote)"), false)
        case .worktree:
            return branch.worktree.map { ((($0 as NSString).lastPathComponent), false) } ?? none
        case .changed: return (CommitCell.relative(branch.date), false)
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) { showChosen() }
}

/// A branch's name, and its newest commit's subject in grey after it.
final class BranchNameCell: NSTableCellView {
    let name = NSTextField(labelWithString: ""), subject = NSTextField(labelWithString: "")

    init(_ id: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = id
        let icon = NSImageView(image: .symbol(GitPageTab.symbol))
        icon.symbolConfiguration = .chrome(Metrics.iconSmall)
        icon.contentTintColor = .secondaryLabelColor
        name.font = .ui(TextSize.row)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.init(300), for: .horizontal)
        subject.font = .ui(TextSize.row)
        subject.textColor = .tertiaryLabelColor
        subject.lineBreakMode = .byTruncatingTail
        subject.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        subject.setContentHuggingPriority(.init(1), for: .horizontal)
        let line = NSStackView(views: [icon, name, subject])
        line.spacing = Metrics.gapWide
        line.setCustomSpacing(Metrics.gap, after: icon)
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ branch: BranchRow) {
        name.stringValue = branch.name
        subject.stringValue = branch.subject
        toolTip = branch.name + "\n" + branch.subject
    }
}

/// One of a branch's facts in a column of its own.
final class BranchFactCell: NSTableCellView {
    let label = NSTextField(labelWithString: "")
    init(_ id: NSUserInterfaceItemIdentifier, trailing: Bool) {
        super.init(frame: .zero)
        identifier = id
        label.font = .uiDigits(TextSize.row)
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
