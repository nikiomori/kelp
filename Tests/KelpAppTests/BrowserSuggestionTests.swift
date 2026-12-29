// What the search engine suggests under the words typed, and what never goes to it.
import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import BuiltinBrowser
@testable import KelpKit

@Test(arguments: [
    ("whale songs", true), ("mötley", true),
    ("w", false),   // one letter says nothing yet
    ("intranet.example", false), ("localhost:3000", false), ("https://a.example/?key=1", false),
    ("me@mail.example", false), ("/Users/me/notes", false),
    ("password " + String(repeating: "a1B2", count: 8), false),   // a key
    ("Xk7mQ2vN9pLr", false), ("my Xk7mQ2vN9pLr", false),   // a pasted password
    ("iPhone 17 Pro", true), ("WWDC2026", true), (String(repeating: "long text ", count: 9), false)
])
func onlySearchWordsGoToTheEngine(typed: String, sent: Bool) {
    #expect(SearchSuggestions.sends(typed) == sent)
}

@Test(arguments: [
    (#"["wha",["whale","wha","whale shark"],[],{"x":1}]"#, ["whale", "whale shark"]),   // not what is typed itself
    (#"["wha",["1","2","3","4","5"]]"#, ["1", "2", "3", "4"]),
    (#"["wha"]"#, []), (#"{"wha":1}"#, []), ("<html>", []), ("", [])
])
func theEnginesAnswerIsRead(answer: String, words: [String]) {
    #expect(SearchSuggestions.words(in: Data(answer.utf8), for: "Wha") == words)
}

/// The first letters of a site go to it: to its tab when it is open, else to its address. A whole address goes nowhere
/// else, though one that begins with it was visited.
@Test(arguments: [
    ("you", "youtube.com", nil), ("wik", nil, "w"), ("Loc", "localhost:8104", nil), ("tide times", nil, nil),
    ("nowhere", nil, nil), ("y", nil, nil), ("harb", "harbour.example", nil), ("harbour.example/o/R", nil, nil),
    ("https://harbour.example/o/R", nil, nil), ("https://harbour.ex", nil, nil)
])
func theFirstLettersGoToTheSite(typed: String, address: String?, tab: String?) {
    let tabs = [
        PlaceTabs.Page(id: "p", address: "https://www.youtube.com/watch?v=1"),
        PlaceTabs.Page(id: "w", address: "https://wikipedia.org/")
    ]
    let visited = [
        "https://www.youtube.com/watch?v=1", "http://localhost:8104/plans", "https://wikipedia.org/",
        "https://harbour.example/o/r/pull/5"
    ]
    let row = BrowserPlace.top(typed, tabs: tabs, visited: visited)
    #expect(row == (address.map { .search($0) } ?? tabs.first { $0.id == tab }.map { .tab($0) }))
}

/// What the words can do comes first and needs no heading, even an open tab they go to. What was found has one each.
@Test func aHeadingSaysWhatTheRowsUnderItAre() {
    let tab = AddressSuggestions.Row.tab(.init(id: "t", address: "https://tides.example/")),
        search =
            AddressSuggestions.Row.search("ti")
    let chat = ListedChat(id: "c", title: "Tides", agent: "claude", project: "Atlas")
    let pages = ["a", "b", "c"].map { AddressSuggestions.Row.visited("https://\($0).example/", title: "") }
    func headings(_ rows: [AddressSuggestions.Row]) -> [Int: String] { AddressSuggestions.headings(rows) }
    #expect(headings([]) == [:])
    #expect(headings([tab, search, .tell(chat, "ti")]) == [:])
    #expect(
        headings([tab, search, tab, .chat(chat), pages[0], pages[1], .suggested("tide")])
            == [2: "Open Tabs", 3: "Chats", 4: "Visited", 6: "Suggestions"])
    #expect(headings([tab, .chat(chat), pages[0]]) == [0: "Open Tabs", 1: "Chats", 2: "Visited"])
    let days = ["https://a.example/": "Today", "https://b.example/": "Today"]
    #expect(AddressSuggestions.headings(pages) { days[$0] ?? "Earlier" } == [0: "Today", 2: "Earlier"])
}

/// Each word typed is bold in a name found by it, where it first stands.
@MainActor
@Test(arguments: [
    ("Tide API: Limits", "tide", ["Tide"]), ("Old maps of the coast", "coast MAPS", ["maps", "coast"]),
    ("Tide", "", []), ("Tide", "moon", [])
])
func theWordsTypedAreBold(name: String, typed: String, bold: [String]) {
    let text = NSAttributedString.found(name, by: typed)
    var found: [String] = []
    text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { font, range, _ in
        if font as? NSFont == .ui(TextSize.body, weight: .semibold) {
            found.append((name as NSString).substring(with: range))
        }
    }
    #expect(found == bold)
}

/// A site whose icon isn't known has its letter, as in the list of tabs.
@MainActor @Test func aSiteWithoutAnIconHasItsLetter() throws {
    let rig = try AskRig()
    defer { rig.window.orderOut(nil) }
    let list = AddressSuggestions(rig.place)
    #expect(list.icon("https://nowhere.example/a")?.accessibilityDescription == "nowhere.example")
}

/// Rows that come under a pointer at rest leave Return its first row; the pointer chooses once it moves.
@MainActor @Test func aPointerAtRestChoosesNothing() throws {
    let rig = try AskRig(), list = AddressSuggestions(rig.place)
    defer { rig.window.orderOut(nil) }
    var at = NSPoint(x: 5, y: 5)
    list.pointer = { at }
    list.fill([.search("a"), .search("b"), .search("c")])
    list.point(at: 2)
    #expect(list.chosen == 0)
    at.x += 1
    list.point(at: 2)
    #expect(list.chosen == 2)
    list.move(-1)   // the list may scroll under it
    list.point(at: 2)
    #expect(list.chosen == 1)
}

extension OneAtATime {
    /// One question once the typing pauses, its answer under what Kelp itself found; none from a private space or
    /// with the setting off.
    @Test(.timeLimit(minutes: 1)) func theEngineIsAskedAsWordsAreTyped() async throws {
        let rig = try AskRig(), real = SearchSuggestions.fetch
        var asked: [String] = []
        SearchSuggestions.fetch = { request in
            asked.append(request.url?.absoluteString ?? "")
            return Data(#"["tide",["tide times","tide pools"]]"#.utf8)
        }
        defer {
            SearchSuggestions.fetch = real
            rig.app.settings.set(SettingKeys.suggest, true)
            rig.window.orderOut(nil)
        }
        let list = AddressSuggestions(rig.place)
        for typed in ["ti", "tid", "tide"] { list.ask(typed) }
        #expect(try await waitFor { list.suggested == ["tide times", "tide pools"] })
        #expect(asked == ["https://duckduckgo.com/ac/?type=list&q=tide"])
        #expect(
            rig.place.commandRows("tide", list.suggested).suffix(2) == [
                .suggested("tide times"), .suggested("tide pools")
            ])

        // The next letter keeps what still fits, so the list doesn't empty and fill at each key.
        list.ask("tide t")
        #expect(list.suggested == ["tide times"])
        // An answer that comes later leaves the arrows' row where it is.
        list.fill([.search("tide"), .suggested("tide times")])
        list.move(1)
        list.fill([.search("tide"), .suggested("tide pools"), .suggested("tide times")], again: true)
        #expect(list.chosen == 2)
        #expect(try await waitFor { asked.count == 2 })

        rig.app.settings.set(SettingKeys.suggest, false)
        list.ask("tide pools")
        #expect(list.suggested == [])
        rig.app.settings.set(SettingKeys.suggest, true)
        let open = AddressSuggestions(rig.place)
        open.ask("moon")   // its question comes after any the others would have asked
        #expect(try await waitFor { asked.count > 2 })
        #expect(asked.last?.hasSuffix("q=moon") == true && asked.count == 3)
        rig.place.all.openPrivate()
        open.ask("moon phase")
        #expect(open.suggested == [])
    }

    /// The field completes an address; the engine's answer is still for what was typed, and moves nothing the arrows
    /// chose. One that comes after the words changed is left.
    @Test(.timeLimit(minutes: 1)) func theAnswerIsForWhatWasTyped() async throws {
        let rig = try AskRig(), real = SearchSuggestions.fetch
        let tab = try #require(rig.place.open("http://127.0.0.1:9/")), field = tab.address
        let kept = (BrowserHistory.urls, BrowserHistory.titles, BrowserHistory.times)
        defer {
            SearchSuggestions.fetch = real
            UserDefaults.standard.set(kept.0, forKey: BrowserHistory.key)
            UserDefaults.standard.set(kept.1, forKey: BrowserHistory.titlesKey)
            UserDefaults.standard.set(kept.2, forKey: BrowserHistory.timesKey)
            rig.place.closeSuggestions()
            rig.window.orderOut(nil)
        }
        BrowserHistory.clear()
        BrowserHistory.visited(try #require(URL(string: "https://tidewater.example/")), title: "Tidewater")
        SearchSuggestions.fetch = { _ in
            if field.stringValue == "tidal" { rig.place.suggestions?.ask("tidal.") }
            return Data(#"["tide",["tide times","tidal power"]]"#.utf8)
        }
        #expect(rig.window.makeFirstResponder(field))   // or the page, once it fails, puts its address there
        field.stringValue = "tide"
        rig.place.suggest(under: tab)
        let list = try #require(rig.place.suggestions), search = AddressSuggestions.Row.search("tide")
        field.stringValue = "tidewater.example"   // what the field makes of it
        list.move(1)
        #expect(list.chosen.map { list.rows[$0] } == search)
        #expect(try await waitFor { list.rows.contains(.suggested("tide times")) })
        #expect(list.chosen.map { list.rows[$0] } == search)

        var answers = 0
        list.onSuggested = { answers += 1 }
        field.stringValue = "tidal"
        list.ask("tidal")
        #expect(try await waitFor { list.asked == "tidal." })
        field.stringValue = "tide"
        list.ask("tide")
        #expect(try await waitFor { list.suggested.contains("tide times") })
        #expect(answers == 1)   // not the one for "tidal"
    }

    /// The list hangs from the address's plate, edge under edge, and is as high as its rows.
    @Test func theListIsAsWideAsTheAddress() throws {
        let rig = try AskRig(), tab = try #require(rig.place.open("http://127.0.0.1:9/")), field = tab.address
        defer {
            rig.place.closeSuggestions()
            rig.window.orderOut(nil)
        }
        rig.window.layoutIfNeeded()
        let plate = try #require(tab.plate), before = rig.window.childWindows ?? []
        #expect(!plate.isHidden)
        field.stringValue = "zebra crossing times"
        rig.place.suggest(under: tab)
        let card = try #require(rig.window.childWindows?.first { !before.contains($0) })
        let under = rig.window.convertToScreen(plate.convert(plate.bounds, to: nil))
        #expect(plate.bounds.width >= Metrics.popoverWidth && card.frame.width == under.width)
        #expect(card.frame.minX == under.minX && card.frame.maxY < under.minY)
        let rows = try #require(rig.place.suggestions?.rows)
        #expect(rows == [.search("zebra crossing times")])
        #expect(card.frame.height == TextSize.of(Metrics.rowMenu) + 2 * Metrics.gapWide)
    }

    /// Back from an address that couldn't be opened is the page the user was on.
    @Test(.timeLimit(minutes: 1)) func backLeavesAPageThatFailed() async throws {
        let rig = try AskRig(), tab = rig.tab
        let (server, address) = try await serving { _ in http("<title>Here</title><p>Hello</p>") }
        defer {
            server.cancel()
            rig.window.orderOut(nil)
        }
        tab.load(address)
        #expect(try await waitFor(40) { tab.page.title == "Here" && !tab.web.isLoading })
        #expect(!tab.back.isEnabled)
        tab.load("http://localhost:1/")
        #expect(try await waitFor(20) { tab.failed != nil && !tab.web.isLoading && tab.back.isEnabled })
        let menu = try #require(tab.back.menu)
        tab.menuNeedsUpdate(menu)
        #expect(menu.items.map(\.title) == ["Here"])
        // From a site that can't be trusted the safe way is there too.
        let refused = NSError(domain: NSURLErrorDomain, code: NSURLErrorServerCertificateUntrusted)
        let ways = tab.ways(out: .of(refused, at: tab.failed))
        #expect(ways.map(\.title) == ["Go Back", "Open Anyway"])
        ways[0].go()
        #expect(try await waitFor(20) { tab.page.title == "Here" && tab.failed == nil && !tab.back.isEnabled })
    }

    /// Another site's click into a window that shows Kelp's error page is refused, and the error page still comes.
    @Test(.timeLimit(minutes: 1)) func theErrorPageComesThoughItIsClickedInto() async throws {
        let rig = try AskRig()
        defer { rig.window.orderOut(nil) }
        rig.tab.web.loadHTMLString("<title>Evil</title><body>", baseURL: URL(string: "http://evil.example"))
        #expect(try await waitFor(40) { rig.tab.page.title == "Evil" && !rig.tab.web.isLoading })
        _ = try await rig.tab.web.evaluateJavaScript("var w = open('http://localhost:47/', 'x'); 0")
        #expect(try await waitFor(40) { rig.place.frontPage?.failed != nil })
        let opened = try #require(rig.place.frontPage)
        _ = try await rig.tab.web.evaluateJavaScript(
            "var a = document.createElement('a'); a.href = 'kelp-anyway:'; a.target = 'x'; document.body.append(a); "
                + "a.click(); 0")
        #expect(
            try await waitFor(20) { opened.web.url?.absoluteString == BrowserTab.errorAddress && !opened.web.isLoading }
        )
        let shown = try await opened.web.evaluateJavaScript("document.body.innerText") as? String
        #expect(shown?.contains("Nothing answers at localhost:47") == true, "\(shown ?? "nothing")")
    }
}
