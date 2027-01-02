import AppKit
import Core
import DesignKit
import Testing

@testable import AppTestKit
@testable import BuiltinIssues
@_spi(Window) @testable import KelpKit

// Pull requests that go in together: the list's Ready part with Merge All…, the sheet that asks, and the joint pull
// request with what it takes in and what it left out.

@MainActor private func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
@MainActor private func words(_ view: NSView) -> [String] {
    views(view).compactMap { ($0 as? NSTextField)?.stringValue }.filter { !$0.isEmpty }
}

private func pull(
    _ number: Int, _ merge: String = "CLEAN", by author: String = "me", base: String = "main",
    checks: GitHub.PullRequest.Checks = .init(passed: 5), head: String = "a", review: String? = nil
) -> GitHub.PullRequest {
    var pr = GitHub.PullRequest(
        number: number, title: "T\(number)", url: "", author: author, headRefName: "b\(number)", isDraft: false,
        state: "OPEN", reviewDecision: review, checks: checks, headRefOid: head)
    (pr.mergeState, pr.baseRefName) = (merge, base)
    return pr
}
private let joint = JointMerge(
    repoId: "r", number: 136, head: "a",
    taken: [.init(number: 131, title: "T131", branch: "b131"), .init(number: 132, title: "T132", branch: "b132")],
    leftOut: [.init(number: 134, title: "T134", branch: "b134", clash: 131)],
    checks: ["CI/1", "CI/2", "CI/3", "CI/4", "CI/5"])

@MainActor private func said(_ lines: [TasksViewController.Line]) -> [String] {
    lines.map { line in
        switch line {
        case .heading(let text, let count): count.map { "\(text) \($0)" } ?? text
        case .ready(let count): "Ready \(count), Merge All"
        case .row(let row): TasksViewController.number(row).map { "#\($0)" } ?? "?"
        case .part(let part, let left): left ? "left #\(part.number)" : "in #\(part.number)"
        case .closed: "closed"
        }
    }
}

/// Two or more that are ready stand first, under one heading; one alone leaves the list as it was. Those to another
/// branch don't count. While some go in, their joint pull request stands there with them.
@MainActor
@Test(
    arguments: [
        ([pull(131), pull(135, "UNSTABLE")], nil, ["#131", "#135"]),
        ([pull(131), pull(132, base: "next")], nil, ["#131", "#132"]),
        ([pull(131), pull(132)], nil, ["Ready 2, Merge All", "#131", "#132"]),
        (
            [pull(131), pull(135, "UNSTABLE"), pull(132)], nil,
            ["Ready 2, Merge All", "#131", "#132", "Open 1", "#135"]
        ),
        (
            [pull(131), pull(132), pull(135, "DIRTY"), pull(9, "BLOCKED", by: "bo")], nil,
            ["Ready 2, Merge All", "#131", "#132", "Yours", "#135", "Others", "#9"]
        ),
        (
            [pull(136), pull(135, "UNSTABLE"), pull(134), pull(132), pull(131)], joint,
            ["Going In 2", "#136", "in #131", "in #132", "left #134", "Open 1", "#135"]
        ),
        ([pull(131), pull(132)], joint, ["Ready 2, Merge All", "#131", "#132"])   // the joint one was closed
    ] as [([GitHub.PullRequest], JointMerge?, [String])])
func whatIsReadyStandsTogether(_ prs: [GitHub.PullRequest], _ joint: JointMerge?, _ lines: [String]) {
    #expect(said(TasksViewController.lines(prs, joint: joint, base: "main", viewer: "me", branch: nil)) == lines)
}

/// The joint pull request's line says how far it is, not who and when; Merge… is there only for a commit the user
/// hasn't said OK to.
@MainActor
@Test(arguments: [
    (pull(136, "CLEAN", checks: .init()), "tests running, 0 of 5", CheckMark.State.running, false),
    (pull(136, "UNSTABLE", checks: .init(passed: 2, pending: 3)), "tests running, 2 of 5", .running, false),
    (pull(136, "UNSTABLE", checks: .init(passed: 4, failed: 1)), "tests failed", .failed, false),
    (pull(136), "going in", .passed, false),
    (pull(136, checks: .init(passed: 4)), "tests running, 4 of 5", .running, true),   // the fifth never comes
    (pull(136, "DIRTY"), "conflict", .passed, false),
    (pull(136, "BLOCKED", review: "REVIEW_REQUIRED"), "waits for a review", .passed, false),
    (pull(136, head: "b"), "ready", .passed, true),
    (pull(136, "UNSTABLE", checks: .init(pending: 1), head: "b"), "tests running, 0 of 1", .running, false)
])
func theJointPullRequestSaysHowFarItIs(
    _ pr: GitHub.PullRequest, _ line: String, _ mark: CheckMark.State, _ merges: Bool
) {
    let cell = ForgeRows.pr(pr, worktree: false, unseen: false, joint: joint) { _ in }
    #expect(words(cell).contains("#136 · \(line)"))
    #expect(views(cell).compactMap { ($0 as? CheckMark)?.state } == [mark])
    #expect((cell.mergeButton != nil) == merges)
}

/// Under the joint pull request, one left out says why, and that its agent gets it when it has one. Each opens its
/// own pull request, and a joint one goes in with a merge commit only.
@MainActor @Test func aPartLeftOutSaysWhy() throws {
    let app = AppModel(builtins: [])
    app.repos = [Repo(id: "r", name: "tide", path: "/tmp/kelp-tide", baseBranch: "main")]
    app.worktrees = [
        Worktree(id: "m", repoId: "r", branch: "main", path: "/tmp/kelp-tide"),
        Worktree(id: "w", repoId: "r", branch: "b134", path: "/tmp/kelp-tide-134")
    ]
    let prs = [pull(136), pull(131), pull(132), pull(134)]
    app.latest(PRsEvent.self).byKey["r"] = PRsEvent(repo: "r", prs: prs, joint: joint)
    let panel = TasksViewController(app: app, watch: PRWatch(app: app))
    panel.show(worktree: "m")
    _ = panel.view
    panel.show(prs.map { .pr($0) }, of: .pulls, filter: -1, picked: nil)
    #expect(said(panel.lines) == ["Going In 2", "#136", "in #131", "in #132", "left #134"])

    let at = try #require(panel.lines.indices.last)
    func shown() -> [String] { panel.tableView(panel.table, viewFor: nil, row: at).map(words) ?? [] }
    #expect(shown() == ["#134 T134", "Left out: it changes the same lines as #131"])
    app.sessions = [
        Session(id: "s", worktreeId: "w", cwd: "/", command: "claude", agent: "claude", status: .done)
    ]
    #expect(shown().last?.hasSuffix("Its agent gets it once the others are in") == true)
    #expect(panel.row(at: at).flatMap(TasksViewController.number) == 134)
    // It starts where the joint one's title does.
    func start(_ row: Int) throws -> CGFloat {
        let cell = try #require(panel.table.view(atColumn: 0, row: row, makeIfNecessary: true))
        cell.layoutSubtreeIfNeeded()
        let title = try #require(views(cell).lazy.compactMap { $0 as? NSTextField }.first)
        return title.convert(title.bounds, to: cell).minX
    }
    #expect(try start(1) == start(at))
    // Its row is as tall as its words, wrapped, at every width: none cut, and no gap under them.
    for width in [220, 274, 300, 420, 700] as [CGFloat] {
        panel.view.frame = NSRect(x: 0, y: 0, width: width, height: 600)
        panel.view.layoutSubtreeIfNeeded()
        panel.table.noteHeightOfRows(withIndexesChanged: IndexSet(panel.lines.indices))
        panel.view.layoutSubtreeIfNeeded()
        let cell = try #require(panel.table.view(atColumn: 0, row: at, makeIfNecessary: true))
        cell.layoutSubtreeIfNeeded()
        let fields = views(cell).compactMap { $0 as? NSTextField }
        let why = try #require(fields.last), name = try #require(fields.first)
        let needs = why.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: why.frame.width, height: 999)).height ?? 0
        #expect(abs(why.frame.height - needs) < 1, "at \(width): \(why.frame.height), needs \(needs)")
        let gap = cell.frame.height - why.frame.height - name.frame.height - 2 * Metrics.lineGap
        #expect(abs(gap) <= 1.5, "at \(width): \(gap) left over")
        let ends = fields.map(\.frame.maxX).max() ?? 0
        #expect(ends <= width - Metrics.inset + 2, "at \(width): ends at \(ends)")   // 2: a label's own margin
    }

    func ways(_ number: Int) -> [String] {
        PRMerging(app: app, repoId: "r", pr: pull(number)).menu {}.items.map(\.title)
    }
    #expect(ways(136) == ["Create a Merge Commit…"] && ways(131).count == 3)
}

/// The sheet ticks yours and what was approved. Someone else's that nobody approved isn't ticked, and with fewer than
/// two left there is nothing to put together.
@MainActor @Test func theSheetTicksWhatWasReviewed() {
    let sheet = MergeAllSheet(
        [pull(131, head: "x"), pull(132, by: "bo", review: "APPROVED"), pull(133, by: "lena")], viewer: "me")
    #expect(sheet.boxes.map(\.state) == [.on, .on, .off])
    #expect(sheet.picks == [.init(number: 131, head: "x"), .init(number: 132, head: "a")])
    let notes = sheet.alert.accessoryView.map(words) ?? []
    #expect(notes.contains("#131 · 5 tests passed") && notes.contains("#133 · by lena, not approved yet"))
    let merge = sheet.alert.buttons.first
    #expect(merge?.isEnabled == true)
    sheet.boxes[0].state = .off
    _ = sheet.boxes[0].sendAction(sheet.boxes[0].action, to: sheet.boxes[0].target)
    #expect(merge?.isEnabled == false)

    let many = MergeAllSheet((1...30).map { pull($0) }, viewer: "me")
    #expect((many.alert.accessoryView as? NSScrollView)?.frame.height == 320 && many.picks.count == 30)
}
