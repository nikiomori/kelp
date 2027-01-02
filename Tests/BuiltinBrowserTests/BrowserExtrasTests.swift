import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

@MainActor private func browser() throws -> (AppModel, MainWindowController, BrowserPlace) {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    let main = MainWindowController(app: app)
    app.repos = [Repo(id: "r1", name: "Atlas", path: "/tmp/atlas")]
    app.worktrees = [Worktree(id: "a", repoId: "r1", branch: "a", path: "/tmp/atlas/a")]
    app.workbench.show(workspace: "a")
    let place = try app.workbench.openBrowser()
    place.restore()
    return (app, main, place)
}

// MARK: links from other apps

@MainActor @Test func aLinkFromAnotherAppOpensInTheBrowser() throws {
    let (app, main, place) = try browser()
    app.workbench.see(.chats)
    app.workbench.open(fromApp: "about:blank#one")
    #expect(app.workbench.inPlace && place.tabs.pages.count == 1)   // the empty tab takes it
    let home = place.all.current
    place.all.add("Work")
    let work = place.all.current
    place.all.rule("https://github.com/kelp", to: work)
    place.all.current = home
    app.workbench.open(fromApp: "https://gist.github.com/x")
    #expect(place.all.current == work && place.frontPage?.address.stringValue == "https://gist.github.com/x")
    main.window?.orderOut(nil)
}

/// With the browser off, a link sent to Kelp goes to another browser. Handed to the Mac it would come back for ever.
@MainActor @Test func aLinkFromAnotherAppLeavesKelpWithTheBrowserOff() throws {
    let (app, main, _) = try browser(), was = PreviewLinks.handToBrowser
    var handed: [String] = []
    PreviewLinks.handToBrowser = { url, browser in
        handed.append(url.absoluteString)
        #expect(Bundle(url: browser)?.bundleIdentifier?.hasPrefix("dev.kelp.app") != true)
    }
    defer {
        PreviewLinks.handToBrowser = was
        main.window?.orderOut(nil)
    }
    app.workbench.see(.chats)
    app.settings.apply([SettingKeys.disabledExtensions.key: .array(["kelp.browser"])])
    app.extensions.reload()
    app.workbench.open(fromApp: "https://news.example/tides")
    #expect(handed == ["https://news.example/tides"])
}

@Test func aSitesLinksGoToTheSpaceItsRuleNames() {
    var all = PlaceSpaces()
    let home = all.current
    all.add("Work")
    let work = all.current
    all.rule("https://x.com/a", to: work)
    #expect(all.rule(for: "https://docs.x.com/b") == work && all.rule(for: "https://notx.com") == nil)
    #expect(all.rule(for: "about:blank") == nil)
    all.rule("https://docs.x.com", to: home)   // the same site: one rule, the newest
    #expect(all.rule(for: "https://x.com") == home)
    all.rule("https://x.com/c", to: nil)
    #expect(all.rule(for: "https://x.com") == nil)
    all.rule("x.com", to: work)
    all.remove(work)
    #expect(all.rule(for: "https://x.com") == nil)
}

/// Kelp as the Mac's browser would send a page's "Open in Browser" to itself.
@MainActor @Test(arguments: [("chrome", "chrome"), ("kelp", "safari"), ("dev", "safari"), (nil, "safari")])
func aPageGoesToAnotherBrowserThanKelp(usual: String?, goes: String) {
    let ids = [
        "chrome": "com.google.Chrome", "safari": "com.apple.Safari", "kelp": "dev.kelp.app", "dev": "dev.kelp.app.dev"
    ]
    func url(_ name: String) -> URL { URL(fileURLWithPath: "/x/\(name).app") }
    let all = ["dev", "chrome", "kelp", "safari"].map(url)
    let other = PreviewLinks.other(than: usual.map(url), among: all) {
        ids[$0.deletingPathExtension().lastPathComponent]
    }
    #expect(other == url(goes))
}

// MARK: pinned tabs

@Test func aPinnedTabClosesBackToWhereItWasPinned() throws {
    var tabs = PlaceTabs()
    let mail = tabs.open("https://mail.x"), other = tabs.open("https://a.x")
    tabs.pin(mail)
    tabs.front = mail
    tabs.pages[0].address = "https://mail.x/inbox/7"   // pinned, it stands over the other
    tabs.rest(mail)
    #expect(tabs[mail]?.address == "https://mail.x" && tabs[mail]?.pinned == true && tabs.front == other)
    tabs.close(other)
    tabs.rest(mail)
    #expect(tabs.pages.count == 2 && tabs[tabs.front]?.address == PlaceTabs.blank)
}

@MainActor @Test func commandWLetsGoOfAPinnedPageAndKeepsItsTab() async throws {
    let (app, main, place) = try browser()
    let first = place.tabs.open("about:blank#mail")
    #expect(try await waitFor(40) { place.live[first] != nil })
    place.tabs.pin(first)
    place.run("editor.closeTab")
    #expect(try await waitFor { place.live[first] == nil })
    #expect(place.tabs[first]?.pinned == true && place.tabs.front != first)
    place.run("editor.closeTab")   // a tab that isn't pinned goes
    #expect(try await waitFor { place.tabs.pages.map(\.id) != [first] || place.tabs.front == first })
    _ = app
    main.window?.orderOut(nil)
}

@MainActor
@Test(arguments: [
    ("Whale - Wikipedia", "Whale - Wikipedia"), ("a/b: c", "a-b- c"), ("..hidden", "hidden"), (" . ", "Page"),
    (String(repeating: "x", count: 300), String(repeating: "x", count: 100))
])
func aPagesTitleNamesItsFile(title: String, name: String) {
    #expect(BrowserTab.fileName(title) == name)
}

/// ⌘F on a page says how many there are and which one is shown, forth, back and round.
@MainActor @Test(.timeLimit(minutes: 1)) func findSaysWhichOfHowMany() async throws {
    let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300)), over = NSView(frame: web.frame)
    let window = NSWindow(contentRect: web.frame, styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = over
    over.addSubview(web)
    web.loadHTMLString("<title>t</title><p>Tide, <b>ti</b>de and TIDE. <span hidden>tide</span></p>", baseURL: nil)
    #expect(try await waitFor(40) { web.title == "t" && !web.isLoading })
    let find = WebFind(web: web, world: .defaultClient, over: over) {}
    find.perform(.showFindPanel)
    let card = try #require(over.allSubviews(of: FindCard.self).first)
    card.begin("tide")
    #expect(try await waitFor { card.total == 3 && card.selected == 0 })   // also across bold, not what is hidden
    find.perform(.next)
    #expect(try await waitFor { card.selected == 1 })
    for index in [0, 2] {
        find.perform(.previous)
        #expect(try await waitFor { card.selected == index })
    }
    card.begin("moon")
    #expect(try await waitFor { card.total == 0 })
}
