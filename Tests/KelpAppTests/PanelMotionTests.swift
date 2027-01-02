import AppKit
import Core
import DesignKit
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinDatabases
@testable import BuiltinFiles
@testable import BuiltinGit
@testable import BuiltinTasks
@_spi(Window) @testable import KelpKit

// How the inspector panels' parts answer the pointer and keep their room.

/// Every view of type `T` in `view`, itself included.
@MainActor private func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
    ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
}

/// `vc` in a window that's never shown, with motion on, whatever the Mac running the tests asks. Done with it, motion
/// is the Mac's to say again.
@MainActor private func inWindow(_ vc: NSViewController, _ w: CGFloat = 320, _ h: CGFloat = 500) -> NSWindow {
    _ = NSApplication.shared
    Motion.pinned = false
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.titled], backing: .buffered, defer: true)
    window.contentViewController = vc
    window.layoutIfNeeded()
    return window
}

@MainActor private func pointer(_ type: NSEvent.EventType) throws -> NSEvent {
    try #require(
        type == .mouseEntered || type == .mouseExited
            ? NSEvent.enterExitEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, trackingNumber: 0, userData: nil)
            : NSEvent.mouseEvent(
                with: type, location: NSPoint(x: 10, y: 10), modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
}

extension AppOfItsOwn {
    /// A commit opened in the graph lists its files under it; closed, they go.
    @Test func openingACommitListsItsFilesUnderIt() {
        let bare = BareApp()
        let vc = SourceControlController(app: bare.app)
        _ = vc.view
        vc.collapsed = []   // open, whatever another test left in the defaults
        let hashes = (0...3).map { String(format: "%040x", $0) }
        vc.commits = hashes.indices.map { i in
            GraphCommit(
                hash: hashes[i], parents: i < 3 ? [hashes[i + 1]] : [], author: "", date: 0, subject: "c\(i)",
                refs: [], lane: 0, top: [], bottom: [])
        }
        vc.commitFiles[hashes[1]] = [FileChange(path: "a.txt", index: "M", worktree: ".")]
        vc.rebuildGraph()
        let graph = vc.graphOutline
        func row(_ key: String) -> Int? { vc.graphNodes[key].map { graph.row(forItem: $0) } }
        #expect(graph.numberOfRows == 4)
        vc.toggle(commit: hashes[1])
        #expect(graph.numberOfRows == 5 && row("\(hashes[1]) a.txt") == 2 && row(hashes[2]) == 3)
        vc.toggle(commit: hashes[1])
        #expect(graph.numberOfRows == 4 && row(hashes[2]) == 2)
    }
}

/// The Filter row stands right under the panel's bar, as tall as it, and the summary under it at its own height,
/// however the column shares out its height: a list under them that asks for more room than there is (a long one), or
/// for less, takes it from its own share or the rest, never from the filter's row or the summary.
@MainActor @Test(arguments: [2000, 0] as [CGFloat])
func theSkillsFilterAndSummaryKeepTheirRoom(listWants: CGFloat) throws {
    let panel = AddonsPanel(app: AppModel(builtins: Builtins.tested))
    let window = inWindow(panel)
    defer { offScreen(window) }
    let filter = try #require(all(NSSearchField.self, in: panel.view).first)
    let header = try #require(all(Bar.self, in: panel.view).first)
    let row = try #require(sequence(first: filter as NSView, next: \.superview).first { $0 is Bar })
    let list = try #require(panel.table.enclosingScrollView)
    row.isHidden = false   // as a list that came back shows them
    panel.weight.isHidden = false
    let wish = list.heightAnchor.constraint(equalToConstant: listWants)
    wish.priority = .defaultLow + 1
    wish.isActive = true
    panel.view.layoutSubtreeIfNeeded()
    let bar = panel.view.convert(header.bounds, from: header), under = panel.view.convert(row.bounds, from: row)
    #expect(abs(bar.minY - under.maxY) < 0.5, "\(bar.minY - under.maxY) between the bar and the filter's row")
    #expect(abs(under.height - bar.height) < 0.5, "\(under.height) for the filter's row, \(bar.height) for the bar")
    let summary = panel.weight
    #expect(abs(summary.frame.height - summary.fittingSize.height) < 0.5, "\(summary.frame) for \(summary.fittingSize)")
}

/// A task's ▶ and ⋯ follow the list's row under the pointer, which asks again as the list scrolls, as every list row's
/// actions do.
@MainActor @Test func aTaskRowsActionsFollowItsRow() throws {
    let row = ListRowView(), cell = TaskCell()
    row.addSubview(cell)
    let actions = try #require(all(HoverActions.self, in: cell).first)
    row.mouseEntered(with: try pointer(.mouseEntered))
    #expect(actions.shown)
    row.mouseExited(with: try pointer(.mouseExited))
    #expect(!actions.shown)
}

/// The Graph's header folds the pane on a click, once, as its sibling sections' headers do.
@MainActor @Test func theGraphsHeaderFoldsItOnAClick() throws {
    let bar = GraphBar(), host = NSViewController()
    host.view = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 40))
    host.view.addSubview(bar)
    bar.frame = NSRect(x: 0, y: 0, width: 300, height: GraphBar.height)
    var toggled = 0
    bar.onToggle = { toggled += 1 }
    let window = inWindow(host, 300, 40)
    defer { offScreen(window) }
    bar.layoutSubtreeIfNeeded()
    bar.mouseDown(with: try pointer(.leftMouseDown))
    bar.mouseUp(with: try pointer(.leftMouseUp))
    #expect(toggled == 1)
}

/// Under the pointer a commit's hash takes the place of its time.
@MainActor @Test func aCommitsTimeGivesWayToItsHash() throws {
    let row = CommitRow(subject: "Fix it", hash: "abc1234", trailing: "2h")
    let host = NSViewController()
    host.view = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
    host.view.addSubview(row)
    let window = inWindow(host, 300, 30)
    defer { offScreen(window) }
    let time = try #require(all(NSTextField.self, in: row).first { $0.stringValue == "2h" })
    row.mouseEntered(with: try pointer(.mouseEntered))
    #expect(time.stringValue == "abc1234")
}

/// A panel's wait and its empty state stand in the same place, so the words don't jump when the wait gives way to
/// "No Databases": Databases put its empty state over its filter's bar, and its wait under it.
@MainActor @Test(arguments: ["databases", "artifacts"])
func aPanelsWaitAndEmptyStateStandInOnePlace(panel: String) throws {
    let app = AppModel(builtins: Builtins.tested)
    let vc: NSViewController = panel == "databases" ? DatabasesPanel(app: app) : ArtifactsPanel(app: app)
    let window = inWindow(vc)
    defer { offScreen(window) }
    vc.view.layoutSubtreeIfNeeded()
    let wait = try #require(all(LoadingView.self, in: vc.view).first)
    let empty = try #require(all(EmptyStateView.self, in: vc.view).first)
    #expect(vc.view.convert(wait.bounds, from: wait) == vc.view.convert(empty.bounds, from: empty))
}
