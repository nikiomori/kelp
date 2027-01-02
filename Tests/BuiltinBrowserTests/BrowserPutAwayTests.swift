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

// Closing in the browser: what is kept first sleeps and then goes, and what went comes back where it stood.

/// The tile "t", then "p", the folder "g" with "d e f", and "q" over the line, and "x y" under it, "x" in front.
private func list(folded: Bool = false) -> PlaceTabs {
    func page(_ id: String, tile: Bool = false, in group: String? = nil, kept: Bool = true) -> PlaceTabs.Page {
        let address = "about:blank#" + id
        return .init(
            id: id, address: address, title: id, tile: tile, group: group, pinnedAt: kept ? address : nil)
    }
    var tabs = PlaceTabs()
    tabs.pages = [
        page("t", tile: true), page("p"), page("d", in: "g"), page("e", in: "g"), page("f", in: "g"), page("q"),
        page("x", kept: false), page("y", kept: false)
    ]
    tabs.groups = [.init(id: "g", name: "Work", folded: folded)]
    tabs.order = ["p", "g", "q"]
    tabs.tidy()
    tabs.front = "x"
    return tabs
}
private func ids(_ tabs: PlaceTabs) -> String { tabs.pages.map(\.id).joined(separator: " ") }

// MARK: the tabs

/// A tab closed from any place among the kept ones is back there, not at the end.
@Test(arguments: ["t", "p", "d", "e", "f", "q"]) func aKeptTabComesBackWhereItStood(id: String) {
    var tabs = list()
    let before = ids(tabs), group = tabs[id]?.group
    tabs.close(id)
    #expect(tabs[id] == nil)
    tabs.reopen()
    #expect(ids(tabs) == before && tabs[id]?.stays == true && tabs[id]?.group == group && tabs.front == id)
}

/// Either of two kept side by side is back on its own side of the other.
@Test(arguments: ["p", "q"]) func aHalfOfAKeptPairComesBackOnItsSide(id: String) {
    var tabs = list()
    tabs.split("p", with: "q")
    let before = ids(tabs)
    tabs.close(id)
    tabs.reopen()
    #expect(ids(tabs) == before)
}

/// An empty tab that waits in a folder stays beside the page put next to it there.
@Test func anEmptyTabInAFolderKeepsWhatIsBesideIt() {
    var tabs = list()
    tabs.pages.append(.init(id: "n", address: PlaceTabs.blank, group: "g"))
    tabs.pages.append(.init(id: "m", address: "https://m.example", group: "g"))
    tabs.splits = [.init(left: "n", right: "m")]
    tabs.tidy()
    tabs.tidy()
    #expect(tabs.unit("n") == ["n", "m"] && tabs["m"]?.stays == true)
}

@Test func aFolderMovesToAnotherSpace() {
    var all = PlaceSpaces(list())
    let home = all.current
    all.add("Work")
    let work = all.current
    all.tabs.open("https://w.example")
    all.current = home
    all.tabs.split("d", with: "e")
    all.tabs.front = "d"
    all.send(folder: "g", to: work)
    #expect(ids(all.tabs) == "t p q x y" && all.tabs.front == "x" && all.tabs.closedLast.isEmpty)
    all.current = work
    #expect(all.tabs.shelf == ["g"] && all.tabs.unit("d") == ["d", "e"] && all.tabs["f"]?.group == "g")
}

@Test func aFolderComesBackWithItsTabs() {
    var tabs = list()
    tabs.split("d", with: "e")
    let before = tabs
    tabs.front = "d"
    tabs.close(folder: "g")
    #expect(ids(tabs) == "t p q x y" && tabs.groups.isEmpty && tabs.front == "x" && tabs.splits == [])
    tabs.close("q")   // closed later, so it comes back first
    #expect(tabs.closedLast == ["q", "g"])
    tabs.reopen()
    tabs.reopen()
    #expect(ids(tabs) == ids(before) && tabs.shelf == before.shelf && tabs.unit("d") == ["d", "e"])
    #expect(tabs.closedLast.isEmpty)
    tabs.reopen()   // nothing is left to bring back
    #expect(ids(tabs) == ids(before))
}

@Test func theLastFolderLeavesAnEmptyTab() {
    var tabs = list()
    for id in ["t", "p", "q", "x", "y"] { tabs.close(id) }
    tabs.front = "d"
    tabs.close(folder: "g")
    #expect(tabs.pages.count == 1 && tabs[tabs.front]?.address == PlaceTabs.blank)
}

/// A folded folder shows the tabs opened from it until they are put away, as many as there are.
@Test func aFoldedFolderShowsWhatIsOpen() {
    var tabs = list()
    tabs.front = "d"
    tabs.change(group: "g") { $0.folded = true }
    #expect(tabs.shown.map(\.id) == ["t", "p", "d", "q", "x", "y"])
    tabs.front = "f"
    tabs.front = "x"
    #expect(tabs.shown.map(\.id) == ["t", "p", "d", "f", "q", "x", "y"])
    tabs.rest("d")
    #expect(tabs.shown.map(\.id) == ["t", "p", "f", "q", "x", "y"])
    tabs.change(group: "g") { $0.folded = false }
    tabs.change(group: "g") { $0.folded = true }   // folded anew, it hides what isn't in front
    #expect(tabs.shown.map(\.id) == ["t", "p", "q", "x", "y"])
    #expect(tabs.pages.allSatisfy { $0.out == nil })
}

/// A tab that waited empty in a folder, and a link an earlier Kelp left in one, are kept like the others there.
@Test func whatIsInAFolderIsKept() {
    var tabs = list()
    tabs.pages.append(.init(id: "n", address: PlaceTabs.blank, group: "g"))
    tabs.pages.append(.init(id: "l", address: "https://l.example", group: "g"))
    tabs.pages.append(.init(id: "o", address: "https://o.example", group: "gone", pinnedAt: "https://o.example"))
    tabs.tidy()
    #expect(tabs["n"]?.stays == false && tabs["l"]?.pinnedAt == "https://l.example")
    #expect(tabs["o"]?.pinned == true)   // a folder that isn't there holds nothing
}

@Test(arguments: [
    ("https://a.example", "https://a.example/", false), ("https://www.a.example", "http://a.example", false),
    ("https://a.example", "https://a.example/deep", true), (nil, "https://a.example", false),
    ("https://a.example/#top", "https://a.example/#more", false), ("https://a.example", "https://a.example/b#c", true)
])
func aPinnedTabKnowsWhenItWentOn(pinnedAt: String?, now: String, away: Bool) {
    #expect(PlaceTabs.Page(id: "a", address: now, pinnedAt: pinnedAt).isAway == away)
}

// MARK: the rows

@MainActor private func browser(_ tabs: PlaceTabs) async throws -> (MainWindowController, BrowserPlace) {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    app.repos = [Repo(id: "a", name: "Atlas", path: "/tmp/atlas")]
    let main = MainWindowController(app: app)
    main.window?.setContentSize(NSSize(width: 1000, height: 700))
    let place = try app.workbench.openBrowser()
    place.restore()
    place.tabs = tabs
    #expect(try await waitFor(40) { place.side.row("y") != nil && place.live["x"] != nil })
    place.view.layoutSubtreeIfNeeded()
    return (main, place)
}
@MainActor private func click(_ count: Int, _ type: NSEvent.EventType = .leftMouseUp) throws -> NSEvent {
    try #require(
        NSEvent.mouseEvent(
            with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: count, pressure: 0))
}

/// The button of a kept tab lets go of its page, and once that's gone it closes the tab.
@MainActor @Test(arguments: ["p", "d"]) func aKeptTabSleepsAndThenCloses(id: String) async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    let row = try #require(place.side.row(id))
    #expect(place.ending("x") == .close && place.ending(id) == .close && row.ending == .close)
    place.tabs.front = id
    #expect(try await waitFor { row.ending == .sleep })
    row.end(try click(1))
    #expect(try await waitFor { row.ending == .close && place.live[id] == nil })
    #expect(place.tabs[id]?.stays == true && place.tabs.front == "x")
    row.end(try click(1))
    #expect(try await waitFor { place.tabs[id] == nil })
    #expect(place.tabs.closedLast == [id])
}

/// The second click of a double one doesn't close what the first put to sleep. Two loose tabs can close that fast.
@MainActor @Test func aDoubleClickOnTheButtonOnlyPutsToSleep() throws {
    let row = GroupName(), next = GroupName()
    var times = 0
    for row in [row, next] { row.onClose = { times += 1 } }
    next.ending = .close
    row.ending = .sleep
    row.end(try click(1))
    row.ending = .close
    row.end(try click(2))
    next.end(try click(2))   // the row that went made room for this one
    #expect(times == 1)
    row.end(try click(1))
    #expect(times == 2)
    row.end(try click(2))
    #expect(times == 3)
    row.ending = nil
    row.end(try click(1))
    #expect(times == 3)
}

/// A tile has no button. ⌘W and a middle click let go of its page, and leave it once that is gone.
@MainActor @Test func aTileIsNotClosedByAccident() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    let row = try #require(place.side.row("t"))
    place.tabs.front = "t"
    #expect(try await waitFor { row.ending == .sleep })
    row.layoutSubtreeIfNeeded()
    #expect(row.close.isHidden)
    place.run("editor.closeTab")
    #expect(try await waitFor { place.live["t"] == nil && row.ending == nil })
    row.otherMouseUp(with: try click(1, .otherMouseUp))
    place.finish("t")
    #expect(place.tabs["t"]?.tile == true)
}

/// Two kept tabs side by side sleep together, and then each can be closed.
@MainActor @Test func aKeptPairCanBeClosed() async throws {
    var tabs = list()
    tabs.split("p", with: "q")
    let (main, place) = try await browser(tabs)
    defer { main.window?.orderOut(nil) }
    place.tabs.front = "p"
    #expect(try await waitFor { place.live["p"] != nil && place.live["q"] != nil })
    place.finish("q")
    #expect(try await waitFor { place.live["p"] == nil && place.live["q"] == nil })
    #expect(place.tabs.unit("p") == ["p", "q"] && place.ending("p") == .close)
    place.finish("q")
    #expect(try await waitFor { place.tabs["q"] == nil })
    #expect(place.tabs["p"]?.pinned == true)
}

/// A folder's button puts its tabs to sleep and folds it, and then closes it. One click brings it back.
@MainActor @Test func aFolderSleepsAndThenCloses() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    let name = try #require(place.side.names["g"])
    for id in ["d", "e", "x"] { place.tabs.front = id }
    #expect(try await waitFor { place.live["d"] != nil && place.live["e"] != nil && name.ending == .sleep })
    name.end(try click(1))
    #expect(try await waitFor { name.ending == .close && place.live["d"] == nil && place.live["e"] == nil })
    #expect(place.tabs.group("g")?.folded == true && place.tabs.shown.map(\.id) == ["t", "p", "q", "x", "y"])
    name.end(try click(1))
    #expect(try await waitFor { place.tabs.group("g") == nil })
    #expect(ids(place.tabs) == "t p q x y")
    place.run("editor.reopenTab")
    #expect(ids(place.tabs) == "t p d e f q x y" && place.live.keys.sorted() == ["x"])
}

/// A page that fell asleep by itself is as the user left it, so the button lets go of it before it closes its tab, and
/// a folder's does too.
@MainActor @Test func aPageThatFellAsleepIsNotClosedAtOnce() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    for id in ["p", "d", "x"] { place.tabs.front = id }
    #expect(try await waitFor(40) { place.live["p"] != nil && place.live["d"] != nil })
    for id in ["p", "d"] { place.sleep(try #require(place.live[id])) }
    #expect(place.live["p"] == nil && place.ending("p") == .sleep && place.ending(folder: "g") == .sleep)
    place.finish("p")
    place.finishFolder("g")
    #expect(try await waitFor { place.ending("p") == .close && place.ending(folder: "g") == .close })
    #expect(place.tabs["p"]?.pinned == true && place.tabs.group("g") != nil)
}

/// Put to sleep with one of its tabs in front, a folder gives way to a tab outside it, not to the next one in it.
@MainActor @Test func aFolderPutToSleepOpensNoneOfItsTabs() async throws {
    var tabs = list()
    for id in ["x", "e", "f", "d"] { tabs.front = id }   // seen before, and not open since
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    place.tabs = tabs
    #expect(try await waitFor(40) { place.live["d"] != nil })
    place.finishFolder("g")
    #expect(try await waitFor { place.tabs.front != "d" })
    #expect(place.tabs.front == "x" && place.ending(folder: "g") == .close)
    #expect(["d", "e", "f"].allSatisfy { place.live[$0] == nil })
}

/// Another space shown while a folder is named takes nothing from what was typed.
@MainActor @Test func aFolderIsNamedThoughItsSpaceGoes() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    let home = place.all.current
    place.side.newFolder(with: ["y"])
    let group = try #require(place.tabs["y"]?.group)
    let editor = try #require(main.window?.firstResponder as? NSTextView)
    editor.insertText("Trip", replacementRange: editor.selectedRange())
    place.all.add("Work")
    place.side.update()
    let space = try #require(place.all.spaces.first { $0.id == home })
    #expect(place.side.names[group] == nil && space.tabs.group(group)?.name == "Trip")
}

/// A tab in a folder is kept as a pinned one is, so one step makes it a tab like any other.
@MainActor @Test func aTabInAFolderIsUnpinnedInOneStep() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    #expect(place.side.menu(for: "d")?.items.first?.title == "Unpin Tab")
    #expect(place.side.menu(for: "x")?.items.first?.title == "Pin Tab")
    place.togglePin("d")
    #expect(place.tabs["d"]?.loose == true)
}

/// ⌘W on a pinned tab whose page hasn't come yet lets go of it, and doesn't close the tab.
@MainActor @Test func commandWKeepsAPinnedTabThatIsStillOpening() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    place.tabs.front = "p"
    place.live["p"] = nil
    #expect(place.ending("p") == .sleep)
    place.run("editor.closeTab")
    #expect(try await waitFor { place.tabs.front != "p" })
    #expect(place.tabs["p"]?.pinned == true)
}

/// A new folder is there at once, and its name is typed where it stands.
@MainActor @Test(arguments: [("Trip", false, "Trip"), ("  ", false, "New Folder"), ("Trip", true, "New Folder")])
func aNewFolderIsNamedInPlace(typed: String, escape: Bool, want: String) async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    place.side.newFolder(with: ["y"])
    let group = try #require(place.tabs["y"]?.group)
    let row = try #require(place.side.names[group]), editor = try #require(main.window?.firstResponder as? NSTextView)
    #expect(editor.string == "New Folder" && editor.selectedRange().length == 10)
    editor.insertText(typed, replacementRange: editor.selectedRange())
    place.side.update()   // a page that loads meanwhile doesn't take back what is typed
    #expect(editor.string == typed)
    editor.doCommand(by: escape ? #selector(NSResponder.cancelOperation) : #selector(NSResponder.insertNewline))
    #expect(place.tabs.group(group)?.name == want)
    let middle = NSPoint(x: row.frame.midX, y: row.frame.midY)
    #expect(row.hitTest(middle) === row)   // a row again, that folds and is dragged
}

/// A tile has no button to go back to its page: a double click does.
@MainActor @Test func aDoubleClickTakesATileBackToItsPage() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    let row = try #require(place.side.row("t"))
    place.tabs.front = "t"
    #expect(try await waitFor(40) { place.live["t"] != nil })
    place.tabs.pages[0].pinnedAt = "http://127.0.0.1:9/home"
    place.side.update()
    row.mouseDown(with: try click(1, .leftMouseDown))
    #expect(place.tabs["t"]?.isAway == true)
    row.mouseDown(with: try click(2, .leftMouseDown))
    #expect(try await waitFor { place.tabs["t"]?.address == "http://127.0.0.1:9/home" })
}

@MainActor @Test func aClosedFolderIsInTheMenuOfWhatClosed() async throws {
    let (main, place) = try await browser(list())
    defer { main.window?.orderOut(nil) }
    place.tabs.close("q")
    place.tabs.close(folder: "g")
    let items = place.side.closedMenu().items.filter { !$0.isSeparatorItem }
    #expect(items.dropFirst().prefix(2).map(\.title) == ["Work", "q"])
}

/// A pull request's tab closes when the request does, so its row can only be put to sleep.
@MainActor @Test func aPullRequestsTabOnlySleeps() async throws {
    var tabs = list()
    let live = tabs.makeLive("Pull Requests", from: .init(project: "a"))
    tabs.pages.append(.init(id: "r", address: "about:blank#r", group: live, pinnedAt: "about:blank#r", project: "a"))
    tabs.tidy()
    let (main, place) = try await browser(tabs)
    defer { main.window?.orderOut(nil) }
    #expect(place.ending("r") == nil)
    let menu = try #require(place.side.menu(for: "r"))
    #expect(!menu.items.contains { $0.title == "Close Tab" })
}
