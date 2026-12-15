import AppKit
import Core
import Foundation
import Network
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import BuiltinBrowser
@testable import KelpKit

private let adas = "pa+ss wörd&1"
private let waiting = "Claude Code gets this page once you’re signed in"

/// A page where a password Kelp filled in shows until the button takes the form away, and shows again with the other.
private let inPlace = """
    <h1>Shop</h1><form id=f><input id=user autocomplete=username><input id=pw type=password><button>Sign in</button></form>
    <button id=menu onclick="document.body.append(signin)">Account</button>
    <script>const signin = f; f.onsubmit = e => { e.preventDefault(); f.remove(); }</script>
    """

@MainActor
extension GiveRig {
    /// A page of the user's at `path` of `site`, or with `inPlace`, where Kelp filled in Ada's password.
    fileprivate func filled(_ site: LoginSite? = nil, _ path: String = "", password: String = adas) async throws
        -> BrowserTab
    {
        let tab = try await page(site == nil ? inPlace : "")
        if let site {
            tab.web.load(URLRequest(url: try #require(URL(string: site.origin + path))))
            try #require(try await waitFor { tab.web.url?.path == path && !tab.web.isLoading })
        }
        try await fill(tab, password)
        return tab
    }

    /// Fills in the form of the page, or of `frame` in it.
    fileprivate func fill(_ tab: BrowserTab, _ password: String = adas, in frame: WKFrameInfo? = nil) async throws {
        let page = try #require(tab.passwordFillTarget)
        let login = try #require(BrowserPasswords.Login(site: page.origin, username: "ada"))
        let target = BrowserTab.PasswordFillTarget(origin: page.origin, store: page.store, frame: frame)
        // Kelp fills only fields a person could click, and a page that has loaded may not be laid out yet.
        var told = false   // TEMPORARY: what the page was like when it took nothing
        try #require(
            try await waitFor {
                let filled = try await tab.fillPassword(password, for: login, at: target)
                if !filled && !told {
                    told = true
                    let js = """
                        const p = document.querySelector('[type=password]'), b = p?.getBoundingClientRect();
                        return JSON.stringify({href: location.href, rs: document.readyState, w: innerWidth,
                          h: innerHeight, b: b && [b.left, b.top, b.width, b.height],
                          at: b && document.elementFromPoint(b.left + 2, b.top + 2)?.outerHTML.slice(0, 60),
                          vis: document.visibilityState})
                        """
                    let seen = try? await tab.web.callAsyncJavaScript(js, contentWorld: .page)
                    print(
                        "DIAG frame \(frame != nil) \(seen ?? "nil") view \(tab.web.frame.size) window \(tab.web.window?.frame.size ?? .zero) holds \(tab.holds(target))"
                    )
                }
                return filled
            })
    }

    /// The user presses the page's first button, in the frame when the form is there. Kelp hears only a person's
    /// press, so it is told of this one.
    fileprivate func press(_ tab: BrowserTab) async throws {
        let heard = """
            const at = document.querySelector('iframe')?.contentWindow ?? window;
            at.__kelpLogins.pressed(at.document.querySelector('button'))
            """
        _ = try await tab.web.callAsyncJavaScript(heard, contentWorld: BrowserTab.world)
        let js = "(document.querySelector('iframe')?.contentDocument ?? document).querySelector('button').click()"
        _ = try await tab.web.callAsyncJavaScript(js, contentWorld: .page)
    }
}

@MainActor private var frames: [WKFrameInfo] = []
@MainActor private final class FrameEar: NSObject, WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if !message.frameInfo.isMainFrame { frames.append(message.frameInfo) }
    }
}

extension OneAtATime {
    /// A page given while a password Kelp filled in is on it stays in its tab. The chat waits until the user is signed
    /// in, whether the site goes to another page for that or changes the one it is on.
    @Test(
        .timeLimit(minutes: 1),
        arguments: [("/bare", "Hi, ada", true), ("/app", "Inside", false), ("/around", "Hi, ada", false)])
    func aPageGivenWhileSigningInIsTheChatsAfterIt(path: String, inside: String, scripts: Bool) async throws {
        let rig = GiveRig(), site = try await LoginSite()
        _ = trustsLocalhost
        frames = []
        defer {
            rig.done()
            site.stop()
            frames = []
        }
        BrowserTab.handBackWait = 0   // each refused command would wait that long for the sign-in to end
        let tab = try await rig.page(""), content = tab.web.configuration.userContentController
        let world = WKContentWorld.world(name: "test"), ear = FrameEar()
        content.add(ear, contentWorld: world, name: "frames")
        content.addUserScript(
            WKUserScript(
                source: "webkit.messageHandlers.frames.postMessage(1)", injectionTime: .atDocumentEnd,
                forMainFrameOnly: false, in: world))
        tab.web.load(URLRequest(url: try #require(URL(string: site.origin + path))))
        try #require(
            try await waitFor {
                tab.web.url?.path == path && !tab.web.isLoading && (path != "/around" || !frames.isEmpty)
            })
        try await rig.fill(tab, in: frames.last)
        let tabs = rig.app.workbench.loadedTabs("w")?.count

        tab.hand(to: "c1")
        #expect(try await waitFor { tab.agentLabel.stringValue == waiting })
        #expect(tab.agentButton.title == "Cancel" && tab.giving.second.isHidden)
        for action in [BrowserAction.snapshot, .screenshot, .info, .console, .record, .ask, .eval] {
            let refused = await #expect(throws: RPCError.self) { try await rig.run(action, ["js": "1", "text": "?"]) }
            #expect(refused?.message.contains("signing in") == true, "\(action)")
        }
        #expect(tab.drive == nil && tab.isPersonal)   // Kelp still fills in passwords
        // Neither the chat nor the page's tab shows it yet.
        #expect(rig.pages.mark(for: "c1") == nil && BrowserMarks.driven("w", rig.app).isEmpty)

        try await rig.press(tab)
        try #require(try await waitFor { tab.drive?.driver == "c1" })
        // Kelp saw the site take Ada's password.
        _ = try await tab.web.evaluateJavaScript("document.cookie = 'a=1'; 0")
        #expect(
            try await waitFor {
                await tab.checkLogin()?.value
                return tab.agentLabel.stringValue == "Claude Code has this page, with your login ada"
            })
        #expect(tab.agentButton.title == "Take Back" && !tab.isPersonal)
        #expect(rig.pages.mark(for: "c1")?.holder == .agent && BrowserMarks.driven("w", rig.app).count == 1)
        #expect(try await rig.run(.snapshot).string?.contains(inside) == true)
        // What the page's own scripts kept of the password is in the document until another comes.
        if scripts {
            #expect(try await rig.run(.eval, ["js": "1"]) == 1)
        } else {
            await #expect(throws: RPCError.self) { try await rig.run(.eval, ["js": "1"]) }
        }
        #expect(rig.app.workbench.loadedTabs("w")?.count == tabs)   // the same tab
    }

    /// A site that refuses the password asks again, and the chat goes on waiting.
    @Test(.timeLimit(minutes: 1)) func aWrongPasswordKeepsThePageFromTheChat() async throws {
        let rig = GiveRig(), site = try await LoginSite()
        _ = trustsLocalhost
        defer {
            rig.done()
            site.stop()
        }
        let tab = try await rig.filled(site, "/bare", password: "wrong")
        tab.hand(to: "c1")
        try #require(try await waitFor { tab.agentLabel.stringValue == waiting })
        try await rig.press(tab)
        try #require(try await waitFor { tab.web.url?.path == "/session" && !tab.web.isLoading })
        #expect(try await tab.signInShown() == .form)
        await #expect(throws: RPCError.self) { try await rig.run(.snapshot) }
        #expect(tab.giving.signingIn && tab.drive == nil)
    }

    /// A sign-in in two steps isn't over between them, while the page shows neither form.
    @Test(.timeLimit(minutes: 1)) func twoStepsAreOneSignIn() async throws {
        let rig = GiveRig(), site = try await LoginSite()
        _ = trustsLocalhost
        defer {
            rig.done()
            site.stop()
        }
        let tab = try await rig.filled(site, "/two")   // the username
        tab.hand(to: "c1")
        try #require(try await waitFor { tab.agentLabel.stringValue == waiting })
        try await rig.press(tab)
        let asks = "return !!document.querySelector('[type=password]')"
        try #require(
            try await waitFor { try await tab.web.callAsyncJavaScript(asks, contentWorld: .page) as? Bool == true })
        #expect(tab.giving.signingIn && tab.drive == nil)
        try await rig.fill(tab)
        try await rig.press(tab)
        #expect(try await waitFor { tab.drive?.driver == "c1" })
        #expect(try await rig.run(.snapshot).string?.contains("Hi, ada") == true)
    }

    /// A page that shows neither form for a moment, as with a spinner between them, isn't signed in yet.
    @Test(.timeLimit(minutes: 1)) func aSpinnerIsNotTheEndOfTheSignIn() async throws {
        let rig = GiveRig(), pause = BrowserTab.signInPause
        BrowserTab.signInPause = .seconds(1)
        defer {
            rig.done()
            BrowserTab.signInPause = pause
        }
        let tab = try await rig.filled()
        tab.hand(to: "c1")
        try #require(try await waitFor { tab.agentLabel.stringValue == waiting })
        let spin = "signin.remove(); await new Promise(r => setTimeout(r, 1100)); document.body.append(signin)"
        _ = try await tab.web.callAsyncJavaScript(spin, contentWorld: .page)   // one look or two fall in it
        #expect(tab.giving.signingIn && tab.drive == nil)
    }

    /// Nor is a page that still loads: its form may yet come.
    @Test(.timeLimit(minutes: 1)) func aPageThatLoadsIsNotTheEndOfTheSignIn() async throws {
        let rig = GiveRig(), silent = try NWListener(using: .tcp, on: .any), pause = BrowserTab.signInPause
        BrowserTab.signInPause = .milliseconds(10)
        var held: [NWConnection] = []
        silent.newConnectionHandler = { connection in   // taken, and never answered
            connection.start(queue: .main)
            MainActor.assumeIsolated { held.append(connection) }   // the listener's queue is the main one
        }
        silent.start(queue: .main)
        defer {
            rig.done()
            silent.cancel()
            BrowserTab.signInPause = pause
        }
        try #require(try await waitFor { silent.port.map { $0.rawValue != 0 } == true })
        let tab = try await rig.filled(), port = try #require(silent.port).rawValue
        let html = "<p id=came>News</p><img src='https://localhost:\(port)/a.png'>"
        tab.web.loadHTMLString(html, baseURL: URL(string: "https://shop.example/news"))
        let came = "return !!document.getElementById('came')"
        try #require(
            try await waitFor { try await tab.web.callAsyncJavaScript(came, contentWorld: .page) as? Bool == true })
        tab.hand(to: "c1")
        for _ in 0..<30 { _ = try await tab.web.callAsyncJavaScript(came, contentWorld: .page) }
        #expect(tab.web.isLoading && tab.giving.signingIn && tab.drive == nil)
        held.forEach { $0.cancel() }
        silent.cancel()
        #expect(try await waitFor { tab.drive?.driver == "c1" })
    }

    /// What the agent asks meanwhile waits too. Then it looks, and what would act says that nothing was done.
    @Test(.timeLimit(minutes: 1)) func commandsWaitForTheSignIn() async throws {
        let rig = GiveRig()
        defer { rig.done() }
        BrowserTab.handBackWait = 20
        let tab = try await rig.filled()
        tab.hand(to: "c1")
        try #require(try await waitFor { tab.agentLabel.stringValue == waiting })
        let look = Task { try await rig.run(.snapshot) }, click = Task { try await rig.run(.click, ["ref": "#menu"]) }
        try await rig.press(tab)
        #expect(try await look.value.string?.contains("Shop") == true)
        let refused = await #expect(throws: RPCError.self) { try await click.value }
        #expect(refused?.message.contains("nothing was done") == true)
        #expect(try await tab.signInShown() == nil)
    }

    /// The form with the password comes back through what the agent did, or the user: the page is closed to the chat
    /// again, also when the field shows the password as text.
    @Test(.timeLimit(minutes: 1), arguments: [true, false]) func aPageIsClosedAgainWhenThePasswordIsBack(byAgent: Bool)
        async throws
    {
        let rig = GiveRig()
        defer { rig.done() }
        let tab = try await rig.filled()
        tab.hand(to: "c1")
        try await rig.press(tab)
        try #require(try await waitFor { tab.drive != nil })
        _ = try await tab.web.callAsyncJavaScript("signin.querySelector('#pw').type = 'text'", contentWorld: .page)
        if byAgent {
            let answer = try await rig.run(.click, ["ref": "#menu"])
            #expect(answer["page"]?.string?.contains("signing in") == true && !"\(answer)".contains(adas))
        } else {
            _ = try await tab.web.callAsyncJavaScript("menu.click()", contentWorld: .page)
            let count = "menu.addEventListener('click', () => document.title = 'clicked')"
            _ = try await tab.web.callAsyncJavaScript(count, contentWorld: .page)
            await #expect(throws: RPCError.self) { try await rig.run(.click, ["ref": "#menu"]) }
            #expect(try await tab.web.evaluateJavaScript("document.title") as? String != "clicked")   // not even done
        }
        #expect(tab.giving.signingIn && tab.drive == nil)
        #expect(try await waitFor { tab.agentLabel.stringValue == waiting })
        _ = try await tab.web.callAsyncJavaScript("signin.remove()", contentWorld: .page)
        #expect(try await waitFor { tab.drive?.driver == "c1" })
    }

    /// Given while the user signs in, the page stays in front of the chat; else the chat comes forward to go on in.
    @Test(.timeLimit(minutes: 1), arguments: [true, false]) func theSignInStaysInFrontOfTheChat(signingIn: Bool)
        async throws
    {
        let rig = GiveRig(), bench = rig.app.workbench
        defer { rig.done() }
        let tab = try await rig.filled(), place = try #require(bench.place(of: tab))
        if !signingIn { try await rig.press(tab) }
        if signingIn { bench.focus(session: "c1") } else { bench.selectTab(place.tab, in: "w") }
        #expect((bench.focusedTabId == place.tab) != signingIn)
        tab.give(to: "c1")
        #expect(
            try await waitFor {
                signingIn ? bench.focusedTabId == place.tab : bench.focusedTab == TabURI.session("c1")
            })
    }

    /// Cancel leaves the page as it was: no agent was in it, so Kelp still fills in passwords there.
    @Test(.timeLimit(minutes: 1)) func cancelKeepsThePageTheUsers() async throws {
        let rig = GiveRig()
        defer { rig.done() }
        let tab = try await rig.filled()
        tab.hand(to: "c1")
        try #require(try await waitFor { tab.agentLabel.stringValue == waiting })
        #expect(tab.staysAwake)   // a page that slept would lose who it goes to
        tab.agentButton.onClick?()
        #expect(tab.giving.grant == nil && !tab.giving.signingIn && tab.isPersonal)
        #expect(rig.pages.mark(for: "c1") == nil && tab.agentSlotHeight.constant == 0)
        try await rig.press(tab)   // signing in now gives nobody the page
        await #expect(throws: RPCError.self) { try await rig.run(.snapshot) }
        #expect(tab.drive == nil)
    }

    /// Signed in long ago, the page is the chat's at once, also where a password is changed.
    @Test(
        .timeLimit(minutes: 1),
        arguments: [
            "<p>Cart</p>",
            "<form><input type=password><input type=password><input type=password><button>Save</button></form>",
            "<form><input type=password autocomplete=new-password><button>Save</button></form>",
            "<h1>Change your password</h1><form><input type=password><button>Save</button></form>"
        ])
    func aSignInThatIsOverHoldsNothingUp(html: String) async throws {
        let rig = GiveRig()
        defer { rig.done() }
        let tab = try await rig.filled()
        try await rig.show(html, at: "https://shop.example/account", in: tab)
        var said: [String] = []
        tab.give(to: "c1")
        #expect(
            try await waitFor {
                said.append(tab.agentLabel.stringValue)
                return tab.drive?.driver == "c1"
            })
        #expect(!said.contains(waiting))
    }
}
