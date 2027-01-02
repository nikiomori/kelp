import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinActivity
@testable import BuiltinFiles
@testable import BuiltinGit
@testable import BuiltinIssues
@_spi(Window) @testable import KelpKit

/// A panel swapped out of the inspector, or under a collapsed one, rebuilds nothing on each change: what came meanwhile
/// shows, the latest of it, once the panel does.
@MainActor private func tables(in v: NSView) -> [NSTableView] {
    (v as? NSTableView).map { [$0] } ?? v.subviews.flatMap(tables)
}
@MainActor private func cell(_ table: NSTableView, _ row: Int) -> NSView? {
    table.view(atColumn: 0, row: row, makeIfNecessary: true)
}
/// The words and button titles on show in `v`.
@MainActor private func shown(_ v: NSView) -> [String] {
    guard !v.isHidden else { return [] }
    let own = (v as? NSButton)?.title ?? (v as? NSTextField)?.stringValue ?? ""
    return (own.isEmpty ? [] : [own]) + v.subviews.flatMap(shown)
}
/// Long enough for a change to reach a panel's `track` (the next turn of the main queue), had it been going to: the
/// main queue runs in order, so its turns after the change come after `track`'s.
@MainActor private func settle() async throws { await mainActorTurns() }
/// Laid out and settled: the cells a row has now are the ones it keeps until it's drawn again.
@MainActor private func steady(_ table: NSTableView) async throws {
    try await settle()
    table.window?.layoutIfNeeded()
    for row in 0..<table.numberOfRows { _ = cell(table, row) }
}

extension AppOfItsOwn {
    /// A refresh that fails keeps what was read before, under a line that says why. The next good read takes the line
    /// away. What is not a failure to wait out has nothing to keep and takes the list's place: a folder that is no
    /// repository any more, a project with no remote on GitHub.
    @Test func aFailedRefreshKeepsTheRowsUnderALine() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        try rig.write("kept.txt", "b\n")
        let git = SourceControlController(app: rig.app)
        rig.show(git, 320, 700)
        git.followWatches()
        #expect(try await waitFor { !git.changes.isEmpty })
        let key = try #require(git.gitKey), read = try #require(rig.app.latest(GitEvent.self, key))
        rig.app.land(GitEvent(worktree: key, error: "fatal: index file corrupt"))
        try await settle()
        #expect(!git.changes.isEmpty && git.failureBar.shown == "fatal: index file corrupt")
        rig.app.land(read)
        try await settle()
        #expect(!git.changes.isEmpty && git.failureBar.shown == nil)
        rig.app.land(GitEvent(worktree: key, error: "fatal: not a git repository"))
        try await settle()
        #expect(git.changes.isEmpty && git.failureBar.shown == nil)

        let runs = CIRunsController(app: rig.app)
        rig.show(runs, 320, 700)
        try await settle()
        let run = CIRuns.Run(
            id: 1, title: "Fix", workflow: "CI", status: "completed", conclusion: "success", event: "push", url: "",
            createdAt: "")
        rig.app.land(CIEvent(worktree: key, result: CIRunsList.Result(branch: "main", runs: [run], workflows: [])))
        #expect(try await waitFor { runs.runs.count == 1 })
        rig.app.land(CIEvent(worktree: key, error: "HTTP 502"))
        #expect(try await waitFor { runs.failureBar.shown == "HTTP 502" })
        #expect(runs.runs.count == 1)
        rig.app.land(CIEvent(worktree: key, error: GitHub.noRemote))
        #expect(try await waitFor { runs.failureBar.shown == nil })
        // It says what adds a remote, and offers no Try Again, which can't change anything until one is added.
        let said = shown(runs.view)
        #expect(said.contains("CI runs show here once this project has a remote on GitHub."))
        #expect(said.contains("git remote add origin <url>") && !said.contains("Try Again"))
    }

    /// Hiding the list and closing its history strip can lay out rows from before the refresh.
    @Test func aShrinkingCIOutlineKeepsItsRowsUntilReload() async throws {
        let bare = BareApp(), panel = CIRunsController(app: bare.app), key = bare.app.gitKey(bare.workspace.id)
        bare.app.workbench.workspaceId = bare.workspace.id
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 700), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentViewController = panel
        defer { window.contentViewController = nil }
        func refresh(_ ids: [Int]) {
            let runs = ids.map {
                CIRuns.Run(
                    id: $0, title: "Run \($0)", workflow: "CI", status: "completed", conclusion: "success",
                    event: "push", url: "", createdAt: "")
            }
            bare.app.land(CIEvent(worktree: key, result: .init(branch: "main", runs: runs, workflows: [])))
        }
        refresh([3, 2])
        try #require(try await waitFor { panel.outline.numberOfRows == 2 })
        let list = try #require(panel.outline.enclosingScrollView?.superview)
        var countsAtHide: (rows: Int, children: Int)?
        let recordCounts: @MainActor () -> Void = {
            let children = panel.outlineView(panel.outline, numberOfChildrenOfItem: nil)
            countsAtHide = (panel.outline.numberOfRows, children)
        }
        let observation = list.observe(\.isHidden, options: [.new]) { _, change in
            if change.newValue == true { MainActor.assumeIsolated(recordCounts) }
        }
        defer { observation.invalidate() }

        refresh([])
        try #require(try await waitFor { panel.outline.numberOfRows == 0 })
        let counts = try #require(countsAtHide)
        #expect(counts.rows == counts.children)
        refresh([4])
        try #require(try await waitFor { panel.outline.numberOfRows == 1 })
        let row = try #require(cell(panel.outline, 0))
        #expect(shown(row).contains("Run 4"))
    }

    @Test func artifactsOutOfTheWindowRebuildWhenBack() async throws {
        let bare = BareApp(), wid = bare.workspace.id
        bare.app.workbench.workspaceId = wid
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 500), styleMask: [.titled], backing: .buffered,
            defer: true)
        let panel = ArtifactsPanel(app: bare.app)
        window.contentView?.addSubview(panel.view)
        panel.view.removeFromSuperview()   // another panel took its place
        let page = ArtifactItem(
            slug: "p", type: "page", title: "Plan", created: Date().timeIntervalSince1970, target: "/tmp/p.html")
        bare.app.land(ArtifactsEvent(worktree: wid, items: [page]))
        try await settle()
        #expect(panel.rows.isEmpty)
        window.contentView?.addSubview(panel.view)
        #expect(panel.rows.count == 2)   // its day's heading and the page
    }

    @Test func sourceControlUnderACollapsedInspectorAppliesGitWhenShown() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let wid = rig.workspace.id
        try rig.write("f.txt", "b\n")
        let vc = SourceControlController(app: rig.app)
        rig.show(vc, 320, 700)
        vc.view.isHidden = true
        rig.app.watch(.git, wid)   // as the Files panel or a diff tab would
        defer { rig.app.unwatch(.git, wid) }
        #expect(try await waitFor { rig.app.latest(GitEvent.self, wid)?.changes?.isEmpty == false })
        try await settle()
        #expect(vc.changes.isEmpty)
        vc.view.isHidden = false
        #expect(!vc.changes.isEmpty && vc.changes == rig.app.latest(GitEvent.self, wid)?.changes)   // at once
    }

    @Test func filesRedrawOnlyTheBadgesThatMovedAndNoneWhileHidden() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let wid = rig.workspace.id
        defer {
            rig.app.latest(GitEvent.self).byKey[wid] = nil
            rig.app.latest(FilesEvent.self).byKey[wid] = nil
        }
        let panel = FilesPanel(app: rig.app)
        rig.show(panel, 300, 500)
        rig.app.land(FilesEvent(worktree: wid, paths: ["a.txt", "b.txt"], ignored: []))
        #expect(try await waitFor { panel.outline.numberOfRows == 2 })
        /// Measures the project's disk use, which draws every row again when it comes.
        @MainActor func measure() async throws {
            let repo = rig.project.id
            #expect(try await waitFor { !panel.disk.measuring.contains(repo) })   // the foot's own, if it is at it
            let last = panel.disk.byRepo[repo]?.at
            panel.disk.measure(repo, app: rig.app, again: true)
            #expect(try await waitFor { panel.disk.byRepo[repo].map { $0.at != last } ?? false })
        }
        try await measure()
        try await steady(panel.outline)
        // A row's git letter: a row is drawn again in the cell it had (cells are used again), so it's read, not compared.
        @MainActor func letter(_ row: Int) -> String {
            let fields = cell(panel.outline, row)?.subviews.compactMap { $0 as? NSTextField } ?? []
            return fields.last?.stringValue ?? ""
        }
        let b = cell(panel.outline, 1)
        rig.app.land(GitEvent(worktree: wid, changes: [FileChange(path: "a.txt", index: ".", worktree: "M")]))
        #expect(try await waitFor { letter(0) == "M" })
        #expect(cell(panel.outline, 1) === b && letter(1).isEmpty)   // its badge didn't change: not drawn again

        try await steady(panel.outline)
        panel.view.isHidden = true
        rig.app.land(GitEvent(worktree: wid, changes: [FileChange(path: "b.txt", index: ".", worktree: "M")]))
        try await measure()
        try await settle()
        #expect(letter(0) == "M" && letter(1).isEmpty)   // hidden: nothing drawn
        panel.view.isHidden = false
        #expect(letter(0).isEmpty && letter(1) == "M")
    }

    /// A chat on a pull request that a task names too: its news drew the whole list again, on screen or not.
    @Test func pullRequestsRedrawOnlyTheRowWhoseChatMovedAndNoneWhileHidden() async throws {
        let bare = BareApp(), app = bare.app, repo = bare.project.id
        app.worktrees += [7, 8].map { Worktree(id: "w\($0)", repoId: repo, branch: "b\($0)", path: "/tmp/\($0)") }
        app.sessions = [7, 8].map {
            var chat = Session(id: "c\($0)", cwd: "/", command: "claude", agent: "claude", title: "Chat \($0)")
            (chat.worktreeId, chat.status) = ("w\($0)", .working)
            return chat
        }
        let pulls = [7, 8].map {
            GitHub.PullRequest(
                number: $0, title: "T", url: "hidden/\($0)", author: "bo", headRefName: "b\($0)", isDraft: false,
                state: "OPEN", checks: .init())
        }
        app.land(PRsEvent(repo: repo, prs: pulls))
        let tasks = [7, 8].map { TaskLine(id: "t\($0)", text: "T", line: $0, chats: ["c\($0)"]) }
        app.latest(TasksEvent.self).byKey[repo] = TasksEvent(
            repo: repo, pages: [TaskPage(path: "/tmp/doc.md", slug: "tasks", title: "Tasks", tasks: tasks)])
        let panel = TasksViewController(app: app, watch: PRWatch(app: app)), table = panel.table
        panel.show(worktree: bare.workspace.id)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.titled], backing: .buffered,
            defer: true)
        defer { withExtendedLifetime(window) {} }
        window.contentView?.addSubview(panel.view)
        panel.view.frame = window.contentView?.bounds ?? .zero
        try #require(try await waitFor { table.numberOfRows == 2 })
        try await steady(table)
        func says(_ row: Int) -> [String] { cell(table, row).map(shown) ?? [] }
        let first = cell(table, 0), second = cell(table, 1)
        #expect(says(0).contains("Chat 7") && says(1).contains("Chat 8"))
        (app.sessions[0].title, app.sessions[0].status) = ("Renamed", .waiting)
        #expect(try await waitFor { says(0).contains("Renamed") })
        #expect(cell(table, 0) !== first && cell(table, 1) === second)

        try await steady(table)
        let renamed = cell(table, 0)
        panel.view.isHidden = true
        for (title, status) in [("First", AgentStatus.waiting), ("Latest", .error)] {
            (app.sessions[1].title, app.sessions[1].status) = (title, status)
            try await settle()
        }
        #expect(cell(table, 1) === second)   // hidden: nothing drawn
        panel.view.isHidden = false
        #expect(says(1).contains("Latest") && cell(table, 0) === renamed)   // at once
    }

    @Test func activityRedrawsOnlyFiguresThatShowAChange() async throws {
        let bare = BareApp()
        var session = Session(cwd: "/", command: "x", agent: "shell", status: .working)
        session.worktreeId = bare.workspace.id
        bare.app.sessions = [session]
        let vc = ActivityController(app: bare.app)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.contentViewController = vc
        defer { window.contentViewController = nil }   // the window kept until then
        let table = try #require(tables(in: vc.view).first)
        func measured(_ cpu: Double) -> ActivityEvent {
            ActivityEvent(usage: [.init(session: session.id, cpu: cpu, memory: 1000, processes: 2)])
        }
        bare.app.land(measured(1.21))
        #expect(try await waitFor { table.numberOfRows == 1 })
        try await steady(table)
        let row = cell(table, 0)
        bare.app.land(measured(1.23))   // still "1.2%"
        try await settle()
        #expect(cell(table, 0) === row)
        bare.app.land(measured(5))
        #expect(try await waitFor { cell(table, 0) !== row })
    }
}
