import AppKit
import Core
import SwiftUI
import Testing

@testable import AppTestKit
@testable import BuiltinFiles
@testable import BuiltinIssues
@testable import DesignKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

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

private let amber = Color(nsColor: .needsYou)

/// A reading's meter is grey, orange from 70 % and red from 90 %, wherever it shows (Usage, Overview, a server's disk).
@MainActor @Test(arguments: [(0.2, Color.secondary), (0.69, .secondary), (0.7, amber), (0.85, amber), (0.9, .red)])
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

/// An inspector 300 pt wide with one panel, whose icon counts to `count`.
@MainActor private func counting(_ count: Int, at position: String) -> InspectorController {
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
    let inspector = InspectorController(app: app)
    inspector.view.frame = NSRect(x: 0, y: 0, width: 300, height: 500)
    return inspector
}

/// Where the count and its icon's button are drawn in the inspector.
@MainActor private func places(_ root: NSView) throws -> (count: NSRect, button: NSRect) {
    root.layoutSubtreeIfNeeded()
    let badge = try #require(all(root).compactMap { $0 as? CountBadge }.first { $0.badge != nil })
    let button = try #require(badge.superview)
    return (badge.convert(badge.bounds, to: root), button.convert(button.bounds, to: root))
}

/// A panel icon's count is whole and inside the window wherever the icons sit. In a column at the window's edge it is
/// also clear of its icon, at every text size, and the icon stands in the same place whatever the count.
@MainActor @Test(arguments: ["side", "top", "bottom"], [3, 17, 120])
func aPanelsCountStaysInsideTheWindow(position: String, count: Int) throws {
    defer { TextSize.apply(nil) }
    for size in [nil, "large", "larger"] {
        TextSize.apply(size)
        let root = counting(count, at: position).view, (drawn, button) = try places(root)
        #expect(drawn.maxX <= root.bounds.maxX - Metrics.iconGap)
        if position == "side" {
            #expect(drawn.minX > button.midX + Metrics.segmentPoint / 2)   // past the glyph, not over it
            #expect(button.maxX == root.bounds.maxX - InspectorController.columnEdge)
        } else {
            #expect(button.maxX == root.bounds.maxX - Card.gap - Metrics.insetTrailing - Metrics.iconGap)
        }
        let alone = CountBadge()
        alone.badge = PanelBadge(count: count)
        #expect(drawn.width > alone.fittingSize.width - 1)   // all its digits; a fitting size is rounded up
    }
}

/// A column takes a new text size while it is on screen: its digits and the room for them.
@MainActor @Test func aColumnsCountFollowsTheTextSize() throws {
    defer { TextSize.apply(nil) }
    let inspector = counting(120, at: "side"), before = try places(inspector.view)
    TextSize.apply("larger")
    inspector.takeTextSize()
    let larger = try places(inspector.view)
    #expect(larger.count.width > before.count.width && larger.button.maxX < before.button.maxX)
    #expect(larger.count.minX > larger.button.midX + Metrics.segmentPoint / 2)
}

/// The inspector narrows to its least however many icons its row shows: they fold into » as it does, and come back when
/// it is wide again. The icons once held it as wide as they were.
@MainActor @Test(arguments: ["top", "bottom"]) func theInspectorNarrowsPastItsIcons(position: String) throws {
    let panels = Builtin("test.panels", "Panels", "", icon: "doc") { _ in
        Contributions(
            panels: (0..<10).map {
                PanelSpec(id: "test.\($0)", title: "\($0)", icon: "doc", extensionId: "test.panels") {
                    NSViewController()
                }
            })
    }
    let app = AppModel(builtins: [panels])
    app.settings.apply([SettingKeys.inspectorIconsPosition.key: .string(position)])
    app.extensions.reload()
    let inspector = InspectorController(app: app), root = inspector.view, area = NSView()
    root.translatesAutoresizingMaskIntoConstraints = false
    area.frame = NSRect(x: 0, y: 0, width: 800, height: 500)
    area.addSubview(root)
    // As a split view holds its side: weaker than anything required in it.
    let width = root.widthAnchor.constraint(equalToConstant: 500).withPriority(251)
    NSLayoutConstraint.activate([
        width, root.topAnchor.constraint(equalTo: area.topAnchor),
        root.bottomAnchor.constraint(equalTo: area.bottomAnchor),
        root.trailingAnchor.constraint(equalTo: area.trailingAnchor)
    ])
    for (wide, folds) in [(500, false), (250, true), (500, false)] as [(CGFloat, Bool)] {
        width.constant = wide
        area.layoutSubtreeIfNeeded()
        area.layoutSubtreeIfNeeded()   // the icons that folded or came back are laid out
        #expect(root.frame.width == wide)
        #expect(inspector.folded.isEmpty != folds, "\(inspector.folded) at \(wide)")
        let row = inspector.selector.convert(inspector.selector.bounds, to: root)
        #expect(row.minX >= 0 && row.maxX <= root.bounds.maxX - Card.gap, "\(row) at \(wide)")
    }
}
