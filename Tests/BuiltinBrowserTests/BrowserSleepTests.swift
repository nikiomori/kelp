import AppKit
import Core
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// Hidden pages sleep: which do and when, what a page is when it opens again, and what keeps one awake.

/// A main window (never put on screen) with two groups, "a" in front holding a tab for each of `pages`, local files
/// `<name>.html` taller than the pane. Each was shown in turn, so the last is in front.
@MainActor private final class Pages {
    let app: AppModel, main: MainWindowController, folder: URL
    private(set) var tabs: [TabRef] = []
    init(_ names: [String]) async throws {
        _ = testHome
        app = AppModel(builtins: Builtins.tested)
        app.extensions.reload()
        main = MainWindowController(app: app)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("kelp-sleep-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        app.repos = [Repo(id: "r1", name: "Atlas", path: folder.path)]
        app.worktrees = ["a", "b"].map { Worktree(id: $0, repoId: "r1", branch: $0, path: folder.path + "/" + $0) }
        app.workbench.show(workspace: "a")
        for name in names {
            let html = "<title>\(name)</title><body style='height:5000px'><textarea></textarea><p>\(name)"
            let file = folder.appendingPathComponent(name + ".html")
            try html.write(to: file, atomically: true, encoding: .utf8)
            area.open("preview:" + file.path)
            tabs = area.layout.allTabs
            _ = try await loaded(tabs.count - 1)
        }
    }
    var area: EditorArea { main.editors.area("a")! }
    var sleep: PageSleep { PageSleep.of(app) }
    func tab(_ index: Int) -> BrowserTab? { area.contents[tabs[index].id] as? BrowserTab }
    /// The tab, once its page has loaded.
    func loaded(_ index: Int) async throws -> BrowserTab {
        #expect(try await waitFor { self.tab(index).map { $0.page.url != nil && !$0.web.isLoading } == true })
        return try #require(tab(index))
    }
    /// Which of the tabs are built, after `minutes` more.
    func awake(after minutes: Double) -> [Bool] {
        sleep.check(now: Date().addingTimeInterval(minutes * 60))
        return areAwake
    }
    var areAwake: [Bool] { tabs.indices.map { tab($0) != nil } }
    /// Whether those are, once the pages have been asked.
    func awake(after minutes: Double, _ want: [Bool]) async throws -> Bool {
        sleep.check(now: Date().addingTimeInterval(minutes * 60))
        return try await waitFor { areAwake == want }
    }
    func done() {
        main.window?.orderOut(nil)
        do { try FileManager.default.removeItem(at: folder) } catch { Issue.record(error) }
    }
}

@MainActor private func run(_ script: String, _ tab: BrowserTab) async throws -> Any? {
    try await tab.web.callAsyncJavaScript(script, contentWorld: BrowserTab.world)
}
/// Types as a person does: the page gets a trusted `input` event.
private let typing = "document.querySelector('textarea').focus(); document.execCommand('insertText', false, 'Hello')"

extension OneAtATime {
    /// The page hidden longest sleeps after five minutes, and the last two hidden stay. Its process goes, its tab and
    /// its row keep its name, and a click opens it where it was scrolled, with its history.
    @Test func aPageHiddenForLongSleepsAndOpensAsItWas() async throws {
        let pages = try await Pages(["One", "Two", "Three", "Four"])
        defer { pages.done() }
        let id = pages.tabs[0].id
        var process: pid_t = 0
        weak var old: BrowserTab?
        do {
            let one = try await pages.loaded(0)
            one.web.loadFileURL(
                pages.folder.appendingPathComponent("Two.html"), allowingReadAccessTo: pages.folder)
            #expect(try await waitFor { one.web.title == "Two" && !one.web.isLoading })
            let before = one.web.interactionState as? Data
            _ = try await run("scrollTo(0, 900)", one)
            #expect(try await waitFor { one.web.interactionState as? Data != before })   // WebKit notes it a moment later
            process = try #require(one.webProcess)
            old = one
        }
        #expect(pages.awake(after: 4) == [true, true, true, true])
        #expect(try await pages.awake(after: 6, [false, true, true, true]))
        #expect(try await waitFor { old == nil && kill(process, 0) != 0 })
        let look = try #require(pages.app.workbench.pageLooks[id])
        #expect(look.asleep && look.title == "One.html" && look.weight == nil)
        #expect(pages.area.placeholder(pages.tabs[0]).title == "One.html")

        pages.area.select(id)
        let again = try await pages.loaded(0)
        #expect(try await waitFor { again.web.title == "Two" })   // WebKit says the title a moment after the load
        #expect(again.web.canGoBack)
        #expect(try await run("return scrollY", again) as? Double == 900)
        #expect(pages.app.workbench.pageLooks[id]?.asleep == false)
    }

    /// A hidden page whose process ends (WebKit ends the oldest once 400 are open) opens again as it is seen, not at
    /// once: that would end the next one, and so on round all of them.
    @Test func aHiddenPageThatQuitOpensAgainOnceItIsSeen() async throws {
        let pages = try await Pages(["One", "Two"])
        defer { pages.done() }
        let one = try await pages.loaded(0), process = try #require(one.webProcess)
        #expect(!one.onScreen)
        kill(process, SIGKILL)
        #expect(try await waitFor { one.asked.quit })
        await mainActorTurns()
        #expect(!one.web.isLoading && one.webProcess == nil && one.asked.crashes.isEmpty)
        pages.area.select(pages.tabs[0].id)
        #expect(try await waitFor { one.web.title == "One" && !one.web.isLoading && !one.asked.quit })
    }

    /// A closed tab of the browser lets go of its page, whose process ends.
    @Test func aClosedTabLetsItsPageGo() async throws {
        let rig = try AskRig()
        defer { rig.window.orderOut(nil) }
        weak var page: BrowserTab?
        var process: pid_t = 0
        do {
            let tab = try #require(rig.place.open("about:blank"))
            tab.web.loadHTMLString("<title>Tide</title>", baseURL: URL(string: "https://tide.example/"))
            #expect(try await waitFor(40) { tab.page.title == "Tide" })
            (page, process) = (tab, try #require(tab.webProcess))
            rig.place.close(tab)
        }
        #expect(try await waitFor(20) { page == nil && kill(process, 0) != 0 })
    }

    /// A Mac short of memory puts every hidden page to sleep, the last two hidden as well.
    @Test func shortOfMemoryEveryHiddenPageSleeps() async throws {
        let pages = try await Pages(["One", "Two", "Three"])
        defer { pages.done() }
        pages.sleep.sleepAll()
        #expect(try await waitFor { pages.tabs.indices.map { pages.tab($0) != nil } == [false, false, true] })
    }

    /// Tabs opened behind that nobody looked at yet sleep too, but for the last two and one that still loads.
    @Test(.timeLimit(minutes: 1)) func tabsOpenedBehindSleep() async throws {
        let (server, address) = try await serving(slow: "GET /slow") {
            $0.contains("GET /slow") ? "" : http("<title>Tide</title>")
        }
        let rig = try AskRig(), place = rig.place, paths = ["/slow", "/one", "/two", "/three"]
        defer {
            server.cancel()
            rig.window.orderOut(nil)
            for path in paths { BrowserHistory.forget(address + path) }
        }
        let ids = paths.compactMap { place.open(address + $0, from: rig.tab, inFront: false).flatMap(place.id) }
        #expect(
            try await waitFor {
                ids.dropFirst().allSatisfy {
                    place.tabs[$0]?.title == "Tide" && place.live[$0]?.web.isLoading == false
                }
            })
        func awake(after minutes: Double) -> [Bool] {
            PageSleep.of(rig.app).check(now: Date().addingTimeInterval(minutes * 60))
            return ids.map { place.live[$0] != nil }
        }
        #expect(awake(after: 4) == [true, true, true, true])
        #expect(try await waitFor { awake(after: 6) == [true, false, true, true] })   // each is asked first
        #expect(place.tabs[ids[1]]?.title == "Tide" && place.loaded.contains(ids[1]))   // it opens as it was
    }

    /// Never is never, and a page that has something to lose stays, whatever the time.
    @Test func aPageWithSomethingToLoseStaysAwake() async throws {
        let pages = try await Pages(["One", "Two", "Three", "Four"])
        defer { pages.done() }
        let tab = try await pages.loaded(0)
        let reasons: [(String, (Bool) -> Void)] = [
            ("plays", { tab.heard.playing = $0 }), ("design", { tab.designOn = $0 }),
            ("opened by a page", { tab.holds.opener = $0 }), ("a form's answer", { tab.holds.posted = $0 }),
            ("downloads", { tab.downloadDecided = $0 ? Date() : nil }),
            ("never", { pages.app.settings.apply($0 ? [SettingKeys.sleepPages.key: 0] : [:]) })
        ]
        for (reason, set) in reasons {
            set(true)
            #expect(pages.awake(after: 6)[0], "\(reason)")
            set(false)
        }
        tab.watch()   // an agent has it
        #expect(pages.awake(after: 60)[0])
        tab.drive = nil
        #expect(try await pages.awake(after: 120, [false, true, true, true]))
    }

    /// Typed text keeps a page awake until it is sent or taken out.
    @Test func typedTextKeepsAPageAwake() async throws {
        let pages = try await Pages(["One", "Two", "Three", "Four"])
        defer { pages.done() }
        let tab = try await pages.loaded(0)
        _ = try await run(typing, tab)
        #expect(try await waitFor { !tab.holds.typed.isEmpty })
        #expect(tab.staysAwake)
        #expect(await tab.holdsText(in: tab.holds.typed[0]))
        _ = try await run("document.querySelector('textarea').value = ''", tab)
        #expect(await !tab.holdsText(in: tab.holds.typed[0]))
        #expect(pages.awake(after: 60)[0])   // its page is asked first
        #expect(try await waitFor { pages.tab(0) == nil })
    }

    /// A page that would ask before it is left, as one that sends a file does, stays awake without a question.
    @Test func aPageThatWouldAskStaysAwake() async throws {
        let pages = try await Pages(["One", "Two", "Three", "Four"])
        defer { pages.done() }
        let tab = try await pages.loaded(0)
        // WebKit asks only a page the user did something on. The text is gone again.
        _ = try await run(typing + "; document.querySelector('textarea').value = ''", tab)
        #expect(try await waitFor { !tab.holds.typed.isEmpty })
        _ = try await tab.web.evaluateJavaScript("onbeforeunload = e => e.preventDefault(); 0")
        #expect(await !tab.losesNothing())
        #expect(pages.awake(after: 60)[0])
        for _ in 1...3 { _ = try await run("return 0", tab) }   // it has said by then that its text is gone
        #expect(try await waitFor { !tab.asked.leaving.decides })
        #expect(pages.areAwake[0] && pages.main.window?.attachedSheet == nil)

        _ = try await tab.web.evaluateJavaScript("onbeforeunload = null; 0")
        #expect(try await pages.awake(after: 120, [false, true, true, true]))
    }

    /// The page in front of a group off screen sleeps too. Nothing that redraws the hidden group wakes it; showing the
    /// group does.
    @Test func aHiddenGroupsPageWakesOnlyWhenTheGroupShows() async throws {
        let pages = try await Pages(["One"])
        defer { pages.done() }
        pages.app.workbench.show(workspace: "b")
        pages.sleep.sleepAll()
        #expect(try await waitFor { pages.tab(0) == nil })
        pages.area.groupViews.keys.forEach(pages.area.refreshGroup)
        #expect(pages.tab(0) == nil && pages.app.workbench.pageLooks[pages.tabs[0].id]?.asleep == true)
        pages.app.workbench.show(workspace: "a")
        #expect(try await pages.loaded(0).view.superview != nil)
    }

    /// Closing a sleeping page's tab forgets it.
    @Test func aSleepingPagesTabClosesForGood() async throws {
        let pages = try await Pages(["One", "Two"])
        defer { pages.done() }
        pages.sleep.sleepAll()
        #expect(try await waitFor { pages.tab(0) == nil })
        #expect(await pages.area.closeTabAsking(pages.tabs[0].id))
        #expect(pages.app.workbench.asleep.isEmpty && pages.app.workbench.pageLooks[pages.tabs[0].id] == nil)
    }
}

/// A page that answers a form is marked so as it loads, since opening it again would send the form again. The next page
/// isn't.
@MainActor @Test func aFormsAnswerIsKnown() async throws {
    _ = testHome
    let tab = BrowserTab(uri: "about:blank", app: AppModel())
    var order = URLRequest(url: try #require(URL(string: "http://localhost/order")))
    order.httpMethod = "POST"
    tab.web.loadSimulatedRequest(order, responseHTML: "<title>Thanks</title>")
    #expect(try await waitFor { tab.page.title == "Thanks" })
    #expect(tab.holds.posted && tab.staysAwake)
    tab.web.loadSimulatedRequest(
        URLRequest(url: try #require(URL(string: "http://localhost/shop"))), responseHTML: "<title>Shop</title>")
    #expect(try await waitFor { tab.page.title == "Shop" && !tab.web.isLoading && !tab.staysAwake })
}

/// Past the limit in Settings the line under the bar says what the page weighs. Open Again brings the page back, in a
/// new process. An agent's page too: it keeps its tab and its cookies.
@MainActor @Test(arguments: ["about:blank", TabURI.agentPage("about:blank")])
func aPagePastTheLimitOpensAgainInANewProcess(uri: String) async throws {
    _ = testHome
    let app = AppModel(), tab = BrowserTab(uri: uri, app: app), folder = FileManager.default.temporaryDirectory
    let file = folder.appendingPathComponent("kelp-growth-\(UUID().uuidString).html")
    try "<title>Shop</title>".write(to: file, atomically: true, encoding: .utf8)
    tab.web.loadFileURL(file, allowingReadAccessTo: folder)
    #expect(try await waitFor { tab.page.title == "Shop" && !tab.web.isLoading })
    tab.onScreen = true
    tab.readings.memory = 213 * 1_048_576
    #expect(tab.weight == "210 MB" && tab.tooBig == nil)
    tab.readings.memory = 1_640 * 1_048_576
    #expect(tab.tooBig == "1.6 GB")
    #expect(try await waitFor { tab.growth.words == ["1.6 GB"] })
    let inBrowser = BrowserTab(uri: uri, app: app, home: BrowserPlace(app))   // a large site is no fault there
    inBrowser.web.loadFileURL(file, allowingReadAccessTo: folder)
    #expect(try await waitFor { inBrowser.page.title == "Shop" && !inBrowser.web.isLoading })
    (inBrowser.onScreen, inBrowser.readings.memory) = (true, 1_640 * 1_048_576)
    #expect(inBrowser.weight == "1.6 GB" && inBrowser.tooBig == nil)
    app.settings.apply([SettingKeys.bigPage.key: 2])
    #expect(tab.tooBig == nil)
    #expect(try await waitFor { tab.growth.words.isEmpty })

    let old = try #require(tab.webProcess)
    tab.openAgain()
    #expect(try await waitFor(40) { tab.webProcess.map { $0 != old } == true && tab.web.title == "Shop" })
    #expect(tab.reopening == nil && tab.page.url?.lastPathComponent == file.lastPathComponent)
}
