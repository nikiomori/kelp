import AppKit
import Core
import DesignKit
import KelpKit

/// Keeps the rows up with their project: the ones that say something else by now are drawn again, and none while the
/// panel is out of sight.
extension TasksViewController {
    /// Follows what the rows are drawn from besides their items: the project's tasks and the chats those name, its
    /// workspaces, and the agents on the pull requests listed. Another chat changes many times a second as its agent
    /// works, and nothing here.
    func followProject() {
        track(owner: self, now: false) { [weak self] in
            self.map { vc in
                // The chats are read whatever is listed. Nothing is yet when this starts, and a follow that read
                // nothing never hears of a change.
                let app = vc.app, pages = vc.taskPages, named = TaskViews.chats(of: pages, among: app.sessions)
                let pulls = vc.lines.indices.compactMap { index -> GitHub.PullRequest? in
                    if case .pr(let pr)? = vc.row(at: index) { pr } else { nil }
                }
                return Values(
                    pages, named.map(\.id), named.map(\.status), named.map(\.worktreeId), app.worktrees, app.repos,
                    pulls.map(\.number), pulls.map { PRChats.facts(vc.chats(on: $0), app) })
            }
        } changed: { [weak self] _ in
            self?.whenShown.run { self?.refresh() }
        }
    }

    /// Draws again the rows whose facts changed. The others keep their cells, so the light over a name goes on, and
    /// Merge… stays under the pointer.
    private func refresh() {
        var changed = IndexSet()
        table.enumerateAvailableRowViews { _, index in
            guard let row = row(at: index),
                let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? ForgeRowCell
            else { return }   // a heading, or a part of a joint pull request
            if cell.facts != facts(of: row) { changed.insert(index) }
        }
        // A row whose first chat came or last one went is measured again, out of sight too: the rows after it stand on
        // it. A part of a joint pull request says no more of its chats.
        for index in lines.indices {
            guard case .pr(let pr)? = row(at: index) else { continue }
            if tall.contains(pr.number) == chats(on: pr).isEmpty { changed.insert(index) }
        }
        if !changed.isEmpty { table.refillRows(changed) }
    }

    /// What `row` is drawn from besides its item, which comes with a new list. A row is drawn again only when some of
    /// it changed, so what a row comes to show is added here. Its colours turn light or dark by themselves, and another
    /// Text size makes the panel anew. nil for a tracker's task, whose row has its item alone.
    func facts(of row: Row) -> [AnyHashable?]? {
        switch row {
        case .pr(let pr):
            let chats = chats(on: pr), agent = chats.first?.agent, side = TextSize.of(TextSize.caption)
            return [
                isNew(row), unseen.contains(pr.number), folder(of: pr) != nil, task(branch: pr.headRefName)?.task.title,
                pr.updatedAt.map(CIRunLook.ago), site, pr.agent.map { PRMaker.name($0, app) },
                pr.agent.flatMap { app.catalog.icon($0, size: side, quiet: true) }, PRChats.facts(chats, app),
                app.catalog.name(agent), app.catalog.icon(agent, size: side)
            ]
        case .issue(let issue):
            let task = task(issue: issue.url)
            return [
                isNew(row), isInWork(issue), task?.work, task?.word(nil), issue.updatedAt.map(CIRunLook.ago), site
            ]
        case .linear, .jira: return nil
        }
    }
}
