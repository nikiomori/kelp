// What the actions of a commit do, for every list of commits: the panel's graph, its card, and the Git page.
import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// A workspace's commits and what can be done to one of them. `info` and `commits` are what the list shows: they say
/// which branch a cherry-pick goes into, and which commits it has already.
@MainActor
struct CommitActions {
    let app: AppModel, worktreeId: String
    var info: BranchInfo?, commits: [GraphCommit] = []
    /// Runs the daemon's side of an action, once its sheet was answered.
    let run: @MainActor (GitCommitAct) -> Void

    /// Whether the commit is in the current branch's history, as far as the graph has read. The daemon refuses a
    /// cherry-pick of one the branch has beyond that.
    func inCurrentBranch(_ hash: String) -> Bool {
        guard let head = info?.head, !head.isEmpty, let start = commits.first(where: { $0.hash.hasPrefix(head) })
        else { return false }
        let parents = Dictionary(commits.map { ($0.hash, $0.parents) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<String> = [], next = [start.hash]
        while let current = next.popLast() {
            if current == hash { return true }
            if seen.insert(current).inserted { next += parents[current] ?? [] }
        }
        return false
    }

    /// The commit's actions, in order, into `menu`. Cherry-Pick is left out for a commit the branch already has.
    func addItems(_ commit: GraphCommit, to menu: NSMenu) {
        let has = inCurrentBranch(commit.hash), branch = info?.current ?? "HEAD"
        for action in CommitAction.allCases where action != .cherryPick || !has {
            let item = menu.add(action.title(branch: branch)) { act(action, on: commit) }
            if let (key, modifiers) = action.key {
                item.keyEquivalent = key
                item.keyEquivalentModifierMask = modifiers
            }
            if action.endsGroup { menu.addItem(.separator()) }
        }
    }

    func act(_ action: CommitAction, on commit: GraphCommit) {
        let wid = worktreeId, short = String(commit.hash.prefix(7))
        switch action {
        case .open: app.workbench.open(DiffTab.uri(wid, commit: commit.hash))
        case .browser:
            Task {
                guard let found = await app.call(GitWebPages(worktreeId: wid)),
                    let url = (found?.commitURL(commit.hash)).flatMap(URL.init)
                else { return }
                PreviewLinks.openOutside(url)
            }
        case .agent: FileActions(app).sendToAgent(text: "commit \(commit.hash.prefix(10)) (\(commit.subject))")
        case .checkOut: checkOut(commit)
        case .branch: createBranch(at: commit)
        case .cherryPick:
            let branch = info?.current ?? "HEAD"
            Task {
                guard
                    await confirm(
                        String(localized: "Cherry-pick \(short) into \(branch)?"),
                        detail: String(localized: "Its changes go onto \(branch) as a new commit."),
                        action: String(localized: "Cherry-Pick"))
                else { return }
                run(GitCommitAct(worktreeId: wid, commit: commit.hash, op: .cherryPick))
            }
        case .revert:
            Task {
                guard
                    await confirm(
                        String(localized: "Revert \(short)?"),
                        detail: String(localized: "A new commit undoes its changes."),
                        action: String(localized: "Revert"))
                else { return }
                run(GitCommitAct(worktreeId: wid, commit: commit.hash, op: .revert))
            }
        case .copyHash: copyText(commit.hash)
        case .copyMessage:
            // The whole message: the graph has the subject, and the body comes with the details.
            Task {
                let body = await app.quiet(GitCommitDetails(id: wid, commit: commit.hash))?.body ?? ""
                copyText(body.isEmpty ? commit.subject : commit.subject + "\n\n" + body)
            }
        }
    }

    /// Asks before HEAD leaves the branch, and offers a branch at the commit instead.
    private func checkOut(_ commit: GraphCommit) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Check out \(String(commit.hash.prefix(7)))?")
        alert.informativeText = String(localized: "You’ll be on no branch.")
        alert.addButton(withTitle: String(localized: "Check Out"))
        alert.addButton(withTitle: String(localized: "Create Branch…"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        Task {
            switch await runSheet(alert) {
            case .alertFirstButtonReturn: run(GitCommitAct(worktreeId: worktreeId, commit: commit.hash, op: .checkout))
            case .alertSecondButtonReturn: createBranch(at: commit)
            default: break
            }
        }
    }

    /// Asks for the new branch's name, as the branch menu's Create Branch… does, then makes it at the commit.
    private func createBranch(at commit: GraphCommit) {
        Task {
            let starts = String(localized: "Starts from \(String(commit.hash.prefix(7))) and switches to it.")
            guard let name = await prompt(String(localized: "Create Branch"), starts), !name.isEmpty else { return }
            run(GitCommitAct(worktreeId: worktreeId, commit: commit.hash, op: .branch, branch: name))
        }
    }

    /// The buttons of a commit's card.
    func card(_ commit: GraphCommit, _ action: CommitCardView.Action) {
        switch action {
        case .open: act(.open, on: commit)
        case .checkOut: act(.checkOut, on: commit)
        case .menu(let button):
            let menu = NSMenu()
            addItems(commit, to: menu)
            button.popUpMenuBelow(menu)
        }
    }
}
