import AppKit
import Core
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

// The browser as the window's other place: its tabs as data, going there and back, and what a page is sent with.

/// Tabs named by their address: the tiles "a b" first, then the folder "[g d e]", and "c f" loose, with "c" in front.
private func strip() -> PlaceTabs {
    func page(_ id: String, tile: Bool = false, group: String? = nil) -> PlaceTabs.Page {
        var page = PlaceTabs.Page(id: id, address: "https://\(id).example", tile: tile)
        page.group = group
        return page
    }
    var tabs = PlaceTabs()
    tabs.pages = [
        page("a", tile: true), page("b", tile: true), page("d", group: "g"), page("e", group: "g"), page("c"),
        page("f")
    ]
    tabs.groups = [.init(id: "g", name: "Work")]
    tabs.front = "c"
    return tabs
}
/// Each tab as it stands: "a*" a tile, "b!" pinned in a row, "dg" in the folder, "c" loose.
private func order(_ tabs: PlaceTabs) -> String {
    tabs.pages.map { $0.id + ($0.tile ? "*" : $0.pinned ? "!" : $0.group ?? "") }.joined(separator: " ")
}

/// Links open in the order they were clicked: under their tab, or on top of the loose ones when that one is kept, so a
/// folder has only what was put in it.
@Test(arguments: [("c", ["a", "b", "d", "e", "c", "1", "2", "f"]), ("d", ["a", "b", "d", "e", "1", "2", "c", "f"])])
func linksOpenAfterTheirTabAndClosingGoesBack(from: String, want: [String]) {
    var tabs = strip()
    tabs.front = from
    let first = tabs.open("https://1.example", from: from, inFront: false)
    let second = tabs.open("https://2.example", from: from)
    #expect(tabs.pages.map { $0.id == first ? "1" : $0.id == second ? "2" : $0.id } == want)
    #expect(tabs[second]?.loose == true)
    tabs.close(second)
    #expect(tabs.front == from)
    tabs.reopen()
    #expect(tabs.front == second && tabs[second]?.loose == true)
}

/// A new tab comes first under New Tab, one opened from a pinned site too, so ⌘1 to ⌘9 count them as they stand.
@Test func aNewTabComesFirstUnderNewTab() {
    var tabs = strip()
    let new = tabs.open("https://new.example"), link = tabs.open("https://link.example", from: "a")
    #expect(tabs.pages.map(\.id) == ["a", "b", "d", "e", link, new, "c", "f"])
}

/// Closing the tab in front brings a page the user had, never one nobody opened: that would load it.
@Test(
    arguments: [
        ("c", ["f"], "f"),   // the next loose one
        ("f", ["c"], "c"),   // or the one before
        ("c", ["b", "a"], "a"),   // the last loose one: the one seen last
        ("d", ["f", "b"], "b"),   // out of a folder too
        ("c", [], nil)   // nothing else was ever opened: an empty tab
    ] as [(String, [String], String?)])
func closingBringsATabThatWasOpen(closed: String, seen: [String], front: String?) {
    var tabs = strip()
    if ["b", "a"].contains(seen.last) { tabs.pages.removeAll { $0.id == "f" && closed != "d" } }
    if seen.isEmpty { tabs.pages.removeAll { $0.id == "f" } }
    for (at, id) in seen.enumerated() {
        for index in tabs.pages.indices where tabs.pages[index].id == id {
            tabs.pages[index].seen = Date(timeIntervalSinceReferenceDate: Double(at))
        }
    }
    tabs.front = closed
    for index in tabs.pages.indices where !seen.contains(tabs.pages[index].id) { tabs.pages[index].seen = nil }
    tabs.close(closed)
    #expect(front.map { tabs.front == $0 } ?? (tabs[tabs.front]?.address == PlaceTabs.blank))
}

@Test func pinsGroupsAndFoldingKeepTheStripWhole() {
    var tabs = strip()
    tabs.pin("d", tile: true)
    #expect(order(tabs) == "a* b* d* eg c f")
    tabs.change(group: "g") { $0.folded = true }
    #expect(tabs.shown.map(\.id) == ["a", "b", "d", "c", "f"])
    tabs.step(1)
    #expect(tabs.front == "f")
    tabs.choose(9)
    #expect(tabs.front == "f")
    tabs.close("e")
    #expect(tabs.groups.map(\.id) == ["g"])   // a folder stays when its last tab goes
    tabs.makeGroup("Trip", with: "c")
    let trip = tabs.groups.last?.id
    tabs.put("f", in: trip)
    #expect(tabs.pages.suffix(2).allSatisfy { $0.group == trip })
    tabs.put("c", in: nil)
    #expect(tabs["c"]?.pinned == true && tabs.shelf == ["g", trip, "c"])   // kept in a folder, it stays kept out of it
}

@Test func theAddressFieldFindsTabsAndPagesByName() {
    let tab = PlaceTabs.Page(id: "t", address: "https://mail.example/", title: "Inbox")
    let visited = ["https://mail.example/", "https://docs.example/a?x=1", "https://docs.example/a?x=2"]
    let titles = ["https://docs.example/a?x=1": "Tide plans"]
    func rows(_ typed: String) -> [AddressSuggestions.Row] {
        AddressSuggestions.rows(typed, tabs: [tab], visited: visited, titles: titles)
    }
    #expect(rows("") == [])
    #expect(rows("inb") == [.tab(tab), .search("inb")])
    #expect(rows("mail") == [.tab(tab), .search("mail")])   // the open tab, not its address again
    #expect(rows("plans tide") == [.visited(visited[1], title: "Tide plans"), .search("plans tide")])
    #expect(rows("docs").count == 2)   // one address a page, whatever its query
    // Before anything is typed: what was seen last, an open page as its tab, and never the page in front.
    let last = AddressSuggestions.last(visited, tabs: [tab], titles: titles, but: visited[2])
    #expect(last == [.tab(tab), .visited(visited[1], title: "Tide plans")])
}

/// A place on a page (`#part`) is the page again; an app that names its screens after the `#` has as many.
@Test func aPageIsListedOnceWhateverPartOfItWasSeen() {
    let urls = [
        "https://w.example/whale#songs", "https://w.example/whale", "https://app.example/#/a", "https://app.example/#/b"
    ]
    let titles = [urls[0]: "Whale", urls[1]: "Whale", urls[2]: "Inbox", urls[3]: "Plans"]
    #expect(BrowserHistory.distinct(urls, titles: titles) == [urls[0], urls[2], urls[3]])
    #expect(BrowserHistory.distinct(urls, titles: titles, but: urls[1]) == [urls[2], urls[3]])
}

@Test(arguments: [
    ("en.wikipedia.org", ["", "Whale - Wikipedia"], "Wikipedia"),
    ("github.com", ["Page not found · GitHub · GitHub"], "GitHub"),
    ("github.com", ["tide/app: Tide times"], "github.com"),   // its words, not the site's
    ("www.youtube.com", [], "youtube.com"),
    ("news.ycombinator.com", ["Hacker News"], "ycombinator.com"),
    ("www.shop.co.uk", [], "shop.co.uk"), ("ru.wikipedia.org", ["Киты — Википедия"], "ru.wikipedia.org"),
    ("192.168.1.20", [], "192.168.1.20"),
    ("localhost:8104", ["Tide docs"], "Tide docs"),
    ("localhost:8104", [], "localhost:8104")
])
func aSiteIsCalledAsItCallsItself(site: String, titles: [String], name: String) {
    #expect(PlaceStart.name(site, titles: titles) == name)
}

@Test func thePageIsHandedOverAsTheSitesWords() {
    let sent = BrowserTab.handover(
        "Why?", on: "A\nB https://x.example/p?id=1", selection: "", text: "one\n\n two", file: nil)
    #expect(sent.hasPrefix("Why?\n\n"))
    #expect(sent.contains("A B https://x.example/p?id=1") && sent.contains("> one\n> two"))
    let picked = BrowserTab.handover("Why?", on: "", selection: "this", text: "all", file: nil)
    #expect(picked.contains("> this") && !picked.contains("> all"))
    let long = BrowserTab.handover("Why?", on: "", selection: "", text: "all", file: "/tmp/p.txt")
    #expect(long.contains("/tmp/p.txt") && !long.contains("> all"))
    #expect(BrowserTab.shared(URL(string: "https://me:secret@x.example/p")) == "https://x.example/p")
}

/// The main window, never put on screen, with one group shown.
@MainActor private func window() -> (AppModel, MainWindowController) {
    _ = testHome
    let app = AppModel(builtins: Builtins.all)
    app.extensions.reload()
    let main = MainWindowController(app: app)
    app.repos = [Repo(id: "r1", name: "Atlas", path: "/tmp/atlas")]
    app.worktrees = ["a", "b"].map { Worktree(id: $0, repoId: "r1", branch: $0, path: "/tmp/atlas/" + $0) }
    app.workbench.show(workspace: "a")
    return (app, main)
}

@MainActor @Test func theWindowGoesToTheBrowserAndBackAsItWas() throws {
    let (app, main) = window()
    let bench = app.workbench, root = try #require(main.window?.contentView)
    let before = root.subviews.map(\.isHidden)
    bench.switchPlace()
    let place = try #require(bench.place as? BrowserPlace)
    place.restore()
    #expect(bench.inPlace && place.view.superview === root)
    #expect(bench.editor == nil && bench.focusedTab == nil)
    #expect(bench.focusedContent is BrowserTab)
    #expect(bench.placeAllows("terminal.new") == true && bench.placeAllows("scripts.stop") == false)
    #expect(bench.placeAllows("workspace.new") == nil && bench.placeAllows("editor.save") == nil)
    place.run("terminal.new")
    #expect(place.command?.superview === place.view && place.tabs.pages.count == 1)   // it asks what to open first
    place.run("terminal.new")
    #expect(place.command == nil)
    place.open(PlaceTabs.blank)
    #expect(place.tabs.pages.count == 2)
    #expect(bench.layouts["a"].allTabs.isEmpty)   // the projects' tabs are not the browser's

    bench.switchPlace()
    #expect(!bench.inPlace && place.view.superview == nil && bench.editor != nil)
    #expect(root.subviews.map(\.isHidden) == before)
    bench.switchPlace()
    #expect(bench.place === place && place.tabs.pages.count == 2)   // as it was left
    main.window?.orderOut(nil)
}

@MainActor @Test(arguments: ["workspace", "tab", "panel"])
func whatIsAskedOfTheProjectsLeavesTheBrowser(what: String) {
    let (app, main) = window()
    app.workbench.switchPlace()
    switch what {
    case "workspace": app.workbench.show(workspace: "a")   // the very one behind the browser
    case "tab": app.workbench.open("about:blank#x")
    default: app.workbench.showPanel("files")
    }
    #expect(!app.workbench.inPlace)
    main.window?.orderOut(nil)
}

@Test(arguments: [(1, 1, 1.15), (1, -1, 0.85), (1.3, 0, 1), (3, 1, 3), (0.5, -1, 0.5), (1.3, 1, 1.5)])
func aPageZoomsAStepAtATime(now: Double, way: Int, next: Double) {
    #expect(PageZoom.next(now, way) == next)
}

@Test(arguments: [
    ("https://mail.example/inbox", "https://mail.example/sent", false),
    ("https://mail.example/", "https://news.example/", true)
])
func aPinnedTabsLinkToAnotherSiteLeavesIt(pin: String, link: String, leaves: Bool) throws {
    #expect(BrowserPlace.leaves(pin, for: try #require(URL(string: link))) == leaves)
}

/// A chat that asks is answered over the page (`answerHere`); one the card can't answer is gone to.
@MainActor @Test(arguments: [true, false])
func aChatThatAsksIsAnsweredOverThePage(onCard: Bool) throws {
    let (app, main) = window()
    let bench = app.workbench
    app.sessions = [
        Session(id: "s1", worktreeId: "b", cwd: "/tmp", command: "claude", agent: "claude", status: .waiting)
    ]
    bench.switchPlace()
    var over: NSRect?
    bench.answerHere = { _, pane in
        over = pane
        return onCard
    }
    bench.showNextNeedingAttention()
    let place = try #require(bench.place)
    #expect(over?.size == place.pane.bounds.size)
    #expect(bench.inPlace == onCard)
    main.window?.orderOut(nil)
}

/// The side as a person uses it: hidden, the page's bar makes room for the window's buttons; a tab
/// dragged over the pinned sites is pinned, and one dragged out of them is a tab again.
@MainActor @Test func theSideHidesAndTabsAreDraggedAboutIt() async throws {
    let (app, main) = window()
    app.workbench.switchPlace()
    let place = try #require(app.workbench.place as? BrowserPlace), side = place.side
    place.restore()
    var tabs = strip()
    for (index, page) in tabs.pages.enumerated() { tabs.pages[index].address = "about:blank#" + page.id }
    place.tabs = tabs
    #expect(try await waitFor { side.row("f") != nil && side.row("d") != nil })
    side.layoutSubtreeIfNeeded()
    let page = try #require(place.front as? BrowserTab)
    #expect(page.address.isDescendant(of: place.pane) && page.placeBar.room == 0)
    let before = place.pane.frame
    place.run("workbench.toggleSidebar")
    side.layoutSubtreeIfNeeded()
    #expect(place.pane.frame.width > before.width && place.pane.frame.minY <= before.minY)
    #expect(place.pane.frame.minX + page.placeBar.room >= side.agents.frame.maxX)
    place.run("workbench.toggleSidebar")
    side.layoutSubtreeIfNeeded()

    func drag(_ id: String, to other: String) throws {
        let from = try #require(side.row(id)), to = try #require(side.row(other))
        let start = from.convert(NSPoint(x: from.bounds.midX, y: from.bounds.midY), to: nil)
        let end = to.convert(NSPoint(x: to.bounds.midX, y: to.bounds.midY), to: nil)
        func event(_ type: NSEvent.EventType, _ at: NSPoint) throws -> NSEvent {
            try #require(
                NSEvent.mouseEvent(
                    with: type, location: at, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1))
        }
        from.mouseDown(with: try event(.leftMouseDown, start))
        from.mouseDragged(with: try event(.leftMouseDragged, end))
        from.mouseUp(with: try event(.leftMouseUp, end))
        side.layoutSubtreeIfNeeded()
    }
    try drag("f", to: "a")
    #expect(place.tabs["f"]?.tile == true && place.tabs.front == "f")
    try drag("f", to: "d")
    #expect(place.tabs["f"]?.tile == false && place.tabs["f"]?.group == "g")
    main.window?.orderOut(nil)
}

/// A link dropped on the list opens in a tab, and on a folder in it. Nothing else dropped does.
@MainActor @Test func aLinkDroppedOnTheListOpens() async throws {
    let (app, main) = window()
    defer { main.window?.orderOut(nil) }
    app.workbench.switchPlace()
    let place = try #require(app.workbench.place as? BrowserPlace), side = place.side
    place.restore()
    var tabs = strip()
    for index in tabs.pages.indices { tabs.pages[index].address = PlaceTabs.blank }   // nothing loads
    place.tabs = tabs
    main.window?.setContentSize(NSSize(width: 1200, height: 800))   // it opens as small as another test left it
    #expect(try await waitFor { side.names["g"] != nil })
    side.layoutSubtreeIfNeeded()
    let count = place.tabs.pages.count, folder = try #require(side.names["g"])
    func drop(_ text: String, on view: NSView, lights: NSView? = nil) -> Bool {
        let lit = lights ?? view
        let at = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let drag = FileDrag(at: at, .URL, text, .link)
        drag.draggingPasteboard.clearContents()
        drag.draggingPasteboard.writeObjects([NSURL(string: text)].compactMap { $0 })   // as another app does
        guard side.draggingEntered(drag) == .link else { return false }
        #expect((folder.restFill != nil) == (lit === folder) && (side.newTab.restFill != nil) == (lit === side.newTab))
        defer { side.draggingEnded(drag) }
        return side.performDragOperation(drag)
    }
    #expect(!drop("mailto:ada@a.example", on: side.newTab) && !drop("about:blank#x", on: side.newTab))
    #expect(!drop("http://127.0.0.1:9/pane", on: place.pane))
    #expect(place.tabs.pages.count == count)
    #expect(drop("http://127.0.0.1:9/one", on: side.newTab))
    #expect(place.tabs[place.tabs.front]?.address == "http://127.0.0.1:9/one" && place.tabs.pages.last?.group == nil)
    #expect(drop("http://127.0.0.1:9/two", on: folder))
    #expect(place.tabs[place.tabs.front]?.address == "http://127.0.0.1:9/two")
    #expect(place.tabs[place.tabs.front]?.group == "g" && place.tabs[place.tabs.front]?.stays == true)
    #expect(folder.restFill == nil && side.newTab.restFill == nil)
    place.tabs.change(group: "g") { $0.live = .init() }
    #expect(drop("http://127.0.0.1:9/three", on: folder, lights: side.newTab))   // a live folder fills itself
    #expect(place.tabs[place.tabs.front]?.address == "http://127.0.0.1:9/three")
    #expect(place.tabs[place.tabs.front]?.group == nil)
}

@Test func aSplitKeepsItsTabsTogetherAndEndsWithEither() {
    var tabs = strip()
    tabs.split("c", with: "f")
    #expect(order(tabs) == "a* b* dg eg c f")
    tabs.share("f", 0.05)
    #expect(tabs.split("c")?.share == 0.2)   // neither side is squeezed away
    let new = tabs.open("https://new.example")
    tabs.split("f", with: new, right: false)   // leaves c alone
    #expect(tabs.split("c") == nil && tabs.split("f") == .init(left: new, right: "f"))
    tabs.front = new
    tabs.close(new)
    #expect(tabs.front == "f" && tabs.split("f") == nil)   // the page that was beside it stays
}

@Test func spacesHoldTheirOwnTabs() throws {
    var all = PlaceSpaces(strip())
    let home = all.current
    all.add("Work")
    #expect(all.tabs.pages.isEmpty && all.spaces.map(\.icon) == ["house", "briefcase"])
    let work = all.current
    all.step(1)
    #expect(all.current == work)   // no space after the last
    all.step(-1)
    all.send("d", to: work)
    #expect(all.current == home && all.tabs["d"] == nil && all.tabs.closed.isEmpty)
    #expect(all.spaces[1].tabs.front == "d" && all.spaces[1].tabs["d"]?.group == nil)
    all.show("d")
    #expect(all.current == work)
    let kept = try JSONDecoder().decode(PlaceSpaces.self, from: JSONEncoder().encode(all))
    #expect(kept == all)
    all.remove(work)
    all.remove(home)
    #expect(all.spaces.map(\.id) == [home])   // the last one stays
}

@Test(
    arguments: [
        ("kelp.dev", "https://kelp.dev"), ("localhost:3000/a", "http://localhost:3000/a"),
        ("192.168.1.4:80", "http://192.168.1.4:80"), ("https://a.b/c", "https://a.b/c"), ("8080:x", "http://8080:x"),
        ("5 best cafes", nil), ("2026", nil), ("what is kelp.dev", nil), ("R&D", nil)
    ] as [(String, String?)])
func whatIsTypedIsAnAddressOrASearch(typed: String, address: String?) {
    #expect((BrowserHistory.isAddress(typed) ? BrowserTab.scheme(typed) : nil) == address)
}
@Test func aSearchKeepsAllItsWords() {
    #expect(BrowserTab.search("R&D c++ 1=1") == "https://duckduckgo.com/?q=R%26D%20c%2B%2B%201%3D1")
}

/// Two pages at once, spaces that keep their own, and a tab found from another space.
@MainActor @Test func theBrowserShowsSplitsAndSpaces() throws {
    let (app, main) = window()
    app.workbench.switchPlace()
    let place = try #require(app.workbench.place as? BrowserPlace)
    place.restore()
    let first = try #require(place.tabs.front), left = try #require(place.front as? BrowserTab)
    place.open(PlaceTabs.blank)
    let second = try #require(place.tabs.front), right = try #require(place.front as? BrowserTab)
    place.tabs.split(first, with: second)
    place.view.layoutSubtreeIfNeeded()
    place.pages.layoutSubtreeIfNeeded()
    #expect(place.pages.pages.map(ObjectIdentifier.init) == [left, right].map(ObjectIdentifier.init))
    let halves = [left, right].map { $0.view.convert($0.view.bounds, to: place.pages) }
    #expect(halves[0].maxX < halves[1].minX && halves[1].width > 0)   // each on a card of its own
    place.pages.onPick(left)
    #expect(place.front === left && place.pages.pages.count == 2)
    place.sleep(right)
    #expect(place.live[second] === right)   // it is on screen

    place.all.add("Work")
    #expect(place.tabs.pages.count == 1 && place.pages.pages.count == 1)   // an empty space gets a tab
    #expect(place.name(of: "workspace.select.1") == "Home" && place.name(of: "workspace.select.3") == nil)
    place.openNew(.tab(try #require(place.all.pages.first { $0.id == second })))
    #expect(place.all.spaces[0].id == place.all.current && place.front === right)
    main.window?.orderOut(nil)
}

/// Hidden, the side comes out over the page without moving it, and showing it for good ends that.
@MainActor @Test func theHiddenSideSlidesOutOverThePage() throws {
    let (app, main) = window()
    app.workbench.switchPlace()
    let place = try #require(app.workbench.place as? BrowserPlace)
    place.restore()
    place.side.peek(true)
    #expect(!place.side.peeking)   // it's there already
    place.toggleSide()
    place.side.layoutSubtreeIfNeeded()
    let page = place.pane.frame
    place.side.peek(true)
    place.side.layoutSubtreeIfNeeded()
    #expect(place.side.peeking && place.pane.frame == page)
    place.toggleSide()
    place.side.needsLayout = true
    place.side.layoutSubtreeIfNeeded()
    #expect(!place.side.peeking)
    main.window?.orderOut(nil)
}

/// A tab left unused closes by itself, but for those someone put somewhere or that are still at work.
@Test func onlyLooseTabsCloseWhenUnused() {
    let now = Date.now, old = now.addingTimeInterval(-8 * 24 * 3600)
    func all(_ hours: Int?, kept: Set<String> = []) -> PlaceTabs {
        var all = PlaceSpaces(strip())
        for id in ["h", "i", "j", "k"] { all.tabs.pages.append(.init(id: id, address: "https://\(id).example")) }
        for index in all.tabs.pages.indices { all.tabs.pages[index].seen = old }
        all.tabs.pages[all.tabs.pages.count - 1].seen = nil   // kept from before tabs had a date
        all.tabs.split("h", with: "i")
        all.unusedHours = hours
        all.closeUnused(kept: kept, now: now)
        return all.tabs
    }
    #expect(order(all(nil)) == "a* b* dg eg c h i k")
    #expect(all(nil).closed.map(\.id) == ["f", "j"] && all(nil)["k"]?.came != nil)
    #expect(order(all(nil, kept: ["f"])) == "a* b* dg eg c f h i k")
    #expect(all(0).pages.count == 10 && all(30 * 24).pages.count == 10)
}

@Test func aTabIsUsedWhenItComesInFrontAndWhenItLeaves() {
    var tabs = strip()
    tabs.front = "f"
    #expect(tabs["c"]?.seen != nil && tabs["f"]?.seen != nil && tabs["d"]?.seen == nil)
}

@Test func aClosedTabReopensByName() {
    var tabs = strip()
    tabs.close("d")
    tabs.close("f")
    tabs.reopen("d")
    #expect(order(tabs) == "a* b* eg dg c" && tabs.front == "d" && tabs.closed.map(\.id) == ["f"])
    tabs.reopen()
    #expect(order(tabs) == "a* b* eg dg f c")   // where a new tab comes
}

/// The page looked at takes the commands, closes with ⌘W before the tab under it, and becomes a tab as it is.
@MainActor @Test func aLinkIsLookedAtOverThePage() throws {
    let (app, main) = window()
    app.workbench.switchPlace()
    let place = try #require(app.workbench.place as? BrowserPlace)
    place.restore()
    let first = try #require(place.tabs.front), under = place.front
    place.look(at: "about:blank#look")
    #expect(place.glance?.superview === place.view && place.front === under && place.tabs.pages.count == 1)
    place.run("editor.closeTab")
    #expect(place.glance == nil && place.tabs.pages.map(\.id) == [first])

    place.look(at: "about:blank#look")
    let page = try #require(place.glance?.page)
    place.glance(goes: .split)
    #expect(place.glance == nil && place.front === page && place.pages.pages.count == 2)
    #expect(place.tabs.split(first)?.right == place.tabs.front)

    place.look(at: "about:blank#other")
    place.tabs.front = first
    #expect(place.glance == nil)   // it was over the other tab
    main.window?.orderOut(nil)
}

private final class LinkClick: WKNavigationAction {
    private let url: URL, keys: NSEvent.ModifierFlags
    init(_ url: String, _ keys: NSEvent.ModifierFlags) throws {
        self.url = try #require(URL(string: url))
        self.keys = keys
        super.init()
    }
    override var request: URLRequest { URLRequest(url: url) }
    override var navigationType: WKNavigationType { .linkActivated }
    override var modifierFlags: NSEvent.ModifierFlags { keys }
    override var buttonNumber: Int { 1 }
    override var targetFrame: WKFrameInfo? { nil }
}

/// Where a clicked link goes by the keys held: here, over the page, behind it or in front.
@MainActor
@Test(
    arguments: [
        ([], false, 1, false), (.shift, true, 1, false), (.command, false, 2, false),
        ([.command, .shift], false, 2, true)
    ] as [(NSEvent.ModifierFlags, Bool, Int, Bool)])
func aLinkGoesByTheKeysHeld(keys: NSEvent.ModifierFlags, looks: Bool, tabs: Int, inFront: Bool) throws {
    let (app, main) = window()
    app.workbench.switchPlace()
    let place = try #require(app.workbench.place as? BrowserPlace)
    place.restore()
    let first = try #require(place.tabs.front), page = try #require(place.front as? BrowserTab)
    let click = try LinkClick("http://localhost:1/next", keys)
    #expect(place.takes(click, from: page) == !keys.isEmpty)
    #expect((place.glance != nil) == looks && place.tabs.pages.count == tabs)
    #expect((place.tabs.front != first) == inFront)
    if let shown = place.glance?.page { #expect(!place.takes(click, from: shown)) }   // a look has no look of its own
    main.window?.orderOut(nil)
}

@Test(arguments: [
    ("https://www.youtube.com/", "youtube.com"), ("https://kelp.dev/a/", "kelp.dev/a/"),
    ("https://ru.wikipedia.org/wiki/%D0%9A%D0%B8%D1%82%D1%8B", "ru.wikipedia.org/wiki/Киты"),
    ("http://example.com/", "http://example.com"), ("http://localhost:3000/a?b=1", "localhost:3000/a?b=1"),
    ("http://docs.localhost:5173/", "docs.localhost:5173"),   // this Mac's own pages are safe without https
    ("https://a.example/x%20y", "a.example/x%20y"),   // a space could hide where the address ends
    ("https://a.example/%E2%80%AEmoc", "a.example/%E2%80%AEmoc"),   // and this turns the text around
    ("https://a.example/%FF", "a.example/%FF"), ("about:blank#opened-1", "")
])
func anAddressIsShownToRead(address: String, shown: String) {
    #expect(BrowserHistory.shown(address) == shown)
}

@Test(
    arguments: [
        ("Whale - Wikipedia", "en.wikipedia.org", "Whale"),
        ("(3) Fog horns — live - YouTube", "youtube.com", "(3) Fog horns — live"),
        ("Pull requests · GitHub", "github.com", "Pull requests"), ("YouTube", "youtube.com", nil),
        ("", "a.example", nil), ("Home / X", "x.com", "Home"), ("Tides / Fog", "x.com", "Tides / Fog"),
        ("Tide - Harbour notes", "github.com", "Tide - Harbour notes"),   // the end isn't the site's name
        ("GitHub", "example.com", "GitHub"), ("a - b", nil, "a - b")
    ] as [(String, String?, String?)])
func aPagesNameLeavesOutItsSites(title: String, site: String?, name: String?) {
    #expect(BrowserHistory.name(title, on: site) == name)
}

/// The history says when: the time today, else the day.
@Test func theHistorySaysWhenAPageWasSeen() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 14, hour: 15)))
    let morning = now.addingTimeInterval(-4 * 3600), earlier = now.addingTimeInterval(-5 * 86400)
    let said = [morning, earlier].map {
        BrowserHistory.when($0.timeIntervalSinceReferenceDate, now: now, calendar: calendar)
    }
    #expect(said[0] == morning.formatted(date: .omitted, time: .shortened) && said[1] != said[0])
}

/// A pinned site stood half under the address: a page's news while the list bounced left it where it was. A list that
/// fits has nowhere to go.
@MainActor @Test func aListOfTabsThatFitsStandsAtItsTop() async throws {
    let (app, main) = window()
    app.workbench.switchPlace()
    let place = try #require(app.workbench.place as? BrowserPlace)
    place.restore()
    main.window?.setContentSize(NSSize(width: 1200, height: 800))   // it comes as the last test's window was left
    let first = try #require(place.tabs.front)
    place.tabs.pin(place.tabs.open("about:blank#pin", inFront: false), tile: true)
    #expect(try await waitFor { place.tabs.pages.allSatisfy { place.side.row($0.id) != nil } })
    main.window?.contentView?.layoutSubtreeIfNeeded()
    let scroll = try #require(place.side.row(first)?.enclosingScrollView)
    #expect(scroll.verticalScrollElasticity == .none)
    scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: 21))
    place.tabs.open("about:blank#news", inFront: false)
    #expect(try await waitFor { scroll.contentView.bounds.minY == 0 })

    for number in 0..<60 { place.tabs.open("about:blank#\(number)", inFront: false) }
    #expect(try await waitFor { scroll.verticalScrollElasticity == .automatic })
    place.tabs.front = place.tabs.pages.dropLast().last?.id
    #expect(try await waitFor { scroll.contentView.bounds.minY > 0 })   // the tab in front shows
    main.window?.orderOut(nil)
}

/// WebKit's own menu item opens the link, told how: its window becomes a tab behind, a look or the page beside.
@MainActor @Test func aLinksMenuOpensItInAsManyWays() throws {
    final class Target: NSObject {
        var sent = 0
        @objc func open(_ sender: Any?) { sent += 1 }
    }
    let web = BrowserWeb(), target = Target(), menu = NSMenu()
    let event = try #require(
        NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1))
    func fill() {
        menu.removeAllItems()
        menu.addItem(withTitle: "Open Link", action: nil, keyEquivalent: "")
        let item = menu.addItem(
            withTitle: "Open Link in New Window", action: #selector(Target.open), keyEquivalent: "")
        (item.identifier, item.target) = (.init("WKMenuItemIdentifierOpenLinkInNewWindow"), target)
        web.willOpenMenu(menu, with: event)
    }
    fill()
    #expect(menu.items.map(\.title) == ["Open Link", "Open Link in New Tab"])   // beside an agent
    web.inPlace = true
    fill()
    let titles = ["Open Link", "Open Link in New Tab", "Quick Look at Link", "Open Link in Split View"]
    #expect(menu.items.map(\.title) == titles)
    for (index, way) in [(1, BrowserWeb.Way.behind), (2, .look), (3, .split)] {
        menu.performActionForItem(at: index)
        #expect(web.way == way && target.sent == index)
    }
    fill()
    #expect(web.way == nil)   // what was chosen before isn't for the next link
}

@MainActor @Test func aLinkOpensTheWayItsMenuSaid() throws {
    let (app, main) = window()
    app.workbench.switchPlace()
    let place = try #require(app.workbench.place as? BrowserPlace)
    place.restore()
    let first = try #require(place.tabs.front), page = try #require(place.front as? BrowserTab)
    place.open("about:blank#1", as: .behind, from: page)
    #expect(place.tabs.pages.count == 2 && place.tabs.front == first)
    place.open("about:blank#2", as: .look, from: page)
    #expect(place.glance != nil && place.tabs.pages.count == 2)
    place.open("about:blank#3", as: .split, from: page)
    #expect(place.tabs.split(first)?.right == place.tabs.front && place.pages.pages.count == 2)
    main.window?.orderOut(nil)
}

@MainActor @Test func aDownloadIsFollowedToItsEnd() async throws {
    let downloads = Downloads(), one = NSObject(), two = NSObject(), progress = Progress(totalUnitCount: 100)
    #expect(downloads.glance == .none)
    var stopped = false
    downloads.began(ObjectIdentifier(one), progress, to: URL(fileURLWithPath: "/x/a.zip")) { stopped = true }
    downloads.began(ObjectIdentifier(two), Progress(), to: URL(fileURLWithPath: "/x/b.zip")) {}
    #expect(downloads.items.map(\.file.lastPathComponent) == ["b.zip", "a.zip"] && downloads.glance == .coming)
    progress.completedUnitCount = 40
    #expect(try await waitFor { downloads.items[1].part == 0.4 })
    downloads.ended(ObjectIdentifier(two), size: 9)
    downloads.stop(downloads.items[1])
    #expect(stopped && downloads.items[1].state == .failed("Stopped") && downloads.items[0].state == .done)
    downloads.ended(ObjectIdentifier(one), size: 0, "cancelled")   // what WebKit says after a stop changes nothing
    #expect(downloads.items[1].state == .failed("Stopped") && downloads.glance == .done)
    downloads.clear()
    #expect(downloads.glance == .none)
}

@Test(arguments: SearchEngine.allCases)
func everySearchEngineGetsTheWords(engine: SearchEngine) throws {
    let url = try #require(URL(string: BrowserTab.search("a b", with: engine)))
    #expect(url.scheme == "https" && url.query?.hasSuffix("=a%20b") == true)
}
