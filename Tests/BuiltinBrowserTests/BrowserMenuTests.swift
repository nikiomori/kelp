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

// What a right click offers on a page, on its address and on the list, the space a site's links open in, and WebKit's
// inspector under the page.

@MainActor private func browser() async throws -> (AppModel, MainWindowController, BrowserPlace, BrowserTab) {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    let main = MainWindowController(app: app)
    main.window?.setContentSize(NSSize(width: 1200, height: 900))
    let place = try app.workbench.openBrowser()
    place.restore()
    let id = place.tabs.open("http://127.0.0.1:9/here")
    #expect(try await waitFor(40) { place.live[id]?.page.url != nil })
    return (app, main, place, try #require(place.live[id]))
}
/// A menu as WebKit makes it: its items by their names there, "-" for a line.
@MainActor func webKits(_ names: String...) -> NSMenu {
    let menu = NSMenu()
    for name in names {
        if name == "-" {
            menu.addItem(.separator())
        } else {
            menu.addItem(withTitle: name, action: nil, keyEquivalent: "").identifier = .init(
                "WKMenuItemIdentifier" + name)
        }
    }
    return menu
}
@MainActor func open(_ menu: NSMenu, on tab: BrowserTab, at spot: [String: String]? = nil) throws {
    let web = try #require(tab.web as? BrowserWeb)
    web.spot = PageSpot(spot)
    let press = try #require(
        NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1))
    web.willOpenMenu(menu, with: press)
}
extension NSMenu {
    var words: [String] { items.map { $0.isSeparatorItem ? "-" : $0.title } }
    @MainActor func choose(_ title: String) throws {
        let at = indexOfItem(withTitle: title)
        try #require(at >= 0, "no \(title) in \(words)")
        performActionForItem(at: at)
    }
}

// MARK: a page's menu

private let watch = ["-", "Tell Me When This Changes"]

@MainActor @Test func aLinksMenuOpensItInAsManyWays() async throws {
    let (_, main, place, tab) = try await browser()
    defer { main.window?.orderOut(nil) }
    let link = "http://127.0.0.1:9/next", first = try #require(place.tabs.front)
    func menu() throws -> NSMenu {
        let menu = webKits("OpenLink", "OpenLinkInNewWindow", "DownloadLinkedFile", "CopyLink", "-", "InspectElement")
        try open(menu, on: tab, at: ["link": link])
        return menu
    }
    let ways = ["Open Link in New Tab", "Quick Look at Link", "Open Link in Split View"]
    #expect(
        try menu().words == ["OpenLink"] + ways
            + ["Open Link in Private Tab", "DownloadLinkedFile", "CopyLink"] + watch + ["-", "InspectElement"])
    try menu().choose(ways[0])
    #expect(place.tabs.pages.contains { $0.address == link } && place.tabs.front == first)
    try menu().choose(ways[1])
    #expect(place.glance?.page.uri == link)
    place.closeGlance()
    try menu().choose(ways[2])
    #expect(place.pages.pages.count == 2 && place.tabs.split(first)?.lead == first)

    let home = place.all.current
    place.all.add("Work")
    let work = place.all.current
    place.all.current = home
    let spaces = try #require(try menu().item(withTitle: "Open Link in Space")?.submenu)
    #expect(spaces.words == ["Home", "Work"])
    try spaces.choose("Work")
    #expect(place.all.current == home && place.all.spaces[1].tabs.pages.contains { $0.address == link })
    try menu().choose("Open Link in Private Tab")
    #expect(place.all.isPrivate && place.all.current != work)
    let hidden = try #require(place.frontPage)
    #expect(hidden.isPrivate && place.tabs.pages.count == 1)
    let more = webKits("OpenLink", "OpenLinkInNewWindow", "CopyLink")
    try open(more, on: hidden, at: ["link": link])
    #expect(more.words == ["OpenLink"] + ways + ["CopyLink"])   // it stays among the private ones
}

/// Without what the page said (a PDF), and beside an agent, WebKit's own way to open a link stays.
@MainActor @Test func aLinkThePageDidntNameKeepsWebKitsItem() async throws {
    let (app, main, _, tab) = try await browser()
    defer { main.window?.orderOut(nil) }
    let outside = BrowserTab(uri: "about:blank#menu", app: app)
    for (page, spot) in [(tab, [:]), (tab, ["link": "javascript:alert(1)"]), (outside, ["link": "https://a.example"])] {
        let menu = webKits("OpenLink", "OpenLinkInNewWindow", "CopyLink")
        try open(menu, on: page, at: spot)
        #expect(menu.words == ["OpenLink", "Open Link in New Tab", "CopyLink"] + (page === tab ? watch : []))
    }
}

@MainActor @Test func wordsArePutToTheUsersOwnSearch() async throws {
    let (_, main, place, tab) = try await browser()
    defer { main.window?.orderOut(nil) }
    let kept = SearchSuggestions.fetch
    defer { SearchSuggestions.fetch = kept }
    let long = "a sentence that is\n longer than thirty letters"
    let menu = webKits("LookUp", "-", "SearchWeb", "-", "Copy")
    try open(menu, on: tab, at: ["words": long])
    let search = "Search DuckDuckGo for “a sentence that is longer tha…”"
    #expect(menu.words == ["LookUp", "-", search, "-", "Copy"] + watch)
    try menu.choose(search)
    #expect(
        place.tabs[place.tabs.front]?.address
            == "https://duckduckgo.com/?q=a%20sentence%20that%20is%20longer%20than%20thirty%20letters")
    let field = webKits("SearchWeb", "-", "Paste")
    try open(field, on: tab, at: ["words": "typed", "typed": "yes"])
    #expect(field.words == ["Search DuckDuckGo for “typed”", "-", "Paste"] + watch)   // an agent doesn't get what is in a field
}

@MainActor @Test func aPageAndAPictureHaveTheirOwnItems() async throws {
    let (_, main, _, tab) = try await browser()
    defer { main.window?.orderOut(nil) }
    let menu = webKits("GoBack", "Reload", "-", "InspectElement")
    try open(menu, on: tab)
    #expect(
        menu.words == [
            "GoBack", "Reload", "-", "Copy Address", "Save Page", "Print Page…", "This Site"
        ] + watch + ["-", "InspectElement"])
    try menu.choose("Copy Address")
    #expect(NSPasteboard.general.string(forType: .string) == "http://127.0.0.1:9/here")
    for last in ["CopyImage", "DownloadImage"] {   // one that didn't load can't be copied
        let picture = webKits("OpenImageInNewWindow", last, "-", "InspectElement")
        try open(picture, on: tab, at: ["image": "https://a.example/x.png"])
        #expect(picture.words == ["Open Image in New Tab", last, "Copy Image Address", "-", "InspectElement"])
        try picture.choose("Copy Image Address")
        #expect(NSPasteboard.general.string(forType: .string) == "https://a.example/x.png")
    }
}

/// The page's own script tells what the click was on, a moment before WebKit asks for the menu.
@MainActor @Test(.timeLimit(minutes: 2)) func thePageSaysWhatWasClicked() async throws {
    let (_, main, _, tab) = try await browser()
    defer { main.window?.orderOut(nil) }
    let web = try #require(tab.web as? BrowserWeb)
    web.loadHTMLString(
        """
        <a href="/next?a=1"><img id=pic src="/x.png"></a><p id=text>Some words</p>
        <input id=field value="typed"><input id=secret type=password value="hunter2">
        """, baseURL: URL(string: "https://a.example"))
    func click(_ id: String) async throws -> PageSpot {
        web.spot = PageSpot(["words": "before"])
        _ = try await web.evaluateJavaScript(
            """
            (() => {
                const on = document.getElementById('\(id)');
                on.select ? on.select() : getSelection().selectAllChildren(on);
                on.dispatchEvent(new MouseEvent('contextmenu', {bubbles: true, composed: true}));
            })()
            """)
        #expect(try await waitFor { web.spot.words != "before" })
        return web.spot
    }
    #expect(try await waitFor(40) { try await web.evaluateJavaScript("!!window.secret") as? Bool == true })
    let picture = try await click("pic")
    #expect(picture.link == "https://a.example/next?a=1" && picture.image == "https://a.example/x.png")
    #expect(try await click("text") == PageSpot(["words": "Some words"]))
    #expect(try await click("field") == PageSpot(["words": "typed", "typed": "yes"]))
    #expect(try await click("secret").words.isEmpty)
}

// MARK: the address and the list

@MainActor @Test func theAddressHasAMenu() async throws {
    let (_, main, place, tab) = try await browser()
    defer { main.window?.orderOut(nil) }
    NSPasteboard.general.clearContents()
    var menu = tab.addressMenu()
    #expect(menu.words == ["Copy Address", "Copy as Markdown Link", "Paste and Go", "-", "This Site"])
    #expect(menu.items.map(\.isEnabled) == [true, true, false, false, true])
    try menu.choose("Copy as Markdown Link")
    #expect(NSPasteboard.general.string(forType: .string)?.hasSuffix("](http://127.0.0.1:9/here)") == true)
    BrowserTab.copy(" http://127.0.0.1:9/pasted\n")
    menu = tab.addressMenu()
    try menu.choose("Paste and Go")
    #expect(try await waitFor(20) { place.tabs[place.tabs.front]?.address == "http://127.0.0.1:9/pasted" })
}

@MainActor @Test func theEmptyPartOfTheListHasAMenu() async throws {
    let (_, main, place, _) = try await browser()
    defer { main.window?.orderOut(nil) }
    place.view.layoutSubtreeIfNeeded()
    func menu(at point: NSPoint) throws -> NSMenu? {
        let event = try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: place.side.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        return place.side.menu(for: event)
    }
    let words = try #require(try menu(at: NSPoint(x: 60, y: 500))).words
    #expect(words.contains("New Tab") && words.contains("New Folder") && words.contains("New Folder of a Site’s News…"))
    #expect(try menu(at: NSPoint(x: 900, y: 500)) == nil)   // over the page
}

/// A tab keeps the name the user typed in its row, whatever its page is called. An empty one is the page's again.
@MainActor @Test func aTabIsNamedInItsRow() async throws {
    let (_, main, place, tab) = try await browser()
    defer { main.window?.orderOut(nil) }
    let id = try #require(place.tabs.front)
    #expect(try await waitFor { !tab.loading })   // its address empties the name, a moment after it comes
    place.tabs.pages[place.tabs.index(id) ?? 0].title = "Its title"
    #expect(try await waitFor { place.side.row(id)?.accessibilityLabel() == "Its title" })
    let row = try #require(place.side.row(id))
    func type(_ name: String, _ end: Selector) async throws {
        try #require(place.side.menu(for: id)).choose("Rename Tab")
        let editor = try #require(main.window?.firstResponder as? NSTextView)
        #expect(row.naming != nil && editor.isDescendant(of: row))
        editor.string = name
        let title = (place.tabs[id]?.title ?? "") + "!"
        place.tabs.pages[place.tabs.index(id) ?? 0].title = title   // the page goes on meanwhile
        #expect(try await waitFor { row.toolTip?.contains(title) == true })   // the row was drawn anew
        try #require(place.side.menu(for: id)).choose("Rename Tab")   // chosen again, it goes on too
        #expect(editor.string == name && main.window?.firstResponder === editor)
        editor.doCommand(by: end)
        #expect(row.naming == nil)
    }
    try await type("Mine", #selector(NSResponder.insertNewline(_:)))
    #expect(place.tabs[id]?.name == "Mine")
    #expect(try await waitFor { row.accessibilityLabel() == "Mine" })
    #expect(place.recent.first?.name == "Mine")   // ⌃Tab
    try await type("Other", #selector(NSResponder.cancelOperation(_:)))
    #expect(place.tabs[id]?.name == "Mine")
    try await type("", #selector(NSResponder.insertNewline(_:)))
    #expect(place.tabs[id]?.name == nil)
    #expect(try await waitFor { row.accessibilityLabel() == place.tabs[id]?.title })
    try await type("Other", #selector(NSResponder.cancelOperation(_:)))
    let fields = row.subviews.compactMap { $0 as? NSTextField }.map(\.stringValue)
    #expect(fields.contains(place.tabs[id]?.title ?? "-"))   // not the title from before
    // Left as it is with no news of the page meanwhile, it has the line of the tab in front again.
    main.window?.contentView?.layoutSubtreeIfNeeded()
    let line = row.line.look
    #expect(line != .none)
    try #require(place.side.menu(for: id)).choose("Rename Tab")
    row.needsLayout = true   // the pointer goes off the row
    row.layoutSubtreeIfNeeded()
    #expect(row.line.look == .none)
    try #require(main.window?.firstResponder as? NSTextView).doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    row.layoutSubtreeIfNeeded()
    #expect(row.line.look == line)
}

/// The empty tab isn't among them: New Tab stands over the others.
@MainActor @Test func theTabsBelowCloseTogether() async throws {
    let (_, main, place, _) = try await browser()
    defer { main.window?.orderOut(nil) }
    place.tabs = PlaceTabs()
    let ids = (0..<4).map { place.tabs.open("http://127.0.0.1:9/\($0)", inFront: $0 == 0) }.sorted {
        place.tabs.index($0) ?? 0 < place.tabs.index($1) ?? 0
    }
    let empty = try #require(place.tabs.new?.id)   // it came when there was no tab
    try #require(place.side.menu(for: ids[1])).choose("Close Tabs Below")
    #expect(try await waitFor { place.tabs.pages.map(\.id) == [empty] + ids[..<2] })
    #expect(place.side.menu(for: ids[1])?.item(withTitle: "Close Tabs Below")?.isEnabled == false)
}

// MARK: a site's own space

@MainActor @Test func aSitesLinksOpenInItsSpace() async throws {
    let (_, main, place, tab) = try await browser()
    defer { main.window?.orderOut(nil) }
    let home = place.all.current, link = "http://work.example/a"
    let before = NSMenu()
    place.addRule(to: before, for: link)
    #expect(before.words.isEmpty)   // there is only one space
    place.all.add("Work")
    let work = place.all.current
    place.all.current = home
    let menu = NSMenu()
    place.addRule(to: menu, for: link)
    #expect(menu.words == ["Always Open work.example In"])
    let spaces = try #require(menu.items[0].submenu)
    #expect(spaces.words == ["Home", "Work", "-", "Wherever I Am"] && spaces.items[3].state == .on)
    try spaces.choose("Work")
    #expect(place.all.rule(for: "https://docs.work.example") == work)

    place.follow(link, from: tab, inFront: false)
    #expect(place.all.current == home && place.all.spaces[1].tabs.pages.map(\.address) == [link])
    place.openNew(.visited("http://work.example/typed", title: ""))
    #expect(place.all.current == work && place.tabs[place.tabs.front]?.address == "http://work.example/typed")
    #expect(place.ruled(link) == nil)   // already there
    #expect(place.ruled("http://other.example") == nil)
    #expect(place.ruled(link, tab) == work)

    let sites = place.side.sitesMenu(of: work)
    #expect(sites.words == ["work.example", "-", "Add Site…"])
    try sites.choose("work.example")
    #expect(place.all.rule(for: link) == nil)
    place.all.rule(link, to: work)
    place.newPrivateTab()
    #expect(place.ruled(link) == nil)   // a private link stays private
}

/// A click on a link to such a site leaves the page where it is.
@MainActor @Test func aClickedLinkGoesToItsSitesSpace() async throws {
    final class Click: WKNavigationAction {
        let to: URLRequest, answers: [String: Bool]
        init(_ to: String, sent: Bool = false, users: Bool = true) {
            self.to = URLRequest(url: URL(string: to) ?? URL(fileURLWithPath: "/"))
            answers = ["_isRedirect": sent, "_isUserInitiated": users]
            super.init()
        }
        override var request: URLRequest { to }
        override var navigationType: WKNavigationType { .linkActivated }
        override var modifierFlags: NSEvent.ModifierFlags { [] }
        override var buttonNumber: Int { 0 }
        override var targetFrame: WKFrameInfo? { nil }
        override func responds(to selector: Selector!) -> Bool { true }
        override func value(forKey key: String) -> Any? { answers[key] ?? super.value(forKey: key) }
    }
    let (_, main, place, tab) = try await browser()
    defer { main.window?.orderOut(nil) }
    let home = place.all.current
    place.all.add("Work")
    let work = place.all.current
    place.all.current = home
    place.all.rule("work.example", to: work)
    #expect(!place.takes(Click("http://other.example/a"), from: tab))
    #expect(!place.takes(Click("http://work.example/login", sent: true), from: tab))   // a sign-in passing through
    #expect(!place.takes(Click("http://work.example/a", users: false), from: tab))   // the page's own script
    #expect(place.all.current == home)
    #expect(place.takes(Click("http://work.example/a"), from: tab))
    #expect(place.all.current == work && place.tabs[place.tabs.front]?.address == "http://work.example/a")
    #expect(place.all.spaces[0].tabs.pages.contains { $0.address == "http://127.0.0.1:9/here" })

    // Its page that stands in another space goes on there.
    place.all.current = home
    place.all.rule(tab.uri, to: work)
    #expect(!place.takes(Click("http://127.0.0.1:9/here#more"), from: tab) && place.all.current == home)
}

/// So does an address typed over a page's. A tab opened only to type it goes.
@MainActor @Test func aTypedAddressGoesToItsSitesSpace() async throws {
    let (_, main, place, tab) = try await browser()
    defer { main.window?.orderOut(nil) }
    let home = place.all.current
    place.all.add("Work")
    let work = place.all.current
    place.all.current = home
    place.all.rule("127.0.0.1:8", to: work)
    let before = place.tabs.pages
    tab.address.stringValue = "http://127.0.0.1:8/typed"
    tab.go()
    #expect(place.all.current == work && place.tabs[place.tabs.front]?.address == "http://127.0.0.1:8/typed")
    #expect(place.all.spaces[0].tabs.pages == before)

    place.all.current = home
    let blank = place.tabs.open(PlaceTabs.blank)
    #expect(try await waitFor { place.live[blank] != nil })
    place.go("http://127.0.0.1:8/more")
    #expect(place.all.current == work && place.all.spaces[0].tabs[blank] == nil)
}

// MARK: the inspector

/// It opens under the page, which gives it room and takes it back: Kelp's layout used to put the page over it.
@MainActor @Test(.timeLimit(minutes: 2)) func theInspectorStandsUnderThePage() async throws {
    let (_, main, _, tab) = try await browser()
    defer { main.window?.orderOut(nil) }
    let window = try #require(main.window), stage = try #require(tab.web.superview as? PageStage)
    let body = try #require(stage.superview)
    window.layoutIfNeeded()
    #expect(!tab.inspectorShows && stage.frame == body.bounds && tab.web.frame == stage.bounds)
    func isApart() throws -> Bool {
        window.layoutIfNeeded()
        let inspector = try #require(body.subviews.first { $0 is WKWebView })
        return !inspector.frame.intersects(stage.frame) && tab.web.frame == stage.bounds
            && inspector.frame.height + stage.frame.height == body.bounds.height
    }
    tab.toggleInspector()
    #expect(try await waitFor(40) { tab.inspectorShows && body.subviews.contains { $0 is WKWebView } })
    #expect(try isApart())
    window.setContentSize(NSSize(width: 1100, height: 840))
    #expect(try await waitFor { try isApart() })
    tab.toggleInspector()
    #expect(try await waitFor(20) { !tab.inspectorShows && stage.frame == body.bounds })
}
