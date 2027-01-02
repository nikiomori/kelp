import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinAgents
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// A part of a page, or the page by its tab, dragged onto a chat.

/// Something dragged that only the chats `to` take.
private final class Gift: ChatGift {
    let chats: Set<String>
    var given: [String] = []
    init(to chats: Set<String>) { self.chats = chats }
    func goes(to session: String) -> Bool { chats.contains(session) }
    func give(to session: String) { given.append(session) }
}

private let shop = """
    <style>body { margin: 0 } label { display: block; width: 200px; height: 40px }</style>
    <label id=post>Postcode</label><p>Total</p>
    <script>let ups = 0, hits = 0; addEventListener('mouseup', () => ups++); addEventListener('click', () => hits++)</script>
    """

extension OneAtATime {
    /// A mouse event on the page, `by` points from where the part is, or from where it was pressed: the page can shift in
    /// its window meanwhile, and the mouse doesn't go with it.
    @MainActor private func mouse(_ type: NSEvent.EventType, _ tab: BrowserTab, by: CGFloat = 0) throws -> NSEvent {
        let window = try #require(tab.web.window)
        let from = tab.press?.start ?? tab.web.convert(NSPoint(x: 20, y: 20), to: nil)
        return try #require(
            NSEvent.mouseEvent(
                with: type, location: NSPoint(x: from.x + by, y: from.y), modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1))
    }

    /// The user presses the postcode field in Design Mode, as the app and the page each see it.
    @MainActor private func press(_ tab: BrowserTab) async throws {
        tab.web.window?.contentView?.layoutSubtreeIfNeeded()   // a window never on screen may not be laid out yet
        #expect(tab.designMouse(try mouse(.leftMouseDown, tab)) != nil)
        _ = try await tab.web.callAsyncJavaScript(
            "post.dispatchEvent(new MouseEvent('mousedown', {bubbles: true}))", contentWorld: .page)
    }

    @MainActor private func opacity(_ tab: BrowserTab) async throws -> String? {
        try await tab.web.callAsyncJavaScript("return getComputedStyle(post).opacity", contentWorld: .page) as? String
    }

    /// A press that moves picks the part up: it fades in the page, the chats that take it light up, and letting go
    /// puts all of it back. The page gets neither the moves nor a click.
    @Test func aPressThatMovesInDesignModePicksUpThePart() async throws {
        let rig = GiveRig(), begin = Workbench.begin
        defer {
            rig.done()
            Workbench.begin = begin
        }
        var drag: GiftDrag?, size = NSSize.zero
        Workbench.begin = { _, item, _, source in
            size = item.draggingFrame.size
            drag = source
        }
        let tab = try await rig.page(shop), bench = rig.app.workbench
        tab.toggleDesign()
        defer { tab.toggleDesign() }
        try await press(tab)
        #expect(tab.designMouse(try mouse(.leftMouseDragged, tab, by: 2)) == nil)
        #expect(tab.press?.lifting == false)   // a click's own tremble
        #expect(tab.designMouse(try mouse(.leftMouseDragged, tab, by: 12)) == nil)
        #expect(try await waitFor { drag != nil })
        let html = try #require(bench.gift as? PagePart).text(in: "w", shot: "")
        #expect(html.contains("`#post` on https://shop.example/checkout") && html.contains("Postcode</label>"))
        #expect(!html.contains("Total"))   // only the part
        #expect(bench.takers == ["c1", "c2"] && size.width > 150)
        let clicked = tab.clicks.take()
        #expect(!clicked)
        #expect(try await waitFor { try await self.opacity(tab) == "0.55" })
        let outline = """
            document.body.dispatchEvent(new MouseEvent('mousemove', {bubbles: true}));
            return [...document.documentElement.children].at(-2).style.height
            """
        #expect(try await tab.web.callAsyncJavaScript(outline, contentWorld: .page) as? String == "40px")   // the part's
        drag?.ended()
        #expect(bench.gift == nil && bench.takers.isEmpty && bench.giftDrag == nil)
        #expect(try await waitFor { try await self.opacity(tab) == "1" })
        #expect(tab.giving.grant == nil)   // the page stays the user's
        #expect(
            try await waitFor {   // the page knows the button is up, and nothing was clicked
                try await tab.web.callAsyncJavaScript("return `${ups} ${hits}`", contentWorld: .page) as? String
                    == "1 0"
            })
    }

    /// Let go before the page said what the part is, nothing is dragged.
    @Test func aPartLetGoAtOnceIsntPickedUp() async throws {
        let rig = GiveRig(), begin = Workbench.begin
        defer {
            rig.done()
            Workbench.begin = begin
        }
        var began = false
        Workbench.begin = { _, _, _, _ in began = true }
        let tab = try await rig.page(shop)
        tab.toggleDesign()
        defer { tab.toggleDesign() }
        try await press(tab)
        _ = tab.designMouse(try mouse(.leftMouseDragged, tab, by: 12))
        #expect(tab.designMouse(try mouse(.leftMouseUp, tab, by: 12)) != nil)
        #expect(try await opacity(tab) == "1")
        #expect(
            try await waitFor {   // Kelp has asked the page, and let the part be
                try await tab.web.callAsyncJavaScript(
                    "return document.documentElement.lastElementChild.style.visibility", contentWorld: .page)
                    as? String == "visible"
            })
        #expect(!began && rig.app.workbench.gift == nil)
    }

    /// A part goes to any running agent, on this screen or another, and to no terminal and no ended chat.
    @Test func aPartGoesToRunningAgentsOnly() async throws {
        let rig = GiveRig()
        defer { rig.done() }
        rig.app.worktrees.append(Worktree(id: "w2", repoId: "p", branch: "two", path: "/tmp/two"))
        rig.app.sessions += [
            Session(id: "other", worktreeId: "w2", cwd: "/", command: "claude", agent: "claude"),
            Session(id: "over", worktreeId: "w", cwd: "/", command: "claude", agent: "claude", status: .exited),
            Session(id: "shell", worktreeId: "w", cwd: "/", command: "zsh")
        ]
        let tab = try await rig.page(shop), part = PagePart(tab, [:], NSImage())
        let chats = rig.app.sessions.map(\.id)
        #expect(chats.filter(part.goes) == ["c1", "c2", "other"])
        #expect(chats.filter(tab.goes) == ["c1", "c2"])   // the page itself: only to the chats of its screen
        rig.app.workbench.gift = part
        #expect(rig.app.workbench.takers == ["c1", "c2", "other"])
    }

    /// Dropped on a chat's row, a part or a page's tab goes to that chat. A project's row, a chat that can't have it
    /// and a file's tab take nothing.
    @Test(arguments: [
        (row: "chat", drags: "part", takes: true), ("chat", "page", true), ("chat", "file", false),
        ("other", "part", false), ("project", "part", false)
    ])
    func aChatsRowTakesAPartAndAPagesTab(row: String, drags: String, takes: Bool) async throws {
        let rig = GiveRig()
        defer { rig.done() }
        let tab = drags == "page" ? try await rig.page(shop) : nil, bench = rig.app.workbench
        let sidebar = SidebarController(app: rig.app)
        sidebar.view.frame = NSRect(x: 0, y: 0, width: 280, height: 600)
        sidebar.view.layoutSubtreeIfNeeded()
        let list = sidebar.outline
        let gift = Gift(to: ["c1"])
        if drags == "part" { bench.gift = gift }
        let kind: SidebarItem.Kind = row == "project" ? .project("p") : .agent(row == "chat" ? "c1" : "c2")
        let index = try #require(
            (0..<list.numberOfRows).first { (list.item(atRow: $0) as? SidebarController.Node)?.kind == kind })
        let at = list.convert(NSPoint(x: list.rect(ofRow: index).midX, y: list.rect(ofRow: index).midY), to: nil)
        let file = bench.layouts["w"].add(TabURI.file("/tmp/a.txt")).id
        let id = drags == "page" ? try #require(tab.flatMap(bench.place(of:))).tab : file
        let drag =
            drags == "part" ? FileDrag(at: at, .chatGift, "", .generic) : FileDrag(at: at, .kelpTab, id, .move)
        let answer = sidebar.outlineView(list, validateDrop: drag, proposedItem: nil, proposedChildIndex: 0)
        #expect(answer == (takes ? drag.draggingSourceOperationMask : []))
        #expect(list.springLoadingEntered(drag) == .disabled)   // the row needn't open first
        #expect(sidebar.outlineView(list, acceptDrop: drag, item: nil, childIndex: 0) == takes)
        #expect(gift.given == (takes && drags == "part" ? ["c1"] : []))
        #expect(tab?.giving.grant?.session == (takes && drags == "page" ? "c1" : nil))
    }

    /// While a part is dragged, the rows of the chats that take it are lit, and no others.
    @Test func theRowsThatTakeAPartLightUp() async throws {
        let rig = GiveRig()
        defer { rig.done() }
        let sidebar = SidebarController(app: rig.app)
        sidebar.view.frame = NSRect(x: 0, y: 0, width: 280, height: 600)
        sidebar.view.layoutSubtreeIfNeeded()
        let list = sidebar.outline
        func lit() -> [String] {
            (0..<list.numberOfRows).compactMap { row in
                let view = list.rowView(atRow: row, makeIfNecessary: true) as? SidebarRowView
                return view?.takesGift == true ? sidebar.agent(atRow: row) : nil
            }
        }
        #expect(lit().isEmpty)
        rig.app.workbench.gift = Gift(to: ["c2"])
        #expect(try await waitFor { lit() == ["c2"] })
        rig.app.workbench.gift = nil
        #expect(try await waitFor { lit().isEmpty })
    }

    /// An agent's pane has a ring while something it takes is dragged, and gets it when it is dropped there.
    @Test(arguments: [true, false])
    func anAgentsPaneTakesAPart(takes: Bool) async throws {
        let rig = GiveRig()
        defer { rig.done() }
        let pane = PaneView(session: try #require(rig.app.session("c1")), app: rig.app)
        pane.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let gift = Gift(to: takes ? ["c1"] : [])
        rig.app.workbench.gift = gift
        #expect(try await waitFor { (pane.dropHint.superview === pane) == takes })
        let drag = FileDrag(.chatGift, "", .generic)
        #expect(pane.draggingEntered(drag) == (takes ? .generic : []))
        pane.draggingExited(drag)
        #expect(pane.dropHint.isHidden != takes)   // the ring stays while it is dragged elsewhere
        #expect(pane.performDragOperation(drag) == takes && gift.given == (takes ? ["c1"] : []))
        rig.app.workbench.gift = nil
        #expect(try await waitFor { pane.dropHint.isHidden })
    }
}
