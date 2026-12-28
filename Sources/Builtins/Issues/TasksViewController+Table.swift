import AppKit
import Core
import DesignKit
import KelpKit

/// Draws the list's rows: a PR or an issue from `ForgeRows`, and a tracker's task as a title over a line.
extension TasksViewController {
    func numberOfRows(in tableView: NSTableView) -> Int { lines.count }
    private func line(at index: Int) -> Line? { lines.indices.contains(index) ? lines[index] : nil }
    func tableView(_ tableView: NSTableView, heightOfRow index: Int) -> CGFloat {
        if case .part(let part, let left)? = line(at: index) {
            return ForgeRows.partHeight(part, note: left ? note(part) : nil, width: table.bounds.width)
        }
        let width = max(80, table.bounds.width - ForgeRows.titleMargin)
        guard let row = row(at: index) else { return TextSize.of(Metrics.rowSection) }   // a heading
        switch row {
        case .pr(let pr):
            return ForgeRows.height(title: pr.title, width: width, bold: isNews(row), chat: !chats(on: pr).isEmpty)
        case .issue(let issue): return ForgeRows.height(title: issue.title, width: width, bold: isNews(row))
        case .linear, .jira: return TextSize.of(Metrics.rowTwoLine)
        }
    }
    /// A heading isn't picked. A ⌘-click leaves the pick as it was, because it opens the row's page (`clicked`), not
    /// its tab.
    func tableView(_ tableView: NSTableView, selectionIndexesForProposedSelection proposed: IndexSet) -> IndexSet {
        if NSApp.currentEvent?.isClick(with: .command) == true { return tableView.selectedRowIndexes }
        return proposed.filteredIndexSet { row(at: $0) != nil }
    }
    /// A ⌘-click opens the row's page in the browser, where the user is signed in to the site; a plain click opens its
    /// tab (on selection). A click on Recently Closed folds it or opens it.
    @objc func clicked() {
        if lines.indices.contains(table.clickedRow), case .closed = lines[table.clickedRow] { return foldClosed() }
        guard NSApp.currentEvent?.isClick(with: .command) == true, let url = row(at: table.clickedRow)?.url else {
            return
        }
        Forge.open(url)
    }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row index: Int) -> NSView? {
        if case .part(let part, let left)? = line(at: index) {
            return ForgeRows.part(part, note: left ? note(part) : nil)
        }
        guard let row = row(at: index) else {
            switch lines[index] {
            case .heading(let text, let count): return SectionHeading(text, count: count)
            case .ready(let count):
                let all = ForgeRows.button(String(localized: "Merge All…")) { [weak self] _ in self?.mergeAll() }
                return SectionHeading(
                    String(localized: "Ready (pull requests)", defaultValue: "Ready"), count: count, trailing: [all])
            case .closed(let count, let open):
                let heading = SectionHeading(String(localized: "Recently Closed"), count: count, open: open)
                heading.onPress = { [weak self] in self?.foldClosed() }
                return heading
            case .row, .part: return nil
            }
        }
        let view = cell(row)
        // A ⌘-click opens the row's page (`clicked`), which its tooltip says.
        let place =
            switch row {
            case .linear: "Linear"
            case .jira: "Jira"
            case .pr, .issue: site
            }
        if row.url != nil {
            view.toolTip = [view.toolTip, String(localized: "⌘-click: open on \(place)")].compactMap { $0 }
                .joined(separator: "\n")
        }
        return view
    }

    /// Draws `rows` again at their height now: a title that is news no more isn't bold, and may take a line less.
    func redraw(_ rows: IndexSet) {
        table.reloadData(forRowIndexes: rows, columnIndexes: [0])
        table.noteHeightOfRows(withIndexesChanged: rows)
    }

    /// The agents on the PRs: their lines follow what they do, as their rows in the sidebar do.
    func followChats() {
        track(owner: self, now: false) { [weak self] in
            self.map { vc in
                vc.lines.indices.flatMap { index -> [String] in
                    guard case .pr(let pr) = vc.row(at: index) else { return [] }
                    return PRChats.look(vc.chats(on: pr), vc.app)
                }
            } ?? []
        } changed: { [weak self] _ in
            self?.table.reloadData()
        }
    }

    /// The agents on `pr`: the chats in its folder (`PRChats`).
    func chats(on pr: GitHub.PullRequest) -> [Session] {
        guard let repoId else { return [] }
        return PRChats.on(PRWork(app: app, repoId: repoId, pr: pr).worktree, app)
    }

    private func cell(_ row: Row) -> NSView {
        switch row {
        case .pr(let pr):
            let work = repoId.map { PRWork(app: app, repoId: $0, pr: pr) }
            // Merge… opens GitHub's ways to merge under itself, as the PR's tab's Merge does.
            let merge: ((NSView) -> Void)? = work.map { work in { $0.popUpMenuBelow(work.mergeMenu {}) } }
            return ForgeRows.pr(
                pr, worktree: work?.worktree != nil, unseen: unseen.contains(pr.number), new: isNew(row),
                task: task(branch: pr.headRefName)?.task.title,
                chat: PRChats.view(chats(on: pr), app, size: TextSize.caption),
                maker: PRMaker.words(pr.agent, app), joint: joint.flatMap { $0.number == pr.number ? $0 : nil },
                merge: merge)
        case .issue(let issue):
            let working = app.worktrees.contains {
                $0.repoId == repoId && $0.issue == "#\(issue.number)" && !$0.archived
            }
            return ForgeRows.issue(issue, working: working, new: isNew(row), task: task(issue: issue.url))
        case .linear, .jira: return trackerCell(row)
        }
    }

    /// The row for a tracker's task: its title, with a line under it.
    func trackerCell(_ row: Row) -> NSView {
        let (title, sub): (String, String) =
            switch row {
            case .linear(let issue): ("\(issue.identifier)  \(issue.title)", "\(issue.state.name) · \(issue.team.name)")
            case .jira(let issue):
                ("\(issue.key)  \(issue.title)", "\(issue.status) · \(issue.type) · \(issue.project)")
            case .pr(let pr): ("#\(pr.number)  \(pr.title)", pr.author)
            case .issue(let issue): ("#\(issue.number)  \(issue.title)", "")
            }
        // A list's row, as a pull request's in Issues & PRs. The fields give way to the stack's insets, so a title that
        // doesn't fit is cut there, not pushed out past the line under it.
        let t1 = NSTextField.label(title, font: .ui(TextSize.row))
        let t2 = NSTextField.label(sub, font: .ui(TextSize.caption), color: .secondaryLabelColor)
        let stack = NSStackView(views: [t1, t2])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Metrics.lineGap
        stack.edgeInsets = NSEdgeInsets(top: 0, left: Metrics.inset, bottom: 0, right: Metrics.inset)
        return stack
    }
    /// A heading does nothing on a click, so it doesn't light up under the pointer as the rows under it do; Recently
    /// Closed folds, so it does.
    func tableView(_ tableView: NSTableView, rowViewForRow index: Int) -> NSTableRowView? {
        let heading = row(at: index) == nil && !(lines.indices.contains(index) && lines[index].folds)
        return ListRowView(lights: { _ in !heading })
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        let picked = row(at: table.selectedRow)
        switch picked {
        case .pr(let pr)?:
            open(.pr, pr.number)
            PRWatch.saw(pr)
            if unseen.remove(pr.number) != nil {
                redraw([table.selectedRow])
            }
        case .issue(let issue)?: open(.issue, issue.number)
        case .linear?, .jira?, nil: break
        }
        let tracker =
            picked.map {
                switch $0 {
                case .pr, .issue: false
                case .linear, .jira: true
                }
            } ?? false
        showDetailPane(tracker)
        showDetail(tracker ? picked : nil)
    }
}
