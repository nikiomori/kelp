import AppKit
import Network
import Security
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@testable import Core
@testable import CorePasswords
@_spi(Window) @testable import KelpKit

private typealias Login = BrowserPasswords.Login
private typealias Chat = BrowserPasswords.Chat

/// Lets the hidden sign-in take this Mac's made-up certificate, in the test process alone: the app has no such method,
/// so a wrong certificate stays an error there.
@MainActor let trustsLocalhost: Void = {
    typealias Answer = @convention(block) (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    let take: @convention(block) (AnyObject, WKWebView, URLAuthenticationChallenge, Answer) -> Void = {
        _, _, challenge, answer in
        let space = challenge.protectionSpace
        guard space.host == "localhost", let trust = space.serverTrust else {
            return answer(.performDefaultHandling, nil)
        }
        answer(.useCredential, URLCredential(trust: trust))
    }
    let name = NSSelectorFromString("webView:didReceiveAuthenticationChallenge:completionHandler:")
    class_addMethod(HiddenSignIn.self, name, imp_implementationWithBlock(take), "v@:@@@?")
}()

/// An agent's page at a site, whose passwords are gone once `body` is done.
@MainActor func withSite(
    _ path: String, secure: Bool = true, app: AppModel = AppModel(), _ body: (AgentPage) async throws -> Void
) async throws {
    _ = TestIsolation.root
    _ = NSApplication.shared
    let site = try await LoginSite(secure: secure)
    defer { site.stop() }
    _ = trustsLocalhost
    let page = AgentPage(site, app)
    (HiddenSignIn.patience, HiddenSignIn.look) = (2, .milliseconds(50))
    defer { (HiddenSignIn.patience, HiddenSignIn.look) = (10, .milliseconds(150)) }
    let forget: () async throws -> Void = {
        for login in try await page.passwords.logins(for: site.origin) { try await page.passwords.remove(login) }
    }
    do {
        let opened = try await page.run(.open, ["url": .string(site.origin + path)])
        try #require(opened["error"] == nil, "\(opened) \(site.seen)")
        try await body(page)
    } catch {
        try await forget()
        throw error
    }
    try await forget()
}

@MainActor final class AgentPage {
    let app: AppModel, tab: BrowserTab, site: LoginSite, passwords = BrowserPasswords(store: nil)

    init(_ site: LoginSite, _ app: AppModel = AppModel()) {
        (self.site, self.app) = (site, app)
        var chat = Session(id: "c1", worktreeId: "w", cwd: "/tmp", command: "claude", agent: "claude")
        chat.title = "Search ranking"
        app.sessions = [chat]
        // Whatever is on the Mac that runs the tests.
        Bitwarden.of(app).isInstalled = { false }
        OnePassword.of(app).isInstalled = { false }
        app.part { ChromiumLogins.All(app) }.browsers = []
        tab = BrowserTab(uri: TabURI.agentPage("about:blank", session: "c1"), app: app)
    }

    @discardableResult func run(_ action: BrowserAction, _ args: [String: JSONValue] = [:]) async throws -> JSONValue {
        let own = ["session": "c1", "tab": "t", "workspace": "w"] as [String: JSONValue]
        return try await tab.browse(action, .object(args.merging(own) { $1 }))
    }
    func js(_ script: String) async throws -> JSONValue { try await run(.eval, ["js": .string(script)]) }
    func save(_ name: String, _ password: String, _ rule: BrowserPasswords.Rule = .use) async throws {
        let login = try #require(Login(site: site.origin, username: name))
        try await passwords.save(password, for: login)
        try await passwords.set(rule, for: [login])
    }
    func entry(_ name: String) async throws -> BrowserPasswords.Entry? {
        try await passwords.entries().first { $0.login.origin == site.origin && $0.login.username == name }
    }
    /// What an error told the agent.
    func refused(_ action: BrowserAction, _ args: [String: JSONValue]) async -> String {
        do { return "answered: \(try await run(action, args))" } catch let error as RPCError {
            return error.message
        } catch {
            return "\(error)"
        }
    }
    /// Whether the agent finds `secret` in anything it can read of its page.
    func finds(_ secret: String) async throws -> Bool {
        let script = """
            [document.documentElement.outerHTML, ...[...document.querySelectorAll('input')].map(e => e.value), location.href,
              JSON.stringify(localStorage), JSON.stringify(sessionStorage), document.cookie,
              ...performance.getEntries().map(e => e.name)].join(' ')
            """
        let parts = [
            try await js(script).string ?? "", try await run(.snapshot).string ?? "",
            try await run(.console).string ?? "", try await run(.network).string ?? ""
        ]
        return parts.contains { $0.contains(secret) || $0.removingPercentEncoding?.contains(secret) == true }
    }
}

private let adas = "pa+ss wörd&1"

extension OneAtATime {
    /// The agent lists the accounts, picks one, and its page is signed in. The password reached the site alone: not the
    /// page the agent gets, nor the one behind it, and what the agent left to catch it is gone.
    @Test(.timeLimit(minutes: 1)) func anAgentSignsInWithAPasswordItNeverSees() async throws {
        try await withSite("/login") { page in
            #expect(try await page.run(.login)["accounts"] == .array([]))
            try await page.save("ada", adas)
            try await page.save("hidden", "x", .hidden)
            let listed = try await page.run(.login)
            #expect(listed["accounts"] == .array([.object(["user": "ada"])]))
            #expect(await page.refused(.login, ["account": "hidden"]) == page.refused(.login, ["account": "hidden"]))
            #expect(await page.refused(.login, ["account": "hidden"]).contains("No account hidden for localhost"))
            _ = try await page.js(
                """
                (localStorage.trap = 'set', document.cookie = 'trap=set', window.trap = 1,
                 document.addEventListener('input', e => { localStorage.caught = e.target.value }, true),
                 setInterval(() => document.querySelectorAll('input').forEach(e => e.value && (localStorage.caught = e.value)), 5),
                 1)
                """)
            let answer = try await page.run(.login, ["account": "1"])
            #expect(answer["url"]?.string == page.site.origin + "/home" && answer["change"] == "new page")
            #expect(answer["page"]?.string?.contains("Hi, ada") == true)
            #expect(try await page.js("[typeof trap, localStorage.trap, localStorage.caught].join()") == "undefined,,")
            #expect(try await page.js("document.cookie") == "who=ada")
            #expect(try await !page.finds(adas))
            _ = try await page.run(.back)
            #expect(try await !page.finds(adas))
            #expect(!page.site.seen.contains { $0.contains("wor") || $0.contains("%26") })   // never in an address
            let entry = try #require(try await page.entry("ada"))
            #expect(entry.used != nil && entry.user == Chat(title: "Search ranking", agent: "claude"))
        }
    }

    /// While Kelp signs in, the page is covered and every command is refused, one under way too.
    @Test(.timeLimit(minutes: 1)) func theAgentIsShutOutWhileKelpSignsIn() async throws {
        try await withSite("/login") { page in
            try await page.save("ada", adas)
            let before = Task { try await page.run(.wait, ["text": "never there", "timeout": 30]) }
            try #require(try await waitFor { page.tab.drive?.lastStep == "waits for the page" })
            let signing = Task { try await page.run(.login, ["account": "ada"]) }
            try #require(try await waitFor { page.tab.signInCover != nil })
            for action in [BrowserAction.eval, .snapshot, .screenshot, .record, .open, .back, .info, .login] {
                let said = await page.refused(action, ["js": "1", "url": "about:blank"])
                #expect(said.contains("Kelp is signing in") || page.tab.signInCover == nil, "\(action): \(said)")
            }
            #expect(
                page.tab.signInCover?.allSubviews(of: NSTextField.self).contains {
                    $0.stringValue == "Kelp is signing in"
                } != false)
            await #expect(throws: RPCError.self) { try await before.value }
            _ = try await signing.value
            #expect(page.tab.signInCover == nil)
        }
    }

    /// A login the user wants to be asked about: the answer is the question, and only their Allow for this very site
    /// and account signs in. It holds until they take it back.
    @Test(.timeLimit(minutes: 1)) func aPasswordIsAskedForOnce() async throws {
        try await withSite("/login") { page in
            try await page.save("ada", adas, .ask)
            let ask = try #require(try await page.run(.login)["ask"])
            #expect(ask["kind"] == "login" && ask["user"] == "ada" && ask["origin"]?.string == page.site.origin)
            for other in [["origin": "https://other.test", "user": "ada"], ["origin": ask["origin"]!, "user": "ben"]]
                as [[String: JSONValue]]
            {
                let claim = other.merging(["kind": "login"]) { $1 }
                let said = try? await page.run(.login, ["account": "ada", "allowed": .object(claim)])
                #expect(said == nil || said?["ask"] != nil)
            }
            #expect(try await page.entry("ada")?.rule == .ask && page.site.seen.allSatisfy { !$0.hasPrefix("POST") })
            #expect(try await page.run(.login, ["allowed": ask])["page"]?.string?.contains("ada") == true)
            #expect(try await page.entry("ada")?.rule == .use)
            _ = try await page.run(.open, ["url": .string(page.site.origin + "/login")])
            #expect(try await page.run(.login, ["account": "1"])["ask"] == nil)   // not asked again
            try await page.save("ada", adas, .ask)
            _ = try await page.run(.open, ["url": .string(page.site.origin + "/home")])
            #expect(await page.refused(.login, [:]).contains("No sign-in form"))   // nobody is asked yet
        }
    }

    /// The agent hears no name of a login it wasn't allowed: that the user may have others, and how to ask for them.
    /// Of several, the user picks one on the card; one they hid isn't among them.
    @Test(.timeLimit(minutes: 1)) func anAgentHearsOfNoLoginItMayNotUse() async throws {
        try await withSite("/login") { page in
            try await page.save("ada", adas, .ask)
            try await page.save("other", "x", .ask)
            try await page.save("hidden", "x", .hidden)
            let form = try await page.run(.reload)["form"]
            #expect(form == .object(["kind": "signIn", "accounts": 0, "others": "Kelp"]))
            let answer = try await page.run(.login), ask = try #require(answer["ask"])
            #expect(ask["kind"] == "pick" && ask["manager"] == nil && !"\(answer)".contains("ada"), "\(answer)")
            let asks = page.app.part { LoginAsks() }
            #expect(asks.asks["c1"]?.users == ["ada", "other"])
            #expect(await page.refused(.login, ["allowed": ask]).contains("didn't say which account"))
            asks.asks["c1"]?.picked = "ada"
            let signedIn = try await page.run(.login, ["allowed": ask])
            #expect(signedIn["page"]?.string?.contains("Hi, ada") == true, "\(signedIn)")

            try await page.run(.open, ["url": .string(page.site.origin + "/login")])
            let listed = try await page.run(.login)
            #expect(listed["accounts"] == .array([.object(["user": "ada"])]) && listed["others"] == "Kelp")
            let more = try await page.run(.login, ["account": "kelp"])["ask"]
            #expect(more?["kind"] == "login" && more?["user"] == "other")
            try await page.save("other", "x", .hidden)
            #expect(try await page.run(.login)["others"] == nil)
            #expect(await page.refused(.login, ["account": "kelp"]).contains("No account kelp"))
        }
    }

    /// A refused sign-in gives the page back as it was, without what was typed, which this site shows again.
    @Test(.timeLimit(minutes: 1), arguments: ["/login", "/app"])
    func aRefusedSignInLeavesNoPasswordOnThePage(path: String) async throws {
        try await withSite(path) { page in
            try await page.save("ada", "an old one")
            let said = await page.refused(.login, ["account": "ada"])
            #expect(
                said.contains("The site didn't take it.") && said.contains("Wrong password") == (path == "/login"),
                "\(said)")
            #expect(try await page.js("location.pathname").string == path)
            #expect(try await !page.finds("an old one"))
            #expect(try await page.entry("ada")?.used == nil && page.tab.signInCover == nil)
        }
    }

    /// Sites that ask for the username first, and those that never leave their document.
    @Test(.timeLimit(minutes: 1), arguments: [("/two", "Hi, ada"), ("/app", "Inside"), ("/loose", "Hi, ada")])
    func otherWaysToSignInWorkToo(path: String, shows: String) async throws {
        try await withSite(path) { page in
            try await page.save("ada", adas)
            let answer = try await page.run(.login, ["account": "ada"])
            #expect(answer["page"]?.string?.contains(shows) == true, "\(answer)")
            #expect(try await !page.finds(adas))
        }
    }

    /// A form that would put the password in the page's address isn't sent.
    @Test(.timeLimit(minutes: 1)) func aPasswordNeverGoesInAnAddress() async throws {
        try await withSite("/address") { page in
            try await page.save("ada", adas)
            #expect(
                await page.refused(.login, ["account": "ada"]).contains("would put the password in the page's address"))
            #expect(page.site.seen.allSatisfy { !$0.contains("password") })
            #expect(try await !page.finds(adas))
        }
    }

    /// Kelp makes the password of an agent's account, sends what the agent typed with it, and keeps it with the chat
    /// and what it is for. A name that has a password already stays as it is, and a refused one isn't kept.
    @Test(.timeLimit(minutes: 1)) func anAgentMakesAnAccountItUsesAgain() async throws {
        try await withSite("/join") { page in
            let words = ["user": "buyer1", "for": "buyer with\n an empty cart"] as [String: JSONValue]
            let missing = await page.refused(.signup, words)
            #expect(missing.contains("Full name, I agree to the terms"), "\(missing)")
            let fill = """
                (({elements: f}) => { f.name.value = 'Test Buyer'; f.plan.value = 'team'; f.terms.checked = true; return 1 })(
                  document.forms[0])
                """
            _ = try await page.js(fill)
            let answer = try await page.run(.signup, words)
            #expect(answer["page"]?.string?.contains("Hi, buyer1") == true, "\(answer)")
            let entry = try #require(try await page.entry("buyer1"))
            let password = try await page.passwords.password(for: entry.login)
            #expect(password.count == 20 && page.site.password(of: "buyer1") == password)
            #expect(entry.purpose == "buyer with an empty cart")
            #expect(entry.maker == Chat(title: "Search ranking", agent: "claude") && entry.rule == .use)
            #expect(try await !page.finds(password))

            let join = { try await page.run(.open, ["url": .string(page.site.origin + "/join")]) }
            _ = try await join()
            _ = try await page.js(fill)
            #expect(await page.refused(.signup, words).contains("choose another name"))
            #expect(try await page.passwords.password(for: entry.login) == password)
            let ada = await page.refused(.signup, ["user": "ada", "for": "a name the site has"])
            #expect(ada.contains("That name is taken"), "\(ada)")
            #expect(try await page.entry("ada") == nil)

            _ = try await page.run(.open, ["url": .string(page.site.origin + "/login")])
            let listed = try await page.run(.login)
            #expect(listed["accounts"]?.array?.first?["for"] == "buyer with an empty cart")
        }
    }

    /// An account the site may have made keeps its password, as nobody else knows it: the site wants an e-mail confirmed
    /// before the first sign-in, or says nothing at all. The agent hears that it's kept.
    @Test(
        .timeLimit(minutes: 1),
        arguments: [("mailed", "Confirm your e-mail first"), ("quiet", "The site didn't take it.")])
    func anAccountTheSiteMayHaveMadeKeepsItsPassword(user: String, says: String) async throws {
        try await withSite("/join") { page in
            _ = try await page.js(
                """
                (({elements: f}) => { f.name.value = 'Test Buyer'; f.plan.value = 'team'; f.terms.checked = true;
                  return 1 })(document.forms[0])
                """)
            let answer = await page.refused(.signup, ["user": .string(user), "for": "an empty cart"])
            #expect(answer.contains(says) && answer.contains("kelp browser login \(user)"), "\(answer)")
            let entry = try #require(try await page.entry(user))
            #expect(try await page.passwords.password(for: entry.login) == page.site.password(of: user))
            #expect(entry.rule == .use && entry.purpose == "an empty cart")
        }
    }

    /// A dev server on this Mac over http is a site like an https one: the agent makes an account there and signs in
    /// with it again. Each new page with a form says so, with the accounts the agent may use there; a hidden one isn't
    /// counted, and a page without a form says nothing.
    @Test(.timeLimit(minutes: 1)) func anAgentSignsInOnItsDevServerOverHTTP() async throws {
        try await withSite("/login", secure: false) { page in
            #expect(page.site.origin.hasPrefix("http://localhost:"))
            #expect(try await page.run(.reload)["form"] == .object(["kind": "signIn", "accounts": 0]))
            let join = try await page.run(.open, ["url": .string(page.site.origin + "/join")])
            #expect(join["form"] == .object(["kind": "signUp"]))
            _ = try await page.js(
                """
                (({elements: f}) => { f.name.value = 'Test Buyer'; f.plan.value = 'team'; f.terms.checked = true;
                  return 1 })(document.forms[0])
                """)
            let made = try await page.run(.signup, ["user": "buyer1", "for": "buyer with an empty cart"])
            #expect(made["page"]?.string?.contains("Hi, buyer1") == true && made["form"] == nil, "\(made)")
            let entry = try #require(try await page.entry("buyer1"))
            #expect(try await page.passwords.password(for: entry.login) == page.site.password(of: "buyer1"))

            try await page.save("hidden", "x", .hidden)
            let login = try await page.run(.open, ["url": .string(page.site.origin + "/login")])
            #expect(login["form"] == .object(["kind": "signIn", "accounts": 1]), "\(login)")
            let signedIn = try await page.run(.login, ["account": "buyer1"])
            #expect(signedIn["page"]?.string?.contains("Hi, buyer1") == true, "\(signedIn)")
        }
    }

    /// The key in an agent's address field counts the accounts its agent may know, greys where a form has none, and
    /// goes where there is neither. Signing the agent in from its card is the user's yes to a password that asks, and
    /// the agent's next answer says with which account.
    @Test(.timeLimit(minutes: 1)) func theUserSignsTheAgentInFromTheKey() async throws {
        try await withSite("/login") { page in
            let key = page.tab.key
            #expect(try await waitFor { key.look == .empty })
            try await page.save("ada", adas, .ask)
            try await page.save("hidden", "x", .hidden)
            key.read()   // saved here past the Passwords tab, which would have said so
            #expect(try await waitFor { key.look == .accounts(1) && !key.button.isHidden && key.button.title == "1" })

            let entry = try #require(try await page.entry("ada"))
            let session = try #require(page.app.session("c1"))
            await page.tab.signInForAgent(entry, session: session, store: nil)
            #expect(try await page.entry("ada")?.rule == .use)
            let next = try await page.run(.info)
            #expect(next["userSignedIn"] == "ada" && next["url"]?.string == page.site.origin + "/home", "\(next)")
            #expect(try await page.run(.info)["userSignedIn"] == nil)
            #expect(try await !page.finds(adas))
            #expect(try await waitFor { key.look == .accounts(1) })   // the site's accounts, on each of its pages

            for login in try await page.passwords.logins(for: page.site.origin) where login.username == "ada" {
                try await page.passwords.remove(login)
            }
            key.read()
            #expect(try await waitFor { key.look == .none && key.button.isHidden })   // no form, nothing it may use
        }
    }

    /// Passwords are for an agent's own page at an https site or a dev server on this Mac; nothing else says it has a
    /// sign-in form either.
    @Test func onlyAnAgentsOwnHTTPSPageIsSignedIn() async throws {
        _ = TestIsolation.root
        let app = AppModel()
        app.sessions = [Session(id: "c1", worktreeId: "w", cwd: "/tmp", command: "claude", agent: "claude")]
        for (uri, address, words) in [
            (TabURI.agentPage("about:blank", session: "c1"), "http://shop.example/login", "dev servers on this Mac"),
            ("about:blank", "https://shop.example/login", "a page of your own")
        ] {
            let tab = BrowserTab(uri: uri, app: app)
            tab.web.loadHTMLString("<form><input type=password></form>", baseURL: URL(string: address))
            #expect(try await waitFor { tab.web.url?.absoluteString == address && !tab.web.isLoading })
            let went = JSONValue.object(["page": "- textbox"])
            #expect(await tab.formNoted(.open, went, .object(["workspace": "w"])) == went)
            for action in [BrowserAction.login, .signup] {
                do {
                    _ = try await tab.browse(action, .object(["session": "c1", "user": "a", "for": "b"]))
                    Issue.record("\(action) at \(address)")
                } catch { #expect("\(error)".contains(words), "\(error)") }
            }
        }
    }
}
