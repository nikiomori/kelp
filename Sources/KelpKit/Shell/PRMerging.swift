import AppKit
import Core
import DesignKit

/// The user's merge of a pull request, offered beside it wherever it's shown.
@MainActor
package struct PRMerging {
    let app: AppModel, repoId: String, pr: GitHub.PullRequest, folder: String?

    /// `folder` is the pull request's own workspace, if it has one. gh needs a checkout of the project, any one.
    package init(app: AppModel, repoId: String, pr: GitHub.PullRequest, folder: String? = nil) {
        (self.app, self.repoId, self.pr, self.folder) = (app, repoId, pr, folder)
    }

    /// GitHub's three ways to merge, as a menu. The commit on screen is the one that lands (`--match-head-commit`).
    /// Each item ends in "…", because it asks before it merges.
    package func menu(done: @escaping () -> Void) -> NSMenu {
        let menu = NSMenu()
        // A joint pull request goes in with a merge commit only: squashed, it would leave those it took in open.
        let joint = app.latest(PRsEvent.self, repoId)?.joint?.number == pr.number
        for (item, title, method) in [
            (String(localized: "Squash and Merge…"), String(localized: "Squash and Merge"), "squash"),
            (String(localized: "Create a Merge Commit…"), String(localized: "Create a Merge Commit"), "merge"),
            (String(localized: "Rebase and Merge…"), String(localized: "Rebase and Merge"), "rebase")
        ] where !joint || method == "merge" {
            menu.add(item) { merge(method: method, title: title, done: done) }
        }
        return menu
    }

    private func merge(method: String, title: String, done: @escaping () -> Void) {
        Task {
            guard
                await confirm(String(localized: "\(title) #\(String(pr.number))?"), action: String(localized: "Merge"))
            else {
                return
            }
            guard let wid = folder ?? app.worktrees.first(where: { $0.repoId == repoId })?.id else {
                NSSound.beep()
                return
            }
            let merge = GitHubPRMerge(worktreeId: wid, pr: pr.number, method: method, head: pr.headRefOid)
            if await app.call(merge) != nil {
                Banner.show(String(localized: "Merged #\(String(pr.number))"))
                app.watchAgain(.prs, repoId)   // the open PRs are read again, and the list follows them
                done()
            }
        }
    }
}
