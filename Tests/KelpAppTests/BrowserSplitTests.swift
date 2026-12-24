import AppKit
import Core
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

// Up to four pages at once: columns of pages one above another, how they are kept, dragged, resized and let go of.

private typealias Split = PlaceTabs.Split

/// Loose tabs named by letters. A split reads as "a c/d": columns by a space, pages one above another by a stroke.
private func tabs(_ ids: String, _ split: String? = nil) -> PlaceTabs {
    var tabs = PlaceTabs()
    tabs.pages = ids.map { .init(id: String($0), address: "https://\($0).example") }
    tabs.front = tabs.pages.first?.id
    tabs.splits = split.map { [read($0)] }
    tabs.tidy()
    return tabs
}
private func read(_ words: String) -> Split {
    let columns = words.split(separator: " ").map { $0.split(separator: "/").map { Split.Cell(tab: String($0)) } }
    return Split(columns: columns.map { .init(cells: $0) })
}
private func words(_ split: Split?) -> String {
    (split?.columns ?? []).map { $0.cells.map(\.tab).joined(separator: "/") }.joined(separator: " ")
}

@Test(
    arguments: [
        ("a b", "a", .right, "a x b"), ("a b", "a", .left, "x a b"), ("a b", "b", .bottom, "a b/x"),
        ("a b", "b", .top, "a x/b"), ("a/b", "b", .right, "a/b x"), ("a b/c", "a", .bottom, "a/x b/c"),
        ("a/b/c", "b", .top, "a/x/b/c"),
        ("a b/c/d", "a", .right, "a x")   // four have no room for one more: the two go together
    ] as [(String, String, PlaceTabs.Side, String)])
func aTabJoinsThoseShown(split: String, id: String, side: PlaceTabs.Side, want: String) {
    var tabs = tabs("abcdxy", split)
    tabs.split(id, with: "x", at: side)
    #expect(words(tabs.split("x")) == want)
    #expect(Set(tabs.pages.map(\.id)) == Set("abcdxy".map(String.init)))
    #expect(tabs.pages.map(\.id).firstIndex(of: "x").map { $0 > 0 } == (words(tabs.split("x")).first != "x"))
}

@Test func thoseShownStandTogetherAndLeaveOneByOne() {
    var all = tabs("abcdxy", "b d/x")
    #expect(all.pages.map(\.id) == ["a", "b", "d", "x", "c", "y"])
    all.move("x", to: .loose(0))
    #expect(all.pages.map(\.id) == ["b", "d", "x", "a", "c", "y"])   // they move as one
    all.pin("d")
    #expect(all.shelf == ["b"] && all.unit("b").allSatisfy { all[$0]?.stays == true })
    all.unsplit("b")
    #expect(words(all.split("x")) == "d/x" && all.shelf == ["b", "d"])
    all.unsplit("x")
    #expect(all.split("x") == nil && all.splits == [] && all.shelf == ["b", "d", "x"])

    var grid = tabs("abcd", "a/c b/d")
    grid.unsplitAll("c")
    #expect(grid.splits == [] && Set(grid.pages.map(\.id)) == ["a", "b", "c", "d"])
}

/// Picked together, pinned tabs and loose ones: those that are pinned stay where they are, whole.
@Test func aMixedPickLeavesThePinnedOnesAlone() {
    var all = tabs("abcx")
    all.pin("a", tile: true)
    let folder = all.makeGroup("Folder", with: ["b"]), was = all
    let made = all.split(["a", "b", "x"], as: .columns)
    #expect(made.keys.sorted() == ["a", "b"])
    #expect(words(all.split("x")) == "\(made["a"] ?? "") \(made["b"] ?? "") x")
    for id in ["a", "b"] {
        #expect(all[id]?.tile == was[id]?.tile && all[id]?.group == was[id]?.group && all.split(id) == nil)
    }
    #expect(all.shelf == [folder] && all.unit("x").allSatisfy { all[$0]?.loose == true })
}

/// The list of tabs is in the order they are seen in, also when one leaves the others.
@Test func theOneThatLeavesStandsAfterTheOthers() {
    var all = tabs("abcx", "a b c")
    all.unsplit("b")
    #expect(all.pages.map(\.id) == ["a", "c", "b", "x"])
}

/// A link's page beside pinned ones, all in new tabs: the pinned ones keep their place among the pins.
@Test func thePinsKeepTheirOrderWhenOthersJoin() {
    var all = tabs("abcx", "a b")
    all.pin("a")
    all.pin("c")
    let address = "https://github.com/o/r/pull/1", live = all.makeLive("Pulls", from: .init())
    all.pages.append(.init(id: "p", address: address, group: live, pinnedAt: address, project: "r"))
    all.tidy()
    let shelf = all.shelf
    all.split("a", with: "p")
    #expect(all.shelf == shelf && words(all.split("a")) == "a b" && all.unit("a") == ["a", "b"])
}

/// A tab closed from among others comes back where it was, as long as they are still there.
@Test func aClosedPageComesBackToItsPlace() {
    var all = tabs("abcx", "a b/c")
    all.resize("a", .cell(1, 0), to: 0.7)
    let was = all.split("a")
    all.front = "b"
    all.close("b")
    #expect(words(all.split("a")) == "a c" && all.front == "a")
    all.reopen()
    #expect(all.split("a") == was && all.front == "b")
    all.close("b")
    all.split("a", with: "x")   // there are others beside it now
    all.reopen()
    #expect(all.split("b") == nil && words(all.split("a")) == "a x c")

    all = tabs("abcx", "a b/c")
    all.close(["a", "b", "c"])
    all.reopen()
    #expect(words(all.split("a")) == "a b/c")
}

@Test func aTabTakesThePlaceOfAnother() {
    var all = tabs("abcx", "a b/c")
    all.resize("a", .column(0), to: 0.3)
    all.split("c", takenBy: "x")
    #expect(words(all.split("a")) == "a b/x" && all.split("c") == nil)
    #expect(all.split("a")?.frames(in: NSRect(x: 0, y: 0, width: 110, height: 50), gap: 10).pages[0].width == 30)
    all.split("a", takenBy: "c")
    #expect(words(all.split("b")) == "c b/x")
    all.split("b", takenBy: "x")   // it is there already
    #expect(words(all.split("b")) == "c b/x")

    var pinned = tabs("abcx", "a b")
    pinned.pin("a")
    let made = pinned.split("a", takenBy: "x")   // the pinned ones stay in the list, the page of one goes on
    #expect(made.keys.sorted() == ["b"] && pinned.shelf == ["a", "b"])
    #expect(words(pinned.split("x")) == "x \(made["b"] ?? "")")
}

@Test(
    arguments: [
        ("abc", .columns, "a b c"), ("abc", .rows, "a/b/c"), ("abc", .grid, "a b/c"), ("abcd", .grid, "a/c b/d")
    ] as [(String, PlaceTabs.Arrangement, String)])
func pagesAreArranged(ids: String, way: PlaceTabs.Arrangement, want: String) {
    var all = tabs(ids, ids.map(String.init).joined(separator: " "))
    all.arrange("b", as: way)
    #expect(words(all.split("a")) == want)
    all.arrange("b", as: way)
    #expect(words(all.split("a")) == want)   // chosen again, nothing moves
}

/// Pinned pages stay as they were pinned when a loose one joins them: both go on beside it.
@Test func aLoosePageDoesNotGetPinnedByJoining() {
    var all = tabs("abcx", "a b")
    all.pin("a")
    let made = all.split("a", with: "x", at: .bottom)
    let a = made["a"] ?? "", b = made["b"] ?? ""
    #expect(words(all.split("x")) == "\(a)/x \(b)" && words(all.split("a")) == "a b")
    #expect(all.unit("x").allSatisfy { all[$0]?.loose == true } && all.shelf == ["a"])
    #expect(all.pages.map(\.id) == ["a", "b", "c", a, "x", b])   // where x stood
    all.pin("c")
    all.split("a", with: "c")   // all are pinned: they are one
    #expect(words(all.split("c")) == "a c b" && all.shelf == ["a"])
}

/// The pages and the edges between them fill the room, and an edge goes where it is dragged.
@Test func pagesFillTheRoom() {
    let room = NSRect(x: 0, y: 0, width: 1001, height: 700)
    for layout in ["a b", "a/b", "a b/c", "a b c", "a/c b/d", "a b/c/d"] {
        let split = read(layout), frames = split.frames(in: room, gap: 10)
        #expect(frames.pages.count == split.all.count)
        let covered = (frames.pages + frames.edges.values).reduce(0) { $0 + $1.width * $1.height }
        #expect(Int(covered) == Int(room.width * room.height), "\(layout)")
        for (at, page) in frames.pages.enumerated() {
            #expect(room.contains(page) && frames.pages[(at + 1)...].allSatisfy { !$0.intersects(page) }, "\(layout)")
        }
    }
    var split = read("a b c")
    split.move(.column(1), to: 0.5)
    let widths = split.frames(in: NSRect(x: 0, y: 0, width: 920, height: 100), gap: 10).pages.map(\.width)
    #expect(widths == [300, 150, 450])   // the first one keeps its width
    split.move(.column(0), to: 5)
    #expect(split.frames(in: NSRect(x: 0, y: 0, width: 920, height: 100), gap: 10).pages[1].width == 90)
}

/// The two halves an earlier Kelp kept are read, and it can read what is kept now.
@Test func splitsAreKept() throws {
    let split = read("a b/c")
    let data = try JSONEncoder().encode(split)
    #expect(try JSONDecoder().decode(Split.self, from: data) == split)
    let earlier = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(earlier["left"] as? String == "a" && earlier["right"] as? String == "b" && earlier["share"] != nil)
    let bare = #"{"columns":[{"cells":[{"tab":"a"},{"tab":"a"}]},{"cells":[]},{"cells":[{"tab":"b"}]}]}"#
    #expect(try JSONDecoder().decode(Split.self, from: Data(bare.utf8)) == read("a b"))   // damaged, it's still two
    let old = #"{"left":"a","right":"b","share":0.3}"#
    #expect(try JSONDecoder().decode(Split.self, from: Data(old.utf8)) == .init(left: "a", right: "b", share: 0.3))
}

@MainActor private func rig(_ all: PlaceTabs) throws -> (AskRig, BrowserPlace) {
    let rig = try AskRig()
    var all = all
    for index in all.pages.indices { all.pages[index].address = "about:blank#\(all.pages[index].id)" }
    rig.place.tabs = all
    rig.window.setContentSize(NSSize(width: 1400, height: 900))
    rig.place.view.layoutSubtreeIfNeeded()
    rig.place.pages.layoutSubtreeIfNeeded()
    return (rig, rig.place)
}

@MainActor @Test func fourPagesStandOnCardsOfTheirOwn() throws {
    let (rig, place) = try rig(tabs("abcdx", "a/c b/d"))
    defer { rig.window.orderOut(nil) }
    #expect(place.pages.pages.map { place.id(of: $0) } == ["a", "c", "b", "d"])
    let frames = place.pages.pages.map { $0.view.convert($0.view.bounds, to: place.pages) }
    #expect(frames.allSatisfy { $0.width > 300 && $0.height > 300 } && Set(frames.map(\.origin.x)).count == 2)
    let kept = place.live["b"]
    try #require(place.live["d"]).placeBar.close.onClick?()
    #expect(words(place.tabs.split("a")) == "a/c b" && place.tabs.front == "a" && place.live["b"] === kept)
    #expect(place.pages.pages.count == 3 && place.live["b"]?.view.window != nil)

    let menu = try #require(place.side.menu(for: "b"))
    func item(_ title: String, in menu: NSMenu) throws -> NSMenuItem {
        try #require(menu.items.first { $0.title == title })
    }
    func choose(_ item: NSMenuItem) throws {
        #expect(NSApp.sendAction(try #require(item.action), to: item.target, from: item))
    }
    try choose(item("One Above Another", in: #require(item("Arrange Split View", in: menu).submenu)))
    #expect(words(place.tabs.split("a")) == "a/c/b")
    try choose(item("Close Split View", in: menu))
    #expect(place.tabs.splits == [] && place.pages.pages.count == 1)
    place.split("a", with: ["b", "c", "d"])   // four picked in the list
    #expect(words(place.tabs.split("a")) == "a/c b/d" && place.tabs.front == "a")
}

/// Where a tab let go over the page goes: the sides of one page, and the middle of one of several.
@MainActor
@Test(
    arguments: [
        (nil, 0.4, 0.5, 0, .left), (nil, 0.9, 0.5, 0, .right), (nil, 0.5, 0.1, 0, .top), (nil, 0.6, 0.95, 0, .bottom),
        ("a b", 0.25, 0.5, 0, nil), ("a b", 0.75, 0.05, 1, .top), ("a b", 0.98, 0.5, 1, .right),
        ("a/b", 0.5, 0.95, 1, .bottom), ("a/b", 0.03, 0.2, 0, .left), ("a/c b/d", 0.02, 0.02, 0, nil)   // no more room
    ] as [(String?, Double, Double, Int, PlaceTabs.Side?)])
func aTabIsLetGoOverAPage(split: String?, across: Double, down: Double, page: Int, side: PlaceTabs.Side?) throws {
    let (rig, place) = try rig(tabs("abcdx", split))
    defer { rig.window.orderOut(nil) }
    let pane = place.pages, at = NSPoint(x: pane.bounds.width * across, y: pane.bounds.height * down)
    #expect(pane.drop(at: at) == .init(page: page, side: side))
}
