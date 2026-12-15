import AppKit
import Core
import DesignKit

/// The chosen branch under the Branches table: its name, how many commits main doesn't have, and those commits, newest
/// first, each with its age.
@MainActor
final class BranchDetailPane: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let view = NSView()
    private let name = NSTextField.label("", font: .ui(TextSize.body, weight: .semibold), color: .labelColor)
    private let facts = NSTextField.label("", font: .uiDigits(TextSize.caption), color: .secondaryLabelColor)
    let commitsTable = KeyTable()
    private(set) var commits: [GraphCommit] = []

    override init() {
        super.init()
        name.lineBreakMode = .byTruncatingTail
        facts.lineBreakMode = .byTruncatingTail
        facts.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        let head = NSStackView(views: [name, facts, NSView()])
        head.spacing = Metrics.gapWide
        head.edgeInsets = NSEdgeInsets(top: 0, left: Metrics.inset, bottom: 0, right: Metrics.inset)
        head.heightAnchor.constraint(equalToConstant: TextSize.of(Metrics.rowSection)).isActive = true
        let scroll = commitsTable.plainList("commit")
        commitsTable.rowHeight = TextSize.of(Metrics.row)
        commitsTable.dataSource = self
        commitsTable.delegate = self
        commitsTable.setAccessibilityLabel(String(localized: "Commits"))
        view.pin(stacked(head, scroll))
    }

    /// Shows `branch`. `commits` nil means they are on their way: the ones on show stay until they come.
    func show(_ branch: BranchRow?, base: String, commits next: [GraphCommit]?) {
        name.stringValue = branch?.name ?? ""
        facts.stringValue = branch.map { Self.facts($0, base: base) } ?? ""
        guard let next else { return }
        commits = next
        commitsTable.reloadData()
    }

    /// "7 commits not in main", or "No commits that main doesn't have".
    static func facts(_ branch: BranchRow, base: String) -> String {
        branch.ahead > 0
            ? String(localized: "\(branch.ahead) commits not in \(base)")
            : String(localized: "No commits that \(base) doesn’t have")
    }

    func numberOfRows(in tableView: NSTableView) -> Int { commits.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { tableView.listRowView() }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard commits.indices.contains(row) else { return nil }
        let commit = commits[row]
        // The colour of a branch's own line in the graph.
        let dot = Dot(GraphView.color(2))
        let subject = NSTextField.label(commit.title ?? commit.subject, font: .ui(TextSize.row), color: .labelColor)
        subject.lineBreakMode = .byTruncatingTail
        subject.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        let age = NSTextField.label(
            CommitCell.relative(commit.date), font: .uiDigits(TextSize.row), color: .secondaryLabelColor)
        age.setContentCompressionResistancePriority(.required, for: .horizontal)
        let line = NSStackView(views: [dot, subject, NSView(), age])
        line.spacing = Metrics.gapWide
        line.edgeInsets = NSEdgeInsets(top: 0, left: Metrics.inset, bottom: 0, right: Metrics.inset)
        line.toolTip = commit.subject
        return line
    }
}
