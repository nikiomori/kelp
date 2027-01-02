import AppKit
import Core
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinIssues
@testable import DesignKit
@_spi(Window) @testable import KelpKit

// New pull requests and issues: what counts as new, until when, and where the panel shows it.

/// What is new after a list's first reading of 3 and 5, then each step.
enum ArrivalStep {
    case read([Int], onScreen: Bool = false), looked, opened(Int)
}

@Test(
    arguments: [
        ("the first reading isn't new", [], [], []),
        ("a higher number came", [.read([3, 5, 7])], [7], [7]),
        ("an old one reopened isn't new", [.read([1, 3, 5])], [], []),
        ("read again, it stays new", [.read([5, 7]), .read([5, 7])], [7], [7]),
        ("the list was looked at: seen, still bold", [.read([5, 7]), .looked], [], [7]),
        ("it came to the list on screen", [.read([5, 7], onScreen: true)], [], [7]),
        ("seen, another came", [.read([5, 7]), .looked, .read([5, 7, 8])], [8], [7, 8]),
        ("opened before the list was", [.read([5, 7]), .opened(7), .read([5, 7])], [], []),
        ("closed again", [.read([5, 7]), .read([5])], [], []),
        ("all closed, the next is new", [.read([]), .read([6])], [6], [6])
    ] as [(String, [ArrivalStep], Set<Int>, Set<Int>)])
func whatCameSinceTheLastLookIsNew(_ name: String, steps: [ArrivalStep], unseen: Set<Int>, unopened: Set<Int>) {
    var arrivals = Arrivals(first: [3, 5])
    for step in steps {
        switch step {
        case .read(let open, let onScreen): arrivals.read(open, onScreen: onScreen)
        case .looked: arrivals.looked()
        case .opened(let number): arrivals.opened(number)
        }
    }
    #expect(arrivals.unseen == unseen)
    #expect(arrivals.unopened == unopened)
}

/// The icon's number is what is new and what waits for your review, each once, and its words add up to it.
@MainActor
@Test(
    arguments: [
        ([], [], [], nil, nil),
        ([7], [], [], 1, "1 new pull requests"),
        ([], [8, 9], [], 2, "2 new issues"),
        ([], [], [4], 1, "1 waiting for your review"),
        ([7], [], [7], 1, "1 waiting for your review"),
        ([7, 6], [8], [7], 3, "1 new pull requests, 1 new issues, 1 waiting for your review")
    ] as [(Set<Int>, Set<Int>, Set<Int>, Int?, String?)])
func theIconCountsWhatIsNewAndWhatWaitsForYou(
    prs: Set<Int>, issues: Set<Int>, waiting: Set<Int>, count: Int?, words: String?
) {
    let badge = PRWatch.badge(prs: prs, issues: issues, waiting: waiting)
    #expect(badge?.count == count)
    #expect(badge?.words == words)   // a test has no catalog, so no singular
}

private func pull(_ number: Int) -> GitHub.PullRequest {
    GitHub.PullRequest(
        number: number, title: "T", url: "new-items/\(number)", author: "bo", headRefName: "b\(number)",
        isDraft: false, state: "OPEN", checks: .init())
}
private func issue(_ number: Int) -> GitHub.Issue {
    GitHub.Issue(number: number, title: "T", body: "", url: "", labels: [], assignees: [], state: "OPEN")
}

/// An app with project "r" on screen, its first reading (PR 5, issue 3) landed, and the panel with its pull requests.
@MainActor private final class Rig {
    let app = AppModel(builtins: []), watch: PRWatch, panel: TasksViewController
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 300, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
    init() async throws {
        _ = testHome
        app.repos = [Repo(id: "r", name: "one", path: "/one")]
        app.worktrees = [Worktree(id: "w", repoId: "r", branch: "main", path: "/one")]
        app.workbench.workspaceId = "w"
        watch = PRWatch(app: app)
        panel = TasksViewController(app: app, watch: watch)
        app.land(PRsEvent(repo: "r", prs: [pull(5)]))
        app.land(IssuesEvent(repo: "r", issues: [issue(3)]))
        #expect(try await waitFor { self.app.uiState["issues.new/r/issue"] != nil })
        panel.show(worktree: "w")
    }
    /// The panel on screen, with `source`'s rows up.
    func show(_ source: TasksViewController.Source, _ rows: [TasksViewController.Row]) {
        window.contentView?.addSubview(panel.view)
        panel.view.frame = window.contentView?.bounds ?? .zero
        if !panel.onScreen { panel.viewDidAppear() }
        panel.source.selectedSegment = source.rawValue
        panel.show(rows, of: source, filter: panel.filter.indexOfSelectedItem, picked: nil)
    }
    /// Which of the rows on show have a bold title, by number.
    var bold: [Int] {
        panel.lines.indices.compactMap { index in
            guard let row = panel.row(at: index), let cell = panel.tableView(panel.table, viewFor: nil, row: index),
                let title = views(cell).compactMap({ $0 as? NSTextField }).first(where: { $0.stringValue == "T" })
            else { return nil }
            return title.font == .ui(TextSize.row, weight: .news) ? TasksViewController.number(row) : nil
        }
    }
    private func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
}

/// A new issue counts on the icon while the pull requests are the list on screen, and no more once Issues is: its row
/// stays bold until its tab opens.
@MainActor @Test func aNewIssueCountsUntilItsListIsOnScreen() async throws {
    let rig = try await Rig()
    #expect(rig.watch.badge == nil)
    rig.show(.pulls, [.pr(pull(5))])
    rig.app.land(IssuesEvent(repo: "r", issues: [issue(3), issue(8)]))
    #expect(try await waitFor { rig.watch.badge?.count == 1 })
    #expect(rig.watch.badge?.words == "1 new issues")
    rig.show(.issues, [.issue(issue(3)), .issue(issue(8))])
    #expect(rig.watch.badge == nil)
    #expect(rig.bold == [8])
    _ = ForgeItemTab(uri: "issue:r/8", app: rig.app)
    #expect(rig.bold.isEmpty)
}

/// A pull request that comes while its list is on screen adds nothing to the icon; once the panel is away, the next
/// one does.
@MainActor @Test func whatComesToTheListOnScreenIsSeen() async throws {
    let rig = try await Rig()
    rig.show(.pulls, [.pr(pull(5))])
    rig.app.land(PRsEvent(repo: "r", prs: [pull(5), pull(7)]))
    #expect(try await waitFor { rig.bold == [7] })
    #expect(rig.watch.badge == nil)
    rig.panel.viewDidDisappear()
    rig.app.land(PRsEvent(repo: "r", prs: [pull(5), pull(7), pull(9)]))
    #expect(try await waitFor { rig.watch.badge?.count == 1 })
}

/// The switch says how many are new in the list that isn't on show, to VoiceOver too.
@MainActor @Test func theSwitchCountsTheNewOnesOfEachList() async throws {
    let rig = try await Rig()
    rig.show(.pulls, [.pr(pull(5))])
    func said() -> [String?] {
        (rig.panel.source.accessibilityChildren() ?? []).map { ($0 as? NSAccessibilityElement)?.accessibilityLabel() }
    }
    #expect(said() == ["Pull Requests", "Issues"])
    rig.app.land(IssuesEvent(repo: "r", issues: [issue(3), issue(8), issue(9)]))
    #expect(try await waitFor { said() == ["Pull Requests", "Issues, 2 items"] })
    rig.panel.setSources([.pulls, .issues, .linear])   // a tracker joins: the number stays on its list
    #expect(said() == ["Pull Requests", "Issues, 2 items", "Linear"])
    rig.show(.issues, [.issue(issue(8))])
    #expect(try await waitFor { said()[1] == "Issues" })
}

/// What came is kept in the app's state, so an app started later knows the last number it read.
@MainActor @Test func whatCameWhileKelpWasClosedIsNew() {
    let app = AppModel(builtins: []), list = NewItems.List(repo: "r", kind: .issue)
    let before = NewItems.of(app)
    before.read([3], of: list)
    before.read([3, 4, 5], of: list)
    before.opened(4, in: list)
    let later = NewItems(app: app)   // nothing read yet but what the state holds
    later.read([3, 4, 5, 6], of: list)
    #expect(later.unseen(list) == [5, 6] && later.unopened(list) == [5, 6])
}

/// A new row says why it's bold in other words than a changed one, and a bold title's row has the room it takes.
@MainActor @Test func aNewRowSaysItIsNew() {
    let new = ForgeRows.pr(pull(7), worktree: false, unseen: true, new: true)
    let changed = ForgeRows.pr(pull(7), worktree: false, unseen: true)
    #expect(new.toolTip?.hasPrefix("New") == true && changed.toolTip?.hasPrefix("Changed") == true)
    #expect(ForgeRows.issue(issue(8), working: false, new: true).toolTip == new.toolTip)
    #expect(ForgeRows.issue(issue(8), working: false).toolTip == nil)
    let title = "Tabs: keep the place", plain = NSFont.ui(TextSize.row),
        bold = NSFont.ui(TextSize.row, weight: .news)
    let widths = [plain, bold].map { (title as NSString).size(withAttributes: [.font: $0]).width }
    let between = (widths[0] + widths[1]) / 2 + 4   // a label's own margins
    #expect(
        ForgeRows.height(title: title, width: between, bold: true) > ForgeRows.height(title: title, width: between))
}

/// A segment's number stands beside its own word, not against the next segment, whichever is chosen and however wide
/// the switch is drawn.
@MainActor @Test(arguments: [0, 1], [1.0, 1.4])
func aSegmentsNumberStandsByItsWord(chosen: Int, stretch: CGFloat) throws {
    let control = CapsuleSegments(labels: ["Pull Requests", "Issues"], name: "List")
    control.controlSize = .small
    control.selectedSegment = chosen
    control.setCount(12, forSegment: 0)
    let size = control.intrinsicContentSize
    control.frame = NSRect(x: 0, y: 0, width: size.width * stretch, height: size.height)
    control.layoutSubtreeIfNeeded()
    let words = control.subviews.compactMap { $0 as? NSTextField }, first = try #require(words.first)
    let number = try #require(control.subviews.compactMap { $0 as? CountCapsule }.first { !$0.isHidden })
    let segment = control.segmentRects()[0]
    #expect(first.frame.width >= first.fittingSize.width)   // the word is whole
    let word = first.frame.insetBy(dx: (first.frame.width - first.fittingSize.width) / 2, dy: 0)   // centred in it
    #expect(number.frame.minX - word.maxX <= Metrics.gapTight)
    #expect(segment.maxX - number.frame.maxX >= Metrics.gapTight)
    #expect(abs((word.minX + number.frame.maxX) / 2 - segment.midX) < 1)
}
