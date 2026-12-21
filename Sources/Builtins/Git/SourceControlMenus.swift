import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// Source Control's branch menu and its ⋯ menu.
extension SourceControlController {
    @objc func branchMenu() {
        if repos != nil { return repoBranchMenu() }
        guard let info else { return }
        let menu = NSMenu()
        menu.addBranches(info) { [weak self] menu in
            guard !info.remote.isEmpty else { return }
            let sub = NSMenu()
            for branch in info.remote {
                sub.add(branch) { self?.run { GitSwitch(id: $0, branch: branch, remote: true) } }
            }
            menu.addItem(.separator())
            menu.add(String(localized: "Remote Branches"), submenu: sub)
        } pick: { [weak self] branch, create in
            guard create else { return self?.run { GitSwitch(id: $0, branch: branch) } ?? () }
            let undo = GitStepUndo.name()
            self?.run(done: String(localized: "Created \(branch) and switched to it"), undo: undo) {
                GitSwitch(id: $0, branch: branch, create: true, undo: undo)
            }
        }
        branchButton.popUpMenuBelow(menu)
    }

    func showMoreMenu() {
        guard let wid = worktreeId else { return }
        let anchor: NSView = moreButton ?? view
        anchor.popUpMenuBelow(repositoryMenu(wid))
    }

    /// What the ⋯ menu lists for workspace `wid`.
    func repositoryMenu(_ wid: String) -> NSMenu {
        let app = self.app, menu = NSMenu()
        menu.add(String(localized: "Pull")) { [weak self] in
            self?.pullPressed()
        }
        menu.add(String(localized: "Push")) { [weak self] in
            self?.pushPressed()
        }
        menu.add(String(localized: "Fetch")) { [weak self] in self?.fetchPressed() }
        menu.add(String(localized: "Refresh")) { [weak self] in self?.reloadAll() }
        // A stash, a pull request and a merge are each one repository's: in a folder of several, they're done there.
        if repos != nil {
            menu.addItem(.separator())
            menu.add(String(localized: "Open All Changes")) { app.workbench.open(DiffTab.uri(wid)) }
            return menu
        }
        menu.addItem(.separator())
        menu.add(String(localized: "Stash Changes")) { [weak self] in
            let undo = GitStepUndo.name()
            self?.run(done: String(localized: "Changes stashed"), undo: undo) { GitStash(id: $0, undo: undo) }
        }
        menu.add(String(localized: "Pop Stash")) { [weak self] in self?.run { GitStash(id: $0, pop: true) } }
        menu.addItem(.separator())
        menu.add(String(localized: "Open All Changes")) { app.workbench.open(DiffTab.uri(wid)) }
        menu.add(String(localized: "Create Pull Request…")) { PRActions(app).create(worktree: wid) }
        if let worktree = app.worktree(wid), let repo = app.repo(worktree.repoId), worktree.path != repo.path {
            menu.add(String(localized: "Merge into \(repo.baseBranch)…")) { [weak self] in self?.mergeIntoBase() }
        }
        return menu
    }
}
