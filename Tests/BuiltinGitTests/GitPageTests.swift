import AppKit
import Core
import DesignKit
import GitKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinGit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

private func commit(
    _ hash: String, _ subject: String = "Fix", title: String? = nil, lane: Int = 0, refs: [String] = []
) -> GraphCommit {
    GraphCommit(
        hash: hash, parents: [], author: "Ada", date: 0, subject: subject, refs: refs, lane: lane, top: [], bottom: [],
        line: lane, title: title)
}
private func info(_ head: String, ahead: Int = 0, behind: Int = 0) -> BranchInfo {
    BranchInfo(
        current: "main", head: head, local: ["main"], remote: [], upstream: "origin/main", ahead: ahead,
        behind: behind, merging: false)
}

extension AppOfItsOwn {
    /// The page reads the project's history by itself, with the commit checked out chosen and its files under it. A
    /// search narrows the list and draws no lines, and the branch's button leaves the other branches out.
    @Test func thePageShowsTheHistoryAndTheChosenCommit() async throws {
        let rig = try await AppRig(files: ["f.txt": "a\n"])
        defer { rig.done() }
        try rig.git("checkout", "-q", "-b", "side")
        try rig.git("commit", "-q", "--allow-empty", "-m", "On the side")
        try rig.git("checkout", "-q", "main")
        try rig.write("f.txt", "a\nb\n")
        try rig.git("commit", "-qam", "Second line")
        let page = GitPageController(app: rig.app, project: rig.project.id)
        rig.show(page, 1000, 700)
        page.view.layoutSubtreeIfNeeded()
        try await waitFor { page.commits.count == 3 }
        #expect(page.selected?.subject == "Second line")
        #expect(page.commits.first { $0.subject == "On the side" } != nil && page.lanes == 2)
        try await waitFor { page.details.changes.map(\.path) == ["f.txt"] }

        // An agent commits on the other branch: this folder's status says nothing of it, and the page has it when it is
        // shown again.
        try rig.git("worktree", "add", "-q", rig.root.path + "/side", "side")
        try Git.run(
            ["commit", "-q", "--allow-empty", "-m", "More on the side"], cwd: rig.root.path + "/side", remotes: .none)
        page.viewWillAppear()
        try await waitFor { page.commits.count == 4 }
        #expect(page.selected?.subject == "Second line")

        page.search.stringValue = "side"
        page.searchNow()
        try await waitFor { page.commits.map(\.subject) == ["More on the side", "On the side"] }
        #expect(page.lanes == 0 && page.details.commit?.subject == "More on the side")

        page.search.stringValue = "nowhere"
        page.searchNow()
        try await waitFor { page.commits.isEmpty }
        #expect(page.selected == nil && page.split.arrangedSubviews[1].isHidden)
    }
}

/// The commit chosen stays chosen when the history is read again with another over it, and the details are its own.
@MainActor @Test func theChosenCommitStaysChosen() {
    let bare = BareApp(), page = GitPageController(app: bare.app, project: bare.project.id)
    _ = page.view
    page.show(GitGraph.Result(commits: [commit("a"), commit("b")], more: false))
    page.table.selectRowIndexes([1], byExtendingSelection: false)
    page.show(GitGraph.Result(commits: [commit("new"), commit("a"), commit("b")], more: false))
    #expect(page.selected?.hash == "b" && page.details.commit?.hash == "b")
    page.show(GitGraph.Result(commits: [commit("new")], more: false))   // it's gone: the newest
    #expect(page.selected?.hash == "new" && page.details.commit?.hash == "new")
}

/// More is asked for once at the list's end, and not at all when there is no more.
@MainActor @Test(arguments: [(true, 2), (false, 1)])
func theListsEndAsksForMoreOnce(more: Bool, batches: Int) {
    let bare = BareApp(), page = GitPageController(app: bare.app, project: bare.project.id)
    _ = page.view
    page.show(GitGraph.Result(commits: [commit("a")], more: more))
    page.readMore()
    page.readMore()
    #expect(page.asked.limit == batches * GitPageController.batch)
}

/// The graph is as wide as its widest commit, up to a third of the column, so the words keep their room.
@MainActor @Test(arguments: [(3, 900, 3), (40, 900, 16), (40, 200, 5), (0, 900, 0)])
func theGraphLeavesTheWordsTheirRoom(widest: Int, column: CGFloat, lanes: Int) throws {
    let bare = BareApp(), page = GitPageController(app: bare.app, project: bare.project.id)
    _ = page.view
    page.widest = widest
    try #require(page.table.tableColumns.first).width = column
    page.fitLanes()
    #expect(page.lanes == lanes)
}

/// The bar says what there is to move and offers that: a pull first, then a push; with nothing to move, neither, but
/// a branch on no remote can still be pushed.
@MainActor
@Test(
    arguments: [
        (0, 4, false, "4 commits to pull", "Fetch|*Pull 4|(Push)"),
        (2, 0, false, "2 commits to push", "Fetch|(Pull)|*Push 2"),
        (2, 3, false, "3 commits to pull · 2 commits to push", "Fetch|*Pull 3|Push 2"),
        (0, 0, false, nil, "Fetch|(Pull)|(Push)"), (0, 0, true, nil, "Fetch|(Pull)|Push")
    ] as [(Int, Int, Bool, String?, String)])
func theBarOffersWhatThereIsToMove(ahead: Int, behind: Int, publishes: Bool, says: String?, buttons: String) {
    let bar = GitPageBar(name: "Kelp", branch: "main", ahead: ahead, behind: behind, publishes: publishes)
    #expect(bar.standing == says)
    let shown = bar.buttons { _ in }.map { button in
        button.isEnabled ? ((button as? TextButton)?.isMain == true ? "*" : "") + button.title : "(\(button.title))"
    }
    #expect(shown.joined(separator: "|") == buttons)
    var busy = bar
    busy.running = "Pulling…"
    #expect(busy.buttons { _ in }.allSatisfy { !$0.isEnabled })
}

/// A merged pull request is headed by its title, so its own subject goes under it and the title isn't said twice; it
/// has the number to open. Any other commit shows its body as it is.
@Test(
    arguments: [
        (
            commit("a", "Merge pull request #12 from x/y", title: "Add it"), "Add it\n\nMore.",
            "Merge pull request #12 from x/y\n\nMore.", 12
        ),
        (commit("a", "Merge pull request #12 from x/y"), "", "", 12), (commit("a", "Fix"), "Why.", "Why.", nil),
        (commit("a", "Revert Merge pull request #12"), "", "", nil)
    ] as [(GraphCommit, String, String, Int?)])
@MainActor func aMergedPullRequestIsToldOnce(commit: GraphCommit, body: String, shown: String, number: Int?) {
    #expect(CommitDetailPane.body(of: commit, body) == shown)
    #expect(CommitDetailPane.pullRequest(commit) == number)
}

extension OneAtATime {
    /// The panel's button opens the project's page in the workspace on screen, and goes to that tab the next time.
    @Test func thePanelsButtonOpensTheProjectsPageOnce() async throws {
        let rig = try await AppRig(files: ["f.txt": "a\n"])
        defer { rig.done() }
        let main = MainWindowController(app: rig.app)
        defer { withExtendedLifetime(main) {} }
        main.showWorkspace(rig.workspace.id)
        let area = try #require(main.editors.current)
        let panel = SourceControlController(app: rig.app)
        rig.show(panel, 320, 640)
        let pages = { area.layout.allTabs.filter { $0.uri == GitPageTab.uri(rig.project.id) }.count }
        #expect(pages() == 0)
        for _ in 0..<2 {
            panel.graphBar.onOpen?()
            #expect(pages() == 1 && area.layout.focusedGroup?.selectedTab?.uri == GitPageTab.uri(rig.project.id))
            area.open(TabURI.file(rig.repo + "/f.txt"))
        }
    }
}

/// The button to the Git page is always on the Graph row, open or folded; Refresh comes beside it under the pointer, or
/// while it works, and the button stays where it is.
@MainActor
@Test(arguments: [(false, false, true), (true, false, false), (false, true, false), (true, true, false)])
func theGraphsRowOpensTheGitPage(hovering: Bool, busy: Bool, refreshHidden: Bool) throws {
    @MainActor func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    let bar = GraphBar()
    bar.frame = NSRect(x: 0, y: 0, width: 300, height: GraphBar.height)
    var opened = 0, folded = 0
    bar.onOpen = { opened += 1 }
    bar.onToggle = { folded += 1 }
    let cell = try #require(all(bar).compactMap { $0 as? SectionCell }.first)
    @MainActor func button(_ tip: String) throws -> IconButton {
        let found = all(bar).compactMap { $0 as? IconButton }.first { $0.toolTip == tip }
        return try #require(found)
    }
    @MainActor func place() throws -> NSRect {
        bar.layoutSubtreeIfNeeded()
        let open = try button("Open Git Page")
        return open.convert(open.bounds, to: bar)
    }
    let rest = try place()
    #expect(rest.width > 0 && rest.maxX <= 300)
    cell.setHover(hovering)
    bar.busy = busy
    #expect(try button("Refresh").isHidden == refreshHidden)
    #expect(try place() == rest && !button("Open Git Page").isHiddenOrHasHiddenAncestor)
    // It takes the click where it shows, so the row under it isn't folded.
    #expect(bar.hitTest(NSPoint(x: rest.midX, y: rest.midY)) === (try button("Open Git Page")))
    click(try button("Open Git Page"))
    #expect(opened == 1 && folded == 0)
}

/// A project's page opens where its tab is already, else in the workspace on screen when that is the project's, else
/// in the project's own folder.
@MainActor
@Test(
    arguments: [
        (nil, "side", "side"), ("main", "side", "main"), ("side", "main", "side"), (nil, "elsewhere", "main")
    ] as [(String?, String, String)])
func aProjectsPageOpensWhereItIs(open: String?, on screen: String, place: String) {
    let bare = BareApp(), wb = bare.app.workbench, id = bare.project.id, uri = GitPageTab.uri(id)
    bare.app.worktrees = [
        Worktree(id: "main", repoId: id, branch: "main", path: bare.repo),
        Worktree(id: "side", repoId: id, branch: "side", path: bare.repo + "-side"),
        Worktree(id: "elsewhere", repoId: "r9", branch: "main", path: "/tmp/kelp-elsewhere")
    ]
    if let open { wb.layouts[open].add(uri) }
    wb.workspaceId = screen
    #expect(wb.place(of: uri, project: id) == place)
}
