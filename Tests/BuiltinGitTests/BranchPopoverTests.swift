import AppKit
import Core
import DesignKit
import Testing

@testable import AppTestKit
@testable import BuiltinGit
@_spi(Window) @testable import KelpKit

private let repo = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-branch-popover")
private let tree = Worktree(id: "w1", repoId: "r1", branch: "main", path: repo.path)
private let now = Date().timeIntervalSince1970
private func commit(_ subject: String) -> Unsynced.Commit {
    Unsynced.Commit(hash: "a1b2c3d", subject: subject, author: "Sam", date: now - 3600)
}

/// A popover on `ahead` and `behind`, with `changes`, the commits read and the newest CI run `conclusion` (nil: none).
@MainActor private func popover(
    ahead: Int, behind: Int, changes: [FileChange] = [], ci: String? = nil
) -> (SyncPopover, NSWindow) {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    app.repos = [repo]
    app.worktrees = [tree]
    let info = BranchInfo(
        current: "main", head: "abc1234", local: ["main"], remote: ["origin/main"], upstream: "origin/main",
        ahead: ahead, behind: behind, merging: false)
    app.land(GitEvent(worktree: app.gitKey("w1"), changes: changes, branches: info))
    if let ci {
        let at = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: now - 180))
        let run = CIRuns.Run(
            id: 1, title: "Build", workflow: "CI", status: "completed", conclusion: ci, event: "push", url: "",
            createdAt: at, startedAt: at)
        app.land(CIEvent(worktree: app.gitKey("w1"), result: .init(branch: "main", runs: [run], workflows: [])))
    }
    let sync = SyncPopover(app: app, worktree: "w1")
    sync.unsynced = Unsynced(
        outgoing: (0..<ahead).map { commit("Mine \($0)") }, incoming: (0..<behind).map { commit("Theirs \($0)") },
        fetched: now - 20)
    sync.listKey = "abc1234|origin/main|\(ahead)|\(behind)"   // read already: no call to a daemon
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 700), styleMask: [.titled], backing: .buffered,
        defer: true)   // never shown
    window.contentViewController = sync
    sync.update()
    sync.view.layoutSubtreeIfNeeded()
    return (sync, window)
}

@MainActor private func views(_ view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + views($0) } }

/// The button says only what it does: the line above it counts the commits.
@MainActor
@Test(
    arguments: [
        (0, 2, true, "Pull"), (1, 0, true, "Push"), (1, 2, true, "Pull, then push"), (3, 0, false, "Publish Branch"),
        (0, 0, true, "")
    ])
func theButtonSaysWhatItDoesNotHowMany(ahead: Int, behind: Int, published: Bool, title: String) {
    #expect(SyncPopover.action(ahead: ahead, behind: behind, published: published, rejected: false).0 == title)
}

/// Where the branch stands is the one line at size: bigger than the branch's name and than every other line.
@MainActor @Test func whereTheBranchStandsIsTheOneLineAtSize() throws {
    let (sync, window) = popover(ahead: 0, behind: 2, changes: [FileChange(path: "a.txt", index: ".", worktree: "M")])
    try withExtendedLifetime(window) {
        let size = try #require(sync.state.font?.pointSize)
        #expect(sync.state.stringValue == "2 commits behind origin/main")
        #expect(
            try #require(sync.name.attributedTitle.attribute(.font, at: 0, effectiveRange: nil) as? NSFont).pointSize
                < size)
        let others = views(sync.view).compactMap { $0 as? NSTextField }.filter { $0 !== sync.state && !$0.isHidden }
        #expect(others.allSatisfy { ($0.font?.pointSize ?? 0) < size })
    }
}

/// The commits a sync would move are listed under the line, not folded; a caption tells two lists apart, and only
/// then.
@MainActor @Test(arguments: [(0, 2, false), (1, 0, false), (1, 2, true)])
func theCommitsAreListedWithACaptionOnlyForTwoLists(ahead: Int, behind: Int, captioned: Bool) throws {
    let (sync, window) = popover(ahead: ahead, behind: behind)
    withExtendedLifetime(window) {
        for (list, count) in [(sync.outgoing, ahead), (sync.incoming, behind)] where count > 0 {
            #expect(!list.isHidden)
            #expect(list.arrangedSubviews.filter { $0 is CommitRow }.count == count)
            #expect((list.arrangedSubviews.first is CommitRow) == !captioned)
        }
    }
}

/// The changes say how many, and there is no line for them when nothing changed.
@MainActor @Test(arguments: [(0, nil), (1, "1 change"), (2, "2 changes")] as [(Int, String?)])
func theChangesSayHowMany(count: Int, said: String?) {
    let files = (0..<count).map { FileChange(path: "f\($0).txt", index: ".", worktree: "M") }
    let (sync, window) = popover(ahead: 0, behind: 0, changes: files)
    withExtendedLifetime(window) {
        #expect((sync.changes.superview?.isHidden ?? true) == (said == nil))
        if let said { #expect(sync.changes.stringValue == said) }
    }
}

/// The newest CI run sits on the grey line beside "fetched"; a failed one's words are red, and its time stays grey.
@MainActor @Test(arguments: [("success", false), ("failure", true)])
func theNewestRunSitsBesideFetched(conclusion: String, red: Bool) throws {
    let (sync, window) = popover(ahead: 0, behind: 0, ci: conclusion)
    try withExtendedLifetime(window) {
        let run = try #require(sync.meta.arrangedSubviews.first { $0 is LinkRow })
        let words = try #require(views(run).compactMap { $0 as? NSTextField }.first { $0.stringValue.hasPrefix("CI ") })
        let said = words.attributedStringValue, time = (said.string as NSString).range(of: " · ")
        let colour = { (at: Int) in said.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor }
        #expect((colour(0) == .textRed) == red)
        #expect(time.location != NSNotFound && colour(time.location + time.length) == .secondaryLabelColor)
        #expect(sync.ci.isHidden)
    }
}

/// The words keep every card's margin, and a branch that was never fetched and has no CI leaves no empty line over what
/// comes next.
@MainActor @Test func theBranchCardKeepsTheCardsMargin() throws {
    let (sync, window) = popover(ahead: 1, behind: 0)
    withExtendedLifetime(window) {
        #expect(sync.root.fittingSize.width == SyncPopover.width + 2 * Metrics.popoverInset)
        #expect(!sync.meta.isHidden)
        sync.unsynced = Unsynced(outgoing: [commit("Mine")], incoming: [], fetched: nil)
        sync.update()
        #expect(sync.meta.isHidden)
        #expect(sync.root.customSpacing(after: sync.state) == Metrics.inset)
    }
}
