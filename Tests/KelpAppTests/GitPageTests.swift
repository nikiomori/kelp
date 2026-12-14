import AppKit
import Core
import DesignKit
import GitKit
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinGit
@testable import KelpKit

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
        button.isEnabled ? (button is TextButton ? "" : "*") + button.title : "(\(button.title))"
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

private let here = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-page-atlas")
private let other = Repo(id: "r2", name: "Orchard", path: "/tmp/kelp-page-orchard")
private let plain = Repo(id: "r3", name: "Plain", path: "/tmp/kelp-page-plain")
private let homes = [here, other, plain].map {
    Worktree(id: "w-\($0.id)", repoId: $0.id, branch: "main", path: $0.path)
}

extension OneAtATime {
    /// The button to a project's Git page is always on the project you're in and under the pointer on another; a
    /// folder that isn't a repository has none. Beside the one that stays, the + has its room from the start, so the
    /// button doesn't move when the pointer comes.
    @Test func aProjectsRowHasAButtonToItsGitPage() throws {
        try withSidebar(repos: [here, other, plain], worktrees: homes, sessions: []) { vc, o in
            vc.app.extensions.reload()
            for (home, branches) in zip(homes, [info("a"), info("b"), nil]) {
                vc.app.land(GitEvent(worktree: home.id, branches: branches, error: branches == nil ? "not git" : nil))
            }
            vc.app.workbench.workspaceId = "w-r1"
            vc.refresh(moving: false)
            vc.updateVisibleCells()
            let cells = (0..<o.numberOfRows).compactMap {
                o.view(atColumn: 0, row: $0, makeIfNecessary: true) as? SidebarCell
            }
            @MainActor func cell(_ name: String) throws -> SidebarCell {
                let found = cells.first { $0.title.stringValue == name }
                return try #require(found)
            }
            @MainActor func place(_ cell: SidebarCell) -> CGFloat {
                cell.layoutSubtreeIfNeeded()
                return cell.markButton.convert(cell.markButton.bounds, to: cell).minX
            }
            let atlas = try cell("Atlas"), orchard = try cell("Orchard"), bare = try cell("Plain")
            #expect([atlas, orchard, bare].map { $0.markButton.isHidden } == [false, true, true])
            #expect(atlas.markButton.toolTip == "Git: Atlas")
            let rest = place(atlas)
            for row in [atlas, orchard, bare] { row.showHoverControls(true) }
            #expect([atlas, orchard, bare].map { $0.markButton.isHidden } == [false, false, true])
            #expect(place(atlas) == rest && atlas.add?.alphaValue == 1 && atlas.add?.isHidden == false)
            atlas.showHoverControls(false)
            orchard.showHoverControls(false)
            #expect(atlas.add?.alphaValue == 0 && orchard.add?.isHidden == true && orchard.markButton.isHidden)
        }
    }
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
