import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// The list on the browser's side: what stands where, two tabs side by side as one, and what a drag does.

/// Tabs named by their address: the tile "t", then "p", the folder "g" with "d e", and "q" over the line, and "x y z"
/// under it, with "x" in front.
/// `but`: with "no tiles", or "nothing kept".
private func list(_ but: String = "") -> PlaceTabs {
    func page(_ id: String, tile: Bool = false, in group: String? = nil, pinned: Bool = false) -> PlaceTabs.Page {
        let address = "https://\(id).example"
        return .init(
            id: id, address: address, title: id, tile: tile, group: group,
            pinnedAt: tile || pinned || group != nil ? address : nil, seen: Date(timeIntervalSinceReferenceDate: 0))
    }
    var tabs = PlaceTabs()
    tabs.pages = [
        page("t", tile: true), page("p", pinned: true), page("d", in: "g"), page("e", in: "g"), page("q", pinned: true),
        page("x"), page("y"), page("z")
    ]
    tabs.groups = [.init(id: "g", name: "Work")]
    tabs.order = ["p", "g", "q"]
    if !but.isEmpty { tabs.pages.removeAll(where: \.tile) }
    if but == "nothing kept" {
        tabs.pages.removeAll { !$0.loose }
        (tabs.groups, tabs.order) = ([], [])
    }
    tabs.tidy()
    tabs.front = "x"
    return tabs
}

/// The list from the top: "t*" a tile, "[g d e]" a folder, "|" the line, "x+y" two side by side.
private func words(_ tabs: PlaceTabs) -> String {
    func name(_ page: PlaceTabs.Page) -> String { tabs.unit(page.id).joined(separator: "+") }
    let shelf = tabs.shelf.map { id in
        guard tabs.group(id) != nil else { return tabs.unit(id).joined(separator: "+") }
        return "[" + ([id] + tabs.leads { $0.group == id }.map(name)).joined(separator: " ") + "]"
    }
    return
        (tabs.leads(where: \.tile).map { name($0) + "*" } + shelf + ["|"] + tabs.leads(where: \.loose).map(name))
        .joined(separator: " ")
}

@Test func theListHoldsPinnedTabsBetweenFolders() {
    #expect(words(list()) == "t* p [g d e] q | x y z")
}

@Test(
    arguments: [
        ("x", .shelf(0), "t* x p [g d e] q | y z"),   // a loose tab over the line is pinned where it's put
        ("x", .shelf(2), "t* p [g d e] x q | y z"),   // between a folder and a tab too
        ("x", .folder("g", 1), "t* p [g d x e] q | y z"),
        ("x", .tile(0), "x* t* p [g d e] q | y z"),
        ("t", .shelf(1), "p t [g d e] q | x y z"),   // a tile is a row again
        ("p", .loose(1), "t* [g d e] q | x p y z"),
        ("d", .shelf(9), "t* p [g e] q d | x y z"),
        ("g", .shelf(0), "t* [g d e] p q | x y z"),   // a folder moves with what is in it
        ("g", .shelf(9), "t* p q [g d e] | x y z"),
        ("g", .loose(0), "t* p [g d e] q | x y z"),   // and stays over the line
        ("z", .loose(0), "t* p [g d e] q | z x y")
    ] as [(String, PlaceTabs.Spot, String)])
func aTabOrAFolderGoesWhereItIsPut(id: String, to spot: PlaceTabs.Spot, want: String) {
    var tabs = list()
    tabs.move(id, to: spot)
    #expect(words(tabs) == want)
    #expect(tabs.pages.allSatisfy { $0.loose == ($0.pinnedAt == nil) })   // kept is kept, loose is loose
}

/// Two side by side stand next to each other wherever either goes, and are pinned and put away together.
@Test(
    arguments: [
        ("z", .loose(0), "t* p [g d e] q | x+z y"), ("x", .loose(9), "t* p [g d e] q | y x+z"),
        ("x", .shelf(1), "t* p x+z [g d e] q | y"), ("z", .folder("g", 9), "t* p [g d e x+z] q | y"),
        ("z", .tile(9), "t* x+z* p [g d e] q | y"), ("y", .loose(0), "t* p [g d e] q | y x+z")
    ] as [(String, PlaceTabs.Spot, String)])
func twoSideBySideMoveAsOne(id: String, to spot: PlaceTabs.Spot, want: String) {
    var tabs = list()
    tabs.split("x", with: "z")
    #expect(words(tabs) == "t* p [g d e] q | x+z y")
    tabs.move(id, to: spot)
    #expect(words(tabs) == want)
}

@Test(arguments: [
    ("x", "z", true, "t* p [g d e] q | x+z y"), ("x", "z", false, "t* p [g d e] q | z+x y"),
    ("z", "x", true, "t* p [g d e] q | y z+x"),   // where the first one stands
    ("p", "q", false, "t* q+p [g d e] | x y z"),   // two that are kept: pinned as one
    ("d", "q", true, "t* p [g d+q e] | x y z"),
    ("x", "p", true, "t* p [g d e] q | x+… y z"),   // a kept one stays where it is, its page goes on beside the other
    ("t", "z", true, "t* p [g d e] q | x y …+z")
])
func aSplitIsOneThingInTheList(id: String, other: String, right: Bool, want: String) {
    var tabs = list()
    let made = tabs.split(id, with: other, at: right ? .right : .left)
    var got = words(tabs)
    for new in made.values { got = got.replacingOccurrences(of: new, with: "…") }
    #expect(got == want)
}

@Test func aKeptTabInASplitIsBackWhereItWasPinned() throws {
    var tabs = list()
    tabs.pages[0].address = "https://t.example/deep"
    tabs.front = "t"
    let new = try #require(tabs.split("t", with: "x")["t"])
    #expect(tabs.front == new && tabs[new]?.address == "https://t.example/deep")   // what was read goes on
    #expect(tabs["t"]?.address == "https://t.example" && tabs["t"]?.tile == true)
}

@Test func aSplitThatEndsLeavesEachWhereItStood() {
    var tabs = list()
    tabs.split("p", with: "q")
    tabs.unsplit("q")
    #expect(words(tabs) == "t* p q [g d e] | x y z")
    tabs.split("p", with: "q")
    tabs.close("p")
    #expect(words(tabs) == "t* q [g d e] | x y z")
    tabs.ungroup("g")
    #expect(words(tabs) == "t* q d e | x y z")   // a folder's tabs stay pinned in its place
    tabs.split("d", with: "e")
    tabs.front = "d"
    tabs.pages[2].address = "https://d.example/deep"
    tabs.rest("e")   // closed, a pinned pair is only put away
    #expect(words(tabs) == "t* q d+e | x y z" && tabs["d"]?.address == "https://d.example")
    #expect(tabs.front == "x")
}

/// Kept as it was before tabs could be pinned in rows, a list is read as it stood, and two side by side are together.
@Test func anEarlierListIsReadAsItStood() throws {
    let kept = """
        {"pages":[{"id":"a","address":"https://a.example","title":"","pinned":true,"pinnedAt":"https://a.example"},\
        {"id":"x","address":"https://x.example","title":"","pinned":false},\
        {"id":"y","address":"https://y.example","title":"","pinned":false},\
        {"id":"z","address":"https://z.example","title":"","pinned":false}],\
        "groups":[],"front":"x","closed":[],"splits":[{"columns":[{"cells":[{"tab":"z"}]},{"cells":[{"tab":"x"}]}]}]}
        """
    var tabs = try JSONDecoder().decode(PlaceTabs.self, from: Data(kept.utf8))
    tabs.tidy()
    #expect(words(tabs) == "a* | y z+x")
}

/// The switcher's order: the one in front, then from the one seen last, two side by side once.
@Test func recentTabsComeFromTheOneSeenLast() {
    var tabs = list()
    for id in ["p", "z", "y", "x"] { tabs.front = id }
    #expect(tabs.recent.prefix(4).map(\.id) == ["x", "y", "z", "p"])
    tabs.split("x", with: "y")
    #expect(tabs.recent.prefix(3).map(\.id) == ["x", "z", "p"])
}

@MainActor @Test func theSwitcherNamesTabsAsTheListDoes() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    func page(_ id: String, _ address: String, _ title: String, seen: Double) -> PlaceTabs.Page {
        .init(id: id, address: address, title: title, seen: Date(timeIntervalSinceReferenceDate: seen))
    }
    var tabs = PlaceTabs()
    tabs.pages = [
        page("g", "about:blank#g", "GitHub", seen: 9), page("a", "https://a.example/", "", seen: 8),
        page("b", "https://b.example/", "Bees", seen: 7)
    ]
    tabs.pages += (0..<20).map { page("\($0)", "https://x.example/", "X", seen: 0) }
    tabs.splits = [.init(left: "a", right: "b")]
    tabs.front = "g"
    place.tabs = tabs
    #expect(place.recent.count == 10 && place.recent.prefix(2).map(\.name) == ["GitHub", "a.example + Bees"])
    #expect(place.recent.prefix(3).map(\.site) == ["", "", "x.example"])   // two have no one site
}

// MARK: dragging

/// Where a drag would put a tab or a folder with its middle on a part of the list, by how far down that part it is.
@MainActor
@Test(
    arguments: [
        ("x", .tab("p"), 0.2, .shelf(0)), ("x", .tab("p"), 0.8, .shelf(1)),
        ("x", .folder("g"), 0.1, .shelf(1)), ("x", .folder("g"), 0.5, .folder("g", 0)),   // over its edge, or into it
        ("x", .tab("d"), 0.8, .folder("g", 1)), ("x", .tab("e"), 0.8, .folder("g", 2)),
        ("x", .tab("q"), 0.1, .shelf(2)), ("x", .tab("q"), 0.9, .shelf(3)),   // out of the folder, between it and a tab
        ("x", .newTab, 0.5, .loose(0)), ("x", .tab("z"), 0.9, .loose(2)),
        ("x", .tab("t"), 0.5, .tile(0)),
        ("g", .tab("p"), 0.2, .shelf(0)), ("g", .tab("z"), 0.5, .shelf(2)),   // a folder never goes under the line
        ("d", .folder("g"), 0.1, .shelf(1))
    ] as [(String, PlaceLayout.Part, Double, PlaceTabs.Spot)])
func aDragFindsItsPlace(id: String, over part: PlaceLayout.Part, down: Double, want: PlaceTabs.Spot) throws {
    let layout = PlaceLayout(list(), width: 240, lifted: id)
    let place = try #require(layout.frames[part])
    #expect(layout.spot(at: NSPoint(x: place.minX + 1, y: place.minY + place.height * down)) == want)
}

/// Once put where the drag is, the tab stays there while the pointer does: the list doesn't shake.
@MainActor
@Test(arguments: [("x", ""), ("p", ""), ("d", ""), ("t", ""), ("g", ""), ("x", "no tiles"), ("x", "nothing kept")])
func aDragDoesNotShakeTheList(id: String, but: String) {
    func spot(_ tabs: PlaceTabs, _ y: CGFloat) -> PlaceTabs.Spot {
        PlaceLayout(tabs, width: 240, lifted: id, opensTop: !but.isEmpty).spot(at: NSPoint(x: 60, y: y))
    }
    var y: CGFloat = -10
    while y < 420 {
        var tabs = list(but)
        for _ in 0..<6 {
            let was = tabs
            tabs.move(id, to: spot(tabs, y))
            if tabs == was { break }
        }
        let still = tabs
        tabs.move(id, to: spot(tabs, y))
        #expect(tabs == still, "\(id) at \(y): \(words(still)) then \(words(tabs))")
        y += 3
    }
}

/// No row moves as a drag begins, so a tab dragged one row down goes one row down. Where a first tile can go opens once
/// the drag is at the top.
@MainActor @Test(arguments: ["no tiles", "nothing kept"]) func theListIsStillAsADragBegins(but: String) async throws {
    let (main, place) = try await browser(list(but))
    defer { main.window?.orderOut(nil) }
    let side = place.side, mouse = Mouse(row: try #require(side.row("y")))
    place.tabs.index("y").map { place.tabs.pages[$0].address = "http://127.0.0.1:9/y" }   // an empty one can't be kept
    func others() -> [PlaceLayout.Part: NSRect] {
        side.places.frames.filter { ![.landing, .tab("y")].contains($0.key) }
    }
    let before = others(), next = try place.onList(.tab("z")), first = try place.onList(.tab("x"))
    try mouse.press()
    try mouse.move(to: NSPoint(x: first.x, y: next.y + 20))
    #expect(side.lift?.spot == .loose(1) && others() == before)
    try mouse.move(to: NSPoint(x: next.x, y: next.y - 4))
    #expect(side.lift?.spot == .loose(2) && side.places.frames[.firstTile] == nil)

    try mouse.move(to: side.list.convert(NSPoint(x: 60, y: 2), to: nil))
    #expect(side.lift?.spot == .tile(0) && side.places.frames[.line] != nil)
    try mouse.move(to: next)
    #expect(side.places.frames[.firstTile] != nil)   // it stays until the end, so nothing moves back and forth
    let end = try place.onList(.firstTile)
    try mouse.move(to: end)
    try mouse.letGo(at: end)
    #expect(place.tabs["y"]?.tile == true)
}

@MainActor @Test func nothingOnTheListStandsOnAnother() {
    var tabs = list()
    tabs.split("x", with: "z")
    for lifted in [nil, "y", "g"] {
        let layout = PlaceLayout(tabs, width: 240, lifted: lifted)
        // A pair's plate is under its halves, and the mark of a drag's place under what is dragged.
        let rows = layout.frames.filter {
            switch $0.key {
            case .pair, .landing: false
            default: true
            }
        }.map(\.value)
        #expect(layout.frames[.landing] == lifted.flatMap(layout.place))
        for (at, row) in rows.enumerated() {
            #expect(rows[(at + 1)...].allSatisfy { !$0.intersects(row) } && row.maxX <= 8 + 240)
        }
        let pair = layout.frames[.pair("x")] ?? .zero
        #expect(["x", "z"].allSatisfy { pair.contains(layout.frames[.tab($0)] ?? .infinite) })
    }
}

@MainActor private func browser(
    _ tabs: PlaceTabs, width: CGFloat = 1440
) async throws -> (MainWindowController, BrowserPlace) {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    let main = MainWindowController(app: app)
    main.window?.setContentSize(NSSize(width: 1000, height: 700))   // the list is in sight, whatever ran before
    let place = try app.workbench.openBrowser(width: width)
    place.restore()
    var tabs = tabs
    for index in tabs.pages.indices {
        // Its own name, or it is an empty tab once its page is there.
        (tabs.pages[index].address, tabs.pages[index].name) = (
            "about:blank#" + tabs.pages[index].id, tabs.pages[index].id
        )
    }
    place.tabs = tabs
    #expect(try await waitFor(40) { place.side.row("z") != nil && !place.live.isEmpty })
    #expect(try await waitFor(40) { place.tabs.front.map { place.live[$0] != nil } == true })
    place.view.layoutSubtreeIfNeeded()
    return (main, place)
}

/// The list hears of all that happens in the pages. The rows that say what they said aren't shown again: they were most
/// of what one page's new title cost.
@MainActor @Test func aTabsNewsLeavesTheOtherRowsAlone() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    let named = try #require(place.side.row("y")), other = try #require(place.side.row("z"))
    other.toolTip = "as it was"
    place.tabs.index("y").map { place.tabs.pages[$0].title = "Tides" }
    #expect(try await waitFor { named.toolTip?.contains("Tides") == true })   // under the name of its own
    #expect(other.toolTip == "as it was")
    place.tabs.index("z").map { place.tabs.pages[$0].title = "Ferries" }
    #expect(try await waitFor { other.toolTip?.contains("Ferries") == true })
}

/// The mouse on a row: pressed in its middle, moved to points of the window, and let go at the last one.
@MainActor private struct Mouse {
    let row: PlaceRow
    func press() throws { row.mouseDown(with: try event(.leftMouseDown, middle)) }
    func move(to point: NSPoint) throws { row.mouseDragged(with: try event(.leftMouseDragged, point)) }
    func letGo(at point: NSPoint) throws { row.mouseUp(with: try event(.leftMouseUp, point)) }
    private var middle: NSPoint { row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil) }
    private func event(_ type: NSEvent.EventType, _ at: NSPoint) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: at, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
    }
}
extension BrowserPlace {
    /// A point of the page, across it from 0 to 1, and one over a part of the list, both in the window.
    fileprivate func onPage(_ across: Double) -> NSPoint {
        pages.convert(NSPoint(x: pages.bounds.width * across, y: pages.bounds.midY), to: nil)
    }
    fileprivate func onList(_ part: PlaceLayout.Part) throws -> NSPoint {
        let place = try #require(side.places.frames[part])
        return side.list.convert(NSPoint(x: place.midX, y: place.midY), to: nil)
    }
}

/// Dragged to a half of the page, a tab is shown there beside the one in front, and the two are one row in the list.
/// What it crosses in the list on the way doesn't pin it, nor put it in a folder.
@MainActor
@Test(
    arguments: [
        ("z", nil, 0.9, ["x", "z"]), ("z", nil, 0.1, ["z", "x"]), ("x", nil, 0.9, ["y", "x"]),
        ("z", .tab("p"), 0.9, ["x", "z"]), ("z", .tab("d"), 0.9, ["x", "z"]), ("z", .tab("t"), 0.9, ["x", "z"])
    ] as [(String, PlaceLayout.Part?, Double, [String])])
func aTabDroppedOnThePageIsBesideTheOneThere(
    id: String, over part: PlaceLayout.Part?, across: Double, want: [String]
) async throws {
    var tabs = list()
    (tabs.front, tabs.front) = ("y", "x")   // y was seen before x
    let (main, place) = try await browser(tabs)
    defer { main.window?.orderOut(nil) }
    let mouse = Mouse(row: try #require(place.side.row(id))), end = place.onPage(across)
    try mouse.press()
    if let part { try mouse.move(to: try place.onList(part)) }
    #expect(place.tabs.pages.count == 8 && place.tabs[id]?.loose == true)   // the tabs change on the drop alone
    try mouse.move(to: end)
    #expect(place.side.lift?.card.superview === main.window?.contentView)   // over the page too
    try mouse.letGo(at: end)
    #expect(place.side.lift == nil && place.tabs.unit(id) == want && place.tabs.front == id)
    #expect(place.tabs.pages.count == 8 && place.tabs[id]?.loose == true)
    #expect(mouse.row.pressed == false)
    let places = place.side.places
    #expect(want.map { places.frames[.tab($0)]?.minY }.allSatisfy { $0 == places.frames[.tab(id)]?.minY })
    #expect(try await waitFor { place.pages.pages.count == 2 })
}

/// A kept tab that crosses the line on its way to the page is still kept: its page goes on beside the other.
@MainActor @Test func aPinnedTabKeepsItsPlaceOnItsWayToThePage() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    let mouse = Mouse(row: try #require(place.side.row("p"))), home = place.tabs["p"]?.pinnedAt
    try mouse.press()
    try mouse.move(to: try place.onList(.tab("y")))
    try mouse.letGo(at: place.onPage(0.9))
    #expect(place.tabs.shelf == ["p", "g", "q"] && place.tabs["p"]?.pinnedAt == home)
    #expect(place.tabs.unit("x").count == 2 && !place.tabs.unit("x").contains("p"))
}

/// The one tab a folded folder shows can be dragged out of it, and a tab that goes in mid-drag ends the drag.
@MainActor @Test func aDragOutlivesItsRowAndEndsWithItsTab() async throws {
    var tabs = list()
    tabs.groups[0].folded = true
    tabs.front = "d"
    let (main, place) = try await browser(tabs)
    defer { main.window?.orderOut(nil) }
    let row = try #require(place.side.row("d")), mouse = Mouse(row: row), end = place.onPage(0.9)
    try mouse.press()
    try mouse.move(to: end)
    #expect(place.tabs.front == "x")   // what it would stand beside is in front, and the folder is folded
    place.side.update()
    #expect(place.side.row("d") === row && row.superview != nil && place.side.places.place(of: "d") != nil)
    place.tabs.close("d")
    place.side.update()
    #expect(place.side.lift == nil && main.window?.contentView?.subviews.allSatisfy { !($0 is FloatingCard) } == true)
    try mouse.letGo(at: end)
    #expect(place.tabs.split("x") == nil && place.tabs["d"] == nil)
}

/// The window sends a whole drag to what was under the pointer as it began. That is the tab, and not its name or its
/// icon: a tile has no name and a page that loads no icon, and the end of a drag on what is hidden is lost.
@MainActor @Test(arguments: [0.4, 0.07]) func aTabDraggedByItsNameOrIconIsPinnedAsAnIcon(across: Double) async throws {
    var tabs = list()
    tabs.pages.removeAll { $0.tile }
    let (server, address) = try await serving { _ in http("<p>Whales</p>") }
    let (main, place) = try await browser(tabs)
    let window = try #require(main.window), row = try #require(place.side.row("y"))
    defer {
        window.orderOut(nil)
        server.cancel()
    }
    place.tabs.index("y").map { place.tabs.pages[$0].address = address }   // an empty tab can't be pinned
    let from = row.convert(NSPoint(x: row.bounds.width * across, y: row.bounds.midY), to: nil)
    #expect(window.contentView?.superview?.hitTest(from) === row)
    let mouse = Mouse(row: row)   // the window itself drops the press while it isn't the key one
    try mouse.press()
    try mouse.move(to: place.side.list.convert(.zero, to: nil))
    let end = try place.onList(.tab("y"))   // it's where the first tile goes
    try mouse.move(to: end)
    #expect(place.side.lift?.spot == .tile(0))
    let name = place.side.lift?.parts.first?.subviews.lazy.compactMap { $0 as? LitLabel }.first
    #expect(name?.isHidden == true)   // it looks like the tile it will be
    try mouse.letGo(at: end)
    #expect(place.side.lift == nil && place.tabs["y"]?.tile == true)
}

/// In the middle of one of two pages a dropped tab takes its place, and at an edge it stands beside it. A page opened
/// beside another one never takes a place.
@MainActor
@Test(arguments: [
    (0.75, ["x", "z"]), (0.25, ["z", "y"]), (0.98, ["x", "y", "z"]), (0.02, ["z", "x", "y"]), (0.55, ["x", "z", "y"])
])
func aTabDroppedOnTwoPages(across: Double, want: [String]) async throws {
    var tabs = list()
    tabs.split("x", with: "y")
    let (main, place) = try await browser(tabs, width: 1800)   // both stand open beside the list
    defer { main.window?.orderOut(nil) }
    let mouse = Mouse(row: try #require(place.side.row("z"))), end = place.onPage(across)
    try mouse.press()
    try mouse.move(to: end)
    try mouse.letGo(at: end)
    #expect(place.tabs.unit("z") == want)
    let right = want[want.count - 1]
    let new = place.tabs.open("about:blank#new", from: right, inFront: false)
    place.split(right, with: new)
    #expect(place.tabs.unit(right) == want + [new])   // the link's own page stays, and those with it
}

/// An empty tab beside another one can't be kept, so the two go nowhere they would come apart.
@Test func anEmptyHalfIsNotPulledFromTheOther() {
    var tabs = list()
    tabs.pages[tabs.pages.count - 1].address = PlaceTabs.blank
    tabs.split("x", with: "z")
    for spot in [PlaceTabs.Spot.tile(0), .shelf(0), .folder("g", 0)] {
        #expect(!tabs.takes("x", at: spot))
        tabs.move("x", to: spot)
        #expect(words(tabs) == "t* p [g d e] q | x+z y")
    }
    tabs.unsplit("x")
    #expect(tabs.takes("z", at: .folder("g", 0)))   // alone, it can wait there for its page
}

/// A live folder takes only its own: a tab beside a link opened from it stands with the loose ones.
@Test func aSplitDoesNotBringOthersIntoALiveFolder() {
    var tabs = list()
    let live = tabs.makeLive("Pull Requests", from: .init())
    let address = "https://github.com/a/b/pull/1"
    tabs.pages.append(.init(id: "pull", address: address, group: live, pinnedAt: address, project: "r"))
    tabs.tidy()
    let link = tabs.open("https://a.example", from: "pull")
    #expect(tabs[link]?.loose == true)   // the folder's own tabs are all that is in it
    tabs.split(link, with: "z")
    #expect(tabs[link]?.loose == true && tabs["z"]?.loose == true && tabs.unit("z") == [link, "z"])
}

/// ⌃Tab goes back to what was looked at, not to a link opened behind, nor to a page just put away.
@Test func recentTabsAreOnesThatWereLookedAt() {
    var tabs = list()
    for id in ["p", "z", "x"] { tabs.front = id }
    let behind = tabs.open("https://b.example", from: "x", inFront: false)
    #expect(tabs.recent.prefix(2).map(\.id) == ["x", "z"] && !tabs.recent.contains { $0.id == behind })
    tabs.front = "p"
    tabs.rest("p")
    #expect(tabs.front == "x" && tabs.recent.prefix(2).map(\.id) == ["x", "z"])
    tabs.closeUnused(since: .distantFuture, kept: [])
    #expect(tabs[behind] == nil)   // left unused, it still closes
}

/// However many tabs were left unused, Reopen Closed Tab brings back each of them.
@Test func everyUnusedTabCanComeBack() {
    var tabs = list()
    let unused = (0..<PlaceTabs.mostClosed + 10).map { tabs.open("https://\($0).example", inFront: false) }
    tabs.closeUnused(since: .distantFuture, kept: [])
    #expect(Set(unused).isSubset(of: tabs.closed.map(\.id)))
}

/// The chat that has a pinned tab's page keeps it when the page goes on beside another.
@MainActor @Test func aChatKeepsThePageThatGoesOnBesideAnother() async throws {
    var tabs = list()
    tabs.front = "p"
    let (main, place) = try await browser(tabs)
    defer { main.window?.orderOut(nil) }
    let page = try #require(place.live["p"]), pages = AgentPages.of(place.app)
    let scope = AgentPages.Scope(workspace: "a", owner: "s1", subagent: nil)
    pages.drives("page", .init(session: "s1", subagent: nil, workspace: "a", tab: "p"), handle: page)
    pages.browsed[scope] = .init(tab: "p", sharedSite: nil, given: true)
    place.split("p", with: "z")
    let new = try #require(place.id(of: page))
    #expect(new != "p" && place.live["p"] == nil && place.tabs.unit("z") == [new, "z"])
    #expect(pages.pages["page"]?.tab == new && pages.browsed[scope]?.tab == new && pages.browsed[scope]?.given == true)
}

/// VoiceOver's press brings a tab in front, as a click does.
@MainActor @Test func aTabAnswersVoiceOversPress() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    #expect(place.side.row("y")?.accessibilityPerformPress() == true && place.tabs.front == "y")
}

/// ⌃Tab goes to the window's menu though the page has the keyboard, which would take it for the next view.
@MainActor @Test(arguments: [NSEvent.ModifierFlags.control, [.control, .shift]])
func controlTabIsTheMenusOnAFocusedPage(mods: NSEvent.ModifierFlags) async throws {
    let (main, place) = try await browser(list())
    let before = NSApp.mainMenu
    defer {
        NSApp.mainMenu = before
        main.window?.orderOut(nil)
    }
    final class Menu: NSMenu {
        var asked: [NSEvent.ModifierFlags] = []
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            asked.append(event.modifierFlags)
            return true
        }
    }
    let menu = Menu(), page = try #require(place.live["x"])
    NSApp.mainMenu = menu
    let key = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil,
            characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
    #expect(page.view.performKeyEquivalent(with: key) && menu.asked == [mods])
}

// MARK: menus and folders

/// A folder is quiet until the user gives it a colour, and one kept with a colour nobody chose is too.
@MainActor @Test func aFolderHasNoColourOfItsOwn() throws {
    let kept = #"{"id":"g","name":"Work","folded":true}"#
    var folder = try JSONDecoder().decode(PlaceTabs.Group.self, from: Data(kept.utf8))
    #expect(PlaceSidebar.tint(folder) == .secondaryLabelColor && folder.folded)
    folder.tint = 3
    #expect(PlaceSidebar.tint(folder) == .systemOrange)
}

/// The menu on a page's bar is short, and everything in it can be chosen. On an empty tab nothing can.
@MainActor @Test func thePagesMenuIsShort() async throws {
    let (server, address) = try await serving { _ in http("<p>Whales</p>") }
    defer { server.cancel() }
    var tabs = list()
    let (main, place) = try await browser(tabs)
    defer { main.window?.orderOut(nil) }
    let empty = try #require(place.frontPage).moreMenu(from: place.view)
    #expect(!empty.items.isEmpty && empty.items.allSatisfy { !$0.isEnabled || $0.isSeparatorItem })
    tabs = place.tabs
    tabs.open(address)
    place.tabs = tabs
    #expect(try await waitFor(40) { place.frontPage?.page.url?.absoluteString.hasPrefix(address) == true })
    let page = try #require(place.frontPage), menu = page.moreMenu(from: place.view)
    let rows = menu.items.filter { !$0.isSeparatorItem }
    #expect(rows.count == 5 && rows.allSatisfy(\.isEnabled))
    #expect(page.inspector != nil)   // WebKit's own, which isn't public: the menu leaves it out when it's gone
}
