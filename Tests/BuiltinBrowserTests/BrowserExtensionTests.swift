import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WebKit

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

func extensionFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ext-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let manifest = """
        {"manifest_version": 3, "name": "Marker", "version": "1.0", "description": "x",
         "permissions": ["tabs", "storage"], "action": {"default_title": "Mark"},
         "options_ui": {"page": "options.html"},
         "background": {"service_worker": "back.js"},
         "content_scripts": [{"matches": ["*://*/*"], "js": ["mark.js"], "run_at": "document_end"}]}
        """
    try manifest.write(to: folder.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
    try "document.documentElement.dataset.marked = 'yes'".write(
        to: folder.appendingPathComponent("mark.js"), atomically: true, encoding: .utf8)
    try "<title>Its options</title>".write(
        to: folder.appendingPathComponent("options.html"), atomically: true, encoding: .utf8)
    try "".write(to: folder.appendingPathComponent("back.js"), atomically: true, encoding: .utf8)
    return folder
}

@MainActor @Test func anExtensionWorksOnTheBrowsersPages() async throws {
    guard #available(macOS 15.4, *) else { return }
    let (app, main, place) = try browser()
    let all = WebExtensions.of(app), folder = try extensionFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(!place.side.spaces.puzzle.isHidden)   // where the first one is added
    #expect(
        all.menu(from: place.side).items.map(\.title) == [
            "Add an Extension", "Chrome Web Store", "Firefox Add-ons", "From a File…", "", "Extensions Settings…"
        ])
    let read = try await WebExtensions.read(folder)
    #expect(WebExtensions.can(read).contains("every page"))
    let one = AddedExtension(id: "7E57-MARKER", name: "Marker", path: folder.path)
    all.added = [one]
    #expect(try await waitFor { all.running[one.id] != nil || !all.problems.isEmpty })
    #expect(all.problems == [:])
    // What WebKit makes for the extension itself runs in the pages' pool: a new one can stop the main thread for 15 s.
    func pool(_ setup: WKWebViewConfiguration?) -> NSObject? { setup?.value(forKey: "processPool") as? NSObject }
    let shared = try #require(pool(.pooled()))
    #expect(pool(all.running[one.id]?.webViewConfiguration) === shared)
    let tab = try #require(place.frontPage)
    tab.web.loadHTMLString("<p>hello</p>", baseURL: URL(string: "https://a.example"))
    #expect(
        try await waitFor {
            try await tab.web.evaluateJavaScript("document.documentElement.dataset.marked") as? String == "yes"
        })
    #expect(all.menu(from: place.side).items.first?.title == "Mark")
    let options = try #require(all.running[one.id]?.optionsPageURL)
    let page = try #require(place.open(options.absoluteString))   // a page of its own
    #expect(try await waitFor { page.web.title == "Its options" })
    all.turn(one.id, on: false)
    #expect(try await waitFor { all.running.isEmpty })
    #expect(BrowserTab(uri: "about:blank", app: app).web.configuration.webExtensionController == nil)
    main.window?.orderOut(nil)
}

/// One for every page has the web and its own pages, but no file of this Mac's, and says it talks to an app.
@MainActor @Test func anExtensionReachesNoFile() async throws {
    guard #available(macOS 15.4, *) else { return }
    let (app, main, place) = try browser()
    let all = WebExtensions.of(app), folder = try extensionFolder()
    defer {
        try? FileManager.default.removeItem(at: folder)
        main.window?.orderOut(nil)
    }
    let manifest = folder.appendingPathComponent("manifest.json")
    let words = try String(contentsOf: manifest, encoding: .utf8)
        .replacingOccurrences(of: "*://*/*", with: "<all_urls>\", \"file:///*")
        .replacingOccurrences(of: "\"storage\"", with: "\"nativeMessaging\"")
    try words.write(to: manifest, atomically: true, encoding: .utf8)
    #expect(WebExtensions.can(try await WebExtensions.read(folder)).contains("talk to its app"))
    let one = AddedExtension(id: "7E57-FILES", name: "Files", path: folder.path)
    all.added = [one]
    #expect(try await waitFor { all.running[one.id] != nil || !all.problems.isEmpty })
    let context = try #require(all.running[one.id]), options = try #require(context.optionsPageURL)
    let file = manifest.absoluteURL, web = try #require(URL(string: "https://a.example/"))
    #expect(context.hasAccess(to: web) && !context.hasAccess(to: file))
    for (url, may) in [
        (web, true), (options, true), (URL(string: "about:blank"), true), (file, false),
        (URL(string: "webkit-extension://another/page.html"), false), (URL(string: "javascript:alert(1)"), false)
    ] {
        let url = try #require(url)
        #expect(((try? WebExtensions.check(url, for: context)) != nil) == may, "\(url)")
    }
    let page = try #require(place.frontPage)
    await #expect(throws: URLError.self) { try await page.loadURL(file, for: context) }
}

/// A list a newer Kelp wrote isn't written over, and its extensions are back once it can be read.
@MainActor @Test(.timeLimit(minutes: 1)) func aListThatCantBeReadIsKept() async throws {
    guard #available(macOS 15.4, *) else { return }
    let key = WebExtensions.key, aside = key + ".unread", newer = JSONValue.string("newer")
    func recalled(_ state: [String: JSONValue]) async throws -> (WebExtensions, AppRig) {
        let rig = try await AppRig()
        await rig.app.uiState.load()
        for (key, value) in state { rig.app.uiState[key] = value }
        let all = WebExtensions.of(rig.app)
        all.recall()
        return (all, rig)
    }
    let mine = AddedExtension(id: "mine", name: "Mine", path: "/tmp/mine"),
        theirs = AddedExtension(id: "theirs", name: "Theirs", path: "/tmp/theirs")
    let (all, rig) = try await recalled([key: newer])
    all.added = [mine]
    #expect(rig.app.uiState[aside] == newer)
    rig.done()
    let (later, then) = try await recalled([key: try .from([mine]), aside: try .from([theirs])])
    #expect(later.added.map(\.id) == ["theirs", "mine"] && then.app.uiState[aside] == nil)
    then.done()
}

/// On an extension's page in a store, the page's bar has Add to Kelp, until the extension is here.
@MainActor @Test func aStoresPageOffersItsExtension() async throws {
    guard #available(macOS 15.4, *) else { return }
    let (app, main, place) = try browser()
    defer { main.window?.orderOut(nil) }
    app.workbench.see(.chats)
    ExtensionStores.open("about:blank#store", app)
    #expect(app.workbench.inPlace && place.tabs[place.tabs.front]?.address.hasPrefix(PlaceTabs.blank) == true)
    let tab = try #require(place.frontPage), button = tab.placeBar.get
    #expect(button.isHidden)
    func go(_ address: String) {
        tab.web.loadHTMLString("<p>Store</p>", baseURL: URL(string: address))
    }
    go("https://addons.mozilla.org/en-US/firefox/addon/marker/")
    #expect(try await waitFor { !button.isHidden })
    go("https://addons.mozilla.org/en-US/firefox/extensions/")
    #expect(try await waitFor { button.isHidden })
    go("https://addons.mozilla.org/en-US/firefox/addon/marker/")
    #expect(try await waitFor { !button.isHidden })
    WebExtensions.of(app).added = [.init(id: "A", name: "Marker", path: "/nowhere", on: false, source: "marker")]
    #expect(try await waitFor { button.isHidden })
}

@Test(arguments: [
    (
        "https://chromewebstore.google.com/detail/ublock-origin-lite/ddkjiahejlhfcafbddmgiahcphecmpfh?hl=en",
        "ddkjiahejlhfcafbddmgiahcphecmpfh", "clients2.google.com"
    ),
    (
        "https://chromewebstore.google.com/detail/ddkjiahejlhfcafbddmgiahcphecmpfh/reviews",
        "ddkjiahejlhfcafbddmgiahcphecmpfh", "clients2.google.com"
    ),
    ("https://addons.mozilla.org/de/firefox/addon/ublock-origin/reviews/", "ublock-origin", "addons.mozilla.org"),
    ("https://addons.mozilla.org/firefox/addon/a%2F..%2Fb/", "a%2F%2E%2E%2Fb", "addons.mozilla.org"),
    ("https://addons.mozilla.org/firefox/addon/", nil, nil),
    ("https://chromewebstore.google.com/category/extensions", nil, nil),
    ("http://addons.mozilla.org/firefox/addon/ublock-origin/", nil, nil),
    ("https://addons.mozilla.org.evil.example/firefox/addon/ublock-origin/", nil, nil)
])
func anExtensionsPageNamesItsPackage(address: String, id: String?, host: String?) {
    let found = ExtensionStores.package(at: URL(string: address))
    #expect(found?.id == id && found?.url.host == host)
}

@Test func aPackagesExtensionIsFoundInIt() throws {
    let zip = Data([0x50, 0x4B, 0x03, 0x04, 1, 2])
    #expect(try WebExtensionFiles.unwrapped(zip) == zip)
    #expect(try WebExtensionFiles.unwrapped(Data("Cr24".utf8) + Data([3, 0, 0, 0, 9]) + zip) == zip)
    #expect(throws: (any Error).self) { try WebExtensionFiles.unwrapped(Data("Cr24nothing".utf8)) }
    let folder = try extensionFolder(),
        outer = folder.deletingLastPathComponent().appendingPathComponent("o-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: outer) }
    try FileManager.default.createDirectory(at: outer, withIntermediateDirectories: true)
    #expect(WebExtensionFiles.root(outer) == nil)
    try FileManager.default.moveItem(at: folder, to: outer.appendingPathComponent("inside"))
    #expect(WebExtensionFiles.root(outer)?.lastPathComponent == "inside")
}

@Test func theSafariExtensionsOfAppsAreFound() throws {
    let apps = FileManager.default.temporaryDirectory.appendingPathComponent("apps-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: apps) }
    for (app, point) in [("Vault", "com.apple.Safari.web-extension"), ("Notes", "com.apple.widget-extension")] {
        let inside = apps.appendingPathComponent("\(app).app/Contents/PlugIns/x.appex/Contents")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        let info: NSDictionary = ["NSExtension": ["NSExtensionPointIdentifier": point]]
        try info.write(to: inside.appendingPathComponent("Info.plist"))
    }
    #expect(WebExtensionFiles.installed(in: [apps, URL(fileURLWithPath: "/nowhere")]).map(\.name) == ["Vault"])
}

// MARK: made for another browser

private let asksMuch = """
    const world = chrome.scripting.ExecutionWorld.ISOLATED;
    chrome.notifications.onClicked.addListener(() => {});
    chrome.webNavigation.onHistoryStateUpdated.addListener(() => {});
    // One address and one rule that WebKit refuses, beside good ones.
    chrome.webRequest.onBeforeRequest.addListener(() => {}, { urls: ['ws://*/*', 'https://*/*'] });
    const rule = (id, more) => ({ id, action: { type: 'block' }, condition: { urlFilter: 'ad', ...more } });
    const rules = chrome.declarativeNetRequest.updateSessionRules({ addRules: [
        rule(1), rule(2, { resourceTypes: ['no-such-type'] }), rule(3)
    ] }).then(() => chrome.declarativeNetRequest.getSessionRules()).then(all => all.map(one => one.id).join());
    chrome.contextMenus.create({ id: 'hi', title: 'Say Hi', contexts: ['all'] });
    chrome.runtime.onMessage.addListener((said, from, answer) => {
        const browser = navigator.userAgent.match(/(Chrome|Firefox)\\//)?.[1];
        rules.catch(String).then(
            rules => answer([world, chrome.scripting.ExecutionWorld.MAIN, browser, rules].join(' ')));
        return true;
    });
    """

/// An extension from a store starts with what WebKit lacks filled in, and is told it is in the browser it was made for;
/// its button, its item in the page's menu and its page in the bar are there.
@MainActor
@Test(
    .timeLimit(minutes: 1),
    arguments: [
        ("worker", #""background": {"service_worker": "./deep/back.js"}"#, "Chrome"),
        ("module", #""background": {"service_worker": "deep/back.js", "type": "module"}"#, "Chrome"),
        (
            "fox",
            #""background": {"scripts": ["deep/back.js"]}, "browser_specific_settings": {"gecko": {"id": "a@b.c"}}"#,
            "Firefox"
        )
    ])
func anExtensionMadeForAnotherBrowserRuns(kind: String, background: String, browserName: String) async throws {
    guard #available(macOS 15.4, *) else { return }
    let (app, main, place) = try browser()
    defer { main.window?.orderOut(nil) }
    let from = FileManager.default.temporaryDirectory.appendingPathComponent("made-" + UUID().uuidString)
    try FileManager.default.createDirectory(
        at: from.appendingPathComponent("deep"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: from) }
    let files = [
        "manifest.json": """
        {"manifest_version": 3, "name": "Made", "version": "1.0", "description": "x", \(background),
         // Chrome takes a manifest with comments
         "permissions": ["scripting", "webNavigation", "contextMenus", "tabs", "webRequest", "declarativeNetRequest"],
         "host_permissions": ["*://*/*"],
         "action": {"default_title": "Made", "default_popup": "pop.html"},
         "content_scripts": [{"matches": ["*://*/*"], "js": ["say.js"]}]}
        """,
        "deep/back.js": asksMuch,
        "say.js": "chrome.runtime.sendMessage('?').then(a => document.documentElement.dataset.said = a)",
        "pop.html": "<!doctype html><html><HEAD lang=en><title>Pop</title></HEAD><body>Hello</body></html>"
    ]
    for (name, text) in files {
        try text.write(to: from.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    let all = WebExtensions.of(app), id = "7E57-" + kind
    let kept = try await WebExtensionFiles.keep(from, as: id, app)
    defer { WebExtensionFiles.remove(id) }
    let page = try String(contentsOf: kept.appendingPathComponent("pop.html"), encoding: .utf8)
    #expect(page.contains("<HEAD lang=en><script src=\"/\(ExtensionShim.name)\"></script><title>"))
    all.added = [AddedExtension(id: id, name: "Made", path: kept.path)]
    #expect(try await waitFor { all.running[id] != nil || !all.problems.isEmpty })
    #expect(all.problems == [:])
    let tab = try #require(place.frontPage)
    // WebKit gives a page its scripts a moment after the extension runs: one that was quicker loads again.
    var said: String?, loaded = Date.distantPast
    let answered = try await waitFor {
        if loaded.timeIntervalSinceNow < -4 {
            if let said { print("the page was told \(said), \(all.running[id]?.errors ?? [])") }
            tab.web.loadHTMLString("<p>hello</p>", baseURL: URL(string: "https://a.example"))
            loaded = Date()
        }
        said = try await tab.web.evaluateJavaScript("document.documentElement.dataset.said || 'nothing'") as? String
        return said == "ISOLATED MAIN \(browserName) 1,3"
    }
    #expect(answered, "\(said ?? "nothing") \(all.running[id]?.errors ?? [])")
    let row = tab.placeBar.extensions, menu = NSMenu()
    #expect(try await waitFor { row.arrangedSubviews.map(\.toolTip) == ["Made"] && !row.isHidden })
    let press = try #require(
        NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 0))
    tab.web.willOpenMenu(menu, with: press)
    #expect(menu.items.contains { $0.title == "Say Hi" })
    all.turn(id, on: false)
    #expect(try await waitFor { row.arrangedSubviews.isEmpty && row.isHidden })
}

/// In a store's page Kelp's button stands where the store's own is, which does nothing here, and says how it goes.
@MainActor @Test(.timeLimit(minutes: 1)) func kelpsButtonStandsInTheStoresPage() async throws {
    guard #available(macOS 15.4, *) else { return }
    let (app, main, place) = try browser()
    defer { main.window?.orderOut(nil) }
    let all = WebExtensions.of(app), tab = try #require(place.frontPage)
    let id = "abcdefghijklmnopabcdefghijklmnop"
    // The page gone through before this one is still there, hidden.
    let store = """
        <div style="display: none"><h1>Gone</h1><button disabled>Install</button></div>
        <button disabled id=other>Before</button><h1>Marker</h1><button disabled id=theirs>Install</button>
        """
    func shown() async throws -> String {
        try await tab.web.evaluateJavaScript(
            """
            (() => { const mine = document.getElementById('kelp-get'), theirs = document.getElementById('theirs');
            return [mine?.textContent, mine?.disabled, theirs?.style.display].join('|'); })()
            """) as? String ?? ""
    }
    tab.web.loadHTMLString(store, baseURL: URL(string: "https://chromewebstore.google.com/detail/marker/\(id)"))
    #expect(try await waitFor { try await shown() == "Add to Kelp|false|none" })
    _ = try await tab.web.evaluateJavaScript("document.getElementById('kelp-get').click(); 0")
    #expect(all.coming.isEmpty)   // a script's click adds nothing
    all.coming = [id]
    #expect(try await waitFor { try await shown() == "Adding…|true|none" && !tab.placeBar.get.isEnabled })
    // The store draws its button anew.
    _ = try await tab.web.evaluateJavaScript(
        """
        document.getElementById('kelp-get').remove();
        theirs.outerHTML = '<button disabled id=theirs>Install</button>'; 0
        """
    )
    #expect(try await waitFor { try await shown() == "Adding…|true|none" })
    all.added = [AddedExtension(id: "7E57-STORE", name: "Marker", path: "/nowhere", on: false, source: id)]
    all.coming = []
    #expect(try await waitFor { try await shown() == "Added to Kelp|true|none" && tab.placeBar.get.isHidden })
    all.added = []
    #expect(try await waitFor { try await shown() == "Add to Kelp|false|none" })
}

/// What can't be had from the store adds nothing, and can be tried again.
@MainActor @Test func anExtensionThatDoesntComeAddsNothing() async throws {
    guard #available(macOS 15.4, *) else { return }
    let (app, main, _) = try browser()
    defer { main.window?.orderOut(nil) }
    let all = WebExtensions.of(app)
    await all.add(ExtensionStores.Package(id: "gone", url: URL(fileURLWithPath: "/nowhere.crx")))
    #expect(all.added.isEmpty && all.coming.isEmpty)
}

// MARK: new versions

@Test(arguments: [
    (
        #"<gupdate><app status="ok"><updatecheck codebase="https://a.example/" version="2026.11.2"/></app>"#,
        "2026.11.2"
    ),
    (#"<?xml version="1.0"?><gupdate><app status="error-unknownApplication"/></gupdate>"#, nil),
    (#"{"slug": "a", "current_version": {"id": 1, "version": "1.4"}}"#, "1.4"),
    ("", nil)
])
func aStoreSaysWhichVersionItHas(answer: String, version: String?) {
    #expect(ExtensionStores.version(in: Data(answer.utf8)) == version)
}

/// A new version takes the old one's place under the same id, so what the extension keeps stays. One that asks for more
/// than was agreed to comes only once the user says so.
@MainActor @Test(.timeLimit(minutes: 1)) func anExtensionIsBroughtUpToDate() async throws {
    guard #available(macOS 15.4, *) else { return }
    let (app, main, _) = try browser()
    defer { main.window?.orderOut(nil) }
    let store = "abcdefghijklmnopabcdefghijklmnop", id = "7E57-UPDATE"
    func file(_ data: Data) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("got-" + UUID().uuidString)
        try data.write(to: file)
        return file
    }
    func made(_ version: String, _ permissions: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("made-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manifest = """
            {"manifest_version": 3, "name": "Marker", "version": "\(version)", "description": "x",
             "permissions": [\(permissions)]}
            """
        try Data(manifest.utf8).write(to: folder.appendingPathComponent("manifest.json"))
        return folder
    }
    let first = try made("1.9", #""storage""#), all = WebExtensions.of(app)
    let kept = try await WebExtensionFiles.keep(first, as: id, app)
    defer { WebExtensionFiles.remove(id) }
    all.added = [AddedExtension(id: id, name: "Marker", path: kept.path, source: store)]
    var latest = ("1.9", #""storage""#), asked: [String] = []
    all.fetch = { url in
        asked.append(url.query?.contains("updatecheck") == true ? "version" : "package")
        if asked.last == "version" { return try file(Data("<updatecheck version=\"\(latest.0)\"/>".utf8)) }
        return try made(latest.0, latest.1)   // a folder: a package is unpacked by the daemon
    }
    func runs(_ version: String) async throws -> Bool {
        try await waitFor { all.running[id]?.webExtension.version == version }
    }
    #expect(try await runs("1.9"))
    await all.updateDaily()
    #expect(asked == ["version"])   // the same version isn't fetched

    latest = ("1.10", #""storage""#)
    await all.updateDaily()
    #expect(asked == ["version"])   // once a day
    await all.updateDaily(now: Date().addingTimeInterval(90_000))
    #expect(try await runs("1.10"))
    #expect(all.added.map(\.id) == [id] && all.added.first?.path == kept.path)

    all.stop(id)
    try FileManager.default.moveItem(
        at: kept.appendingPathComponent("manifest.json"), to: kept.appendingPathComponent("away"))
    all.follow()
    #expect(try await waitFor { all.problems[id] != nil })
    try FileManager.default.moveItem(
        at: kept.appendingPathComponent("away"), to: kept.appendingPathComponent("manifest.json"))
    latest = ("1.11", #""storage""#)
    await all.update(asked: false)
    #expect(try await runs("1.11") && all.problems == [:])   // the new version mends it

    latest = ("2.0", #""storage", "cookies", "tabs""#)
    await all.update(asked: false)
    #expect(asked.last == "package" && all.running[id]?.webExtension.version == "1.11")
    let window = try #require(main.window)
    window.makeKeyAndOrderFront(nil)
    let update = Task { await all.update(asked: true) }
    let asking = {
        NSApp.windows.first { window in
            let words = window.attachedSheet?.contentView?.allSubviews(of: NSTextField.self) ?? []
            return words.contains { $0.stringValue.contains("“Marker” asks for more") }
        }
    }
    #expect(try await waitFor { asking() != nil })
    let host = try #require(asking())
    try host.endSheet(#require(host.attachedSheet), returnCode: .alertFirstButtonReturn)
    await update.value
    #expect(try await runs("2.0"))
    let left = try FileManager.default.contentsOfDirectory(atPath: WebExtensionFiles.folder.path)
    #expect(left.filter { $0 != id && !$0.hasPrefix("7E57") } == [])   // no copies are left behind
}
