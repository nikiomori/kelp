import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// A process's first main window takes its size only a moment after it's made: on CI's 1024-pt screen it stood 1 pt
/// wide, then 892, and that resize steps a narrow window's inspector aside (`windowDidResize`) halfway through a test.
@MainActor private func settled(_ main: MainWindowController) async throws {
    try #require(try await waitFor(5) { (main.window?.frame.width ?? 0) > 1 })
    // Room for both panels, however wide other tests left them and the window: without it the inspector steps aside.
    main.window?.setFrame(NSRect(x: 0, y: 0, width: 1800, height: 800), display: false)
    main.window?.contentView?.layoutSubtreeIfNeeded()
}

/// One at a time: a sidebar put away to the window's edge keeps another test's strip from showing.
extension OneAtATime {
    /// The sidebar button (⌘S) puts the sidebar away into its floater, which comes in at the window's left edge, as
    /// Dia's does, and brings it back to its column: hidden and auto-hide are one state (decision 109). The traffic
    /// lights go and come with it; its toggle stays, and nothing in the bar moves while it slides in.
    @Test func theSidebarButtonHidesTheSidebarToItsEdge() async throws {
        _ = testHome
        let app = AppModel(builtins: Builtins.tested), main = MainWindowController(app: app)
        try await settled(main)
        let was = app.settings[SettingKeys.sidebarAutoHide]
        defer { app.settings.set(SettingKeys.sidebarAutoHide, was) }
        if was { main.toggleSidebarPanel() }
        main.left.item.isCollapsed = false   // open, whatever this Mac's tests left in the split's autosave
        #expect(try await waitFor(5) { (main.sidebar.view.superview === main.dock.slot) })
        let home = try #require(main.window?.standardWindowButton(.closeButton)).frame.origin.x
        main.toggleSidebarPanel()
        #expect(try await waitFor(5) { !(main.sidebar.view.superview === main.dock.slot) })   // in its floater
        #expect(app.settings[SettingKeys.sidebarAutoHide])
        // The lights sit as far in as the floater stands from the window's corner, in its corner as in a window's.
        #expect(main.window?.standardWindowButton(.closeButton)?.frame.origin.x == home + main.left.floater.inset)
        // The traffic lights went with it; its toggle stays, at the window's edge where they stood.
        let close = try #require(main.window?.standardWindowButton(.closeButton))
        #expect(try await waitFor(5) { close.isHidden && !main.sidebarToggle.isHidden })
        #expect(
            try await waitFor(5) {
                main.window?.contentView?.layoutSubtreeIfNeeded()
                return main.sidebarToggle.frame.minX < close.frame.maxX   // at the edge, once its move is over
            })
        let name = main.bar.context.convert(main.bar.context.bounds, to: nil).minX
        // Sliding in at the edge brings the lights on it, travelling with it from past the edge as Arc's do (not
        // fading in where they stand), and moves nothing in the bar. They go with it the same way.
        Motion.pinned = false
        defer { Motion.pinned = nil }
        main.peek(main.left)
        #expect(Floater.carries(close) && !close.isHidden && close.alphaValue == 1)
        main.window?.contentView?.layoutSubtreeIfNeeded()
        #expect(main.bar.context.convert(main.bar.context.bounds, to: nil).minX == name)
        main.endPeek()
        #expect(Floater.carries(close) && close.alphaValue == 1)
        #expect(try await waitFor(5) { close.isHidden })
        main.peek(main.left)
        main.endPeek(animated: false)
        #expect(close.isHidden && !Floater.carries(close))
        main.toggleSidebarPanel()
        #expect(try await waitFor(5) { (main.sidebar.view.superview === main.dock.slot) })
        #expect(!app.settings[SettingKeys.sidebarAutoHide])
        #expect(main.window?.standardWindowButton(.closeButton)?.frame.origin.x == home)
        #expect(try await waitFor(5) { !close.isHidden && !main.sidebarToggle.isHidden })
        #expect(
            try await waitFor(5) {
                main.window?.contentView?.layoutSubtreeIfNeeded()
                return main.sidebarToggle.frame.minX > close.frame.maxX   // back after the lights
            })
    }

    /// The inspector's button (⌘E) does as the sidebar's: the inspector is in its column or away at the window's right
    /// edge, never just closed. Neither panel closes by its divider dragged shut.
    @Test func theInspectorButtonPutsTheInspectorAwayToo() async throws {
        _ = testHome
        let app = AppModel(builtins: Builtins.tested), main = MainWindowController(app: app)
        try await settled(main)
        let split = try #require(main.window?.contentView?.subviews.first { !($0 is Backdrop) })
        let was = app.settings[SettingKeys.inspectorAutoHide]
        defer { app.settings.set(SettingKeys.inspectorAutoHide, was) }
        if was { main.toggleInspectorPanel() }
        main.right.item.isCollapsed = false   // open, whatever this Mac's tests left in the split's autosave
        #expect(try await waitFor(5) { main.inspector.view.isDescendant(of: split) })
        main.toggleInspectorPanel()
        #expect(try await waitFor(5) { !main.inspector.view.isDescendant(of: split) })   // in its floater, at the edge
        #expect(app.settings[SettingKeys.inspectorAutoHide] && !main.inspectorShown)
        main.toggleInspectorPanel()
        #expect(try await waitFor(5) { main.inspector.view.isDescendant(of: split) })
        #expect(!app.settings[SettingKeys.inspectorAutoHide] && main.inspectorShown)
        #expect(!main.left.item.canCollapse && !main.right.item.canCollapse)
        // Closed by an older Kelp, it opens and stays open next time.
        UserDefaults.standard.set(true, forKey: "inspector.collapsed")
        main.right.item.isCollapsed = true
        main.toggleInspectorPanel()
        #expect(!UserDefaults.standard.bool(forKey: "inspector.collapsed"))
        // Under Reduce Motion, away and back at once, the docked panel follows its column again.
        Motion.pinned = true
        defer { Motion.pinned = nil }
        main.toggleInspectorPanel()
        main.toggleInspectorPanel()
        #expect(
            try await waitFor(5) {
                main.right.column.setFrameSize(NSSize(width: 333, height: 500))
                main.right.column.layoutSubtreeIfNeeded()
                return main.inspector.view.frame.width == main.right.column.frame.width
            })
    }

    /// The window's cards stand one gap from each other as from the window's edges, its two panel buttons stand as far
    /// in from the card under each, and a floating inspector's card is as far in from the panel's border on every
    /// side. The sidebar and the editor stood 7 pt apart (the split's divider took 1 pt of its own), the inspector's
    /// button 4 pt in where the sidebar's stood at its card's edge, and the floating inspector's card 8 pt in on the
    /// left and 6 on the right.
    @Test func theWindowsCardsStandOneGapApartAndItsCornersMirror() async throws {
        _ = testHome
        let app = AppModel(builtins: Builtins.tested), main = MainWindowController(app: app)
        try await settled(main)
        let window = try #require(main.window)
        let split = try #require(window.contentView?.subviews.first { !($0 is Backdrop) })
        let was = app.settings[SettingKeys.inspectorAutoHide]
        defer { app.settings.set(SettingKeys.inspectorAutoHide, was) }
        if was { main.toggleInspectorPanel() }
        main.left.item.isCollapsed = false
        main.right.item.isCollapsed = false   // open, whatever this Mac's tests left in the split's autosave
        #expect(try await waitFor(5) { main.inspector.view.isDescendant(of: split) })
        main.toggleInspectorPanel()   // away at the edge: the editor card runs to the window's
        #expect(try await waitFor(5) { !main.inspector.view.isDescendant(of: split) })
        window.contentView?.layoutSubtreeIfNeeded()
        func inWindow(_ view: NSView?) -> NSRect { view.map { $0.convert($0.bounds, to: nil) } ?? .null }
        func cards(in view: NSView) -> [Card] { ((view as? Card).map { [$0] } ?? []) + view.subviews.flatMap(cards) }
        let sidebar = inWindow(main.sidebar.listCard), editor = inWindow(cards(in: main.editors.view).first)
        #expect(editor.minX - sidebar.maxX == Card.gap)
        #expect(window.frame.width - editor.maxX == Card.gap)
        // The divider takes no room, and still takes a drag across the whole gap.
        let dividers = try #require(split as? NSSplitView ?? split.subviews.first as? NSSplitView)
        let drawn = NSRect(x: sidebar.maxX, y: 0, width: dividers.dividerThickness, height: 100)
        let grip = try #require(dividers.delegate)
            .splitView?(dividers, effectiveRect: drawn, forDrawnRect: drawn, ofDividerAt: 0)
        #expect(dividers.dividerThickness == 0 && grip?.width == Card.gap)
        #expect(
            dividers.hitTest(dividers.convert(NSPoint(x: sidebar.maxX + Card.gap / 2, y: 50), to: dividers.superview))
                === dividers)
        #expect(sidebar.maxX - inWindow(main.bar.nav).maxX == editor.maxX - inWindow(main.inspectorToggle).maxX)
        // The inspector slides in over the editor in its floater.
        main.peek(main.right)
        let panel = main.inspector.view
        #expect(try await waitFor(5) { !panel.isHiddenOrHasHiddenAncestor })
        panel.layoutSubtreeIfNeeded()
        let host = main.inspector.host.convert(main.inspector.host.bounds, to: panel)
        #expect(host.minX == panel.bounds.maxX - host.maxX, "\(host) in \(panel.bounds)")
        #expect(host.minX == host.minY, "\(host) in \(panel.bounds)")
        main.toggleInspectorPanel()   // back in its column, as the next test expects to find it
        #expect(try await waitFor(5) { main.inspector.view.isDescendant(of: split) })
    }
}

/// The room the sidebar's parts can't do without never moves the edge of its column, which closes to nothing.
@Test(arguments: [(0, true), (10, false), (72, false)] as [(CGFloat, Bool)])
@MainActor func theSidebarNeverHoldsItsColumnOpen(column: CGFloat, hidden: Bool) {
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300)), middle = NSView(), panel = NSView()
    middle.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(middle)
    let dock = SideDock()
    dock.attach(panel, to: root, edge: middle.leadingAnchor)
    NSLayoutConstraint.activate([
        panel.widthAnchor.constraint(greaterThanOrEqualToConstant: 26),
        middle.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: column).withPriority(999.5)
    ])
    root.layoutSubtreeIfNeeded()
    #expect(dock.frame.width == column && dock.isHidden == hidden)
}
