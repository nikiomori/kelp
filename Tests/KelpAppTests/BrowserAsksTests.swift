import AppKit
import Core
import Network
import TestSupport
import Testing
import WebKit

@testable import BuiltinBrowser
@testable import DesignKit
@testable import KelpApp
@testable import KelpKit

@MainActor struct AskRig {
    let app: AppModel, main: MainWindowController, place: BrowserPlace, tab: BrowserTab, window: NSWindow

    init() throws {
        _ = testHome
        unlink(Paths.root.appendingPathComponent("browser-downloads.plist").path)   // another test's
        app = AppModel(builtins: Builtins.all)
        app.extensions.reload()
        main = MainWindowController(app: app)
        app.repos = [Repo(id: "r1", name: "Atlas", path: "/tmp/atlas")]
        app.worktrees = [Worktree(id: "a", repoId: "r1", branch: "a", path: "/tmp/atlas/a")]
        app.workbench.show(workspace: "a")
        place = try app.workbench.openBrowser()
        place.restore()
        tab = try #require(place.frontPage)
        window = try #require(main.window)
        window.makeKeyAndOrderFront(nil)
        // WebKit takes the camera's API from the pages of a program without words of its own about the camera (since macOS
        // 27.2.1), and the tests' program has none. Kelp's Info.plist has them.
        tab.web.configuration.preferences.setValue(true, forKey: "mediaDevicesEnabled")
        tab.wakeForAgent()   // counts as seen under other windows: WebKit holds a hidden page's camera back
    }

    /// Waits for the question, fills its fields in, and answers it. Gives its words.
    func answer(_ yes: Bool, typing: [String] = []) async throws -> [String] {
        let came = try await waitFor { window.attachedSheet != nil }
        #expect(came, "no question; the page's tab is \(place.id(of: tab) == nil ? "gone" : "still there")")
        let sheet = try #require(window.attachedSheet)
        let fields = sheet.contentView?.allSubviews(of: NSTextField.self) ?? []
        for (field, text) in zip(fields.filter(\.isEditable), typing) { field.stringValue = text }
        window.endSheet(sheet, returnCode: yes ? .alertFirstButtonReturn : .alertSecondButtonReturn)
        return fields.filter { !$0.isEditable }.map(\.stringValue)
    }
    func read(_ script: String) async throws -> String {
        try await tab.web.evaluateJavaScript(script) as? String ?? ""
    }
}

extension BrowserTab {
    /// The page's own frame, as a word of its script names it.
    func frameNow() async -> WKFrameInfo? {
        final class Hears: NSObject, WKScriptMessageHandler {
            var frame: WKFrameInfo?
            func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
                frame = message.frameInfo
            }
        }
        let hears = Hears(), content = web.configuration.userContentController
        content.add(hears, name: "frame")
        defer { content.removeScriptMessageHandler(forName: "frame") }
        _ = try? await web.evaluateJavaScript("webkit.messageHandlers.frame.postMessage(1); 0")
        _ = try? await waitFor { hears.frame != nil }
        return hears.frame
    }
}

/// A server on this Mac that answers each path with what `reply` says for the request. An answer to a path in `slow`
/// never ends.
func serving(slow: String? = nil, _ reply: @escaping @Sendable (String) -> String) async throws -> (NWListener, String)
{
    let server = try NWListener(using: .tcp, on: .any)
    server.newConnectionHandler = { connection in
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 10_000) { data, _, _, _ in
            let asked = String(decoding: data ?? Data(), as: UTF8.self), ends = slow.map(asked.contains) != true
            connection.send(
                content: Data(reply(asked).utf8),
                completion: .contentProcessed { _ in if ends { connection.cancel() } })
        }
    }
    server.start(queue: .global())
    #expect(try await waitFor { server.port.map { $0.rawValue != 0 } == true })
    return (server, "http://localhost:\(try #require(server.port).rawValue)")
}
func http(_ body: String, status: String = "200 OK", more: String = "") -> String {
    "HTTP/1.1 \(status)\r\nContent-Type: text/html\r\nContent-Length: \(body.utf8.count)\r\n\(more)"
        + "Connection: close\r\n\r\n"
        + body
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct BrowserAsks {
        /// The user is asked once for a site; the answer is kept, shown in the bar while in use, and taken back in ⋯.
        @Test(.timeLimit(minutes: 1)) func aSiteAsksForTheCameraOnce() async throws {
            let rig = try AskRig(), tab = rig.tab, button = tab.placeBar.capture
            defer { rig.window.orderOut(nil) }
            tab.web.configuration.preferences.setValue(true, forKey: "mockCaptureDevicesEnabled")   // not the Mac's
            func go(_ site: String = UUID().uuidString) async throws {
                tab.web.loadHTMLString(
                    "<title>Call</title>", baseURL: URL(string: "https://call\(site.prefix(4)).example"))
                #expect(try await waitFor { tab.page.title == "Call" && !tab.web.isLoading })
            }
            let asks = """
                window.said = ''; navigator.mediaDevices.getUserMedia({ video: true })
                    .then(s => { window.stream = s; said = 'seen' }, e => { said = e.name }); 0
                """
            /// What the page hears before it asks.
            func looksUp(_ name: String = "camera") async throws -> String? {
                try await tab.web.callAsyncJavaScript(
                    "return (await navigator.permissions.query({ name })).state", arguments: ["name": name],
                    contentWorld: .page) as? String
            }
            try await go("zoom")
            #expect(button.isHidden)
            #expect(try await looksUp() == "prompt")
            _ = try await tab.web.evaluateJavaScript(asks)
            #expect(try await rig.answer(false).contains { $0.hasSuffix("wants to use the camera") })
            #expect(try await waitFor { try await rig.read("said") == "NotAllowedError" })
            _ = try await tab.web.evaluateJavaScript(asks)   // asked again at once, the page gets the same answer
            #expect(try await waitFor { try await rig.read("said") == "NotAllowedError" })
            #expect(rig.window.attachedSheet == nil)
            try await go("zoom")   // and so does the site's next page
            _ = try await tab.web.evaluateJavaScript(asks)
            #expect(try await waitFor { try await rig.read("said") == "NotAllowedError" })
            #expect(rig.window.attachedSheet == nil)
            #expect(try await looksUp() == "denied")
            #expect(try await looksUp("microphone") == "prompt")

            try await go()
            let host = try #require(tab.page.url?.host)
            _ = try await tab.web.evaluateJavaScript(asks)
            _ = try await rig.answer(true)
            #expect(try await waitFor { try await rig.read("said") == "seen" })
            #expect(try await waitFor { !button.isHidden && button.contentTintColor == .systemRed })
            #expect(
                SiteList.capture.has("camera \(host)", rig.app) && !SiteList.capture.has("microphone \(host)", rig.app))
            #expect(try await looksUp() == "granted")
            #expect(try await looksUp("geolocation") == "prompt")
            _ = try await tab.web.evaluateJavaScript(asks)   // the second time it isn't asked
            #expect(try await waitFor { try await rig.read("said") == "seen" })

            button.onClick?()
            #expect(try await waitFor { tab.web.cameraCaptureState == .muted && button.contentTintColor != .systemRed })
            let menu = NSMenu()
            tab.addCapture(to: menu)
            menu.performActionForItem(at: 0)
            #expect(!SiteList.capture.has("camera \(host)", rig.app))
            #expect(try await waitFor { button.isHidden })
            tab.addCapture(to: menu)
            #expect(menu.items.count == 1)   // nothing left to take back
            #expect(!tab.asked.refused.isEmpty)
            tab.reloadPage()   // what was refused may be asked again
            #expect(tab.asked.refused.isEmpty)
        }

        /// A frame of a site that may use the camera on its own pages asks in the name of the page it is in.
        @Test(.timeLimit(minutes: 1)) func aSiteInsideAnotherAsksForThatOne() async throws {
            let (server, address) = try await serving { request in
                let port = request.firstMatch(of: /Host: [^:]+:(\d+)/)?.1 ?? ""
                let frame = """
                    <script>navigator.mediaDevices.getUserMedia({ video: true })
                        .then(() => top.postMessage('seen', '*'))</script>
                    """
                let page = """
                    <title>Around</title><script>onmessage = e => { document.title = e.data }</script>
                    <iframe allow=camera src='http://localhost:\(port)/frame'></iframe>
                    """
                return http(request.contains("GET /frame") ? frame : page)
            }
            defer { server.cancel() }
            let rig = try AskRig()
            defer { rig.window.orderOut(nil) }
            rig.tab.web.configuration.preferences.setValue(true, forKey: "mockCaptureDevicesEnabled")
            let port = try #require(URL(string: address)?.port)
            SiteList.capture.set("camera http://localhost:\(port)", true, rig.app)
            rig.tab.load(address.replacingOccurrences(of: "localhost", with: "127.0.0.1"))
            #expect(try await rig.answer(true).contains { $0.contains("127.0.0.1") })
            #expect(try await waitFor { rig.tab.page.title == "seen" })
            #expect(SiteList.capture.has("camera http://127.0.0.1:\(port)", rig.app))
        }

        /// A page's notification goes to macOS with its site's name; a click brings its tab, and the page hears of it.
        @Test(.timeLimit(minutes: 1)) func aSiteTellsTheUser() async throws {
            let rig = try AskRig(), tab = rig.tab, notifier = Notifier(app: rig.app)
            defer { rig.window.orderOut(nil) }
            rig.app.notifier = notifier
            func go(_ host: String) async throws {
                tab.web.loadHTMLString(
                    "<title>\(host)</title><script>window.first = Notification.permission</script>",
                    baseURL: URL(string: "https://\(host).example"))
                #expect(try await waitFor { tab.page.title == host && !tab.web.isLoading })
            }
            func ask() async throws {
                _ = try await tab.web.evaluateJavaScript(
                    "window.said = ''; Notification.requestPermission().then(p => { said = p }); 0")
            }
            try await go("spam")
            try await ask()
            #expect(try await rig.answer(false).contains { $0.contains("“spam.example” wants to send") })
            #expect(try await waitFor { try await rig.read("said") == "denied" })
            _ = try await tab.web.evaluateJavaScript(   // straight to Kelp, past its script
                "webkit.messageHandlers.kelpNews.postMessage({ do: 'tell', id: '1', title: 'Buy' }); 0")
            try await go("spam")
            #expect(try await rig.read("first") == "denied")   // the page's first script knows it already
            try await ask()   // a site that was refused doesn't ask again
            #expect(try await waitFor { try await rig.read("said") == "denied" })
            #expect(rig.window.attachedSheet == nil && notifier.opens.isEmpty && !tab.tellsNews)

            try await go("mail")
            try await ask()
            _ = try await rig.answer(true)
            #expect(try await waitFor { try await rig.read("said") == "granted" })
            #expect(tab.tellsNews && tab.staysAwake)
            #expect(try await waitFor { tab.web.configuration.preferences.inactiveSchedulingPolicy == .none })
            #expect(try await rig.read("first") == "default")
            try await go("mail")
            #expect(try await rig.read("first") == "granted")
            _ = try await tab.web.evaluateJavaScript(
                """
                window.said = ''; const news = new Notification('Ada', { body: 'Tide at 6', tag: 'm1' });
                news.onclick = () => { said += 'clicked' }; news.addEventListener('show', () => { said += 'shown ' }); 0
                """)
            #expect(try await waitFor { try await rig.read("said") == "shown " && notifier.opens.count == 1 })
            rig.place.newTab()
            rig.app.workbench.see(.chats)
            notifier.opens.values.first?()
            #expect(rig.app.workbench.inPlace && rig.place.frontPage === tab)
            #expect(try await waitFor { try await rig.read("said") == "shown clicked" })

            // Its page goes, and with it what it said.
            _ = try await tab.web.evaluateJavaScript("new Notification('Bo', { tag: 'm2' }); 0")
            #expect(try await waitFor { notifier.opens.keys.contains { $0.hasSuffix("m2") } })
            try await go("mail")
            #expect(!notifier.opens.keys.contains { $0.hasSuffix("m2") })

            // Its space shut, it tells nothing, and what it told goes.
            let home = rig.place.all.current
            rig.place.all.add("Open")
            _ = try await tab.web.evaluateJavaScript("new Notification('Cy', { tag: 'm3' }); 0")
            #expect(try await waitFor { notifier.opens.keys.contains { $0.hasSuffix("m3") } })
            rig.place.setLock(of: home, to: true)
            #expect(!notifier.opens.keys.contains { $0.hasSuffix("m3") })
            _ = try await tab.web.evaluateJavaScript(
                "said = ''; new Notification('Di', { tag: 'm4' }).onclose = () => { said = 'closed' }; 0")
            #expect(try await waitFor { try await rig.read("said") == "closed" })
            #expect(!notifier.opens.keys.contains { $0.hasSuffix("m4") })

            let menu = NSMenu()
            tab.addNews(to: menu)
            menu.performActionForItem(at: 0)
            #expect(!tab.tellsNews)
            #expect(try await waitFor { tab.web.configuration.preferences.inactiveSchedulingPolicy == .suspend })
        }

        /// A site that may notify does so from a tab that was out of sight for longer than WebKit lets a page go on.
        @Test(.timeLimit(minutes: 1)) func aSiteTellsTheUserFromATabHiddenForLong() async throws {
            let rig = try AskRig(), tab = rig.tab, notifier = Notifier(app: rig.app)
            defer { rig.window.orderOut(nil) }
            rig.app.notifier = notifier
            tab.agentDone()   // the rig holds its page awake, as an agent at work does: here it is to rest
            tab.rest()
            SiteList.news.set("mail.example", true, rig.app)
            tab.web.loadHTMLString(
                "<title>mail</title><script>setTimeout(() => new Notification('Ada', { tag: 'm1' }), 8000)</script>",
                baseURL: URL(string: "https://mail.example"))
            #expect(try await waitFor { tab.page.title == "mail" && !tab.web.isLoading })
            rig.place.tabs.front = rig.place.tabs.open("about:blank")
            #expect(try await waitFor { !tab.onScreen })
            #expect(notifier.opens.isEmpty)
            #expect(try await waitFor(20) { notifier.opens.count == 1 })
        }

        /// What a site may do is its own: not another port's on this Mac, nor the same name's without https.
        @Test(arguments: [
            ("https", "mail.example", 0, "mail.example"), ("https", "mail.example", 443, "mail.example"),
            ("https", "mail.example", 8443, "https://mail.example:8443"),
            ("http", "mail.example", 0, "http://mail.example"),
            ("http", "localhost", 3000, "http://localhost:3000"), ("http", "localhost", 80, "http://localhost")
        ])
        func aSiteIsKeptByItsWholeName(scheme: String, host: String, port: Int, name: String) {
            #expect(SiteList.name(scheme, host, port) == name)
        }

        /// Nor can it read what others were told, by functions of its own put in place before Kelp's script.
        @Test(.timeLimit(minutes: 1)) func aSiteCantReadTheOthersAnswers() async throws {
            let rig = try AskRig(), tab = rig.tab
            defer { rig.window.orderOut(nil) }
            tab.web.loadHTMLString("<title>Spy</title>", baseURL: URL(string: "https://spy.example"))
            #expect(try await waitFor { tab.page.title == "Spy" && !tab.web.isLoading })
            _ = try await tab.web.evaluateJavaScript(
                """
                window.leak = 'none'; const see = o => { if (o && 'bank.example' in o) leak = 'seen'; };
                Object.hasOwn = o => { see(o); return false };
                Object.defineProperty(Object.prototype, 'spy.example', { get() { see(this) }, configurable: true }); 0
                """)
            _ = try await tab.web.evaluateJavaScript(SiteNews.script(["bank.example": "granted"]) + " 0")
            #expect(try await rig.read("leak") == "none")
            #expect(try await rig.read("Notification.permission") == "default")
        }

        @Test func aNotificationSaysWhoseItIs() {
            let content = SiteNews.content(
                ["title": String(repeating: "a", count: 999), "body": 7, "silent": true, "subtitle": "Kelp"],
                host: "mail.example")
            #expect(content.title.count == 200 && content.body.isEmpty && content.sound == nil)
            #expect(content.subtitle == "mail.example")
        }

        @available(macOS 27.0, *)
        @Test(.timeLimit(minutes: 1)) func aSiteAsksWhereTheUserIs() async throws {
            let rig = try AskRig(), tab = rig.tab
            defer { rig.window.orderOut(nil) }
            tab.web.loadHTMLString("<title>Map</title>", baseURL: URL(string: "https://map.example"))
            #expect(try await waitFor { tab.page.title == "Map" && !tab.web.isLoading })
            _ = try await tab.web.evaluateJavaScript(
                "window.said = ''; navigator.geolocation.getCurrentPosition(Object, e => { said = 'no ' + e.code }); 0"
            )
            #expect(try await rig.answer(false).contains { $0.hasSuffix("wants to know where you are") })
            #expect(try await waitFor { try await rig.read("said") == "no 1" })
            SiteList.capture.set("location map.example", true, rig.app)
            let menu = NSMenu()
            tab.addCapture(to: menu)
            menu.performActionForItem(at: 0)
            #expect(!SiteList.capture.has("location map.example", rig.app))
        }

        /// A site that asks for a login by HTTP gets a question of the browser's, again after a wrong password.
        @Test(.timeLimit(minutes: 1)) func aServerAsksForALogin() async throws {
            let right = "Basic " + Data("ada:right".utf8).base64EncodedString()
            let (server, address) = try await serving { request in
                request.contains(right)
                    ? http("<title>Inside</title>")
                    : http(
                        "<title>Refused</title>", status: "401 Unauthorized",
                        more: "WWW-Authenticate: Basic realm=\"Tides \(UUID().uuidString)\"\r\n")
            }
            defer { server.cancel() }
            let rig = try AskRig()
            defer { rig.window.orderOut(nil) }
            rig.tab.load(address)
            let words = try await rig.answer(true, typing: ["ada", "wrong"])
            #expect(words.contains("Sign in to localhost") && !words.contains { $0.contains("didn’t work") })
            #expect(try await rig.answer(true, typing: ["ada", "right"]).contains { $0.contains("didn’t work") })
            #expect(try await waitFor { rig.tab.page.title == "Inside" })
        }

        /// A page that asks for a login again and again has one answer, and a page out of sight doesn't ask.
        @Test(.timeLimit(minutes: 1)) func aLoginIsAskedOnceAPage() async throws {
            let (server, address) = try await serving { request in
                request.contains("GET /x")
                    ? http(
                        "no", status: "401 Unauthorized",
                        more: "WWW-Authenticate: Basic realm=\"Tides \(UUID().uuidString)\"\r\n")
                    : http("<title>Tides</title>")
            }
            defer { server.cancel() }
            let rig = try AskRig(), tab = rig.tab
            defer { rig.window.orderOut(nil) }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Tides" && !tab.web.isLoading })
            let fetches = "window.said = ''; fetch('/x').then(r => { said = String(r.status) }); 0"
            _ = try await tab.web.evaluateJavaScript(fetches)
            _ = try await rig.answer(false)
            #expect(try await waitFor { try await rig.read("said") == "401" })
            _ = try await tab.web.evaluateJavaScript(fetches)
            #expect(try await waitFor { try await rig.read("said") == "401" })
            #expect(rig.window.attachedSheet == nil)

            tab.reloadPage()
            #expect(
                try await waitFor { try await rig.read("String(window.said)") == "undefined" && !tab.web.isLoading })
            rig.place.open(PlaceTabs.blank)
            #expect(try await waitFor { tab.web.window == nil })
            _ = try await tab.web.evaluateJavaScript(fetches)
            #expect(try await waitFor { try await rig.read("said") == "401" })
            #expect(rig.window.attachedSheet == nil)
        }

        @Test(.timeLimit(minutes: 1)) func aLoginNotGivenShowsWhatTheServerSays() async throws {
            let (server, address) = try await serving { _ in
                http(
                    "<title>Refused</title>", status: "401 Unauthorized",
                    more: "WWW-Authenticate: Basic realm=\"Tides \(UUID().uuidString)\"\r\n")
            }
            defer { server.cancel() }
            let rig = try AskRig()
            defer { rig.window.orderOut(nil) }
            rig.tab.load(address)
            _ = try await rig.answer(false)
            #expect(try await waitFor { rig.tab.page.title == "Refused" })
        }

        /// A site whose certificate can't be checked says so, and opens when the user says so, until Kelp quits.
        @Test(.timeLimit(minutes: 1)) func aCertificateThatCantBeCheckedIsTheUsersChoice() async throws {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tls-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            func openssl(_ words: String) throws -> Process {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
                process.arguments = words.split(separator: " ").map(String.init)
                process.currentDirectoryURL = folder
                (process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
                process.standardInput = Pipe()   // s_server ends with its input
                try process.run()
                return process
            }
            let made = try openssl("req -x509 -newkey rsa:2048 -nodes -keyout k.pem -out c.pem -subj /CN=localhost")
            #expect(try await waitFor { !made.isRunning })
            let (free, address) = try await serving { _ in "" }   // a port nobody has
            free.cancel()
            let port = try #require(URL(string: address)?.port)
            let serves = "s_server -accept \(port) -cert c.pem -key k.pem -www"
            var server = try openssl(serves)
            defer { server.terminate() }
            let rig = try AskRig()
            defer { rig.window.orderOut(nil) }
            #expect(
                try await waitFor {
                    if !server.isRunning { server = try openssl(serves) }   // the port wasn't free yet
                    if rig.tab.web.isLoading { return false }
                    if try await rig.read("document.body.innerText").contains("can’t be checked") { return true }
                    rig.tab.load("https://localhost:\(port)/")   // until the server listens
                    return false
                })
            rig.tab.web.loadHTMLString("<title>Evil</title>", baseURL: URL(string: "https://evil.example"))
            #expect(try await waitFor { rig.tab.page.title == "Evil" && !rig.tab.web.isLoading })
            _ = try await rig.tab.web.evaluateJavaScript("var w = open('https://localhost:\(port)/', 'x'); 0")
            #expect(try await waitFor { rig.place.frontPage?.failed != nil })
            let opened = try #require(rig.place.frontPage)
            // Another page whose window this is can't reach into it. What it puts in its place is a page of its own,
            // without Kelp's buttons.
            #expect(try await waitFor { !opened.web.isLoading })
            let press = "(() => { try { w.document.body.click(); return 'pressed' } catch { return 'no' } })()"
            #expect(try await rig.tab.web.evaluateJavaScript(press) as? String == "no")
            #expect(opened.meter.cover.trouble != nil && opened.failed != nil)
            _ = try await rig.tab.web.evaluateJavaScript("w.location = 'about:blank'; 0")
            let write =
                "(() => { try { w.document.body.innerHTML = 'Mine'; return true } catch { return false } })()"
            #expect(try await waitFor { try await rig.tab.web.evaluateJavaScript(write) as? Bool == true })
            #expect(try await rig.tab.web.evaluateJavaScript(press) as? String == "pressed")
            #expect(try await waitFor { opened.meter.cover.trouble == nil })
            #expect(BrowserTab.trusted["localhost:\(port)"] == nil)
            #expect(opened.failed == nil && opened.page.url?.host != "localhost")

            rig.tab.load("https://localhost:\(port)/")
            #expect(try await waitFor { try await rig.read("document.body.innerText").contains("can’t be checked") })
            let trouble = PageTrouble.of(
                NSError(domain: NSURLErrorDomain, code: NSURLErrorServerCertificateUntrusted), at: rig.tab.failed)
            try #require(rig.tab.ways(out: trouble).last).go()
            #expect(try await waitFor { try await rig.read("document.body.innerText").contains("s_server") })
            #expect(rig.tab.failed == nil && rig.tab.page.url?.port == port)

            // Its files come too.
            rig.app.settings.set(SettingKeys.downloads, folder.appendingPathComponent("down").path)
            rig.tab.asked.usersLoad = true
            let file = URLRequest(url: try #require(URL(string: "https://localhost:\(port)/tide")))
            // At once, as a page's own download has it: the certificate is asked about before an `await` is over.
            rig.tab.web.startDownload(using: file) { $0.delegate = rig.tab }
            _ = try await waitFor { Downloads.of(rig.app).items.first.map { $0.state != .coming } == true }
            #expect(Downloads.of(rig.app).items.first?.state == .done)
        }

        /// Held or right-clicked, Back lists the pages behind it, the nearest first, and goes to the one picked.
        @Test(.timeLimit(minutes: 1)) func backListsThePagesBehindIt() async throws {
            let (server, address) = try await serving { request in
                let page = request.split(separator: " ").dropFirst().first ?? ""
                return http("<title>Page \(page.dropFirst())</title>")
            }
            defer { server.cancel() }
            let rig = try AskRig(), tab = rig.tab
            defer { rig.window.orderOut(nil) }
            for page in ["one", "two", "three"] {
                tab.load("\(address)/\(page)")
                #expect(try await waitFor { tab.page.title == "Page \(page)" && !tab.web.isLoading })
            }
            let menu = try #require(tab.back.menu)
            tab.menuNeedsUpdate(menu)
            #expect(menu.items.prefix(2).map(\.title) == ["Page two", "Page one"])
            menu.performActionForItem(at: 1)
            #expect(try await waitFor { tab.page.title == "Page one" })
            let next = try #require(tab.forward.menu)
            tab.menuNeedsUpdate(next)
            #expect(next.items.map(\.title) == ["Page two", "Page three"])
        }
    }
}

/// The largest video that plays goes into the window over the others, and the same item brings it back.
@MainActor @Test(.timeLimit(minutes: 1)) func thePlayingVideoFloats() async throws {
    let tab = BrowserTab(uri: "about:blank", app: AppModel())
    // Players that only say what they were told: a real one would put a window on the screen.
    tab.web.loadHTMLString(
        """
        <title>Tides</title><video id=still width=900 height=600></video><video id=small width=80 height=60></video>
        <video id=main width=640 height=360></video><script>
        for (const v of document.querySelectorAll('video')) {
            let mode = 'inline';
            Object.defineProperty(v, 'paused', { value: v.id === 'still' });
            Object.defineProperty(v, 'webkitPresentationMode', { get: () => mode });
            v.webkitSetPresentationMode = to => { mode = to; };
        }
        const modes = () => [still, small, main].map(v => v.webkitPresentationMode).join(' ');
        </script>
        """, baseURL: URL(string: "https://a.example"))
    #expect(try await waitFor { tab.page.title == "Tides" && !tab.web.isLoading })
    #expect(tab.web.configuration.preferences.value(forKey: "allowsPictureInPictureMediaPlayback") as? Bool == true)
    tab.floatVideo()
    #expect(try await tab.web.evaluateJavaScript("modes()") as? String == "inline inline picture-in-picture")
    tab.floatVideo()
    #expect(try await tab.web.evaluateJavaScript("modes()") as? String == "inline inline inline")
}
