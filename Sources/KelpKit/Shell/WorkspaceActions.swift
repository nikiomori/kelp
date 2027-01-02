import AppKit
import Core
import CoreDatabases
import DesignKit
import WorkbenchKit

@MainActor
package struct WorkspaceActions {
    @_spi(Window) public let app: AppModel
    package init(_ app: AppModel) { self.app = app }

    /// Reveals the focused tab's file or else the workspace's folder (Xcode's "Show in Finder" works on the selection).
    @_spi(Window) public func revealCurrent() {
        // Nothing of a remote project is in the Finder (its folder here holds only its marker).
        let path = app.workbench.editor?.focusedContent?.fileURL?.path ?? app.worktree(app.workbench.workspaceId)?.path
        guard let path, Self.onHost(path) == nil else {
            NSSound.beep()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// What exists only in a branch's folder. None of it may go without the user being asked.
    struct Work {
        var dirty: Bool, commits: Int
        var isAny: Bool { dirty || commits > 0 }
        var words: [String] {
            (dirty ? [String(localized: "It has uncommitted changes that will be lost.")] : [])
                + (commits > 0
                    ? [
                        String(
                            localized:
                                "\(commits) commits on this branch aren’t on any other branch or remote and will be lost."
                        )
                    ] : [])
        }
    }

    /// The work on a branch's folder, or nil when it can't be told (for example, the folder is gone).
    func work(on id: String) async -> Work? {
        guard let dirty = await app.quiet(WorktreeDirty(id: id)),
            let commits = await app.quiet(WorktreeUnmerged(id: id))
        else {
            return nil
        }
        return Work(dirty: dirty, commits: commits)
    }

    @_spi(Window) public func delete(_ worktree: Worktree) {
        Task {
            let pages = await pages(in: worktree)
            guard let (alert, work) = await deleteQuestion(worktree) else { return }
            offerKeeping(pages, in: alert)
            guard await runSheet(alert) == .alertFirstButtonReturn else { return }
            await keep(pages, of: worktree, if: alert)
            await discard(worktree, work)
        }
    }

    /// The question to ask before deleting. It is nil when what would be lost can't be told, so the failed call's
    /// banner says why, instead of a question that reads as if nothing would be lost.
    func deleteQuestion(_ worktree: Worktree) async -> (NSAlert, Work)? {
        guard let dirty = await app.call(WorktreeDirty(id: worktree.id)),
            let commits = await app.call(WorktreeUnmerged(id: worktree.id))
        else { return nil }
        let work = Work(dirty: dirty, commits: commits)
        // The workspace's own copies of the project's databases that aren't files in its folder are dropped with it
        let copies = (await app.quiet(DatabaseList(worktreeId: worktree.id)) ?? [])
            .filter { $0.copy != nil && !$0.engine.isFile }.map(\.name).joined(separator: ", ")
        let alert = NSAlert()
        alert.messageText = String(localized: "Delete “\(worktree.displayName)” and its branch?")
        alert.informativeText =
            (work.isAny
                ? work.words.joined(separator: " ")
                : String(localized: "The checkout and branch \(worktree.branch) are removed. Running agents stop."))
            + Session.childrenWords(
                of: app.sessions.filter { $0.worktreeId == worktree.id }.map(\.id), in: app.sessions)
            + (copies.isEmpty ? "" : " " + String(localized: "Its database copy \(copies) goes too."))
        alert.addButton(
            withTitle: work.isAny
                ? String(localized: "Delete and Lose Changes") : String(localized: "Delete Folder and Branch")
        )
        .hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.alertStyle = work.isAny ? .critical : .warning
        return (alert, work)
    }

    private func discard(_ worktree: Worktree, _ work: Work) async {
        guard await UnsavedChanges.confirm(closing: [worktree.id], in: app) else { return }
        stepAway(from: worktree)
        await app.call(WorktreeRemove(id: worktree.id, force: work.dirty, dropCommits: work.commits > 0))
    }

    /// Whether Remove Clean Worktrees… is offered: not on another machine, where the worktrees aren't looked at.
    @_spi(Window) public static func cleansWorktrees(_ repo: Repo) -> Bool { repo.isOnThisMac }

    /// Removes the project's other git worktrees with nothing uncommitted (agents leave them in `.claude/worktrees`),
    /// after one question. Git itself keeps any that changed meanwhile, and Kelp's own workspaces aren't among them.
    @_spi(Window) public func removeCleanWorktrees(_ repo: Repo) {
        Task {
            guard let all = await app.call(RepoWorktreeSizes(id: repo.id)) else { return }
            let clean = all.filter(\.removable), alert = NSAlert()
            guard !clean.isEmpty else {
                // Nothing to remove is a result, so a banner says it: a sheet would ask a question with one answer.
                let why =
                    all.isEmpty
                    ? String(localized: "The project has no other git worktrees.")
                    : String(
                        localized:
                            "Each of its \(all.count) worktrees has uncommitted changes, is locked or is in use in Kelp."
                    )
                return Banner.show(String(localized: "No clean worktrees in “\(repo.name)”") + ". " + why)
            }
            let size = WorktreeSizes.size(clean.reduce(0) { $0 + $1.bytes })
            alert.messageText =
                clean.count == 1
                ? String(
                    localized:
                        "Remove the clean worktree “\(WorktreeSizes.name(clean[0].path, root: repo.path))” (\(size))?")
                : String(localized: "Remove \(clean.count) clean worktrees (\(size))?")
            let names = clean.prefix(10).map {
                "\(WorktreeSizes.name($0.path, root: repo.path))  \(WorktreeSizes.size($0.bytes))"
            }
            alert.informativeText =
                (clean.count > 1 ? names.joined(separator: "\n") + (clean.count > 10 ? "\n…" : "") + "\n\n" : "")
                + String(
                    localized: """
                        Nothing uncommitted is lost: git removes only clean worktrees. A branch goes too if its commits are on another branch. \
                        Ignored files (builds, copied .env) go with the folder.
                        """)
            alert.addButton(
                withTitle: clean.count == 1
                    ? String(localized: "Remove Worktree") : String(localized: "Remove \(clean.count) Worktrees")
            )
            .hasDestructiveAction = true
            alert.addButton(withTitle: String(localized: "Cancel"))
            guard await runSheet(alert) == .alertFirstButtonReturn,
                let res = await app.call(RepoRemoveWorktrees(id: repo.id, paths: clean.map(\.path)))
            else { return }
            let freed = WorktreeSizes.size(clean.filter { res.removed.contains($0.path) }.reduce(0) { $0 + $1.bytes })
            if let why = res.kept.values.first {
                Banner.show(
                    String(localized: "Removed \(res.removed.count), kept \(res.kept.count): \(why)"), style: .error)
            } else {
                Banner.show(String(localized: "Removed \(res.removed.count) worktrees, \(freed) freed"))
            }
        }
    }

    /// Closes a group at once and leaves the project's files: it goes out of the sidebar as Archive takes it (its
    /// agents paused, its folder, branch and tabs kept) while a banner offers Undo, and is removed once a minute is
    /// over, which ⇧⌘T can undo too. Only what couldn't come back is asked first: work on its branch that is nowhere
    /// else, its pages, unsaved files. A project's own screen stays.
    @_spi(Window) public func close(_ worktree: Worktree) {
        guard let repo = app.repo(worktree.repoId),
            worktree.id != mainWorkspace(of: repo, among: app.workspaces(of: repo))?.id
        else {
            NSSound.beep()
            return
        }
        Task {
            if worktree.path != repo.path, let work = await work(on: worktree.id), work.isAny {
                await closeKeeping(worktree, work)
                return
            }
            guard await askAboutPages(closing: worktree),
                await UnsavedChanges.confirm(closing: [worktree.id], in: app)
            else { return }
            await closeWithUndo(worktree)
        }
    }

    /// Archives the group, and removes it once its minute is over and the banner offering Undo has left unanswered.
    /// Until then nothing is removed, so Kelp quitting meanwhile leaves it archived (Window › Archived Groups), and one
    /// brought back from there meanwhile stays. Undo or ⇧⌘T puts it back, on screen if it was.
    private func closeWithUndo(_ worktree: Worktree) async {
        let app = self.app, id = worktree.id, wasOnScreen = app.workbench.workspaceId == id
        let agents = app.sessions.count { $0.worktreeId == id && $0.isAgent && $0.status != .exited }
        let words = Self.closed(worktree.displayName, tabs: app.workbench.layouts[id].paneTabs.count, agents: agents)
        stepAway(from: worktree)
        guard await app.call(WorktreeArchive(id: id)) != nil else {
            if wasOnScreen { app.workbench.show(workspace: id, comes: false) }
            return
        }
        let group = ClosedGroup(id: id, at: Date(), wasOnScreen: wasOnScreen)
        app.workbench.closedGroups.append(group)
        Banner.show(
            words, action: (String(localized: "Undo"), { WorkspaceActions(app).reopen(group) }),
            gone: { WorkspaceActions(app).removeWhenOver(group) },
            while: { app.workbench.closedGroups.contains(group) })
    }

    /// The banner's words for a closed group: "Closed “fix-login” and its 3 tabs. Its agent is paused."
    static func closed(_ name: String, tabs: Int, agents: Int) -> String {
        let closed =
            switch tabs {
            case 0: String(localized: "Closed “\(name)”.")
            case 1: String(localized: "Closed “\(name)” and its tab.")
            default: String(localized: "Closed “\(name)” and its \(tabs) tabs.")
            }
        let paused: String? =
            switch agents {
            case 0: nil
            case 1: String(localized: "Its agent is paused.")
            default: String(localized: "Its \(agents) agents are paused.")
            }
        return [closed, paused].compactMap(\.self).joined(separator: " ")
    }

    /// The warning that closing takes a paused agent's tab and its history too, so it can't be opened from Kelp again.
    private func pausedGo(_ count: Int) -> String {
        count == 0
            ? ""
            : (count == 1
                ? String(localized: "1 paused agent closes for good. ")
                : String(localized: "\(count) paused agents close for good. "))
    }

    /// Closes a group whose branch has work of its own, keeping the branch unless the user says otherwise, because that
    /// work can't be got back.
    private func closeKeeping(_ worktree: Worktree, _ work: Work) async {
        let alert = NSAlert()
        alert.messageText = String(localized: "“\(worktree.displayName)” has work that’s nowhere else")
        alert.informativeText =
            (work.words + [
                String(localized: "Archive keeps it, agents paused, until Window › Archived Groups brings it back.")
            ])
            .joined(separator: " ")
        alert.addButton(withTitle: String(localized: "Archive"))
        alert.addButton(withTitle: String(localized: "Delete and Lose Changes")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\u{1b}"
        switch await runSheet(alert) {
        case .alertFirstButtonReturn: archive(worktree)
        case .alertSecondButtonReturn: await discard(worktree, work)
        default: break
        }
    }

    /// Lets the user pick the project's folder again after it was moved or renamed. Its workspaces follow.
    @_spi(Window) public func relocate(_ repo: Repo) {
        Task {
            guard
                let url = await chooseFolder(
                    prompt: String(localized: "Choose"), message: String(localized: "Where is “\(repo.name)” now?"),
                    from: URL(fileURLWithPath: (repo.path as NSString).deletingLastPathComponent))
            else { return }
            await app.call(RepoRelocate(id: repo.id, path: url.path))
        }
    }

    /// Moves chats into a group of their own, named after the first chat. Their agents go on where they are.
    @_spi(Window) public func newGroup(from chats: [String]) async {
        guard let first = chats.first.flatMap(app.session), let worktree = app.worktree(first.worktreeId),
            let made = await app.call(WorkspaceCreate(repoId: worktree.repoId))
        else { return }
        await app.call(WorktreeNote(id: made.id, note: app.catalog.displayName(first)))
        await move(chats, to: made.id)
    }

    /// Closes several workspaces at once (sidebar multi-selection) with one question; each project keeps at least one.
    /// A workspace on its own branch goes if nothing is only there, and is archived otherwise, so nothing is lost.
    @_spi(Window) public func close(_ ws: [Worktree]) {
        let model = app
        let plan = WorkspaceClosing(picked: ws, open: model.openWorkspaces, repos: model.repos),
            closing = plan.ids
        guard !closing.isEmpty else {
            NSSound.beep()
            return
        }
        let open = model.sessions.filter { session in
            session.worktreeId.map(closing.contains) == true && session.status != .exited
        }
        let running = open.filter { $0.status != .paused }
        let name = ws.first { $0.id == closing[0] }?.displayName ?? ""
        let question =
            closing.count == 1
            ? String(localized: "Close “\(name)”?") : String(localized: "Close \(closing.count) groups?")
        let detail =
            pausedGo(open.count - running.count)
            + (running.isEmpty
                ? ""
                : running.count == 1
                    ? String(localized: "1 running session stops. ")
                    : String(localized: "\(running.count) running sessions stop. "))
            + String(localized: "Files in the projects are not touched.")
            + (plan.keptSome ? " " + String(localized: "A project’s own chats stay.") : "")
        let action =
            running.isEmpty
            ? String(localized: "Close")
            : running.count == 1
                ? String(localized: "Stop 1 Session and Close")
                : String(localized: "Stop \(running.count) Sessions and Close")
        Task {
            guard await confirm(question, detail: detail, action: action, destructive: !open.isEmpty),
                await UnsavedChanges.confirm(closing: closing, in: app)
            else { return }
            if let id = app.workbench.workspaceId, closing.contains(id),
                let other = model.openWorkspaces.first(where: { !closing.contains($0.id) })
            {
                app.workbench.show(workspace: other.id, comes: false)
            }
            for id in plan.remove { await model.call(WorktreeRemove(id: id)) }
            for id in plan.archive {
                if await work(on: id)?.isAny == false {
                    await model.call(WorktreeRemove(id: id))
                } else {
                    await model.call(WorktreeArchive(id: id))
                }
            }
        }
    }

    /// Takes a workspace out of the sidebar with nothing lost. Its agents pause and its tabs stay until it comes back
    /// (Window › Archived Workspaces).
    package func archive(_ worktree: Worktree) {
        Task {
            guard await UnsavedChanges.confirm(closing: [worktree.id], in: app) else { return }
            stepAway(from: worktree)
            if await app.call(WorktreeArchive(id: worktree.id)) != nil {
                Banner.show(
                    String(localized: "“\(worktree.displayName)” archived. Window › Archived Groups brings it back."))
            }
        }
    }

    /// Shows another of the project's workspaces first when `worktree`, which is about to go, is the one on screen.
    private func stepAway(from worktree: Worktree) {
        guard app.workbench.workspaceId == worktree.id,
            let other = app.openWorkspaces.first(where: { $0.repoId == worktree.repoId && $0.id != worktree.id })
        else { return }
        app.workbench.show(workspace: other.id, comes: false)
    }

    @_spi(Window) public func unarchive(_ id: String) {
        Task {
            await app.call(WorktreeUnarchive(id: id))
            app.workbench.show(workspace: id)
        }
    }

    @_spi(Window) public func removeProject(_ repo: Repo) {
        let branches = app.worktrees.filter { $0.repoId == repo.id && $0.path != repo.path }
        let detail = [
            String(localized: "Its agents stop, and its chats and routines leave Kelp for good."),
            branches.isEmpty
                ? nil : String(localized: "Folders of its branch groups stay on disk, and Kelp no longer lists them."),
            String(localized: "The repository on disk is not touched.")
        ].compactMap { $0 }.joined(separator: " ")
        Task {
            guard
                await confirm(
                    String(localized: "Remove “\(app.projectName(repo.id) ?? repo.name)” from Kelp?"), detail: detail,
                    action: String(localized: "Remove"), destructive: true),
                await UnsavedChanges.confirm(closing: app.worktrees.filter { $0.repoId == repo.id }.map(\.id), in: app)
            else { return }
            await app.call(RepoRemove(id: repo.id))
        }
    }
}
