import AppKit
import Core
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// The browser in the window: its tabs as data, going there and back, and what a page is sent with.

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
    tabs.makeGroup("Trip", with: ["c"])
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
    #expect(rows("inb") == [.search("inb"), .tab(tab)])
    #expect(rows("mail") == [.search("mail"), .tab(tab)])   // the open tab, not its address again
    #expect(rows("plans tide") == [.search("plans tide"), .visited(visited[1], title: "Tide plans")])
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
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    let main = MainWindowController(app: app)
    app.repos = [Repo(id: "r1", name: "Atlas", path: "/tmp/atlas")]
    app.worktrees = ["a", "b"].map { Worktree(id: $0, repoId: "r1", branch: $0, path: "/tmp/atlas/" + $0) }
    app.workbench.show(workspace: "a")
    return (app, main)
}

@MainActor @Test func aPageTakesTheWindowAndGoesAsItWas() throws {
    let (app, main) = window()
    defer { main.window?.orderOut(nil) }
    let bench = app.workbench, halves = main.halves
    bench.switchPlace()
    let place = try #require(bench.place as? BrowserPlace)
    place.restore()
    #expect(bench.sight == .web && place.view.superview === halves.view && main.editors.view.isHidden)
    #expect(bench.editor == nil && bench.focusedContent is BrowserTab)   // the page has the keys
    #expect(bench.placeAllows("terminal.new") == true && bench.placeAllows("scripts.stop") == false)
    #expect(bench.placeAllows("workspace.new") == nil && bench.placeAllows("editor.save") == nil)
    // Git's keys are for the project, which isn't in sight; ⇧⌘R loads the page again, as in other browsers.
    #expect(bench.placeAllows("git.push") == false && bench.placeAllows("git.review") == true)
    // What hangs on a button only an agent's page has.
    for id in ["browser.readings", "browser.give"] { #expect(app.extensions.command(id)?.enabled?() == false, "\(id)") }
    place.run("terminal.new")
    #expect(place.command == nil && place.tabs.pages.count == 1)   // the empty tab asks what to open
    place.open(PlaceTabs.blank)
    #expect(place.tabs.pages.count == 2)
    #expect(bench.layouts["a"].allTabs.isEmpty)   // the projects' tabs are not the browser's

    bench.switchPlace()   // the chats take it back
    #expect(bench.sight == .chats && bench.editor != nil && bench.placeAllows("terminal.new") == nil)
    #expect(!bench.inPlace && place.view.superview == nil && !main.editors.view.isHidden)
    bench.see(.both)
    #expect(bench.sight == .both && bench.editor != nil)
    #expect(place.view.superview === halves.view && !main.editors.view.isHidden)
    bench.switchPlace()   // only the keys go
    #expect(bench.sight == .both && bench.editor == nil)
    bench.see(.chats)
    bench.switchPlace()
    #expect(bench.place === place && place.tabs.pages.count == 2)   // as it was left
}

/// What is asked of the chats brings them back in place of a page that has the window. A panel stands beside either.
@MainActor @Test(arguments: [("workspace", Sight.chats), ("tab", .chats), ("page", .chats), ("panel", .web)])
func whatIsAskedOfTheChatsBringsThemBack(what: String, sight: Sight) {
    let (app, main) = window()
    defer { main.window?.orderOut(nil) }
    app.workbench.see(.web)
    switch what {
    case "workspace": app.workbench.show(workspace: "a")   // the very one out of sight
    case "tab": app.workbench.open("about:blank#x")
    case "page": app.workbench.show(page: TabURI.overview)
    default: app.workbench.showPanel("files")
    }
    #expect(app.workbench.sight == sight && app.workbench.webHasKeys == (sight == .web))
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
    defer { main.window?.orderOut(nil) }
    let bench = app.workbench
    app.sessions = [
        Session(id: "s1", worktreeId: "b", cwd: "/tmp", command: "claude", agent: "claude", status: .waiting)
    ]
    bench.see(.web)
    var over: NSRect?
    bench.answerHere = { _, place in
        if case .pane(let pane) = place { over = pane }
        return onCard
    }
    let pane = try #require(bench.place).pane.bounds.size
    bench.showNextNeedingAttention()
    #expect(over?.size == pane)
    #expect(bench.sight == (onCard ? .web : .chats))
}

/// A tab dragged over the pinned sites is pinned, and one dragged out of them is a tab again.
@MainActor @Test func tabsAreDraggedAboutTheList() async throws {
    let (app, main) = window()
    defer { main.window?.orderOut(nil) }
    let place = try app.workbench.openBrowser(), side = place.side
    place.restore()
    var tabs = strip()
    for (index, page) in tabs.pages.enumerated() { tabs.pages[index].address = "about:blank#" + page.id }
    place.tabs = tabs
    #expect(try await waitFor { side.row("f") != nil && side.row("d") != nil })
    main.window?.contentView?.layoutSubtreeIfNeeded()
    let page = try #require(place.front as? BrowserTab)
    #expect(page.address.isDescendant(of: place.pane))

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
}

/// A link dropped on the list opens in a tab, and on a folder in it. Nothing else dropped does.
@MainActor @Test func aLinkDroppedOnTheListOpens() async throws {
    let (app, main) = window()
    defer { main.window?.orderOut(nil) }
    let place = try app.workbench.openBrowser(), side = place.side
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
    tabs.unsplit("c")
    let new = tabs.open("https://new.example")
    tabs.split("f", with: new, at: .left)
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
        ("192.168.1.4:80", "http://192.168.1.4:80"), ("https://a.b/c", "https://a.b/c"), ("8080:x", nil),
        ("16:9", nil), ("10:30", nil), ("example.com:8443", "https://example.com:8443"),
        ("5 best cafes", nil), ("2026", nil), ("what is kelp.dev", nil), ("R&D", nil),
        ("app.localhost:3000", "http://app.localhost:3000"), ("192.168.1.4", "http://192.168.1.4"),
        ("9gag.com", "https://9gag.com"), ("1.1.1.1/dns", "http://1.1.1.1/dns"), ("nas/", "https://nas/"),
        ("nas.local:8123", "https://nas.local:8123"), ("2.0.1", nil), ("v1.5", nil), ("1.2.3.400", nil),
        ("me@kelp.dev", nil), ("me@kelp.dev/x", "https://me@kelp.dev/x"), ("and/or", nil), ("/", nil),
        ("node.js", "https://node.js")
    ] as [(String, String?)])
func whatIsTypedIsAnAddressOrASearch(typed: String, address: String?) {
    #expect((BrowserHistory.isAddress(typed) ? BrowserWords.address(typed) : nil) == address)
}
@Test(arguments: [
    ("https://a.example\n", "https://a.example"), ("\r\n https://a.example/b \r\n", "https://a.example/b"),
    ("https://a.example/long/\r\n  way?to=1&\nx=2\n", "https://a.example/long/way?to=1&x=2"),
    ("a.example/lo\nng", "a.example/long"), ("tide times\nmoon\n", "tide times moon"),
    ("node.js\nreact", "node.js react"),
    ("https://a.example/\nhttps://b.example/", "https://a.example/ https://b.example/"),   // two are no one address
    ("https://a.example/ is down\nsince", "https://a.example/ is down since"), ("  kelp.dev ", "kelp.dev"), (" \n", "")
])
func whatIsPastedIsOneLine(pasted: String, line: String) {
    #expect(BrowserHistory.oneLine(pasted) == line)
}
@Test(
    arguments: [
        ("node.js", true), ("main.swift", true), ("tide.photos", true), ("kelp.com", false), ("kelp.io", false),
        ("nas.local", false), ("jira.corp", false), ("wiki.tide.dev", false), ("node.js/docs", false),
        ("node.js:80", false), ("node.", false)
    ])
func aNameNoSiteHasMayBeWords(typed: String, words: Bool) {
    #expect(BrowserHistory.mayBeWords(typed) == words)
}
@Test func aSearchKeepsAllItsWords() {
    #expect(BrowserTab.search("R&D c++ 1=1") == "https://duckduckgo.com/?q=R%26D%20c%2B%2B%201%3D1")
}

/// Two pages at once, spaces that keep their own, and a tab found from another space.
@MainActor @Test func theBrowserShowsSplitsAndSpaces() throws {
    let (app, main) = window()
    let place = try app.workbench.openBrowser()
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
    #expect(order(tabs) == "a* b* dg eg c" && tabs.front == "d" && tabs.closed.map(\.id) == ["f"])
    tabs.reopen()
    #expect(order(tabs) == "a* b* dg eg c f")   // each where it stood
}

/// The page looked at takes the commands, closes with ⌘W before the tab under it, and becomes a tab as it is.
@MainActor @Test func aLinkIsLookedAtOverThePage() throws {
    let (app, main) = window()
    let place = try app.workbench.openBrowser()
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
    #expect(place.tabs.split(first)?.all.last == place.tabs.front)

    place.look(at: "http://127.0.0.1:9/other")
    let over = try #require(place.glance?.page)
    place.run("editor.goToLine")   // its address, not the one of the page under it
    #expect(over.address.currentEditor() != nil && page.address.currentEditor() == nil)
    place.tabs.front = first
    #expect(place.glance == nil)   // it was over the other tab
    main.window?.orderOut(nil)
}

final class LinkClick: WKNavigationAction {
    private let url: URL, keys: NSEvent.ModifierFlags
    init(_ url: String, _ keys: NSEvent.ModifierFlags = []) throws {
        self.url = try #require(URL(string: url))
        self.keys = keys
        super.init()
    }
    override var request: URLRequest { URLRequest(url: url) }
    override var navigationType: WKNavigationType { .linkActivated }
    override var modifierFlags: NSEvent.ModifierFlags { keys }
    override var buttonNumber: Int { 1 }
    override var targetFrame: WKFrameInfo? { nil }
    override func value(forKey key: String) -> Any? { key == "_isUserInitiated" ? true : super.value(forKey: key) }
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
    let place = try app.workbench.openBrowser()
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

/// The history's days: by name for the last two, with the year only once that is another.
@Test(
    arguments: [
        (4.0, "Today"), (15.5, "Yesterday"), (38, "Yesterday"), (5 * 24, "Monday, March 9"),
        (90 * 24, "Sunday, December 14, 2025"), (nil, "Earlier")
    ] as [(Double?, String)])
func aPageStandsUnderItsDay(hoursAgo: Double?, day: String) throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 14, hour: 15)))
    let time = hoursAgo.map { now.addingTimeInterval(-$0 * 3600).timeIntervalSinceReferenceDate }
    #expect(BrowserHistory.day(time, now: now, calendar: calendar) == day)
}

/// A pinned site stood half under the address: a page's news while the list bounced left it where it was. A list that
/// fits has nowhere to go.
@MainActor @Test func aListOfTabsThatFitsStandsAtItsTop() async throws {
    let (app, main) = window()
    let place = try app.workbench.openBrowser()
    place.restore()
    main.window?.setContentSize(NSSize(width: 1200, height: 800))   // it comes as the last test's window was left
    let first = try #require(place.tabs.front)
    place.tabs.pin(place.tabs.open("about:blank#pin", inFront: false), tile: true)
    #expect(try await waitFor { place.tabs.pages.allSatisfy { place.side.row($0.id) != nil } })
    main.window?.contentView?.layoutSubtreeIfNeeded()
    let scroll = try #require(place.side.row(first)?.enclosingScrollView)
    #expect(scroll.verticalScrollElasticity == .none)
    scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: 21))
    place.tabs.open("http://127.0.0.1:9/news", inFront: false)
    #expect(try await waitFor { scroll.contentView.bounds.minY == 0 })

    for number in 0..<60 { place.tabs.open("about:blank#\(number)", inFront: false) }
    #expect(try await waitFor { scroll.verticalScrollElasticity == .automatic })
    place.tabs.front = place.tabs.pages.dropLast().last?.id
    #expect(try await waitFor { scroll.contentView.bounds.minY > 0 })   // the tab in front shows
    main.window?.orderOut(nil)
}

@MainActor @Test func aLinkOpensTheWayItsMenuSaid() throws {
    let (app, main) = window()
    let place = try app.workbench.openBrowser()
    place.restore()
    let first = try #require(place.tabs.front), page = try #require(place.front as? BrowserTab)
    place.open("about:blank#1", as: .behind, from: page)
    #expect(place.tabs.pages.count == 2 && place.tabs.front == first)
    place.open("about:blank#2", as: .look, from: page)
    #expect(place.glance != nil && place.tabs.pages.count == 2)
    place.open("about:blank#3", as: .split, from: page)
    #expect(place.tabs.split(first)?.all.last == place.tabs.front && place.pages.pages.count == 2)
    main.window?.orderOut(nil)
}

@MainActor @Test func aDownloadIsFollowedToItsEnd() async throws {
    let downloads = Downloads(), one = NSObject(), two = NSObject(), progress = Progress(totalUnitCount: 100)
    #expect(downloads.glance() == .none)
    var stopped = false
    downloads.began(ObjectIdentifier(one), progress, to: URL(fileURLWithPath: "/x/a.zip")) { stopped = true }
    downloads.began(ObjectIdentifier(two), Progress(), to: URL(fileURLWithPath: "/x/b.zip")) {}
    #expect(downloads.items.map(\.file.lastPathComponent) == ["b.zip", "a.zip"] && downloads.glance() == .coming)
    progress.completedUnitCount = 40
    #expect(try await waitFor { downloads.items[1].part == 0.4 })
    downloads.ended(ObjectIdentifier(two), size: 9)
    downloads.stop(downloads.items[1])
    #expect(stopped && downloads.items[1].state == .failed("Stopped") && downloads.items[0].state == .done)
    downloads.ended(ObjectIdentifier(one), size: 0, "cancelled")   // what WebKit says after a stop changes nothing
    #expect(downloads.items[1].state == .failed("Stopped") && downloads.glance() == .done)
    downloads.clear()
    #expect(downloads.glance() == .none)
}

@Test(arguments: SearchEngine.allCases)
func everySearchEngineGetsTheWords(engine: SearchEngine) throws {
    let url = try #require(URL(string: BrowserTab.search("a b", with: engine)))
    #expect(url.scheme == "https" && url.query?.hasSuffix("=a%20b") == true)
}
