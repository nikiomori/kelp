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

// Several tabs of the browser's list picked at once: moved, pinned, put in a folder and closed together.

/// The tile "t", then "p", the folder "g" with "d e", and "q" over the line, and "v w x y z" under it, "x" in front.
private func list() -> PlaceTabs {
    func page(_ id: String, tile: Bool = false, in group: String? = nil, kept: Bool = false) -> PlaceTabs.Page {
        let address = "http://127.0.0.1:9/" + id
        return .init(
            id: id, address: address, title: id, tile: tile, group: group,
            pinnedAt: tile || kept || group != nil ? address : nil)
    }
    var tabs = PlaceTabs()
    tabs.pages = [
        page("t", tile: true), page("p", kept: true), page("d", in: "g"), page("e", in: "g"), page("q", kept: true),
        page("v"), page("w"), page("x"), page("y"), page("z")
    ]
    tabs.groups = [.init(id: "g", name: "Work")]
    tabs.order = ["p", "g", "q"]
    tabs.tidy()
    tabs.front = "x"
    return tabs
}
/// "t* p [g d e] q | v w": a tile, pinned tabs and a folder, the line, loose tabs.
private func words(_ tabs: PlaceTabs) -> String {
    func names(_ holds: (PlaceTabs.Page) -> Bool) -> [String] {
        tabs.leads(where: holds).map { tabs.unit($0.id).joined(separator: "+") }
    }
    let shelf = tabs.shelf.map { id in
        tabs.group(id) == nil
            ? tabs.unit(id).joined(separator: "+")
            : "[" + ([id] + names { $0.group == id }).joined(separator: " ") + "]"
    }
    return (names(\.tile).map { $0 + "*" } + shelf + ["|"] + names(\.loose)).joined(separator: " ")
}

// MARK: the tabs

@Test(
    arguments: [
        (["v", "z"], .folder("g", 1), "t* p [g d v z e] q | w x y"),
        (["w", "x", "y"], .shelf(0), "t* w x y p [g d e] q | v z"),
        (["d", "v"], .shelf(9), "t* p [g e] q d v | w x y z"),
        (["p", "q"], .shelf(1), "t* [g d e] p q | v w x y z"),   // they come together, where the pointer is
        (["t", "p", "e", "z"], .loose(1), "[g d] q | v t p e z w x y"),
        (["v", "w"], .tile(0), "v* w* t* p [g d e] q | x y z")
    ] as [([String], PlaceTabs.Spot, String)])
func severalTabsGoToOnePlace(ids: [String], to spot: PlaceTabs.Spot, want: String) {
    var tabs = list()
    tabs.move(ids, to: spot)
    #expect(words(tabs) == want)
}

/// Two side by side go as one among the others, and an empty tab, which can't be pinned, stays.
@Test func severalTabsMoveWithTheirPairsAndWithoutEmptyOnes() {
    var tabs = list()
    tabs.split("w", with: "x")
    tabs.pages[tabs.pages.count - 1].address = PlaceTabs.blank   // z
    tabs.move(["v", "w", "z"], to: .folder("g", 0))
    #expect(words(tabs) == "t* p [g v w+x d e] q | y z" || words(tabs) == "t* p [g v w+x z d e] q | y")
    tabs = list()
    tabs.pages[tabs.pages.count - 1].address = PlaceTabs.blank
    tabs.move(["v", "z"], to: .shelf(0))
    #expect(words(tabs) == "t* v p [g d e] q | w x y z")
}

/// The tab that was in front is there again, and those side by side are so again.
@Test func whatClosedTogetherIsAsItWas() {
    var tabs = list()
    tabs.split("y", with: "z")
    let before = words(tabs)
    tabs.close(["v", "x", "y", "z"])
    #expect(tabs.front == "w" && tabs["v"] == nil)
    tabs.reopen()
    #expect(words(tabs) == before && tabs.front == "x" && tabs["v"]?.seen == nil)
    tabs.close(["y", "z"])   // not in front: what the user looks at stays
    tabs.reopen(["y", "z"], inFront: false)
    #expect(words(tabs) == before && tabs.front == "x")
    tabs.close("z")
    tabs.split("y", with: "w")
    tabs.reopen()
    #expect(tabs.unit("y") == ["y", "w"] && tabs.unit("z") == ["z"])   // it isn't taken from another
}

@Test func aFolderIsMadeOfSeveral() {
    var tabs = list()
    let made = tabs.makeGroup("Trip", with: ["p", "v", "z"])
    #expect(words(tabs) == "t* [\(made) p v z] [g d e] q | w x y")
}

/// What closed together comes back together, each where it stood. What closed one by one comes back so.
@Test func severalComeBackTogether() {
    var tabs = list()
    let before = words(tabs)
    tabs.close(["p", "e", "v", "x", "y"])
    #expect(words(tabs) == "t* [g d] q | w z" && tabs.front == "z")
    tabs.reopen()
    #expect(words(tabs) == before && tabs.closedLast.isEmpty)
    tabs.close("v")
    tabs.close("w")
    tabs.reopen()
    #expect(tabs["w"] != nil && tabs["v"] == nil)
    tabs = PlaceTabs()
    let many = (0..<80).map { tabs.open("https://\($0).example") }
    let kept = tabs.open("https://last.example")
    tabs.close(many)
    #expect(tabs.pages.map(\.id) == [kept])
    tabs.reopen()
    #expect(tabs.pages.count == 81)   // none of them is lost for being many
}

// MARK: dragging

/// On the way the others have no place, and the list stands still while the pointer does.
@MainActor @Test(arguments: [("x", ["w", "x", "y"]), ("d", ["d", "e"]), ("t", ["t", "p", "z"])])
func aDragOfSeveralDoesNotShakeTheList(held: String, ids: [String]) {
    let others = Set(ids).subtracting([held])
    var y: CGFloat = -10
    while y < 420 {
        var tabs = list()
        func spot() -> PlaceTabs.Spot {
            PlaceLayout(tabs, width: 240, lifted: held, others: others).spot(at: NSPoint(x: 60, y: y))
        }
        for _ in 0..<6 {
            let was = tabs
            tabs.move(ids, to: spot())
            if tabs == was { break }
        }
        let still = tabs, layout = PlaceLayout(tabs, width: 240, lifted: held, others: others)
        tabs.move(ids, to: spot())
        #expect(tabs == still, "\(held) at \(y): \(words(still)) then \(words(tabs))")
        #expect(others.allSatisfy { layout.place(of: $0) == nil } && layout.place(of: held) != nil)
        y += 3
    }
}

/// Only what stays in the list counts for the place of what is dragged.
@MainActor
@Test(
    arguments: [
        (.tab("z"), 0.9, .loose(2)), (.tab("v"), 0.1, .loose(0)), (.tab("q"), 0.9, .shelf(2)),
        (.folder("g"), 0.5, .folder("g", 0)), (.tab("e"), 0.9, .folder("g", 1))
    ] as [(PlaceLayout.Part, Double, PlaceTabs.Spot)])
func aDragOfSeveralFindsItsPlace(over part: PlaceLayout.Part, down: Double, want: PlaceTabs.Spot) throws {
    let layout = PlaceLayout(list(), width: 240, lifted: "x", others: ["p", "d", "w", "y"])
    let place = try #require(layout.frames[part])
    #expect(layout.spot(at: NSPoint(x: place.minX + 1, y: place.minY + place.height * down)) == want)
}

// MARK: the list

@MainActor private func browser(_ tabs: PlaceTabs) async throws -> (MainWindowController, BrowserPlace) {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    let main = MainWindowController(app: app)
    main.window?.setContentSize(NSSize(width: 1000, height: 700))
    let place = try app.workbench.openBrowser()
    place.restore()
    place.tabs = tabs
    #expect(try await waitFor(40) { place.side.row("z") != nil && place.live["x"] != nil })
    place.view.layoutSubtreeIfNeeded()
    return (main, place)
}
@MainActor private func mouse(
    _ type: NSEvent.EventType, _ row: PlaceRow, to part: NSView? = nil, _ keys: NSEvent.ModifierFlags = []
) throws {
    let on = part ?? row, middle = on.convert(NSPoint(x: on.bounds.midX, y: on.bounds.midY), to: nil)
    let event = try #require(
        NSEvent.mouseEvent(
            with: type, location: middle, modifierFlags: keys, timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1))
    switch type {
    case .leftMouseDown: row.mouseDown(with: event)
    case .leftMouseDragged: row.mouseDragged(with: event)
    default: row.mouseUp(with: event)
    }
}

/// With ⌘ one by one, with ⇧ all up to one. ⌘ let go of before the mouse changes nothing. A click shows one tab.
@MainActor @Test func tabsArePickedWithCommandAndShift() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    func click(_ id: String, _ keys: NSEvent.ModifierFlags = []) throws {
        let row = try #require(place.side.row(id))
        try mouse(.leftMouseDown, row, keys)
        try mouse(.leftMouseUp, row)
    }
    try click("z", .command)
    #expect(place.picked == ["x", "z"] && place.tabs.front == "x")
    try click("p", .command)
    #expect(place.picked == ["x", "z", "p"])
    try click("z", .command)
    #expect(place.picked == ["x", "p"])
    try click("x", .command)   // the one in front, let go of: the other comes there, and one alone isn't picked
    #expect(place.picked.isEmpty && place.tabs.front == "p")
    try click("q", .shift)
    #expect(place.picked == ["p", "d", "e", "q"] && place.tabs.front == "p")
    place.side.update()
    #expect(place.side.row("d")?.picked == true && place.side.row("x")?.picked == false)
    try click("d")
    #expect(place.picked.isEmpty && place.tabs.front == "d")
    try click("e", .command)
    place.tabs.front = "z"   // another way to a tab, as by a key
    #expect(place.picked.isEmpty)
    try click("y", .command)
    place.tabs.close("y")
    #expect(place.picked.isEmpty)
}

/// Dragged by one of them, all go to the folder under the pointer, and the page in front stays.
@MainActor @Test func pickedTabsAreDraggedTogether() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    for id in ["w", "z"] { place.pick(id, range: false) }
    let row = try #require(place.side.row("w")), folder = try #require(place.side.names["g"])
    try mouse(.leftMouseDown, row)
    #expect(place.picked.count == 3)   // held, they are still picked
    try mouse(.leftMouseDragged, row, to: folder)
    #expect(place.side.lift?.ids == ["w", "x", "z"] && place.side.places.place(of: "z") == nil)
    try mouse(.leftMouseUp, row, to: folder)
    #expect(place.side.lift == nil && words(place.tabs) == "t* p [g w x z d e] q | v y")
    #expect(place.tabs.front == "x" && place.picked == ["w", "x", "z"])
    try mouse(.leftMouseDown, try #require(place.side.row("y")))
    try mouse(.leftMouseDragged, try #require(place.side.row("y")), to: folder)
    #expect(place.side.lift?.ids == ["y"] && place.picked.isEmpty)   // one that isn't picked goes alone
    place.side.endDrag()
}

/// ⌘W closes the loose ones and puts the kept to sleep. Kept ones that sleep go only once there is nothing else.
@MainActor @Test func pickedTabsCloseTogether() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    for id in ["w", "p"] { place.tabs.front = id }
    #expect(try await waitFor(40) { place.live["p"] != nil })
    for id in ["q", "v", "x"] { place.pick(id, range: false) }
    place.run("editor.closeTab")
    #expect(try await waitFor { place.tabs["x"] == nil })
    #expect(words(place.tabs) == "t* p [g d e] q | w y z" && place.live["p"] == nil && place.picked.isEmpty)
    #expect(place.tabs.front == "w")
    place.run("editor.reopenTab")
    #expect(words(place.tabs) == words(list()))
    place.picked = ["p", "q"]
    place.finish("p")
    #expect(try await waitFor { place.tabs["p"] == nil && place.tabs["q"] == nil })
}

/// A sleeping pinned tab closed by its own button goes with the rest.
@MainActor @Test func theButtonOfASleepingPinnedTabClosesItToo() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    place.pick("p", range: false)
    place.finish("p")
    #expect(try await waitFor { place.tabs["p"] == nil && place.tabs["x"] == nil })
}

/// A pinned tab put to sleep with the page opened from it doesn't come in front again.
@MainActor @Test func aTabPutToSleepWithOthersStaysAsleep() async throws {
    var tabs = list()
    let link = tabs.open("http://127.0.0.1:9/link", from: "p", inFront: false)
    let (main, place) = try await browser(tabs)
    defer { main.window?.orderOut(nil) }
    for id in ["p", link] { place.tabs.front = id }
    #expect(try await waitFor(40) { place.live["p"] != nil && place.live[link] != nil })
    place.pick("p", range: false)
    place.finish(link)
    #expect(try await waitFor { place.tabs[link] == nil })
    #expect(place.tabs.front == "x" && place.live["p"] == nil && place.tabs["p"]?.pinned == true)
}

/// The last tabs of the private space take it with them.
@MainActor @Test func allPrivateTabsCloseTogether() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    let home = place.all.current
    place.newPrivateTab()
    let one = place.tabs.open("http://127.0.0.1:9/a"), two = place.tabs.open("http://127.0.0.1:9/b")
    for page in place.tabs.pages where ![one, two].contains(page.id) { place.tabs.close(page.id) }
    #expect(place.all.isPrivate && place.tabs.front == two)
    place.pick(one, range: false)
    place.run("editor.closeTab")
    #expect(try await waitFor { !place.all.isPrivate })
    #expect(place.all.current == home && place.tabs.pages.count == 10)
}

/// What is out of sight isn't picked: in a folder that folds, or with another panel open, or none.
@MainActor @Test func tabsOutOfSightAreNotPicked() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    for id in ["d", "e", "v"] { place.pick(id, range: false) }
    place.tabs.change(group: "g") { $0.folded = true }
    #expect(place.picked == ["v", "x"])
    let panel = try #require(place.side.superview)
    panel.isHidden = true
    #expect(place.picked.isEmpty)
    panel.isHidden = false
    place.pick("v", range: false)
    #expect(place.picked == ["v", "x"])
    place.app.workbench.showPanel("files")
    #expect(try await waitFor { place.side.window == nil })
    #expect(place.picked.isEmpty)
}

/// The panel that stood there before the pages' tabs is shown again when it is chosen as soon as they open.
@MainActor @Test func thePanelBeforeTheTabsComesBack() async throws {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    app.workbench.inspectorPanel = "files"
    let main = MainWindowController(app: app)
    defer { main.window?.orderOut(nil) }
    let place = try app.workbench.openBrowser()
    #expect(place.side.window != nil)
    app.workbench.showPanel("files")
    #expect(try await waitFor { place.side.window == nil })
    #expect(app.workbench.builtPanel("files")?.view.window != nil)
}

/// ⌘ held or not, New Tab opens one.
@MainActor @Test(arguments: [[], .command, .shift] as [NSEvent.ModifierFlags])
func newTabOpensOneWithAnyKey(keys: NSEvent.ModifierFlags) throws {
    let row = PlaceTab()
    var opened = 0
    row.frame = NSRect(x: 0, y: 0, width: 100, height: 28)
    row.onClick = { opened += 1 }
    try mouse(.leftMouseDown, row, keys)
    try mouse(.leftMouseUp, row, keys)
    #expect(opened == 1)
}

@MainActor @Test func theMenuIsAboutAllThatArePicked() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    func titles(_ id: String) -> [String] {
        place.side.menu(for: id)?.items.filter { !$0.isSeparatorItem }.map(\.title) ?? []
    }
    place.pick("y", range: false)
    #expect(titles("y") == titles("x") && titles("y").contains("Open in Split View"))
    #expect(titles("y").first == "Pin Tabs" && titles("y").last == "Close 2 Tabs")
    #expect(titles("z").first == "Pin Tab")   // one beside them has its own
    place.pick("p", range: false)
    #expect(titles("y").contains("Open in Split View"))
    for id in ["v", "w"] { place.pick(id, range: false) }
    #expect(!titles("y").contains("Open in Split View"))   // four are the most
    for id in ["v", "w"] { place.pick(id, range: false) }
    place.togglePin("y")
    #expect(words(place.tabs) == "t* p [g d e] q x y | v w z")   // what is pinned stays in its place
    #expect(titles("y").first == "Unpin Tabs")
    place.togglePin("y")
    #expect(words(place.tabs) == "t* [g d e] q | p x y v w z")
    let menu = try #require(place.side.menu(for: "y")), all = place.picked
    place.picked = []   // the menu is about those it opened on
    menu.performActionForItem(at: 0)
    #expect(all.allSatisfy { place.tabs[$0]?.pinned == true })
    place.picked = all
    place.side.newFolder(with: place.together("y"))
    #expect(place.tabs.groups.count == 2 && place.tabs["x"]?.group == place.tabs["p"]?.group)
}

/// A tab's menu has what is about the tab. What is about its page is in the page's own.
@MainActor @Test func aTabsMenuIsShort() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    let menu = try #require(place.side.menu(for: "y"))
    #expect(
        menu.items.filter { !$0.isSeparatorItem }.map(\.title) == [
            "Pin Tab", "Pin as Icon", "Move to Folder", "Open in Split View", "Add to Chat…", "Rename Tab",
            "Duplicate Tab", "Close Tab", "Close Tabs Below", "Close Other Tabs"
        ])
}

/// An empty tab can't be pinned, so with a pinned one there is nothing to do.
@MainActor @Test func pinningIsOfferedWhenItDoesSomething() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    let blank = place.tabs.open(PlaceTabs.blank)
    place.tabs.name(blank, "Later")   // with a name it has a row to pick
    place.pick("p", range: false)
    #expect(place.side.menu(for: blank)?.items.first?.isEnabled == false)
    place.pick("v", range: false)
    #expect(place.side.menu(for: blank)?.items.first?.isEnabled == true)
}

@MainActor @Test func pickedTabsGoToAnotherSpace() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    let home = place.all.current
    place.all.add("Work")
    let work = place.all.current
    place.all.current = home
    for id in ["y", "p"] { place.pick(id, range: false) }
    let menu = try #require(place.side.menu(for: "y")?.items.first { $0.title == "Move to Space" }?.submenu)
    menu.performActionForItem(at: 0)
    #expect(words(place.tabs) == "t* [g d e] q | v w z" && place.picked.isEmpty)
    let there = try #require(place.all.spaces.first { $0.id == work })
    #expect(["p", "x", "y"].allSatisfy { there.tabs[$0] != nil } && there.tabs["p"]?.pinned == true)
}
