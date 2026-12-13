import AppKit
import Core
import SwiftUI
import Testing

@testable import BuiltinFiles
@testable import BuiltinIssues
@testable import DesignKit
@testable import KelpKit

// The marks every screen shares: one count, one check, one status mark by its place, one meter's tint.

@MainActor private func all(_ view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap(all) }

/// A pull request's checks read as one mark: failed while any failed, running while any runs, passed after, and none
/// with no checks.
@MainActor
@Test(arguments: [
    (GitHub.PullRequest.Checks(passed: 3, failed: 1, pending: 2), CheckMark.State?.some(.failed)),
    (GitHub.PullRequest.Checks(passed: 3, pending: 2), .running), (GitHub.PullRequest.Checks(passed: 3), .passed),
    (GitHub.PullRequest.Checks(), nil)
])
func aPullRequestsChecksAreOneMark(checks: GitHub.PullRequest.Checks, shows: CheckMark.State?) {
    #expect(CheckMark.State(checks) == shows)
}

/// A pull request's row in Issues shows its checks with the check's mark, so running checks spin as everywhere else,
/// and a failure keeps its count.
@MainActor
@Test(arguments: [
    (GitHub.PullRequest.Checks(pending: 2), CheckMark.State?.some(.running), false),
    (GitHub.PullRequest.Checks(passed: 1, failed: 2), .failed, true), (GitHub.PullRequest.Checks(), nil, false)
])
func aPullRequestsRowShowsItsChecksMark(checks: GitHub.PullRequest.Checks, shows: CheckMark.State?, counts: Bool) {
    let pr = GitHub.PullRequest(
        number: 7, title: "T", url: "", author: "a", headRefName: "b", isDraft: false, state: "OPEN", checks: checks)
    let row = all(ForgeRows.pr(pr, worktree: false, unseen: false))
    #expect(row.compactMap { $0 as? CheckMark }.map(\.state) == [shows].compactMap { $0 })
    #expect(row.contains { ($0 as? NSTextField)?.stringValue == "\(checks.failed)" } == counts)
}

/// A mark's size comes from where it stands (a row, a menu, a logo's corner), and it grows with Text size.
@MainActor @Test func aStatusMarkIsSizedByItsPlaceAndGrowsWithTheText() {
    defer { TextSize.apply(nil) }
    func side(_ role: StatusMark.Role) -> CGFloat { StatusMark(role).fittingSize.width }
    #expect(side(.corner) < side(.row) && side(.row) < side(.menu))
    let row = side(.row)
    TextSize.apply("larger")
    #expect(side(.row) > row)
    #expect(CheckMark(.passed).fittingSize.width == side(.row))
}

/// On the chosen icon a count's badge has a ring in the icon row's colour, which sets it off the chosen pill; a dot
/// and a badge on another icon have none.
@MainActor @Test(arguments: [(3, true, true), (3, false, false), (0, true, false)])
func aBadgeOnTheChosenIconIsRinged(count: Int, chosen: Bool, ringed: Bool) {
    let badge = CountBadge()
    let window = onScreen(badge)
    defer { offScreen(window) }
    badge.badge = PanelBadge(count: count)
    badge.chosen = chosen
    badge.layoutSubtreeIfNeeded()
    badge.displayIfNeeded()
    #expect(badge.ring.isHidden == !ringed)
}

/// A segment's count (the marks waiting on Artifacts' Mark) is the grey count badge every count uses, not orange.
@MainActor @Test func aSegmentsCountIsTheGreyBadge() throws {
    let segments = CapsuleSegments(labels: ["View", "Mark", "Edit"], name: "Mode")
    segments.setCount(3, forSegment: 1)
    let badges = all(segments).compactMap { $0 as? CountCapsule }.filter { !$0.isHidden }
    let badge = try #require(badges.first)
    #expect(badges.count == 1 && badge.text == "3" && !badge.alert)
}

/// A reading's meter is grey, orange from 70 % and red from 90 %, wherever it shows (Usage, Overview, a server's disk).
@MainActor @Test(arguments: [(0.2, Color.secondary), (0.69, .secondary), (0.7, .orange), (0.85, .orange), (0.9, .red)])
func aMetersTintFollowsOneRule(share: Double, tint: Color) {
    #expect(MeterBar.tint(share) == tint)
}

/// A file's row in Files shows git's letter in its column, and a folder with changes inside shows the changed dot in
/// that place, saying so to VoiceOver.
@MainActor @Test(arguments: [("M", "M", false), ("●", "", true)])
func aFilesRowShowsItsLetterOrTheChangedDot(mark: String, letter: String, dot: Bool) throws {
    let cell = FileRowCell()
    cell.show("a", icon: NSImage(), badge: (mark, .secondaryLabelColor), dimmed: false)
    let shown = try #require(all(cell).compactMap { $0 as? GitLetter }.first)
    #expect(shown.letter == letter && !shown.isBezeled && !shown.isEditable)   // a label, not a field
    #expect(all(cell).compactMap { $0 as? Dot }.first?.isHidden == !dot)
    if dot { #expect(shown.accessibilityLabel() == "Has changes") }
}

/// A panel icon's count is whole wherever the icons sit: in a column at the window's edge it moves left over the icon
/// rather than past that edge.
@MainActor @Test(arguments: ["side", "top", "bottom"], [3, 17, 120])
func aPanelsCountStaysInsideTheWindow(position: String, count: Int) throws {
    let panels = Builtin("test.panels", "Panels", "", icon: "doc") { _ in
        Contributions(panels: [
            PanelSpec(
                id: "test.changes", title: "Changes", icon: "arrow.triangle.branch", extensionId: "test.panels",
                badge: { PanelBadge(count: count) }
            ) { NSViewController() }
        ])
    }
    let app = AppModel(builtins: [panels])
    app.settings.apply([
        SettingKeys.inspectorIconsPosition.key: .string(position), SettingKeys.inspectorIcons.key: .string("right")
    ])
    app.extensions.reload()
    let inspector = InspectorController(app: app), root = inspector.view
    root.frame = NSRect(x: 0, y: 0, width: 300, height: 500)
    root.layoutSubtreeIfNeeded()
    let badge = try #require(all(root).compactMap { $0 as? CountBadge }.first { $0.badge != nil })
    let drawn = badge.convert(badge.bounds, to: root)
    let icon = try #require(badge.superview)
    #expect(drawn.maxX <= root.bounds.maxX - Metrics.iconGap)
    let gap = position == "side" ? Card.gap : Metrics.insetTrailing + Metrics.iconGap
    #expect(icon.convert(icon.bounds, to: root).maxX == root.bounds.maxX - gap)   // the icon keeps its place
    let alone = CountBadge()
    alone.badge = PanelBadge(count: count)
    #expect(drawn.width > alone.fittingSize.width - 1)   // all its digits; a fitting size is rounded up
}
