// What Kelp puts at the start of an extension made for another browser, where WebKit does things otherwise.
import AppKit
import Core
import DesignKit
import JavaScriptCore
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

func extensionFolder(_ manifest: String, _ files: [String: String]) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shim-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (name, text) in files.merging(["manifest.json": manifest], uniquingKeysWith: { one, _ in one }) {
        try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    return folder
}

/// An extension added with an earlier Kelp gets what this one fills in: once, and its own code stays as it was.
@Test(arguments: ["", #", "type": "module""#])
func anExtensionThatIsThereGetsTheNewShim(kind: String) throws {
    let folder = try extensionFolder(
        """
        {"manifest_version": 3, "name": "Old", "version": "1", "background": {"service_worker": "back.js"\(kind)},
         "content_scripts": [{"matches": ["*://*/*"], "js": ["say.js"]},
                             {"matches": ["*://*/*"], "js": ["page.js"], "world": "MAIN"}]}
        """, ["back.js": "its();", "pop.html": "<head></head>"])
    defer { try? FileManager.default.removeItem(at: folder) }
    func read(_ name: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }
    try ExtensionShim.add(to: folder)
    let fresh = try ["back.js", "pop.html", "manifest.json"].map(read), now = try read(ExtensionShim.name)
    // As an earlier Kelp left it: another script, the same places.
    try "old();".write(to: folder.appendingPathComponent(ExtensionShim.name), atomically: true, encoding: .utf8)
    try fresh[0].replacingOccurrences(of: now, with: "old();")
        .write(to: folder.appendingPathComponent("back.js"), atomically: true, encoding: .utf8)
    try ExtensionShim.add(to: folder)
    #expect(try ["back.js", "pop.html", "manifest.json"].map(read) == fresh)
    #expect(try read(ExtensionShim.name) == now)
    #expect(fresh[0].hasSuffix("its();") && !fresh[0].contains("old();"))
    #expect(fresh[2].components(separatedBy: ExtensionShim.pagesName).count == 2)   // not in the page's own world
}

/// What an extension's own scripts name at their top doesn't clash with the shim, which runs before them in the same
/// page.
@Test func theShimLeavesTheScriptsTheirNames() throws {
    let folder = try extensionFolder(#"{"manifest_version": 3, "name": "Named", "version": "1"}"#, [:])
    defer { try? FileManager.default.removeItem(at: folder) }
    try ExtensionShim.add(to: folder)
    let context = try #require(JSContext())
    context.evaluateScript("globalThis.navigator = {}; globalThis.browser = globalThis.chrome = { runtime: {} };")
    context.evaluateScript(
        try String(contentsOf: folder.appendingPathComponent(ExtensionShim.name), encoding: .utf8))
    #expect(context.evaluateScript("browser = 1; browser.runtime !== undefined")?.toBool() == true)
    #expect(context.evaluateScript("const held = 2, api = 3; held + api")?.toInt32() == 5)
    context.exception = nil
    #expect(context.evaluateScript("const browser = 4; browser")?.toInt32() == 4)
    #expect(context.exception == nil)
}

/// Bitwarden's sign-in stopped with "Symbol.dispose is not defined": the names its code was built to find are there in
/// its background and windows, and in its scripts on the web's pages.
@Test(arguments: [ExtensionShim.name, ExtensionShim.pagesName])
func whatIsPutAwayByItselfHasItsNames(script: String) throws {
    let folder = try extensionFolder(#"{"manifest_version": 3, "name": "Named", "version": "1"}"#, [:])
    defer { try? FileManager.default.removeItem(at: folder) }
    try ExtensionShim.add(to: folder)
    let context = try #require(JSContext())
    context.evaluateScript("globalThis.navigator = {};")
    context.evaluateScript(try String(contentsOf: folder.appendingPathComponent(script), encoding: .utf8))
    let kinds = context.evaluateScript(
        "[typeof Symbol.dispose, typeof Symbol.asyncDispose, Symbol.dispose !== Symbol.asyncDispose].join()")
    #expect(kinds?.toString() == "symbol,symbol,true")
}

/// The shim comes first in a page's head, or after its doctype, without which the page is laid out as an old one.
@Test(arguments: [
    ("<!doctype html><HEAD lang=en><p>", "<!doctype html><HEAD lang=en>*<p>"), ("<head><p>", "<head>*<p>"),
    ("<!DOCTYPE html>\n<header>a</header>", "<!DOCTYPE html>*\n<header>a</header>"), ("<p>a", "*<p>a")
])
func theShimComesFirstInAPage(page: String, want: String) {
    let tag = "<script src=\"/\(ExtensionShim.name)\"></script>"
    #expect(ExtensionShim.begun(page) == want.replacingOccurrences(of: "*", with: tag))
}

/// A page in another encoding is left as it is, and the extension gets its shim all the same.
@Test func aPageThatCantBeReadStopsNothing() throws {
    let folder = try extensionFolder(
        #"{"manifest_version": 3, "name": "Old", "version": "1"}"#, ["pop.html": "<head></head>"])
    defer { try? FileManager.default.removeItem(at: folder) }
    let licence = Data([0x3C, 0x70, 0x3E, 0xE9, 0xFF]), file = folder.appendingPathComponent("licence.html")
    try licence.write(to: file)
    try ExtensionShim.add(to: folder)
    #expect(try Data(contentsOf: file) == licence)
    let page = try String(contentsOf: folder.appendingPathComponent("pop.html"), encoding: .utf8)
    #expect(page.contains(ExtensionShim.name))
}

extension OneAtATime {
    /// Runs an extension as one from a store, on a page. Gives its context.
    @available(macOS 15.4, *)
    func runFromStore(_ folder: URL, as id: String, in rig: AskRig) async throws -> WKWebExtensionContext {
        let all = WebExtensions.of(rig.app), kept = try await WebExtensionFiles.keep(folder, as: id, rig.app)
        all.added = [AddedExtension(id: id, name: "Made", path: kept.path)]
        #expect(try await waitFor(40) { all.running[id] != nil || !all.problems.isEmpty })
        #expect(all.problems == [:])
        return try #require(all.running[id])
    }

    /// Proton Pass puts empty stand-ins where its API was, waits for idle moments, and asks whether its window is a
    /// tab; 1Password's background uses parts WebKit doesn't have, and stops at the first.
    @Test(.timeLimit(minutes: 2)) func whatOnlyChromeDoesWorks() async throws {
        guard #available(macOS 15.4, *) else { return }
        let folder = try extensionFolder(
            """
            {"manifest_version": 3, "name": "Made", "version": "1", "background": {"service_worker": "back.js"},
             "permissions": ["tabs", "privacy", "downloads", "management"], "host_permissions": ["*://*/*"],
             "action": {"default_popup": "pop.html"},
             "content_scripts": [{"matches": ["*://*/*"], "js": ["say.js"]}]}
            """,
            [
                "back.js": """
                const api = chrome;
                api.privacy.services.passwordSavingEnabled.get({}).then(now => { api.kelpTold = now.value; });
                api.downloads.onChanged.addListener(() => {});
                api.management.onEnabled.addListener(() => {});
                api.permissions.addHostAccessRequest({ tabId: 1 });
                api.runtime.onMessage.addListener((asked, from, answer) => { answer('heard ' + asked); });
                globalThis.chrome = globalThis.browser = {};
                """,
                "say.js": """
                requestIdleCallback(() => chrome.runtime.sendMessage('it').then(
                    said => { document.documentElement.dataset.said = said; }));
                """,
                "pop.html": "<title>Pop</title><script src=\"pop.js\"></script>",
                "pop.js": """
                chrome.tabs.getCurrent().then(
                    tab => { document.title = tab === undefined ? 'no tab' : 'tab ' + JSON.stringify(tab); });
                """
            ])
        let rig = try AskRig(), id = "7E57-CHROME"
        defer {
            WebExtensions.of(rig.app).turn(id, on: false)
            WebExtensionFiles.remove(id)
            rig.window.orderOut(nil)
        }
        let context = try await runFromStore(folder, as: id, in: rig)
        rig.tab.web.loadHTMLString("<p>hello</p>", baseURL: URL(string: "https://a.example"))
        #expect(
            try await waitFor(40) { try await rig.read("document.documentElement.dataset.said ?? ''") == "heard it" })
        let popup = try #require(context.action(for: rig.tab)?.popupWebView)
        #expect(try await waitFor(40) { popup.title == "no tab" }, "\(popup.title ?? "nothing")")
        context.action(for: rig.tab)?.closePopup()
    }

    /// Bitwarden's background opens a socket once the user has signed in: WebKit's would stop it there for good.
    @Test(.timeLimit(minutes: 2)) func aSocketDoesntStopTheBackground() async throws {
        guard #available(macOS 15.4, *) else { return }
        let folder = try extensionFolder(
            """
            {"manifest_version": 3, "name": "Made", "version": "1", "background": {"service_worker": "back.js"},
             "host_permissions": ["*://*/*"], "content_scripts": [{"matches": ["*://*/*"], "js": ["say.js"]}]}
            """,
            [
                "back.js": """
                chrome.runtime.onMessage.addListener((asked, from, answer) => {
                    const socket = new WebSocket('ws://127.0.0.1:9/'), told = [];
                    socket.onerror = () => told.push('error');
                    socket.addEventListener('close', end => answer(
                        [...told, end.code, socket.readyState === WebSocket.CLOSED].join(' ')));
                    return true;
                });
                """,
                "say.js": """
                chrome.runtime.sendMessage('it').then(said => { document.documentElement.dataset.said = said; });
                """
            ])
        let rig = try AskRig(), id = "7E57-SOCKET"
        defer {
            WebExtensions.of(rig.app).turn(id, on: false)
            WebExtensionFiles.remove(id)
            rig.window.orderOut(nil)
        }
        _ = try await runFromStore(folder, as: id, in: rig)
        rig.tab.web.loadHTMLString("<p>hello</p>", baseURL: URL(string: "https://a.example"))
        #expect(
            try await waitFor(40) {
                try await rig.read("document.documentElement.dataset.said ?? ''") == "error 1006 true"
            })
    }

    /// Bitwarden asks for "privacy", which WebKit doesn't know: its button did nothing. Its window looks
    /// as Kelp's from its first moment to its last, or the page takes half of each look.
    @Test(.timeLimit(minutes: 2), arguments: [NSAppearance.Name.darkAqua, .aqua])
    func anExtensionsWindowLooksAsKelpsAndHearsNo(look: NSAppearance.Name) async throws {
        guard #available(macOS 15.4, *) else { return }
        let folder = try extensionFolder(
            """
            {"manifest_version": 3, "name": "Made", "version": "1", "action": {"default_popup": "pop.html"},
             "optional_permissions": ["privacy", "cookies"]}
            """,
            [
                "pop.html":
                    "<title>Pop</title><body style='width: 200px; height: 100px'><script src=\"pop.js\"></script>",
                "pop.js": """
                const dark = matchMedia('(prefers-color-scheme: dark)'), looks = [dark.matches];
                dark.addEventListener('change', now => { looks.push(now.matches); });
                const ask = { permissions: ['privacy'] }, told = [];
                (async () => {
                    for (const api of [chrome, browser]) for (const call of ['contains', 'request']) {
                        told.push(await api.permissions[call](ask).catch(String));
                        told.push(await new Promise(tell => { api.permissions[call](ask, tell); }));
                    }
                    // By then it has opened, and heard of each look it was given on its way.
                    setTimeout(() => { document.title = `${told.join()} ${looks.join()} ${dark.matches}`; }, 1000);
                })();
                """
            ])
        let rig = try AskRig(), id = "7E57-LOOK"
        rig.window.appearance = NSAppearance(named: look)
        defer {
            WebExtensions.of(rig.app).turn(id, on: false)
            WebExtensionFiles.remove(id)
            rig.window.orderOut(nil)
        }
        let context = try await runFromStore(folder, as: id, in: rig), row = rig.tab.placeBar.extensions
        #expect(try await waitFor { !row.arrangedSubviews.isEmpty })
        (row.arrangedSubviews.first as? IconButton)?.onClick?()
        let popup = try #require(context.action(for: rig.tab)?.popupWebView)
        #expect(try await waitFor(40) { popup.window != nil && popup.title?.hasPrefix("false") == true })
        let no = Array(repeating: "false", count: 8).joined(separator: ","), dark = look == .darkAqua
        #expect(popup.title == "\(no) \(dark) \(dark)")
        // It says nothing of a dark look, so its black words stand on white.
        let shot = try await popup.takeSnapshot(configuration: WKSnapshotConfiguration())
        let paper = shot.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.colorAt(x: 5, y: 5)?
            .usingColorSpace(.sRGB)
        #expect(paper.map { [$0.redComponent, $0.blueComponent, $0.alphaComponent].allSatisfy { $0 > 0.99 } } == true)
        context.action(for: rig.tab)?.closePopup()
    }

    /// The button of one that only has a page for new tabs opens that page.
    @Test(.timeLimit(minutes: 2)) func aNewTabPagesButtonOpensIt() async throws {
        guard #available(macOS 15.4, *) else { return }
        let folder = try extensionFolder(
            """
            {"manifest_version": 3, "name": "Made", "version": "1", "action": {},
             "chrome_url_overrides": {"newtab": "start.html"}}
            """, ["start.html": "<title>Good morning</title>"])
        let rig = try AskRig(), id = "7E57-START", all = WebExtensions.of(rig.app)
        defer {
            all.turn(id, on: false)
            WebExtensionFiles.remove(id)
            rig.window.orderOut(nil)
        }
        _ = try await runFromStore(folder, as: id, in: rig)
        let row = rig.tab.placeBar.extensions
        #expect(try await waitFor { !row.arrangedSubviews.isEmpty })
        (row.arrangedSubviews.first as? IconButton)?.onClick?()
        #expect(try await waitFor(40) { rig.place.frontPage?.web.title == "Good morning" })
    }
}

/// A page that quits again and again isn't loaded for ever: it says so, and Reload tries again.
@MainActor @Test(.timeLimit(minutes: 1)) func aPageThatKeepsCrashingStops() async throws {
    _ = testHome
    let tab = BrowserTab(uri: "about:blank", app: AppModel())
    tab.web.loadHTMLString("<title>Tide</title>", baseURL: URL(string: "https://tide.example/"))
    #expect(try await waitFor(40) { tab.page.title == "Tide" })
    tab.onScreen = true
    for _ in 0..<2 { tab.webViewWebContentProcessDidTerminate(tab.web) }
    #expect(tab.failed == nil)
    tab.webViewWebContentProcessDidTerminate(tab.web)
    #expect(tab.failed?.host == "tide.example")
    #expect(try await waitFor(40) { tab.web.url?.absoluteString == BrowserTab.errorAddress })
}

/// macOS may not start a process for a page. WebKit says that one quit while the load is still being begun: a load
/// begun there failed inside it, and so on, until WebKit ended the app.
@MainActor @Test(.timeLimit(minutes: 1)) func aPageThatGetsNoProcessDoesntTakeTheAppDown() async throws {
    _ = testHome
    let app = AppModel(), web = WebWithoutProcess(frame: .zero, configuration: WKWebViewConfiguration())
    BrowserTab.opened["about:blank#none"] = (web, PageConditions(), nil)
    let tab = BrowserTab(uri: "about:blank#none", app: app)
    #expect(tab.web === web)
    _ = web.reload()
    await mainActorTurns()
    #expect(web.begun == ["reload"])   // nobody looks at it
    web.begun = []
    tab.onScreen = true
    _ = web.reload()
    #expect(try await waitFor { tab.failed != nil && web.begun.last == "message" })
    await mainActorTurns()
    #expect(web.begun == ["reload", "reload", "reload", "message"] && web.deepest == 1)
    tab.reloadPage()   // the user tries again: told once more, and that's all
    #expect(try await waitFor { web.begun.count > 4 })
    await mainActorTurns()
    #expect(web.begun.suffix(2) == ["load", "message"] && web.begun.count == 6 && web.deepest == 1)
}
@MainActor private final class WebWithoutProcess: WKWebView {
    var begun: [String] = [], deepest = 0
    private var depth = 0
    private func begin(_ what: String) -> WKNavigation? {
        guard depth < 9 else { return nil }   // WebKit itself ends the app
        begun.append(what)
        depth += 1
        deepest = max(deepest, depth)
        navigationDelegate?.webViewWebContentProcessDidTerminate?(self)
        depth -= 1
        return nil
    }
    override var url: URL? { URL(string: "https://tide.example/") }
    override func reload() -> WKNavigation? { begin("reload") }
    override func load(_ request: URLRequest) -> WKNavigation? { begin("load") }
    override func loadHTMLString(_ string: String, baseURL: URL?) -> WKNavigation? { begin("message") }
}
