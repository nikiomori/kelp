import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// More pages at once than the window has room for: those used last stand open, and the others are strips in their
// places.

private typealias Split = PlaceTabs.Split

/// "a b/c": columns by a space, pages one above another by a stroke.
private func split(_ words: String) -> Split {
    Split(
        columns: words.split(separator: " ").map {
            .init(cells: $0.split(separator: "/").map { .init(tab: .init($0)) })
        })
}
private func room(_ width: CGFloat, _ open: Set<Int>? = nil, pull: CGFloat = 0) -> Split.Room {
    .init(frame: NSRect(x: 0, y: 0, width: width, height: 810), gap: 10, open: open, pull: pull)
}

// MARK: sharing the room

/// Open columns are alike and a folded one is a strip. What the wall takes or gives is the first open one's, until that
/// has only its least.
@MainActor
@Test(
    arguments: [
        ("a b", 1210, nil, 0, [600, 600]), ("a b c", 1256, [0, 2], 0, [600, 36, 600]),
        ("a b c", 1256, [1, 2], 0, [36, 600, 600]), ("a b/c d", 692, [1], 0, [36, 600, 36]),
        ("a b c", 1256, [0, 2], 100, [550, 36, 650]), ("a b c", 1256, [0, 2], -200, [700, 36, 500]),
        ("a b c", 1256, [0, 2], 700, [300, 36, 900]), ("a b c", 456, [0, 2], 0, [200, 36, 200])
    ] as [(String, CGFloat, Set<Int>?, CGFloat, [CGFloat])])
func columnsShareTheRoom(words: String, width: CGFloat, open: Set<Int>?, pull: CGFloat, want: [CGFloat]) {
    #expect(split(words).widths(in: room(width, open, pull: pull)) == want)
}

/// Each page has its place, those of one column open or folded together, and only what is open has edges to pull.
@MainActor
@Test(
    arguments: [
        (nil, [true, true, true, true], [.column(0), .cell(1, 0), .column(1)]),
        ([0, 1], [true, true, true, false], [.column(0), .cell(1, 0)]),
        ([0, 2], [true, false, false, true], []), ([1], [false, true, true, false], [.cell(1, 0)])
    ] as [(Set<Int>?, [Bool], Set<PlaceTabs.Split.Edge>)])
func onlyWhatIsOpenHasEdges(open: Set<Int>?, isOpen: [Bool], edges: Set<PlaceTabs.Split.Edge>) {
    let places = split("a b/c d").places(in: room(1220, open))
    #expect(places.open == isOpen && Set(places.edges.keys) == edges)
    let (a, b, c, d) = (places.pages[0], places.pages[1], places.pages[2], places.pages[3])
    #expect(a.minX == 0 && a.maxX + 10 == b.minX && b.maxX + 10 == d.minX && d.maxX == 1220)
    #expect([a, d].allSatisfy { $0.minY == 0 && $0.height == 810 })
    #expect(b.minX == c.minX && b.width == c.width && b == NSRect(x: b.minX, y: 0, width: b.width, height: 400))
    #expect(c.minY == 410 && c.maxY == 810)
    if let edge = places.edges[.column(0)] { #expect(edge.minX == a.maxX && edge.maxX == b.minX) }
    if let edge = places.edges[.cell(1, 0)] { #expect(edge.minY == b.maxY && edge.maxY == c.minY) }
}

/// An edge moves what is beside it alone, and stays while the same columns are open.
@MainActor @Test func anEdgeMovesOnlyWhatIsBesideIt() {
    var four = split("a b c d")
    let all = room(2030)
    four.move(.column(1), to: NSPoint(x: 1115, y: 0), in: all)
    #expect(four.widths(in: all) == [500, 600, 400, 500])
    #expect(four.widths(in: room(2030, [1, 2, 3])) == [36, 655, 655, 654] && four.sized == nil)
    four.move(.column(1), to: NSPoint(x: 2000, y: 0), in: all)
    #expect(four.widths(in: all) == [500, 700, 300, 500])   // not under the least
    four.even(.column(1), in: all)
    #expect(four.widths(in: all) == [500, 500, 500, 500])

    var some = split("a b c")
    let two = room(1256, [0, 1])
    some.move(.column(0), to: NSPoint(x: 705, y: 0), in: two)
    #expect(some.widths(in: two) == [700, 500, 36] && some.sized == [0, 1])
    #expect(some.widths(in: room(1220)) == [400, 400, 400])   // all of them were never put anywhere
    #expect(some.only { $0 != "c" }?.widths(in: room(1210)) == [600, 600])   // nor these two alone

    // With the wall pulled into the first, the edge is where the pointer is all the same.
    var pulled = split("a b")
    let less = room(1010, pull: 100)
    pulled.move(.column(0), to: NSPoint(x: 605, y: 0), in: less)
    #expect(pulled.widths(in: less) == [600, 400] && pulled.widths(in: room(1010)) == [636, 364])

    var rows = split("a/b")
    rows.move(.cell(0, 0), to: NSPoint(x: 0, y: 605), in: room(600))
    #expect(rows.places(in: room(600)).pages.map(\.height) == [600, 200])
    rows.move(.cell(0, 0), to: NSPoint(x: 0, y: 800), in: room(600))
    #expect(rows.places(in: room(600)).pages.map(\.height) == [640, 160])
    rows.even(.cell(0, 0), in: room(600))
    #expect(rows.places(in: room(600)).pages.map(\.height) == [400, 400])
}

// MARK: in the window

/// A page scrolled at a place of the window.
private final class Scrolled: NSEvent {
    private let at: NSPoint, glides: Bool
    init(_ at: NSPoint, glides: Bool) {
        (self.at, self.glides) = (at, glides)
        super.init()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var type: NSEvent.EventType { .scrollWheel }
    override var locationInWindow: NSPoint { at }
    override var momentumPhase: NSEvent.Phase { glides ? .changed : [] }
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct ManyPages {
        /// Tabs a to d and x, y, some of them shown together beside the chats, in a window with room for two.
        @MainActor final class Rig {
            let rig: HalvesRig, place: BrowserPlace
            init(_ words: String, width: CGFloat = 2056) throws {
                rig = try HalvesRig(width: width)
                rig.see(.both)
                place = try #require(rig.bench.place as? BrowserPlace)
                place.restore()
                var tabs = PlaceTabs()
                tabs.pages = "abcdxy".enumerated().map { at, id in   // the first was seen last
                    let seen = Date(timeIntervalSinceNow: -Double(at + 1))
                    return .init(id: .init(id), address: "about:blank#\(id)", name: "Page \(id)", seen: seen)
                }
                tabs.front = "a"
                if words.count > 1 { tabs.splits = [split(words)] }
                place.tabs = tabs
                rig.lay()
            }
            /// The pages in their order, those that are folded in brackets.
            var words: String {
                let open = place.pages.inSight.compactMap(place.id)
                return place.pages.pages.compactMap(place.id).map { open.contains($0) ? $0 : "(\($0))" }.joined(
                    separator: " ")
            }
            func page(_ id: String) -> NSRect {
                place.live[id].map { $0.view.convert($0.view.bounds, to: nil) } ?? .zero
            }
            func strip(_ id: String) -> PlaceTab? {
                let strip = place.live[id].flatMap { place.pages.strips[ObjectIdentifier($0)] }
                return strip?.allSubviews(of: PlaceTab.self).first
            }
            func open(_ id: String) async throws {
                #expect(try await waitFor { strip(id) != nil })
                let strip = try #require(strip(id))
                #expect(rig.hand.click(strip.spot()) === strip)
                rig.lay()
            }
            func does(_ type: NSEvent.EventType, in id: String) {
                place.pages.noteUse(rig.hand.event(type, NSPoint(x: page(id).midX, y: page(id).midY)))
                rig.lay()
            }
            func end() { rig.end() }
        }

        /// A click on a strip opens its page, and the one used longest ago folds in its own place. What stays open
        /// keeps its width, and so do the chats.
        @Test func pagesTakeTurns() async throws {
            let many = try Rig("a b c d"), place = many.place
            defer { many.end() }
            #expect(many.words == "a b (c) (d)")
            /// The page whose bar ends with the button that leaves the pages alone.
            func last() -> [String] {
                let name = String(localized: "Only the Pages")
                func hasIt(_ id: String) -> Bool {
                    guard let page = place.live[id]?.view, !page.isHidden else { return false }
                    return page.allSubviews(of: TextButton.self).contains {
                        $0.accessibilityLabel() == name && !$0.isHidden
                    }
                }
                return ["a", "b", "c", "d"].filter(hasIt)
            }
            let wall = many.rig.wall, a = many.page("a"), b = many.page("b"), pageB = try #require(place.live["b"])
            #expect(last() == ["b"])
            #expect(a.width == b.width && a.width >= Wall.page && a.maxX + Metrics.gapWide == b.minX)
            try await many.open("d")
            #expect(many.words == "a (b) (c) d" && place.tabs.front == "d" && many.rig.bench.webHasKeys)
            #expect(last() == ["d"])
            #expect(many.page("a") == a && many.page("d").size == b.size && many.rig.wall == wall)
            #expect(place.live["b"] === pageB && pageB.view.isHidden && pageB.view.frame.size == b.size)
            try await many.open("c")
            #expect(many.words == "(a) (b) c d" && many.page("d").size == b.size && many.rig.wall == wall)

            // A strip stands under the row of bars, down to the bottom.
            let card = try #require(many.strip("a")?.superview), box = card.convert(card.bounds, to: nil)
            #expect(box.width == PageRoom.strip && box.minY == many.page("c").minY)
            #expect(box.maxY == many.page("c").maxY - Metrics.titleBar)
        }

        /// On screen the row slides: what is further on goes over what is before it, and a page that folds is there
        /// until it is covered.
        @Test func theRowSlidesAsPagesTakeTurns() async throws {
            let many = try Rig("a b c d"), place = many.place, pages = place.pages
            many.rig.window.orderFrontRegardless()
            defer { many.end() }
            func moves(_ view: NSView?) -> CGFloat? {
                let slide = view?.layer?.animation(forKey: "slide") as? CABasicAnimation
                return (slide?.fromValue as? NSValue)?.sizeValue.width
            }
            let (a, b, c, d) = (
                place.live["a"]?.view, place.live["b"]?.view, place.live["c"]?.view, place.live["d"]?.view
            )
            let wide = many.page("b").width, step = wide - PageRoom.strip
            #expect(pages.clipsToBounds)
            place.come("d")
            many.rig.lay()
            #expect(many.words == "a (b) (c) d" && b?.isHidden == false && c?.isHidden == true)
            #expect(moves(a) == nil && moves(b) == nil && moves(d) == step)
            #expect(moves(place.live["c"].flatMap { pages.strips[ObjectIdentifier($0)] }) == step)
            #expect((d?.layer?.zPosition ?? 0) > (b?.layer?.zPosition ?? 0))
            #expect(try await waitFor { b?.isHidden == true })
            place.come("b")
            many.rig.lay()
            #expect(many.words == "(a) b (c) d" && a?.isHidden == false)
            #expect(try await waitFor { a?.isHidden == true })
        }

        /// A click, a key or scrolling in an open page counts as using it and moves nothing, but no page glides into
        /// use.
        @Test func usingAPageMovesNothing() async throws {
            let many = try Rig("a b c"), place = many.place
            defer { many.end() }
            let before = ["a", "b"].map(many.page)
            many.does(.leftMouseDown, in: "b")
            #expect(place.tabs.front == "b" && many.words == "a b (c)" && ["a", "b"].map(many.page) == before)
            func scroll(_ id: String, glides: Bool = false) {
                let at = NSPoint(x: many.page(id).midX, y: many.page(id).midY)
                place.pages.noteUse(Scrolled(at, glides: glides))
            }
            scroll("a")
            #expect(
                place.tabs.front == "b" && many.words == "a b (c)" && place.byUse(["a", "b", "c"]) == ["a", "b", "c"])
            try await many.open("c")
            #expect(many.words == "a (b) c")   // scrolled after the click in b
            scroll("a")
            scroll("c", glides: true)
            #expect(place.byUse(["c", "a"]) == ["a", "c"])
            many.rig.window.makeFirstResponder(place.live["c"]?.web)
            place.pages.noteUse(
                try #require(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                        characters: "k", charactersIgnoringModifiers: "k", isARepeat: false, keyCode: 40)))
            #expect(place.byUse(["c", "a"]) == ["c", "a"])
            try await many.open("b")
            #expect(many.words == "(a) b c")
        }

        /// A side column pulled wider takes what the chats and the page can spare, and no more: it would fold itself, or
        /// the other, under the hand.
        @Test(arguments: [true, false]) func aColumnTakesOnlyTheSpareRoom(isList: Bool) throws {
            let many = try Rig("a", width: 2250), main = many.rig.main, side = isList ? main.left : main.right
            defer { many.end() }
            let before = side.column.frame.width
            main.split.splitView.setPosition(isList ? 400 : 2250 - 520, ofDividerAt: isList ? 0 : 1)
            many.rig.lay()
            let chats = main.editors.view.frame.width - 2 * Card.gap, page = many.page("a").width
            #expect(!main.dock.isAside && main.right.folded == nil && side.column.frame.width > before)
            #expect(chats >= Wall.roomy && page >= Wall.desktop && chats + page <= Wall.roomy + Wall.desktop + 1)
        }

        /// A page that came in front from the list or by a key is used by that, as one clicked in is.
        @Test func thePageThatComesInFrontIsUsed() async throws {
            let many = try Rig("a b c")
            defer { many.end() }
            many.does(.leftMouseDown, in: "a")
            many.place.come("b")
            try await many.open("c")
            #expect(many.words == "(a) b c")
        }

        /// The one in front stays open while another is only scrolled in.
        @Test func thePageInFrontDoesNotFold() throws {
            let many = try Rig("a b c", width: 1440), place = many.place
            defer { many.end() }
            #expect(many.words == "a (b) (c)")
            place.use("b")
            place.use("c")
            place.fold()
            #expect(many.words == "a (b) (c)")
        }

        /// The panel and the chats' list give way to the pages, and come back once there is room. One the user opens
        /// again by its key stays, and the same key lets it go. A panel's icon has it come over the pages.
        @Test func theColumnsGiveWayToThePages() async throws {
            let many = try Rig("a", width: 2560), rig = many.rig, main = rig.main
            defer { many.end() }
            let wide = main.sides.map(\.column.frame.width), one = rig.wall
            func stand() -> String {
                rig.lay()
                return [
                    main.dock.isAside ? "page" : "list", main.right.folded == nil ? "panel" : "icons", many.words
                ].joined(separator: ", ")
            }
            #expect(stand() == "list, panel, a")
            many.place.putBeside("b")
            #expect(stand() == "list, panel, a b" && rig.window.frame.width == 2560)
            rig.window.setContentSize(NSSize(width: 2056, height: 900))
            #expect(stand() == "list, icons, a b" && main.left.column.frame.width == wide[0])
            #expect(rig.bench.panelGivesWay && rig.bench.panelBeside == nil)
            main.toggleInspectorPanel()
            #expect(stand() == "page, panel, a b" && main.right.column.frame.width == wide[1])
            main.toggleInspectorPanel()
            #expect(stand() == "list, icons, a b")

            rig.window.setContentSize(NSSize(width: 1800, height: 900))
            #expect(stand() == "page, icons, a b")
            main.toggleSidebarPanel()
            #expect(stand() == "list, panel, (a) b")   // it costs a page its place
            main.toggleSidebarPanel()
            click(try #require(zip(main.inspector.panels, main.inspector.buttons).first { $0.0.id == "files" }?.1))
            #expect(stand() == "page, icons, a b" && main.panelOver.isUp)
            rig.window.setContentSize(NSSize(width: 2560, height: 900))
            #expect(stand() == "list, panel, a b" && !main.panelOver.isUp)
            many.place.tabs.unsplit("b")
            #expect(stand() == "list, panel, b" && main.sides.map(\.column.frame.width) == wide && rig.wall == one)
        }

        /// On screen the two cards go to their new places with the column that folds, and stay short of the panels on
        /// the way. An edge that is pulled moves with the hand alone.
        @Test func theCardsTravelAsAColumnFolds() async throws {
            let many = try Rig("a", width: 1800), rig = many.rig, halves = rig.main.halves
            rig.main.toggleSidebarPanel()   // it stays for that, until it's let go
            rig.lay()
            rig.window.orderFrontRegardless()
            defer { many.end() }
            func moves() -> [CGFloat?] {
                [halves.editors.view, halves.page].map { card in
                    defer { card?.layer?.removeAnimation(forKey: "slide") }
                    let slide = card?.layer?.animation(forKey: "slide") as? CABasicAnimation
                    return (slide?.fromValue as? NSValue)?.sizeValue.width
                }
            }
            _ = moves()
            let before = halves.starts.map(\.x)
            rig.main.toggleSidebarPanel()
            rig.lay()
            let after = zip(before, halves.starts).map { $0 - $1.x }
            #expect(rig.main.dock.isAside && moves().map { $0 ?? 0 } == after)
            #expect(before[0] - halves.starts[0].x == rig.main.left.unfolded)
            #expect(halves.view.layer?.mask != nil)
            await mainActorTurns()   // the hand comes later
            _ = moves()
            rig.hand.drag(halves.grip.spot(), NSPoint(x: halves.grip.spot().x + 80, y: halves.grip.spot().y))
            #expect(moves() == [nil, nil])
            halves.grip.onDrag(halves.view.convert(NSPoint(x: rig.window.frame.width - 60, y: 0), from: nil))
            #expect(halves.sight == .chats && !rig.main.dock.isAside && moves() == [nil, nil])
            halves.grip.onEnd()
        }

        /// The chats' width put by hand is for as many open pages as there were, and comes back with them.
        @Test func theChatsHaveAWidthForEachNumberOfPages() async throws {
            let many = try Rig("a"), rig = many.rig, place = many.place, grip = rig.main.halves.grip
            defer { many.end() }
            func pull(by way: CGFloat) {
                rig.hand.drag(grip.spot(), NSPoint(x: grip.spot().x + way, y: grip.spot().y))
                rig.lay()
            }
            func chats() -> CGFloat { rig.main.editors.view.frame.width }
            pull(by: -90)
            let one = chats()
            place.putBeside("b")
            rig.lay()
            let two = chats()
            #expect(two != one)
            pull(by: 40)
            #expect(chats() == two + 40)
            place.tabs.unsplit("b")
            rig.lay()
            #expect(chats() == one)
            place.putBeside("a")
            rig.lay()
            #expect(chats() == two + 40)
        }

        /// Pulled to an end, the wall leaves the chats alone, or the pages, which stand as before once it comes back.
        @Test func theWallPulledToAnEndBringsThePagesBack() throws {
            let many = try Rig("a b c"), rig = many.rig, grip = rig.main.halves.grip, bench = rig.bench
            defer { many.end() }
            let words = many.words, wall = rig.wall, right = rig.window.frame.width - 60
            rig.hand.drag(grip.spot(), NSPoint(x: right, y: grip.spot().y))
            rig.lay()
            #expect(bench.sight == .chats && !rig.main.dock.isAside)
            bench.see(.both)
            rig.lay()
            #expect(many.words == words && rig.wall == wall)
            rig.hand.drag(grip.spot(), NSPoint(x: 60, y: grip.spot().y))
            rig.lay()
            #expect(bench.sight == .web && many.words == "a b c")   // alone, the pages have room for one more
            bench.see(.both)
            rig.lay()
            #expect(many.words == words && rig.wall == wall)
        }

        /// ⌥-click puts a tab or a link beside the page used last, and one more than four in the place of the page not
        /// used for the longest.
        @Test func anOptionClickPutsAPageBeside() throws {
            let many = try Rig("a"), place = many.place
            defer { many.end() }
            place.side.press("x", .option)
            #expect(many.words == "a x" && place.tabs.front == "x" && place.picked.isEmpty)
            place.side.press("a", .option)   // it's there
            #expect(many.words == "a x" && place.tabs.front == "a")
            let page = try #require(place.live["a"])
            place.tabs.front = "x"   // the keys are in the other one
            #expect(place.takes(try LinkClick("http://127.0.0.1:9/next", .option), from: page))
            let next = try #require(place.tabs.front)
            #expect(place.tabs.unit("a") == ["a", next, "x"] && place.tabs[next]?.address == "http://127.0.0.1:9/next")
            #expect(many.words == "a \(next) (x)")   // beside the page the link was on, and both stand open
            place.look(at: "about:blank#look")
            let look = try #require(place.glance?.page)
            #expect(place.takes(try LinkClick("http://127.0.0.1:9/more", .option), from: look) && place.glance == nil)
            let more = try #require(place.tabs.front)
            #expect(place.tabs[more]?.address == "http://127.0.0.1:9/more")
            #expect(place.tabs.unit("a") == ["a", next, more, "x"])
            place.tabs.close(more)
            place.tabs.front = next
            place.side.press("y", .option)
            #expect(place.tabs.unit("a") == ["a", next, "y", "x"])
            place.side.press("b", .option)
            #expect(place.tabs.unit("a") == ["a", next, "y", "b"] && place.tabs["x"] != nil)
        }

        /// The place of a page that closes is for the strip used last, and the keys go to the open page used last.
        @Test(arguments: ["key", "button"]) func theStripUsedLastOpensAsAPageCloses(by way: String) async throws {
            let many = try Rig("a b c d"), place = many.place
            defer { many.end() }
            for id in ["a", "d", "b"] { place.tabs.front = id }
            #expect(many.words == "(a) b (c) d")
            if way == "key" { place.run("editor.closeTab") } else { place.live["b"]?.placeBar.close.onClick?() }
            #expect(try await waitFor { place.tabs.unit("a") == ["a", "c", "d"] })
            #expect(many.words == "a (c) d" && place.tabs.front == "d" && (place.tabs["b"] == nil) == (way == "key"))
            place.use("c")   // scrolled in, with the keys elsewhere
            place.live["a"]?.placeBar.close.onClick?()
            #expect(many.words == "c d" && place.tabs.front == "d")   // they stay where they are
        }

        /// A tab dropped at a strip stands beside its page, and the two are open then.
        @Test func aTabDroppedAtAStripOpensIt() throws {
            let many = try Rig("a b c"), place = many.place, pages = place.pages
            defer { many.end() }
            #expect(many.words == "a b (c)")
            let strip = NSPoint(x: pages.bounds.maxX - 4, y: pages.bounds.midY),
                drop = try #require(pages.drop(at: strip))
            #expect(drop == .init(page: 2, side: .right))
            pages.light(drop)
            let lit = try #require(pages.subviews.first { $0 is FillStack && !$0.isHidden })
            #expect(many.strip("c")?.superview?.frame.contains(lit.frame) == true && lit.frame.midX > strip.x - 14)
            pages.light(nil)
            place.drop("x", drop, on: "c")
            many.rig.lay()
            #expect(many.words == "(a) (b) c x" && place.tabs.front == "x")
        }

        /// Pulled, the wall takes from the first open page alone, which may be narrower then than the rules have it. A
        /// double-click gives it back, and an edge between two open pages moves just those.
        @Test func theWallAndTheEdgesStayWhereTheyArePut() throws {
            let many = try Rig("a b c"), rig = many.rig, grip = rig.main.halves.grip
            defer { many.end() }
            let a = many.page("a"), b = many.page("b"), wall = rig.wall
            rig.hand.drag(grip.spot(), NSPoint(x: grip.spot().x + 150, y: grip.spot().y))
            rig.lay()
            #expect(rig.wall == wall + 150 && many.page("a").width == a.width - 150 && many.page("b") == b)
            #expect(many.page("a").width < Wall.page && many.words == "a b (c)")
            grip.onDouble()
            rig.lay()
            #expect(rig.wall == wall && many.page("a") == a && many.page("b") == b)

            func edges() -> [SideGrip] { many.place.pages.subviews.compactMap { $0 as? SideGrip } }
            #expect(edges().count == 1)
            let at = try #require(edges().first).spot()
            rig.hand.drag(at, NSPoint(x: at.x - 120, y: at.y))
            rig.lay()
            #expect(many.page("a").width == a.width - 120 && many.page("b").width == b.width + 120 && rig.wall == wall)
            #expect(many.place.tabs.split("a")?.sized == [0, 1])
            try #require(edges().first).onDouble()
            rig.lay()
            #expect(many.page("a") == a && many.page("b") == b)

            // The keyboard gets there too, and an arrow key moves it.
            let edge = try #require(edges().first)
            #expect(edge.accessibilityLabel() == "Edge between the pages" && edge.acceptsFirstResponder)
            edge.onStep(-1)
            rig.lay()
            #expect(many.page("a").width == a.width - 120 && many.page("b").width == b.width + 120)
        }

        /// A quick look lies over all the pages: a click on it is no click on the page under that place.
        @Test func aClickOnAQuickLookPicksNoPage() throws {
            let many = try Rig("a b"), place = many.place
            defer { many.end() }
            place.tabs.front = "a"
            place.look(at: "about:blank#look")
            let look = try #require(place.glance)
            many.does(.leftMouseDown, in: "b")
            #expect(place.glance === look && place.tabs.front == "a")
            place.closeGlance()
            many.does(.leftMouseDown, in: "b")
            #expect(place.tabs.front == "b")
        }

        /// A note beside the page has room of its own, which the chats give.
        @Test func aNoteHasRoomOfItsOwn() throws {
            let many = try Rig("a", width: 2200), rig = many.rig, place = many.place
            defer { many.end() }
            let chats = rig.main.editors.view.frame.width
            place.show(beside: TabURI.file(Paths.notes.path + "/Whale.md"))
            rig.lay()
            #expect(rig.main.editors.view.frame.width < chats)
            #expect(many.page("a").width == Wall.desktop)
            let wall = rig.wall, edge = place.beside.grip.spot()
            rig.hand.drag(edge, NSPoint(x: edge.x + 60, y: edge.y))
            rig.lay()
            #expect(rig.wall == wall)   // its edge is between it and the page
        }

        /// A video goes on over the window while its page is folded, and is in the page again once that opens.
        @Test(.timeLimit(minutes: 1)) func aFoldedPagesVideoGoesOn() async throws {
            let many = try Rig("a b c"), tab = try #require(many.place.live["a"])
            defer { many.end() }
            tab.web.loadHTMLString(playerPage(), baseURL: URL(string: "https://a.example"))
            #expect(try await waitFor(40) { tab.page.title == "Tides" && !tab.web.isLoading })
            many.place.tabs.front = "b"
            func mode() async throws -> String? {
                _ = await tab.floating?.value
                return try await tab.web.evaluateJavaScript("mode") as? String
            }
            #expect(try await mode() == "inline")
            try await many.open("c")
            #expect(many.words == "(a) b c")
            #expect(try await mode() == "picture-in-picture")
            many.place.away(true)
            many.place.away(false)
            #expect(try await mode() == "picture-in-picture")   // it's folded still
            many.place.tabs.front = "a"
            #expect(many.words == "a (b) c")
            #expect(try await mode() == "inline")
        }

        /// The list underlines the pages in sight, the one with the keys with a solid line, and has no plate under
        /// them. A folded page has no line.
        @Test(arguments: [(2056, 2), (1300, 1)] as [(CGFloat, Int)])
        func theListUnderlinesThePagesInSight(width: CGFloat, open: Int) async throws {
            let many = try Rig("a b", width: width), side = many.place.side, bench = many.rig.bench
            defer { many.end() }
            bench.showPanel(BrowserPlace.panel)
            func lines() -> [String: NameLine.Look] {
                many.rig.lay()
                return side.tabs.mapValues(\.line.look).filter { $1 != .none }
            }
            func look(_ front: NameLine.Look) -> [String: NameLine.Look] {
                let ids = many.words.split(separator: " ").map(String.init).filter { $0.count == 1 }
                return Dictionary(uniqueKeysWithValues: ids.map { ($0, $0 == many.place.tabs.front ? front : .dotted) })
            }
            #expect(try await waitFor { lines().count == open && lines() == look(.dotted) })
            many.place.tabs.front = "b"
            bench.showWeb()
            #expect(try await waitFor { lines()["b"] == .solid && lines().count == open && lines() == look(.solid) })
            #expect(["a", "b"].allSatisfy { side.tabs[$0]?.restFill == nil })
            bench.showChats()
            #expect(try await waitFor { lines()["b"] == .dotted && lines() == look(.dotted) })
        }

        /// Three in a row of the list have room for their icons alone. With no name to underline, a plate marks the one
        /// in front.
        @Test func aTabWithoutItsNameHasAPlateInFront() async throws {
            let many = try Rig("a b c"), side = many.place.side
            defer { many.end() }
            many.rig.bench.showPanel(BrowserPlace.panel)
            for front in ["a", "c"] {
                many.place.tabs.front = front
                #expect(
                    try await waitFor {
                        many.rig.lay()
                        return side.tabs.filter { $1.restFill == .fillSelected }.map(\.key) == [front]
                    })
                #expect(side.tabs.values.allSatisfy { $0.line.look == .none })
            }
        }

        /// A strip says what its row in the list says, and does the same.
        @Test func aStripIsItsRowUpright() async throws {
            let many = try Rig("a b c"), place = many.place
            defer { many.end() }
            #expect(try await waitFor { many.strip("c") != nil })
            many.rig.lay()
            let strip = try #require(many.strip("c")), name = try #require(strip.allSubviews(of: LitLabel.self).first)
            let icon = try #require(strip.allSubviews(of: NSImageView.self).first)
            #expect(name.stringValue == "Page c" && strip.toolTip?.hasPrefix("Page c") == true)
            #expect(
                strip.accessibilityRole() == .button
                    && strip.menu(for: many.rig.hand.event(.rightMouseDown, .zero)) != nil)
            // The icon stands upright at the top, and the name runs down from it.
            let box = name.convert(name.bounds, to: nil), top = icon.convert(icon.bounds, to: nil)
            let card = strip.convert(strip.bounds, to: nil)
            #expect(box.height > box.width && card.contains(box) && box.maxY <= top.minY && top.maxY <= card.maxY)
            #expect(icon.frameCenterRotation == 0 && abs(top.midX - card.midX) <= 1 && abs(box.midX - card.midX) <= 1)

            let speaker = try #require(
                strip.allSubviews(of: IconButton.self).first { $0 !== strip.close && $0 !== strip.back })
            #expect(speaker.isHidden)
            place.live["c"]?.heard.playing = true
            #expect(try await waitFor { !speaker.isHidden })
            many.rig.lay()
            #expect(card.contains(speaker.convert(speaker.bounds, to: nil)))
            click(speaker)
            #expect(place.live["c"]?.sound == .muted)

            // Under the pointer its name is in full ink. A middle click closes it, as it does in the list.
            #expect(name.ink == .secondaryLabelColor)
            many.rig.hand.point(strip.spot())
            #expect(name.ink == .labelColor && many.rig.main.peeking == nil)
            strip.end(many.rig.hand.event(.otherMouseUp, strip.spot()))
            #expect(try await waitFor { place.tabs["c"] == nil && many.words == "a b" })
        }

        /// An agent at work in a folded page shows on its strip: its logo on the icon's corner, the light over the
        /// name, and orange while it asks.
        @Test func anAgentShowsOnTheStripOfItsPage() async throws {
            let many = try Rig("a b c"), place = many.place, agents = AgentPages.of(place.app)
            defer { many.end() }
            #expect(try await waitFor { many.strip("c") != nil })
            let strip = try #require(many.strip("c")), page = try #require(place.live["c"])
            let name = try #require(strip.allSubviews(of: LitLabel.self).first)
            let icon = try #require(strip.allSubviews(of: NSImageView.self).first { $0 !== strip.agent })
            #expect(strip.agent.isHidden && !name.working)
            agents.drives("p1", .init(session: "s1", subagent: nil, workspace: "", tab: "c"), handle: page)
            agents.acted("p1", "Clicks")
            #expect(try await waitFor { !strip.agent.isHidden && name.working })
            many.rig.lay()
            #expect(strip.agent.frame.intersects(icon.frame) && strip.agent.frame.maxX > icon.frame.maxX)
            #expect(strip.toolTip?.contains("\nPage c") == true)   // after who has it
            agents.change("p1") { $0.holder = .asked("Sign in") }
            #expect(try await waitFor { name.ink == .textOrange && !name.working })
            #expect(strip.restFill == nil)
            agents.closed("p1")
            #expect(try await waitFor { strip.agent.isHidden && name.ink == .secondaryLabelColor })
        }
    }
}
