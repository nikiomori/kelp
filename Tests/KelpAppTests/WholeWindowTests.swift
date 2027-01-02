import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinBrowser
@testable import BuiltinFiles
@testable import BuiltinIssues
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// A click on a chat shows the chat, and a click on a tab its page: one that has the window hands it over, and side by
// side each keeps its half. Nothing that opens by itself takes the window from either.

private let first = TabURI.session("s1"), second = TabURI.session("s2"), third = TabURI.session("s3")

/// Three chats, the last in a group of its own, and three tabs of the user's own, listed in their panel. The first of
/// each is in use.
@MainActor private final class WholeRig {
    let halves: HalvesRig, place: BrowserPlace
    var app: AppModel { halves.app }
    var bench: Workbench { halves.bench }
    var list: SidebarController { halves.main.sidebar }

    init(_ sight: Sight, keysInPage: Bool = false) throws {
        halves = try HalvesRig()
        let app = halves.app
        app.worktrees.append(Worktree(id: "b", repoId: "r1", branch: "b", path: "/tmp/atlas/b"))
        var chat = Session(id: "s3", worktreeId: "b", cwd: "/tmp", command: "claude", agent: "claude")
        (chat.title, chat.titleManual) = ("Chat s3", true)
        app.sessions.append(chat)
        place = BrowserPlace.made(app)
        place.restore()
        var tabs = PlaceTabs()
        tabs.pages = ["a", "b", "c"].enumerated().map { at, id in
            let seen = Date(timeIntervalSinceNow: -Double(at + 1))
            return .init(id: id, address: "about:blank#" + id, name: "Page " + id, seen: seen)
        }
        tabs.front = "a"
        place.tabs = tabs
        halves.bench.open(first)
        halves.see(sight)
        if sight == .both { if keysInPage { halves.bench.showWeb() } else { halves.bench.showChats() } }
        halves.bench.showPanel(BrowserPlace.panel)
        halves.main.inspector.showSelected()
        halves.lay()
    }
    func end() {
        halves.see(.chats)
        halves.end()
    }

    func tab(_ id: String) async throws -> PlaceTab {
        #expect(try await waitFor { self.place.side.tabs[id]?.frame.isEmpty == false })
        halves.lay()
        return try #require(place.side.tabs[id])
    }
    /// A click on a row as it is on screen. Beside a page the pointer brings the list first.
    func click(row key: String) async throws {
        #expect(try await waitFor { self.list.node(key) != nil })
        let node = try #require(list.node(key))
        let row = list.outline.row(forItem: node)
        if halves.main.dock.isOut { halves.main.peek(halves.main.left) }
        halves.lay()
        // In sight, and nothing over it.
        let at = list.outline.convert(list.outline.rect(ofRow: row), to: nil)
        #expect(halves.hand.hit(NSPoint(x: at.minX + 40, y: at.midY))?.isDescendant(of: list.outline) == true)
        if list.outline.selectedRowIndexes == [row] { return list.chose(row: row) }
        list.outline.selectRowIndexes([row], byExtendingSelection: false)
    }
    /// The keys are where the workbench says they are.
    var keysInPage: Bool { bench.placeInFront && halves.main.webHoldsKeys }
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct WholeWindow {
        /// Also the one that is in front there already, and from side by side with the keys on either side.
        @Test(
            arguments: [("a:s2", second), ("a:s1", first), ("p:r1", first), ("a:s3", third), ("s:overview:", nil)],
            [(Sight.both, false), (.both, true), (.web, true)])
        func aRowShowsItsChat(row: (key: String, tab: String?), from: (sight: Sight, inPage: Bool))
            async throws
        {
            let rig = try WholeRig(from.sight, keysInPage: from.inPage)
            defer { rig.end() }
            try await rig.click(row: row.key)
            #expect(rig.bench.sight == (from.sight == .both ? .both : .chats) && !rig.bench.placeInFront)
            #expect(try await waitFor { rig.bench.page != nil || rig.bench.focusedTab == row.tab })
            #expect((rig.bench.page == TabURI.overview) == (row.tab == nil))
        }

        @Test(arguments: [Sight.chats, .both, .web], ["a", "b"])
        func aTabShowsItsPage(sight: Sight, id: String) async throws {
            let rig = try WholeRig(sight)
            defer { rig.end() }
            rig.halves.hand.click(try await rig.tab(id).spot(x: 60))
            #expect(rig.bench.sight == (sight == .both ? .both : .web))
            #expect(rig.place.tabs.front == id && rig.bench.placeInFront)
        }

        /// With ⌥ a tab comes beside what is in sight: the chats alone, or the pages.
        @Test(arguments: [(Sight.chats, Sight.both, ["b"]), (.both, .both, ["a", "b"]), (.web, .web, ["a", "b"])])
        func anOptionClickPutsATabBeside(from: Sight, to: Sight, pages: [String]) async throws {
            let rig = try WholeRig(from)
            defer { rig.end() }
            rig.halves.hand.click(try await rig.tab("b").spot(x: 60), .option)
            #expect(rig.bench.sight == to && rig.place.tabs.front.map(rig.place.tabs.unit) == pages)
            #expect(rig.bench.webHasKeys)
        }

        /// With ⌥ a chat comes beside the page that is in sight. With only the chats there it has its group go into a
        /// window of its own.
        @Test(arguments: [(Sight.both, Sight.both), (.web, .both), (.chats, .chats)])
        func anOptionClickPutsAChatBeside(from: Sight, to: Sight) async throws {
            let rig = try WholeRig(from, keysInPage: true)
            defer { rig.end() }
            #expect(try await waitFor { rig.list.node("a:s2") != nil })
            rig.list.open(row: try #require(rig.list.node("a:s2")), option: true)
            defer { if rig.bench.inOwnWindow("a") { rig.bench.returnToMain("a") } }
            #expect(rig.bench.sight == to && rig.bench.inOwnWindow("a") == (from == .chats))
            #expect(rig.bench.focusedTab == second && !rig.bench.placeInFront)
        }

        /// While the chats are in sight, a pressed tab waits for the click: dragged, it takes no window from them. A
        /// page that has the window gives way at once.
        @Test(arguments: [Sight.chats, .both, .web]) func aPressedTabWaitsForTheClick(sight: Sight) async throws {
            let rig = try WholeRig(sight), hand = rig.halves.hand
            defer { rig.end() }
            let tab = try await rig.tab("b"), at = tab.spot(x: 60)
            tab.mouseDown(with: hand.event(.leftMouseDown, at))
            #expect(rig.bench.sight == sight && rig.place.tabs.front == (sight == .web ? "b" : "a"))
            for step in 1...10 {
                let to = NSPoint(x: at.x, y: at.y - CGFloat(step) * 20)   // under all of them
                tab.mouseDragged(with: hand.event(.leftMouseDragged, to))
            }
            tab.mouseUp(with: hand.event(.leftMouseUp, NSPoint(x: at.x, y: at.y - 200)))
            #expect(rig.bench.sight == sight)
            #expect(rig.place.tabs.pages.map(\.id) == ["a", "c", "b"])
        }

        /// ⌃` goes from one to the other, or takes only the keys there where both are in sight. ⌥⌃` puts the other one
        /// beside, and takes it away again.
        @Test(
            arguments: [
                ("browser.switch", Sight.chats, false, Sight.web, true), ("browser.switch", .web, true, .chats, false),
                ("browser.switch", .both, false, .both, true), ("browser.switch", .both, true, .both, false),
                ("browser.both", .chats, false, .both, false), ("browser.both", .web, true, .both, true),
                ("browser.both", .both, false, .chats, false), ("browser.both", .both, true, .web, true)
            ])
        func aKeyGoesFromOneToTheOther(command: String, from: Sight, was: Bool, to: Sight, now: Bool) async throws {
            let rig = try WholeRig(from, keysInPage: was)
            defer { rig.end() }
            rig.app.extensions.run(command)
            #expect(rig.bench.sight == to && rig.bench.placeInFront == now)
            #expect(try await waitFor { rig.halves.main.webHoldsKeys == now })
        }

        /// The button at the end of either bar puts the other one beside, and leaves its own alone again.
        @Test(arguments: [Sight.chats, .web]) func theButtonPutsTheOtherBeside(sight: Sight) async throws {
            let rig = try WholeRig(sight),
                names = sight == .web ? ["With the Chat", "Only the Page"] : ["With a Page", "Only the Chat"]
            defer { rig.end() }
            func button(_ name: String) -> TextButton? {
                rig.halves.window.contentView?.allSubviews(of: TextButton.self).first {
                    $0.accessibilityLabel() == name && !$0.isHiddenOrHasHiddenAncestor
                }
            }
            for (name, next) in zip(names, [Sight.both, sight]) {
                #expect(try await waitFor { button(name) != nil })
                click(try #require(button(name)))
                #expect(rig.bench.sight == next && rig.bench.webHasKeys == (sight == .web))
            }
        }

        /// What opens by itself, or closes, leaves a page the window. It waits behind it.
        @Test(
            arguments: [
                "a run", "a served page", "kelp open", "kelp open elsewhere", "kelp open under Overview", "a command",
                "Overview closes", "a group closes", "a group can't close", "several groups close",
                "a closed group is back", "a group's window closes"
            ])
        func nothingTakesTheWindowByItself(what: String) async throws {
            let rig = try WholeRig(.chats), bench = rig.bench, app = rig.app, file = TabURI.file("/tmp/tides.txt")
            defer { rig.end() }
            if what.contains("Overview") { bench.show(page: TabURI.overview) }
            if what.hasSuffix("window closes") { bench.moveToOwnWindow("a") }
            if ["a group can't close", "several groups close"].contains(what) { bench.show(workspace: "b") }
            rig.halves.see(.web)
            bench.showWeb()
            func opens(_ workspace: String) {
                UIRequests(app).handle(UIEvent(UIOpen(uri: file, worktreeId: workspace)))
            }
            func isOpen(_ uri: String, in workspace: String = "a") -> Bool {
                bench.layouts[workspace].tab(uri: uri) != nil
            }
            switch what {
            case "a run":
                bench.open(third, split: .down, workspace: "a", focus: false)
                #expect(isOpen(third))
            case "a served page":
                bench.open("about:blank#served", split: .right, workspace: "a", focus: false)
                #expect(isOpen("about:blank#served"))
            case "kelp open", "kelp open under Overview":
                opens("a")
                #expect(isOpen(file))
            case "kelp open elsewhere":
                opens("b")
                bench.open(first, workspace: "b", focus: false)
                #expect(isOpen(file, in: "b") && isOpen(first, in: "b") && bench.workspaceId == "a")
            case "a command": bench.runURI(TabURI.terminal(["cmd": "true"]), workspace: "b", focus: false)
            case "Overview closes":
                bench.close(screen: TabURI.overview)
                #expect(bench.page == nil && bench.workspaceId == "a")
            case "a group closes":
                WorkspaceActions(app).archive(app.worktrees[0])
                #expect(try await waitFor { bench.workspaceId == "b" })
            case "a group can't close":   // no daemon here takes it: its neighbour shows, then it again
                let visits = bench.history.places.count
                WorkspaceActions(app).close(app.worktrees[1])
                #expect(try await waitFor { bench.history.places.count == visits + 2 })
                #expect(bench.workspaceId == "b")
            case "several groups close":
                rig.halves.window.orderFrontRegardless()   // a window never on screen gets no sheet
                let asking = windowAsking()
                WorkspaceActions(app).close([app.worktrees[1]])
                #expect(try await waitFor(10) { asking() != nil })
                let parent = try #require(asking())
                parent.endSheet(try #require(parent.attachedSheet), returnCode: .alertFirstButtonReturn)
                #expect(try await waitFor { bench.workspaceId == "a" })
            case "a closed group is back":
                WorkspaceActions(app).reopen(ClosedGroup(id: "b", at: Date(), wasOnScreen: true))
                #expect(try await waitFor { bench.workspaceId == "b" })
            default: bench.returnToMain("a")
            }
            await mainActorTurns()
            #expect(bench.sight == .web && rig.keysInPage && rig.place.tabs.front == "a" && rig.place.guest == nil)
        }

        /// What is clicked in a panel beside a page opens in sight. The panel stays, with the keys.
        @Test(arguments: ["files", "issues"]) func whatIsClickedInAPanelComesInSight(panel: String) async throws {
            let rig = try WholeRig(.web), bench = rig.bench
            defer { rig.end() }
            bench.showPanel(panel)
            rig.halves.main.inspector.showSelected()
            if let files = bench.builtPanel(panel) as? FilesPanel {
                files.nodes = [FileNode(name: "tides.txt", path: "tides.txt", dir: false)]
                files.outline.reloadData()
                files.outline.selectRowIndexes([0], byExtendingSelection: false)
                files.openSelected()
            } else {
                let list = try #require(bench.builtPanel(panel) as? TasksViewController)
                #expect(try await waitFor { list.repoId == "r1" })
                list.open(.pr, 7)
            }
            #expect(bench.sight == .chats && bench.inspectorPanel == panel)
            #expect(bench.layouts["a"].allTabs.count == 3)
        }

        /// A page that has the window has its tabs beside it, open or closed as they were left there. The chats get
        /// back the panel they had, unless another one was opened beside the page.
        @Test func eachHasItsPanel() async throws {
            let rig = try HalvesRig(), bench = rig.bench, inspector = rig.main.inspector, tabs = BrowserPlace.panel
            defer {
                rig.see(.chats)
                rig.end()
            }
            func icon(_ id: String) throws {
                click(try #require(zip(inspector.panels, inspector.buttons).first { $0.0.id == id }?.1))
            }
            func goes(_ sight: Sight, _ panel: String, open: Bool = true, _ line: Int = #line) {
                rig.see(sight)
                #expect(bench.inspectorPanel == panel && bench.panelClosed != open, "line \(line)")
            }
            goes(.web, tabs)
            goes(.both, tabs)
            goes(.chats, "files")
            goes(.both, "files")
            goes(.web, tabs)
            #expect(try await waitFor { inspector.built(tabs)?.view.superview != nil })
            try icon(tabs)   // the page gets its room
            goes(.chats, "files")
            goes(.web, tabs, open: false)
            try icon(tabs)
            try icon("git.changes")
            goes(.chats, "git.changes")
            try icon("git.changes")
            goes(.web, tabs)
            goes(.chats, "git.changes", open: false)
            goes(.web, tabs)
            try icon("git.changes")
            try icon("git.changes")   // closed beside the page, which says nothing of its tabs
            goes(.chats, "git.changes", open: false)
            goes(.web, tabs)
        }

        /// The next launch still knows which panel the chats had.
        @Test func theirPanelIsBackAfterARestart() throws {
            let before = try HalvesRig()
            before.see(.web)
            before.window.orderOut(nil)   // `end` would put the panel back
            let rig = try HalvesRig(asLeft: true)
            defer {
                rig.see(.chats)
                rig.end()
            }
            #expect(rig.bench.inspectorPanel == BrowserPlace.panel)
            rig.main.restoreHalves()
            #expect(rig.bench.sight == .web && rig.bench.inspectorPanel == BrowserPlace.panel)
            rig.see(.chats)
            #expect(rig.bench.inspectorPanel == "files")
        }

        /// One takes the other's place on the edge beside the list, which goes 148 points with it: what comes slides in
        /// with that edge under a picture of what goes, as do the bar's buttons. Without motion they just stand there.
        @Test(arguments: [true, false]) func aHalfComesOnTheListsEdge(moves: Bool) async throws {
            Motion.pinned = !moves
            let rep = try #require(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            NSView.takePicture = { _, _ in rep.cgImage }
            let rig = try WholeRig(.chats), main = rig.halves.main, halves = main.halves
            rig.halves.window.orderFrontRegardless()
            defer {
                rig.end()
                Motion.pinned = nil
                NSView.takePicture = { $0.serverPicture(of: $1) }
            }
            /// How far from its place a view starts, or nil.
            func way(_ view: NSView?) -> CGFloat? {
                let slide = view?.layer?.animation(forKey: "slide") as? CABasicAnimation
                return (slide?.fromValue as? NSValue)?.sizeValue.width
            }
            func ghosts() -> [NSView] { halves.view.subviews.filter { $0 is NSImageView } }
            let edge = halves.edge, toggle = main.sidebarToggle.placeInWindow.x
            rig.halves.see(.web)
            /// Where the list comes from and goes to, or nil.
            func list() -> [CGFloat?]? {
                (main.dock.layer?.animation(forKey: "slide") as? CABasicAnimation)
                    .map { [$0.fromValue as? CGFloat, $0.toValue as? CGFloat] }
            }
            #expect(list() == (moves ? [0, -220] : nil) && main.dock.isHidden == !moves)
            let gone = edge - halves.edge
            #expect(gone == main.left.unfolded)
            #expect([main.dock, main.sidebar.view].map(\.frame.width) == [220, 220])   // no row is laid out anew
            #expect(way(halves.page) == (moves ? gone + 14 : nil) && ghosts().count == (moves ? 1 : 0))
            #expect(way(main.sidebarToggle) == (moves ? toggle - main.sidebarToggle.placeInWindow.x : nil))
            // Out of the list's way at that side, not of the panels' at the other.
            let cuts = [halves.view, try #require(halves.view.superview)]
            #expect(cuts.map(\.clipsToBounds) == [!moves, !moves] && (halves.view.layer?.mask != nil) == moves)
            #expect(try await waitFor { ghosts().isEmpty && halves.view.layer?.mask == nil })
            #expect(cuts.map(\.clipsToBounds) == [true, true])
            let button = main.sidebarToggle.placeInWindow.x
            rig.halves.see(.chats)
            #expect(way(halves.editors.view) == (moves ? -gone - 14 : nil) && ghosts().count == (moves ? 1 : 0))
            // The button stands over the page, so it is in its picture too: it is cut out there, not shown twice.
            if let ghost = ghosts().first {
                let cut = try #require((ghost.layer?.mask as? CAShapeLayer)?.path)
                let middle = CGPoint(x: button - Card.gap, y: ghost.bounds.height - 22)
                #expect(!cut.contains(middle, using: .evenOdd))
                #expect(cut.contains(CGPoint(x: ghost.bounds.midX, y: 100), using: .evenOdd))
            }
            #expect(way(main.bar) == (moves ? button - main.sidebarToggle.placeInWindow.x : nil) && !main.bar.isHidden)
            let fade = main.bar.layer?.animation(forKey: "opacity") as? CABasicAnimation
            #expect((fade?.fromValue as? Float) == (moves ? 0 : nil))
            #expect(try await waitFor { ghosts().isEmpty })
        }
    }
}
