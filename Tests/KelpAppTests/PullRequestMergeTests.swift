import AppKit
import Core
import DesignKit
import Testing

@testable import BuiltinIssues
@testable import KelpApp
@testable import KelpKit

// A pull request's row in Issues & PRs and its tab's bar: the one line under the title, the grey marks, "ready", and
// Merge in both places.

@MainActor private func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }

private func pull(
    draft: Bool = false, state: String = "OPEN", merge: String? = nil, review: String? = nil,
    checks: GitHub.PullRequest.Checks = .init(), author: String = "ada"
) -> GitHub.PullRequest {
    var pr = GitHub.PullRequest(
        number: 7, title: "T", url: "", author: author, headRefName: "b", isDraft: draft, state: state, checks: checks)
    pr.mergeState = merge
    pr.reviewDecision = review
    return pr
}

/// The words under the title, as the row's caption labels show them.
@MainActor private func line(_ cell: NSView) -> [NSTextField] {
    views(cell).compactMap { $0 as? NSTextField }.filter { $0.stringValue.hasPrefix("#") }
}

/// The line under a title is one line however narrow the panel: "draft" fell onto a third line, into the next row.
@MainActor @Test(arguments: [false, true])
func theLineUnderAPullRequestsTitleStaysOneLine(draft: Bool) throws {
    let cell = ForgeRows.pr(pull(draft: draft, merge: draft ? nil : "DIRTY"), worktree: false, unseen: false)
    let words = try #require(line(cell).first)
    let one = words.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 1000, height: 1000)).height ?? 0
    let narrow = words.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 40, height: 1000)).height ?? 0
    #expect(one > 0 && narrow == one)
}

/// What stands out comes right after the number, so who and when are cut first, in its colour: orange for what waits
/// for you, full ink for "ready", grey for the rest.
@MainActor
@Test(arguments: [
    (pull(draft: true), "#7 · draft · ada", "grey"),
    (pull(merge: "DIRTY"), "#7 · conflict · ada", "orange"),
    (pull(merge: "BLOCKED", review: "CHANGES_REQUESTED"), "#7 · changes requested · ada", "orange"),
    (pull(merge: "CLEAN", review: "APPROVED"), "#7 · ready · ada", "ink"),
    (pull(merge: "BLOCKED", review: "APPROVED"), "#7 · approved · ada", "grey")
])
func whatStandsOutComesRightAfterTheNumber(pr: GitHub.PullRequest, said: String, ink: String) throws {
    let color = ["grey": NSColor.secondaryLabelColor, "orange": .textOrange, "ink": .labelColor][ink]
    let words = try #require(line(ForgeRows.pr(pr, worktree: false, unseen: false)).first)
    #expect(words.stringValue == said)
    let state = (words.stringValue as NSString).range(of: said.components(separatedBy: " · ")[1])
    let drawn = words.attributedStringValue.attribute(.foregroundColor, at: state.location, effectiveRange: nil)
    #expect(drawn as? NSColor === color)
}

/// A pull request's glyph is grey in every state: its shape tells open, merged and closed apart, and colour is left for
/// what waits for you.
@MainActor @Test(arguments: [("OPEN", false), ("OPEN", true), ("MERGED", false), ("CLOSED", false)])
func aPullRequestsGlyphIsGreyInEveryState(state: String, draft: Bool) throws {
    let cell = ForgeRows.pr(pull(draft: draft, state: state), worktree: false, unseen: false)
    let glyph = try #require(views(cell).compactMap { $0 as? NSImageView }.first)
    #expect(glyph.contentTintColor === NSColor.secondaryLabelColor)
}

/// "Ready" is what GitHub would merge now; the tab's Merge is held, with the reason, only while GitHub won't merge.
@MainActor
@Test(arguments: [
    (pull(merge: "CLEAN"), true, false), (pull(merge: "HAS_HOOKS"), true, false),
    (pull(merge: "UNSTABLE", checks: .init(failed: 1)), false, false), (pull(merge: "DIRTY"), false, true),
    (pull(merge: "BLOCKED", review: "REVIEW_REQUIRED"), false, true), (pull(draft: true, merge: "CLEAN"), false, true),
    (pull(state: "MERGED", merge: "CLEAN"), false, false), (pull(), false, false)
])
func readyIsWhatGitHubWouldMergeNow(pr: GitHub.PullRequest, ready: Bool, held: Bool) {
    #expect(PRWork.ready(pr) == ready)
    #expect((PRWork.mergeHeld(pr) != nil) == held)
}

/// Only a row GitHub would merge has Merge…, and it shows while the pointer is on the row.
@MainActor @Test(arguments: [("CLEAN", true), ("DIRTY", false), ("BLOCKED", false)])
func onlyAReadyRowOffersMergeUnderThePointer(merge: String, offers: Bool) {
    var opened = 0
    let cell = ForgeRows.pr(pull(merge: merge), worktree: false, unseen: false) { _ in opened += 1 }
    #expect((cell.mergeButton != nil) == offers)
    guard let button = cell.mergeButton else { return }
    #expect(button.isHidden)
    cell.setHover(true)
    #expect(!button.isHidden)
    _ = button.sendAction(button.action, to: button.target)
    #expect(opened == 1)
    cell.setHover(false)
    #expect(button.isHidden)
}

/// An open pull request's right-click menu has Merge with GitHub's three ways; a merged one has none.
@MainActor @Test(arguments: [("OPEN", true), ("MERGED", false)])
func anOpenPullRequestsMenuMerges(state: String, merges: Bool) {
    let app = AppModel(builtins: [])
    let panel = TasksViewController(app: app, watch: PRWatch(app: app))
    let menu = NSMenu()
    panel.fillPRMenu(menu, pull(state: state), repoId: "r")
    let merge = menu.items.first { $0.title == "Merge" }
    #expect((merge != nil) == merges)
    #expect(merge.map { $0.submenu?.items.count == 3 } ?? true)
}

/// The tab's bar: the next step, Merge (main when nothing comes first, dimmed with its reason while GitHub won't
/// merge), Files and ⋯, every one on a plate of one height.
@MainActor
@Test(arguments: [
    (pull(merge: "UNSTABLE", checks: .init(failed: 1)), ["Fix with Agent", "Merge", "Files"], "Fix with Agent", true),
    (pull(merge: "CLEAN"), ["Merge", "Files"], "Merge", true),
    (pull(merge: "DIRTY"), ["Merge", "Files"], nil, false)
])
func aPullRequestsTabBarAlwaysHasMerge(pr: GitHub.PullRequest, words: [String], main: String?, merges: Bool) throws {
    let tab = try #require(ForgeItemTab(uri: "pr:r/7", app: AppModel(builtins: [])))
    tab.viewer = "ada"
    tab.prView = GitHub.PRView(pr: pr, body: "", baseRefName: "main", files: [], comments: [])
    let bar = tab.prBar()
    let buttons = views(bar).compactMap { $0 as? PointerButton }
    let worded = buttons.compactMap { $0 as? TextButton }
    #expect(
        worded.map { $0.attributedTitle.string.trimmingCharacters(in: .whitespaces.union(.init(["\u{FFFC}"]))) }
            == words)
    #expect(
        worded.filter(\.isMain).map { $0.attributedTitle.string.components(separatedBy: " ")[0] }
            == [main?.components(separatedBy: " ")[0]].compactMap { $0 })
    let merge = try #require(worded.first { $0.attributedTitle.string.hasPrefix("Merge") })
    #expect(merge.isEnabled == merges && (merge.toolTip == nil) == merges)
    #expect(worded.allSatisfy { $0.image != nil })
    let heights = Set(buttons.map { $0.fittingSize.height })
    #expect(heights.count == 1)
    #expect(buttons.allSatisfy { $0.restFill != nil })
}
