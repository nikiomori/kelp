import AppKit
import Core
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

// The list on the browser's side: what stands where, two tabs side by side as one, and what a drag does.

/// Tabs named by their address: the tile "t", then "p", the folder "g" with "d e", and "q" over the line, and "x y z"
/// under it, with "x" in front.
private func list() -> PlaceTabs {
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
    let made = tabs.split(id, with: other, right: right)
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
        "groups":[],"front":"x","closed":[],"splits":[{"left":"z","right":"x","share":0.5}]}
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
@MainActor @Test(arguments: ["x", "p", "d", "t", "g"]) func aDragDoesNotShakeTheList(id: String) {
    var y: CGFloat = -10
    while y < 420 {
        var tabs = list()
        for _ in 0..<6 {
            let was = tabs
            tabs.move(id, to: PlaceLayout(tabs, width: 240, lifted: id).spot(at: NSPoint(x: 60, y: y)))
            if tabs == was { break }
        }
        let still = tabs
        tabs.move(id, to: PlaceLayout(tabs, width: 240, lifted: id).spot(at: NSPoint(x: 60, y: y)))
        #expect(tabs == still, "\(id) at \(y): \(words(still)) then \(words(tabs))")
        y += 3
    }
}

@MainActor @Test func nothingOnTheListStandsOnAnother() {
    var tabs = list()
    tabs.split("x", with: "z")
    for lifted in [nil, "y", "g"] {
        let layout = PlaceLayout(tabs, width: 240, lifted: lifted)
        let rows = layout.frames.filter { if case .pair = $0.key { false } else { true } }.map(\.value)
        for (at, row) in rows.enumerated() {
            #expect(rows[(at + 1)...].allSatisfy { !$0.intersects(row) } && row.maxX <= 8 + 240)
        }
        let pair = layout.frames[.pair("x")] ?? .zero
        #expect(["x", "z"].allSatisfy { pair.contains(layout.frames[.tab($0)] ?? .infinite) })
    }
}

@MainActor private func browser(_ tabs: PlaceTabs) async throws -> (MainWindowController, BrowserPlace) {
    _ = testHome
    let app = AppModel(builtins: Builtins.all)
    app.extensions.reload()
    let main = MainWindowController(app: app)
    app.workbench.switchPlace()
    let place = try #require(app.workbench.place as? BrowserPlace)
    place.restore()
    var tabs = tabs
    for index in tabs.pages.indices { tabs.pages[index].address = "about:blank#" + tabs.pages[index].id }
    place.tabs = tabs
    #expect(try await waitFor(40) { place.side.row("z") != nil && place.live["x"] != nil })
    place.view.layoutSubtreeIfNeeded()
    return (main, place)
}

/// Dragged to a half of the page, a tab is shown there beside the one in front, and the two are one row in the list.
@MainActor @Test(arguments: [("z", 0.9, ["x", "z"]), ("z", 0.1, ["z", "x"]), ("x", 0.9, ["y", "x"])])
func aTabDroppedOnThePageIsBesideTheOneThere(id: String, across: Double, want: [String]) async throws {
    var tabs = list()
    (tabs.front, tabs.front) = ("y", "x")   // y was seen before x
    let (main, place) = try await browser(tabs)
    defer { main.window?.orderOut(nil) }
    let row = try #require(place.side.row(id)), pages = place.pages
    func event(_ type: NSEvent.EventType, _ at: NSPoint) throws -> NSEvent {
        try #require(
            NSEvent.mouseEvent(
                with: type, location: at, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
    }
    let start = row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
    let end = pages.convert(NSPoint(x: pages.bounds.width * across, y: pages.bounds.midY), to: nil)
    row.mouseDown(with: try event(.leftMouseDown, start))
    row.mouseDragged(with: try event(.leftMouseDragged, end))
    #expect(place.side.lift?.card.superview === place.side)
    row.mouseUp(with: try event(.leftMouseUp, end))
    #expect(place.side.lift == nil && place.tabs.unit(id) == want && place.tabs.front == id)
    let places = place.side.places
    #expect(want.map { places.frames[.tab($0)]?.minY }.allSatisfy { $0 == places.frames[.tab(id)]?.minY })
    #expect(try await waitFor { place.pages.pages.count == 2 })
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
