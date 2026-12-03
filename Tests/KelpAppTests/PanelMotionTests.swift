import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import BuiltinDatabases
@testable import BuiltinFiles
@testable import BuiltinGit
@testable import BuiltinIssues
@testable import BuiltinTasks
@testable import KelpApp
@testable import KelpKit

// How the inspector panels' parts come, go and answer the pointer: what moves moves the way the panels' other parts
// do, and lines up where theirs do.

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

/// Whether `view` fades into what it shows next (a transition's key, whatever it was added as).
@MainActor private func fades(_ view: NSView?) -> Bool {
    (view?.layer?.animation(forKey: kCATransition) as? CATransition)?.type == .fade
}

extension AppOfItsOwn {
    /// Opening a commit's files in the graph moves the commits under it down and fades the files in, as folding a
    /// section of the changes does; closing it moves them back up.
    @Test func openingACommitMovesTheCommitsUnderIt() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let vc = SourceControlController(app: rig.app)
        vc.collapsed = []   // open, whatever another test left in the defaults
        rig.show(vc, 320, 500)
        vc.followWatches()
        let graph = vc.graphOutline
        #expect(try await waitFor { graph.numberOfRows > 0 })   // the project's one commit: the graph is up
        let window = try #require(vc.view.window)
        window.setContentSize(NSSize(width: 320, height: 600))
        window.orderFrontRegardless()   // rows move only in a list on screen
        Motion.pinned = false
        defer {
            Motion.pinned = nil
            window.orderOut(nil)
        }
        let hashes = (0...3).map { String(format: "%040x", $0) }
        vc.commits = hashes.indices.map { i in
            GraphCommit(
                hash: hashes[i], parents: i < 3 ? [hashes[i + 1]] : [], author: "", date: 0, subject: "c\(i)",
                refs: [], lane: 0, top: [], bottom: [])
        }
        vc.commitFiles[hashes[0]] = [FileChange(path: "a.txt", index: "M", worktree: ".")]
        vc.rebuildGraph()
        vc.graphHeight?.constant = 200   // room for every row: one pushed out of sight doesn't move
        vc.graphHeight?.isActive = true
        vc.view.layoutSubtreeIfNeeded()
        func moves(_ key: String) -> [String] {
            let row = vc.graphNodes[key].map { graph.row(forItem: $0) } ?? -1
            let view = row >= 0 ? graph.rowView(atRow: row, makeIfNecessary: false) : nil
            return ["arrive", "slide"].filter { view?.layer?.animation(forKey: $0) != nil }
        }
        vc.toggle(commit: hashes[0])
        #expect(graph.numberOfRows == 5)
        #expect(moves(hashes[1]) == ["slide"])
        #expect(moves("\(hashes[0]) a.txt") == ["arrive"])
        #expect(fades(graph))
    }

    /// The Replace field fades in as the results move down to make room for it, as a failure line comes in.
    @Test func theReplaceFieldFadesInAsTheResultsMove() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let panel = FilesPanel(app: rig.app)
        let window = inWindow(panel)
        defer { offScreen(window) }
        panel.byName = false
        panel.results.show([SearchMatch(path: "a.txt", line: 1, text: "old")])
        panel.results.scroll.isHidden = false
        panel.replaceRow.isHidden = true
        panel.showReplace()
        #expect(!panel.replaceRow.isHidden)
        #expect(fades(panel.replaceRow))
    }

    /// The commit box stands as far under the panel's header as over the line under it, and at the panel's inset
    /// from its sides.
    @Test func theCommitBoxStandsEvenlyBetweenTheHeaderAndTheChanges() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let vc = SourceControlController(app: rig.app)
        rig.show(vc, 320, 600)
        vc.view.window?.setContentSize(NSSize(width: 320, height: 600))
        vc.view.layoutSubtreeIfNeeded()
        let root = vc.view
        // Read from the top down, whichever way the panel's y runs, where layout puts each part (a line's box is
        // taller than its line).
        func place(_ view: NSView) -> NSRect { view.alignmentRect(forFrame: view.frame) }
        func top(_ view: NSView) -> CGFloat {
            root.isFlipped ? place(view).minY : root.bounds.height - place(view).maxY
        }
        func bottom(_ view: NSView) -> CGFloat { top(view) + place(view).height }
        let box = try #require(root.subviews.first { !all(CommitTextView.self, in: $0).isEmpty })
        let header = try #require(
            root.subviews.filter { $0 !== box && bottom($0) <= top(box) }.max { bottom($0) < bottom($1) })
        let line = try #require(
            root.subviews.compactMap { $0 as? NSBox }.filter { top($0) >= bottom(box) }.min { top($0) < top($1) })
        let over = top(box) - bottom(header), under = top(line) - bottom(box)
        #expect(over == under, "\(over) over the box, \(under) under it")
        #expect(box.frame.minX == Metrics.inset && root.bounds.maxX - box.frame.maxX == Metrics.inset)
    }
}

/// The Issues & PRs panel's details fade in over the list's half, as CI Runs' log does, rather than at once.
@MainActor @Test func theIssuesDetailsFadeIn() {
    let app = AppModel(builtins: [])
    let panel = TasksViewController(app: app, watch: PRWatch(app: app))
    _ = panel.view
    panel.showDetailPane(false)
    let window = inWindow(panel)
    defer { offScreen(window) }
    panel.showDetailPane(true)
    #expect(panel.split.arrangedSubviews.last?.isHidden == false)
    #expect(fades(panel.split))
}

/// The Issues & PRs panel's "Couldn't refresh" line stands right under its header, as under every panel's: the line's
/// own room over it is the gap, not that and the column's spacing.
@MainActor @Test func theIssuesFailureLineStandsUnderTheHeader() throws {
    let app = AppModel(builtins: [])
    let panel = TasksViewController(app: app, watch: PRWatch(app: app))
    let window = inWindow(panel)
    defer { offScreen(window) }
    panel.failureBar.show("offline")
    panel.view.layoutSubtreeIfNeeded()
    let header = try #require(all(Bar.self, in: panel.view).first)
    let bar = panel.failureBar
    let gap = panel.view.convert(header.bounds, from: header).minY - panel.view.convert(bar.bounds, from: bar).maxY
    #expect(abs(gap) < 0.5, "\(gap) between the header and the failure line's room")
}

/// Restart This Chat sits on a foot bar, with its hairline over it, and comes in fading as the list gives it room.
@MainActor @Test func theRestartFootIsABarThatFadesIn() {
    let panel = AddonsPanel(app: AppModel(builtins: Builtins.all))
    let window = inWindow(panel)
    defer { offScreen(window) }
    #expect(panel.foot.isHidden)
    #expect(all(NSBox.self, in: panel.foot).contains { $0.boxType == .separator })
    panel.foot.slide(hidden: false)
    #expect(!panel.foot.isHidden)
    #expect(fades(panel.foot))
}

/// The Filter row stands right under the panel's bar, as tall as it, and the summary under it at its own height,
/// however the column shares out its height: a list under them that asks for more room than there is (a long one), or
/// for less, takes it from its own share or the rest, never from the filter's row or the summary.
@MainActor @Test(arguments: [2000, 0] as [CGFloat])
func theSkillsFilterAndSummaryKeepTheirRoom(listWants: CGFloat) throws {
    let panel = AddonsPanel(app: AppModel(builtins: Builtins.all))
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

/// Every field that narrows a list says "Filter" and sits in its row as Databases' does: the same size, the same
/// height of row, the same inset.
@MainActor @Test func theSkillsFilterSitsAsDatabasesDoes() throws {
    func looks(_ vc: NSViewController) throws -> [CGFloat] {
        let window = inWindow(vc)
        defer { offScreen(window) }
        let field = try #require(all(NSSearchField.self, in: vc.view).first)
        let row = try #require(sequence(first: field as NSView, next: \.superview).first { $0 is Bar })
        row.isHidden = false
        vc.view.layoutSubtreeIfNeeded()
        #expect(field.placeholderString == "Filter")
        let at = row.convert(field.bounds, from: field)
        return [field.font?.pointSize ?? 0, row.frame.height, at.minX, at.height]
    }
    let app = AppModel(builtins: Builtins.all)
    #expect(try looks(AddonsPanel(app: app)) == looks(DatabasesPanel(app: app)))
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

/// A section's row that ends on its hover actions ends them at a bar's inset, as a list row's actions do; one that
/// ends on words ends them at the panel's inset. Under the pointer the actions take the place of the counts.
@MainActor @Test(
    arguments: [
        (detail: false, hover: true, end: Metrics.insetTrailing), (detail: true, hover: false, end: Metrics.inset),
        (detail: true, hover: true, end: Metrics.insetTrailing)
    ])
func aSectionsRowEndsWhereARowsActionsDo(detail: Bool, hover: Bool, end: CGFloat) throws {
    let cell = SectionCell()
    cell.show(
        title: "Changes", count: 2, expanded: true, actions: [RowAction("plus", "Stage All") {}],
        detail: detail ? NSAttributedString(string: "+1 −2") : nil)
    cell.frame = NSRect(x: 0, y: 0, width: 300, height: 28)
    cell.setHover(hover)
    cell.layoutSubtreeIfNeeded()
    let last: NSView =
        hover
        ? try #require(all(IconButton.self, in: cell).first)
        : try #require(all(NSTextField.self, in: cell).first { $0.stringValue == "+1 −2" })
    let frame = last.alignmentRect(forFrame: cell.convert(last.bounds, from: last))
    #expect(abs(cell.bounds.maxX - frame.maxX - end) < 0.5, "\(cell.bounds.maxX - frame.maxX)")
}

/// The Graph's header folds the pane on a click as its sibling sections' headers do: it greys under the pointer, and a
/// press neither dips it nor darkens it.
@MainActor @Test func theGraphsHeaderHasNoPressOfItsOwn() throws {
    let bar = GraphBar(), host = NSViewController()
    host.view = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 40))
    host.view.addSubview(bar)
    bar.frame = NSRect(x: 0, y: 0, width: 300, height: GraphBar.height)
    bar.wantsLayer = true
    var toggled = 0
    bar.onToggle = { toggled += 1 }
    let window = inWindow(host, 300, 40)
    defer { offScreen(window) }
    bar.layoutSubtreeIfNeeded()
    let fill = try #require(bar.subviews.first { !($0 is NSBox) && !($0 is SectionCell) })
    bar.mouseDown(with: try pointer(.leftMouseDown))
    #expect(fill.layer?.backgroundColor == nil)
    bar.mouseUp(with: try pointer(.leftMouseUp))
    #expect(toggled == 1)
    #expect(bar.layer?.animation(forKey: "press") == nil)
}

/// A commit's time and hash trade places under the pointer by fading, not in one frame.
@MainActor @Test func aCommitsTimeFadesIntoItsHash() throws {
    let row = CommitRow(subject: "Fix it", hash: "abc1234", trailing: "2h")
    let host = NSViewController()
    host.view = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
    host.view.addSubview(row)
    let window = inWindow(host, 300, 30)
    defer { offScreen(window) }
    let time = try #require(all(NSTextField.self, in: row).first { $0.stringValue == "2h" })
    row.mouseEntered(with: try pointer(.mouseEntered))
    #expect(time.stringValue == "abc1234")
    #expect(fades(time))
}

/// A group's items in Skills & MCP are indented a level as Source Control's section rows are.
@MainActor @Test func aGroupsItemsAreIndentedAsSourceControlsAre() {
    #expect(AddonRows.inset(1) - AddonRows.inset(0) == SectionCell.indent)
    #expect(AddonRows.inset(2) - AddonRows.inset(1) == SectionCell.indent)
}

/// A page's kind stands in the slot other panels give a row's icon, at a row mark's size, so names line up across
/// panels.
@MainActor @Test func aPagesKindStandsInARowsIconSlot() throws {
    let panel = ArtifactsPanel(app: AppModel(builtins: Builtins.all))
    let page = ArtifactItem(slug: "s", type: "dashboard", title: "Numbers", created: 0, target: "/tmp/n.html")
    let row = ArtifactCells(panel: panel).item(page, earlier: 0)
    row.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
    row.layoutSubtreeIfNeeded()
    let icon = try #require(all(NSImageView.self, in: row).first)
    #expect(icon.alignmentRect(forFrame: icon.frame).width == Metrics.appIcon)
    #expect(icon.symbolConfiguration == .chrome(Metrics.iconSmall))
}

/// A panel's wait and its empty state stand in the same place, so the words don't jump when the wait gives way to
/// "No Databases": Databases put its empty state over its filter's bar, and its wait under it.
@MainActor @Test(arguments: ["databases", "artifacts"])
func aPanelsWaitAndEmptyStateStandInOnePlace(panel: String) throws {
    let app = AppModel(builtins: Builtins.all)
    let vc: NSViewController = panel == "databases" ? DatabasesPanel(app: app) : ArtifactsPanel(app: app)
    let window = inWindow(vc)
    defer { offScreen(window) }
    vc.view.layoutSubtreeIfNeeded()
    let wait = try #require(all(LoadingView.self, in: vc.view).first)
    let empty = try #require(all(EmptyStateView.self, in: vc.view).first)
    #expect(vc.view.convert(wait.bounds, from: wait) == vc.view.convert(empty.bounds, from: empty))
}
