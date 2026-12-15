import AppKit
import Core
import DesignKit
import GitKit
import TestSupport
import Testing

@testable import BuiltinGit
@testable import KelpKit

private func branch(_ name: String, ahead: Int, behind: Int = 0) -> BranchRow {
    BranchRow(name: name, ahead: ahead, behind: behind, date: 0, subject: "Fix")
}
private let list = GitBranchList.Result(
    base: "main",
    branches: [
        branch("main", ahead: 0), branch("search/rank", ahead: 3, behind: 2), branch("fix/login", ahead: 1),
        branch("done/one", ahead: 0, behind: 40), branch("done/two", ahead: 0, behind: 9)
    ])

/// Branches opens on those with commits main doesn't have. main itself is in neither of the first two, and the field
/// keeps the names that have its text, in any case.
@Test(arguments: [
    (BranchesPlace.Filter.notInMain, "", ["search/rank", "fix/login"]),
    (.inMain, "", ["done/one", "done/two"]),
    (.all, "", ["main", "search/rank", "fix/login", "done/one", "done/two"]),
    (.notInMain, "LOGIN", ["fix/login"]),
    (.inMain, "rank", [])
])
@MainActor func theBranchesFilterKeepsWhatItSays(filter: BranchesPlace.Filter, find: String, names: [String]) {
    #expect(BranchesPlace.rows(list, filter, find: find).map(\.name) == names)
}

@MainActor @Test func theFiltersCountWhatTheyKeep() {
    #expect(BranchesPlace.labels(list) == ["Not in main 2", "In main 2", "All 5"])
    #expect(BranchesPlace.labels(nil) == ["Not in main", "In main", "All"])
}

/// A column says "—" where a branch has nothing to say: no commits main lacks (in the faintest grey), no remote, no
/// worktree. A branch whose remote branch was deleted says so.
@MainActor
@Test(arguments: [
    (BranchesPlace.Column.ahead, BranchRow(name: "a", ahead: 0, behind: 0, date: 0, subject: ""), "—", true),
    (.ahead, BranchRow(name: "a", ahead: 1234, behind: 0, date: 0, subject: ""), 1234.formatted(), false),
    (.remote, BranchRow(name: "a", ahead: 0, behind: 0, date: 0, subject: ""), "—", false),
    (
        .remote, BranchRow(name: "a", ahead: 0, behind: 0, upstream: "origin/a", date: 0, subject: ""), "on origin",
        false
    ),
    (
        .remote, BranchRow(name: "a", ahead: 0, behind: 0, upstream: "origin/a", gone: true, date: 0, subject: ""),
        "deleted", false
    ),
    (
        .worktree, BranchRow(name: "a", ahead: 0, behind: 0, worktree: "/w/graph-lines", date: 0, subject: ""),
        "graph-lines", false
    )
])
func aBranchsColumnSaysWhatItHas(column: BranchesPlace.Column, row: BranchRow, words: String, faint: Bool) {
    #expect(BranchesPlace.fact(column, of: row) == (words, faint))
}

extension AppOfItsOwn {
    /// Branches is read when it is chosen: it opens on the branch with commits main doesn't have, and lists them under
    /// the table. The places column counts the local branches.
    @Test func branchesListsWhatIsNotInMainAndItsCommits() async throws {
        let rig = try await AppRig(files: ["f.txt": "a\n"])
        defer { rig.done() }
        try rig.git("branch", "finished")
        try rig.git("checkout", "-q", "-b", "side")
        try rig.git("commit", "-q", "--allow-empty", "-m", "On the side")
        try rig.git("commit", "-q", "--allow-empty", "-m", "More on the side")
        try rig.git("checkout", "-q", "main")
        let page = GitPageController(app: rig.app, project: rig.project.id)
        rig.show(page, 1000, 700)
        page.view.layoutSubtreeIfNeeded()
        try await waitFor { page.places.counts[.branches] == 3 }
        #expect(page.branches.list == nil)   // not read before it is chosen

        page.go(.branches)
        try await waitFor { page.branches.shown.map(\.name) == ["side"] }
        #expect(page.branches.segments.selectedSegment == BranchesPlace.Filter.notInMain.rawValue)
        try await waitFor { page.branches.detail.commits.map(\.subject) == ["More on the side", "On the side"] }

        page.branches.segments.selectedSegment = BranchesPlace.Filter.all.rawValue
        page.branches.segments.sendAction(page.branches.segments.action, to: page.branches.segments.target)
        #expect(Set(page.branches.shown.map(\.name)) == ["main", "side", "finished"])
        #expect(page.branches.selected?.name == "side")   // the chosen branch stays chosen
    }
}
