import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// The browser used with the mouse, in Kelp's own window: each press goes to what is under the pointer (Hand.swift), so
// what lies over a row or an edge and takes its clicks is found here.

private final class HeldWindow: NSWindow {
    var drags = 0
    override func performDrag(with event: NSEvent) { drags += 1 }
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct BrowserByHand {
        /// Two icons, a pinned tab, a folder with two and three loose tabs, the first of them in front.
        @MainActor final class Rig {
            let main: MainWindowController, place: BrowserPlace, hand: Hand
            var side: PlaceSidebar { place.side }
            var tabs: PlaceTabs { place.tabs }

            init() async throws {
                _ = testHome
                let app = AppModel(builtins: Builtins.tested)
                app.extensions.reload()
                main = MainWindowController(app: app)
                main.window?.setContentSize(NSSize(width: 1180, height: 740))
                place = try app.workbench.openBrowser()
                place.restore()
                hand = Hand(window: try #require(main.window))
                func page(_ id: String, kept: Bool = false, tile: Bool = false, in group: String? = nil)
                    -> PlaceTabs.Page
                {
                    // No page answers there: only the list and the cards are looked at.
                    let address = "http://127.0.0.1:9/\(id)"
                    return .init(
                        id: id, address: address, title: id, tile: tile, group: group,
                        pinnedAt: kept || tile ? address : nil)
                }
                var tabs = PlaceTabs()
                tabs.pages = [
                    page("m", tile: true), page("c", tile: true), page("p", kept: true),
                    page("d1", kept: true, in: "g"), page("d2", kept: true, in: "g"), page("x"), page("y"), page("z")
                ]
                tabs.groups = [.init(id: "g", name: "Trip")]
                tabs.order = ["p", "g"]
                tabs.tidy()
                tabs.front = "x"
                place.tabs = tabs
                #expect(try await waitFor(40) { side.names["g"] != nil && side.tabs["z"] != nil })
                lay()
            }
            func lay() {
                main.window?.contentView?.layoutSubtreeIfNeeded()
                side.layoutSubtreeIfNeeded()
            }
            func row(_ id: String) throws -> NSPoint {
                lay()
                return try #require(side.names[id] ?? side.tabs[id]).spot(x: side.tabs[id]?.bare == true ? nil : 60)
            }
            func drag(_ id: String, _ to: NSPoint) throws {
                hand.drag(try row(id), to)
                lay()
            }
            /// A place on the page, in parts of its width and its height from the bottom.
            func page(_ x: Double, _ y: Double) -> NSPoint {
                let pages = place.pages
                let at = NSPoint(x: pages.bounds.width * x, y: pages.bounds.height * (pages.isFlipped ? 1 - y : y))
                return pages.convert(at, to: nil)
            }
            func end() { main.window?.orderOut(nil) }
        }

        @Test(.timeLimit(minutes: 1)) func rowsTakeTheirClicks() async throws {
            let rig = try await Rig(), side = rig.side
            defer { rig.end() }
            for id in ["y", "p", "m", "d1"] {
                rig.hand.click(try rig.row(id))
                #expect(rig.tabs.front == id)
            }
            rig.hand.click(try rig.row("g"))
            #expect(rig.tabs.group("g")?.folded == true)
            rig.hand.click(try rig.row("g"))
            #expect(rig.tabs.group("g")?.folded == false)

            for (at, title) in [
                (try rig.row("y"), "Pin Tab"), (try rig.row("m"), "Pin as Row"), (try rig.row("g"), "Rename Folder"),
                (side.newTab.spot(x: 60), "New Private Tab"), (try beside(rig), "New Folder")
            ] {
                #expect(
                    rig.hand.menu(at)?.items.contains { $0.title == title } == true,
                    "\(title) at \(at) in \(rig.main.window?.frame ?? .zero): \(rig.hand.chain(at)), \(side.frame)")
            }

            // The button at a row's end is there under the pointer, and is what is hit.
            let row = try rig.row("z"), close = try #require(side.tabs["z"]?.close)
            #expect(close.isHidden)
            rig.hand.point(row)
            #expect(try await waitFor { !close.isHidden })
            rig.lay()
            #expect(rig.hand.click(close.spot()) === close)
            #expect(try await waitFor { rig.tabs["z"] == nil })
        }
        /// In the list, under its last row.
        private func beside(_ rig: Rig) throws -> NSPoint {
            let last = try rig.row("z")
            return NSPoint(x: last.x, y: last.y - 80)
        }

        @Test(.timeLimit(minutes: 1)) func aClickBesideTheTabsEndsThePicks() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            rig.hand.click(try rig.row("y"), .command)
            #expect(rig.place.picked == ["x", "y"])
            rig.hand.click(try beside(rig))
            #expect(rig.place.picked.isEmpty && rig.tabs.front == "x")
        }

        /// Where each is dragged from and let go, and where it stands then.
        @Test(.timeLimit(minutes: 1)) func rowsGoWhereTheyAreDropped() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            let line = try rig.row("p")
            try rig.drag("y", NSPoint(x: line.x, y: line.y - 14))
            #expect(rig.tabs["y"]?.pinned == true && rig.tabs["y"]?.tile == false)
            try rig.drag("y", try rig.row("d2"))
            #expect(rig.tabs["y"]?.group == "g")
            try rig.drag("y", try rig.row("c"))
            #expect(rig.tabs["y"]?.tile == true)
            try rig.drag("y", try beside(rig))
            #expect(rig.tabs["y"]?.loose == true && rig.tabs.pages.last?.id == "y")
            let top = try rig.row("p")
            try rig.drag("g", NSPoint(x: top.x, y: top.y + 14))
            #expect(rig.tabs.shelf == ["g", "p"])
            // Over a page a folder has no place, and out of the window nothing has.
            try rig.drag("g", rig.page(0.5, 0.5))
            #expect(rig.tabs.group("g") != nil && rig.tabs.splits?.isEmpty != false)
            try rig.drag("z", NSPoint(x: -300, y: -300))
            #expect(rig.side.lift == nil && rig.tabs["z"] != nil && rig.tabs.pages.count == 8)
        }

        @Test(.timeLimit(minutes: 1)) func pagesStandWhereTabsAreDropped() async throws {
            let rig = try await Rig(), pages = rig.place.pages
            defer { rig.end() }
            rig.main.window?.setContentSize(NSSize(width: 1800, height: 900))   // both stand open beside the list
            rig.lay()
            try rig.drag("y", rig.page(0.95, 0.5))
            #expect(rig.tabs.split("x")?.columns.map { $0.cells.map(\.tab) } == [["x"], ["y"]])
            try rig.drag("z", rig.page(0.75, 0.05))
            #expect(rig.tabs.split("x")?.columns.map { $0.cells.map(\.tab) } == [["x"], ["y", "z"]])
            // The edges between them.
            for level in [false, true] {
                rig.lay()
                let grip = try #require(pages.subviews.compactMap { $0 as? SideGrip }.first { $0.isLevel == level })
                let from = grip.spot(), before = grip.frame
                #expect(rig.hand.hit(from) === grip)
                rig.hand.drag(from, NSPoint(x: from.x + (level ? 0 : 80), y: from.y + (level ? 80 : 0)))
                rig.lay()
                #expect(grip.frame != before)
            }
            let last = try #require(pages.pages.last)
            #expect(rig.hand.click(last.placeBar.close.spot()) === last.placeBar.close)
            #expect(rig.tabs.split("x")?.all.count == 2)
        }

        /// A click on the address chooses it whole, and a drag moves the window it is at the top of.
        @Test(.timeLimit(minutes: 1)) func theAddressIsClickedOrMovesTheWindow() async throws {
            let rig = try await Rig(), tab = try #require(rig.place.frontPage)
            defer { rig.end() }
            #expect(try await waitFor(40) { tab.address.whole != nil })
            let window = HeldWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            (window.titlebarAppearsTransparent, window.titleVisibility) = (true, .hidden)   // as Kelp's windows
            let hand = Hand(window: window), room = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
            window.contentView = room
            tab.view.translatesAutoresizingMaskIntoConstraints = true
            tab.view.frame = room.bounds
            room.addSubview(tab.view)
            room.layoutSubtreeIfNeeded()
            let at = tab.address.spot()
            hand.drag(at, NSPoint(x: at.x + 40, y: at.y - 30))
            #expect(window.drags == 1 && tab.address.currentEditor() == nil)
            hand.click(at)
            #expect(window.drags == 1 && tab.address.currentEditor()?.selectedRange.length ?? 0 > 0)
            let shown = PlaceBar.words(try #require(tab.page.url).absoluteString, title: tab.page.title).string
            let editor = try #require(tab.address.currentEditor() as? NSTextView)
            editor.string = "somewhere else"
            editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))   // Esc
            #expect(tab.address.stringValue == shown && window.firstResponder === tab.web)

            // Lower down, under other bars, it isn't what the window is held by.
            window.makeFirstResponder(nil)
            tab.view.frame = NSRect(x: 0, y: 0, width: 900, height: 400)
            room.layoutSubtreeIfNeeded()
            let low = tab.address.spot()
            hand.drag(low, NSPoint(x: low.x + 40, y: low.y - 30))
            #expect(window.drags == 1)
        }
    }
}
