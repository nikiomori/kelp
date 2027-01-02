import AppKit
import Core
import Testing

@testable import AppTestKit
@testable import DesignKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// The capsule that brings back the row or tab you're on once it scrolled out of view.

/// Sixty projects, more than twice what the 600 pt list shows; the first has a group with a chat in it.
private let projects = (0..<60).map { Repo(id: "r\($0)", name: "Project \($0)", path: "/tmp/kelp-locator-\($0)") }
private let screens = projects.map { Worktree(id: "w" + $0.id, repoId: $0.id, branch: "main", path: $0.path) }
private let group = Worktree(id: "g", repoId: "r0", branch: "main", path: projects[0].path, note: "Release")
private let chat = Session(
    id: "c", worktreeId: "g", cwd: "/", command: "claude", agent: "claude", status: .working, title: "Fix login")

@MainActor private func pick(_ vc: SidebarController, _ row: Int) {
    vc.syncing = true   // only the row is picked: nothing opens
    vc.outline.selectRowIndexes([row], byExtendingSelection: false)
    vc.syncing = false
}

/// Scrolls the list to its top (0) or its bottom (1).
@MainActor private func scroll(_ clip: NSClipView, to end: CGFloat) {
    let room = (clip.documentView?.frame.height ?? 0) - clip.bounds.height
    clip.scroll(to: NSPoint(x: 0, y: room * end))
    clip.enclosingScrollView?.reflectScrolledClipView(clip)
}

@MainActor private func chatRow(_ o: NSOutlineView) throws -> Int {
    try #require((0..<o.numberOfRows).first { (o.item(atRow: $0) as? SidebarController.Node)?.kind == .agent("c") })
}

extension OneAtATime {
    /// While the row you're on shows, nothing does, and the capsule's ground isn't made. Scrolled wholly out, a capsule
    /// comes a moment later at the edge it went past, 8 pt in and centred, with an arrow toward it; it goes as soon as
    /// any of the row shows again.
    @Test(arguments: [(picked: "first", scrolled: 1.0, edge: EdgeLocator.Edge.top), ("last", 0, .bottom)])
    func theRowYoureOnIsFoundAtTheEdgeItWentPast(picked: String, scrolled: CGFloat, edge: EdgeLocator.Edge) throws {
        try withSidebar(repos: projects, worktrees: screens + [group], sessions: [chat]) { vc, o in
            let locator = vc.locator
            pick(vc, picked == "first" ? 0 : o.numberOfRows - 1)
            scroll(vc.scroll.contentView, to: 1 - scrolled)
            locator.wait.flush()
            #expect(locator.isHidden && locator.edge == nil, "the row shows")
            #expect(locator.ground == nil, "no ground made for a capsule that hasn't shown")
            scroll(vc.scroll.contentView, to: scrolled)
            #expect(locator.isHidden, "not before the delay")
            locator.wait.flush()
            #expect(!locator.isHidden && locator.edge == edge)
            // Its card ground came with it, at the back, under the sheen and the icons, and fills it.
            locator.layoutSubtreeIfNeeded()
            #expect(locator.ground is FloatingCard && locator.subviews.first === locator.ground)
            #expect(locator.ground?.frame == locator.bounds)
            #expect(locator.arrowName == (edge == .top ? "arrow.up" : "arrow.down"))
            let list = vc.scroll.frame, at = locator.frame
            #expect(abs(at.midX - list.midX) < 1 && at.height == EdgeLocator.height)
            #expect(edge == .top ? list.maxY - at.maxY == Metrics.gapWide : at.minY - list.minY == Metrics.gapWide)
            #expect(locator.accessibilityLabel()?.hasPrefix("Show the current group:") == true)
            scroll(vc.scroll.contentView, to: 1 - scrolled)
            #expect(locator.edge == nil, "back in view")
        }
    }

    /// A row under a fold has no height: it isn't scrolled out, so the capsule doesn't point at it.
    @Test func aRowHiddenByAFoldIsNotFound() throws {
        try withSidebar(repos: projects, worktrees: screens + [group], sessions: [chat]) { vc, o in
            pick(vc, try chatRow(o))
            scroll(vc.scroll.contentView, to: 1)
            vc.locator.wait.flush()
            #expect(vc.locator.edge == .top)
            vc.folding["p:r0"] = 1   // its project folds away over it
            vc.locateCurrent()
            vc.locator.wait.flush()
            #expect(vc.locator.edge == nil)
        }
    }

    /// The capsule's wait can end after its list was taken down (a window closing, a test ending): it then stays put
    /// rather than standing on a list it is no longer beside.
    @Test func aCapsuleWhoseListWasTakenDownStaysPut() {
        let parent = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 400)),
            list = NSScrollView(frame: parent.bounds)
        parent.addSubview(list)
        let locator = EdgeLocator()
        locator.place(over: list)
        locator.point(to: .top, image: nil, label: "Atlas")
        list.removeFromSuperview()
        locator.removeFromSuperview()
        locator.wait.flush()
        #expect(locator.edge == nil)
    }

    /// A click on the capsule scrolls the row back into view, a third of the way down where there's room, and the
    /// capsule goes. Reveal Current Group does the same.
    @Test func aClickBringsTheRowBack() throws {
        Motion.pinned = true   // the scroll is then at once
        defer { Motion.pinned = nil }
        try withSidebar(repos: projects, worktrees: screens + [group], sessions: [chat]) { vc, o in
            let row = o.numberOfRows / 2
            pick(vc, row)
            scroll(vc.scroll.contentView, to: 1)
            vc.locator.wait.flush()
            #expect(vc.locator.edge == .top)
            #expect(vc.locator.accessibilityPerformPress())
            let shown = vc.scroll.documentVisibleRect, rect = o.rect(ofRow: row)
            #expect(shown.contains(rect))
            #expect(abs(rect.midY - shown.minY - shown.height / 3) < 1)
            #expect(vc.locator.edge == nil)
            #expect(vc.view.window?.firstResponder !== vc.locator)
            // With the row in view but low down, Reveal Current Group still brings it up to a third.
            vc.scroll.contentView.scroll(to: NSPoint(x: 0, y: rect.maxY - shown.height))
            #expect(vc.scroll.documentVisibleRect.insetBy(dx: 0, dy: -0.01).contains(rect))
            vc.revealCurrent()
            let again = vc.scroll.documentVisibleRect
            #expect(abs(rect.midY - again.minY - again.height / 3) < 1)
            let commands = Builtins.workbench.contribute(vc.app).commands
            let command = try #require(commands.first { $0.id == "view.revealCurrentGroup" })
            #expect(command.key == nil)   // no key of its own
        }
    }

    /// The capsule comes in sliding the last few points toward its edge as it fades in; with Reduce Motion it only
    /// fades.
    @Test(arguments: [false, true]) func lessMotionOnlyFadesTheCapsuleIn(reduced: Bool) throws {
        Motion.pinned = reduced
        defer { Motion.pinned = nil }
        try withSidebar(repos: projects, worktrees: screens + [group], sessions: [chat]) { vc, _ in
            pick(vc, 0)
            scroll(vc.scroll.contentView, to: 1)
            vc.locator.wait.flush()
            let layer = try #require(vc.locator.layer)
            #expect(layer.animation(forKey: "fade") != nil)
            #expect((layer.animation(forKey: "slide") != nil) == !reduced)
        }
    }
}

/// The tab strip finds its chosen tab the same way, at its left or right end, and a click scrolls back to it.
@MainActor @Test func theChosenTabIsFoundAtTheEndItWentPast() throws {
    Motion.pinned = true
    defer { Motion.pinned = nil }
    let strip = TabStrip()
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 300, height: 40), styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView = strip   // never shown
    let items = (0..<20).map { TabStrip.Item(id: "t\($0)", title: "A tab with a long name \($0)", toolTip: nil) }
    for (chosen, end, edge) in [("t0", 1.0, EdgeLocator.Edge.left), ("t19", 0, .right)] {
        strip.set(items, selected: chosen)
        strip.layoutSubtreeIfNeeded()
        let clip = try #require(strip.stack.enclosingScrollView?.contentView)
        let tab = try #require(strip.buttons.first { $0.item?.id == chosen })
        func scrolled(_ at: CGFloat) {
            clip.scroll(to: NSPoint(x: (strip.stack.frame.width - clip.bounds.width) * at, y: 0))
            clip.enclosingScrollView?.reflectScrolledClipView(clip)
        }
        scrolled(1 - end)
        strip.locator.wait.flush()
        #expect(strip.locator.edge == nil, "\(chosen) shows")
        scrolled(end)
        #expect(strip.locator.edge == nil, "not before the delay")
        strip.locator.wait.flush()
        #expect(strip.locator.edge == edge)
        #expect(strip.locator.arrowName == (edge == .left ? "arrow.left" : "arrow.right"))
        let list = try #require(strip.stack.enclosingScrollView).frame, at = strip.locator.frame
        #expect(abs(at.midY - list.midY) < 1)
        #expect(edge == .left ? at.minX - list.minX == Metrics.gapWide : list.maxX - at.maxX == Metrics.gapWide)
        #expect(strip.locator.accessibilityPerformPress())
        #expect(clip.documentVisibleRect.contains(tab.frame))
        #expect(strip.locator.edge == nil)
    }
}
