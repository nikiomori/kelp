import AppKit
import Network
import Security
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import BuiltinBrowser
@testable import Core
@testable import KelpKit

private typealias Login = BrowserPasswords.Login
private typealias Chat = BrowserPasswords.Chat

/// A site on this Mac, over HTTPS or as a dev server over http, with accounts of its own: what it was sent shows
/// what an agent's sign-in really does.
final class LoginSite: @unchecked Sendable {   // its state is only touched on `queue`
    private let listener: NWListener, queue = DispatchQueue(label: "login-site"), secure: Bool
    private var accounts = ["ada": "pa+ss wörd&1"], requests: [String] = []
    /// Those that are asked for a code of `secret` next, in a page that asks for it this way (`LoginSite.codeForm`).
    private let guarded = ["field": "x", "boxes": "x", "loose": "x", "late": "x", "wrong": "x"]
    static let secret = "GEZD GNBV GY3T QOJQ GEZD GNBV GY3T QOJQ"
    var origin: String { "\(secure ? "https" : "http")://localhost:\(listener.port?.rawValue ?? 0)" }

    init(secure: Bool = true) async throws {
        self.secure = secure
        var parameters = NWParameters.tcp
        if secure {
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(
                tls.securityProtocolOptions, try #require(sec_identity_create(try Self.identity.get())))
            parameters = NWParameters(tls: tls)
        }
        listener = try NWListener(using: parameters, on: .any)
        listener.newConnectionHandler = { [self] connection in
            connection.start(queue: queue)
            read(connection, Data())
        }
        listener.start(queue: queue)
        #expect(try await waitFor { listener.port.map { $0.rawValue != 0 } == true })
        guard secure, let port = listener.port?.rawValue else { return }
        var certificate: SecCertificate?
        SecIdentityCopyCertificate(try Self.identity.get(), &certificate)
        let own = SecCertificateCopyData(try #require(certificate)) as Data
        // As if the user had opened the site though its certificate can't be checked.
        await MainActor.run { BrowserTab.trusted["localhost:\(port)"] = own }
    }
    func stop() { listener.cancel() }
    var seen: [String] { queue.sync { requests } }
    func password(of user: String) -> String? { queue.sync { accounts[user] } }

    /// The run's one certificate for localhost, made when a site first asks and kept in memory only.
    nonisolated(unsafe) private static let identity = Result { try makeIdentity() }
    private static func makeIdentity() throws -> SecIdentity {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tls-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = { (name: String) in folder.appendingPathComponent(name).path }
        for words in [
            [
                "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=localhost", "-keyout",
                file("key"), "-out", file("cert")
            ],
            [
                "pkcs12", "-export", "-inkey", file("key"), "-in", file("cert"), "-out", file("p12"), "-passout",
                "pass:test"
            ]
        ] {
            let openssl = Process()
            openssl.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            openssl.arguments = words
            openssl.standardError = FileHandle.nullDevice
            try openssl.run()
            openssl.waitUntilExit()
        }
        var items: CFArray?
        guard #available(macOS 15, *) else { throw CocoaError(.featureUnsupported) }   // else it'd go in the keychain
        let options = [kSecImportExportPassphrase: "test", kSecImportToMemoryOnly: true] as CFDictionary
        let data = try Data(contentsOf: folder.appendingPathComponent("p12"))
        try #require(SecPKCS12Import(data as CFData, options, &items) == errSecSuccess)
        let first = try #require((items as? [[String: Any]])?.first?[kSecImportItemIdentity as String])
        // A CF type, which the key names and `as?` can\'t check.
        return first as! SecIdentity   // swiftlint:disable:this force_cast
    }

    private func read(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 100_000) { [self] more, _, done, _ in
            let data = before + (more ?? Data()), text = String(decoding: data, as: UTF8.self)
            guard let split = text.range(of: "\r\n\r\n") else {
                if done { connection.cancel() } else { read(connection, data) }
                return
            }
            let length = text.firstMatch(of: /(?i)content-length: (\d+)/).flatMap { Int($0.1) } ?? 0
            guard text[split.upperBound...].utf8.count >= length else { return read(connection, data) }
            let reply = answer(String(text[..<split.lowerBound]), String(text[split.upperBound...]))
            connection.send(
                content: Data(
                    ("HTTP/1.1 \(reply.0)\r\nContent-Type: text/html; charset=utf-8\r\n"
                        + "Content-Length: \(reply.1.utf8.count)\r\nConnection: close\r\n\r\n\(reply.1)").utf8),
                completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    private func answer(_ head: String, _ body: String) -> (String, String) {
        let line = head.split(separator: " "), path = String(line[1]), address = String(path.prefix { $0 != "?" })
        requests.append("\(line[0]) \(path)")
        let form = Dictionary(
            (URLComponents(string: "?" + body.replacingOccurrences(of: "+", with: "%20"))?.queryItems ?? [])
                .map { ($0.name, $0.value ?? "") }
        ) { $1 }
        let user = form["user"] ?? "", right = accounts[user] == form["password"] && form["password"] != nil
        let cookie = head.firstMatch(of: /who=(\w+)/).map { String($0.1) }
        switch (line[0], address) {
        case ("POST", "/session") where guarded[user] != nil && guarded[user] == form["password"]:
            return ("303 See Other\r\nSet-Cookie: half=\(user)\r\nLocation: /code", "")
        case ("POST", "/code"):
            let code = OneTimeCode(Self.secret), half = head.firstMatch(of: /half=(\w+)/).map { String($0.1) } ?? ""
            let given = form["code"] ?? ""
            guard [0, -30].contains(where: { code?.code(at: .now + $0) == given }) else {
                return ("200 OK", "<p role=alert>Wrong code</p>" + Self.codeForm(half))
            }
            return ("303 See Other\r\nSet-Cookie: who=\(half)\r\nLocation: /home", "")
        case (_, "/code"):
            return ("200 OK", Self.codeForm(head.firstMatch(of: /half=(\w+)/).map { String($0.1) } ?? ""))
        case ("POST", "/session") where user == "mailed":
            return ("200 OK", Self.signIn("<p role=alert>Confirm your e-mail first</p>"))
        case ("POST", "/session") where right:
            return ("303 See Other\r\nSet-Cookie: who=\(user)\r\nLocation: /home", "")
        case ("POST", "/session"):
            // It shows what was typed, as some sites do.
            return ("200 OK", Self.signIn("<p role=alert>Wrong password</p>", typed: form["password"] ?? ""))
        case ("POST", "/accounts") where user == "quiet":   // made, and the page is left as it was
            accounts[user] = form["password"]
            return ("204 No Content", "")
        case ("POST", "/accounts") where accounts[user] == nil && form["terms"] == "on" && form["plan"] == "team":
            accounts[user] = form["password"]
            return ("303 See Other\r\nLocation: /login", "")   // it wants a sign-in next
        case ("POST", "/accounts"): return ("200 OK", Self.signUp("<p class='form-error'>That name is taken</p>"))
        case ("POST", "/api"): return (right ? "200 OK" : "403 Forbidden", "")
        case (_, "/home"): return ("200 OK", "<title>Home</title><h1>Hi, \(cookie ?? "stranger")</h1>")
        case (_, "/join"): return ("200 OK", Self.signUp(""))
        case (_, "/two"): return ("200 OK", Self.twoSteps)
        case (_, "/app"): return ("200 OK", Self.app)
        case (_, "/around"): return ("200 OK", "<iframe src='/bare' style='width: 500px; height: 300px'></iframe>")
        case (_, "/bare"): return ("200 OK", Self.bare)
        case (_, "/loose"): return ("200 OK", Self.loose)
        case (_, "/address"):
            return ("200 OK", Self.signIn("").replacingOccurrences(of: "method=post action=/session", with: ""))
        default: return ("200 OK", Self.signIn(""))
        }
    }

    private static func signIn(_ said: String, typed: String = "") -> String {
        """
        <title>Sign in</title><div style="height: 1200px">News</div>\(said)<form method=post action=/session>
        <label>Username <input name=user></label><input name=password type=password value="\(typed.replacingOccurrences(of: "&", with: "&amp;"))">
        <button>Sign in</button></form>
        <div style="position: fixed; inset: 0; background: white">We use cookies</div>
        """
    }
    private static func signUp(_ said: String) -> String {
        """
        <title>Create account</title>\(said)<form method=post action=/accounts>
        <label>Full name <input name=name required></label><label>Username <input name=user></label>
        <label>Plan <select name=plan><option>free<option>team</select></label>
        <label><input type=checkbox name=terms required> I agree to the terms</label>
        <input name=password type=password autocomplete=new-password><button>Create account</button></form>
        """
    }
    private static func codeForm(_ account: String) -> String {
        let field = "<label>Authentication code <input name=code></label>"
        return switch account {
        // A box a digit, and the page sends itself at the last one. Pressed too, the button would send it again.
        case "boxes":
            """
            <title>Code</title><form>\(String(repeating: "<input maxlength=1 class=d>", count: 6))
            <button>Verify</button></form><script>
            const form = document.forms[0], join = () => [...document.querySelectorAll('.d')].map(e => e.value).join('');
            const send = async () => { const r = await fetch('/code', {method: 'POST',
              body: new URLSearchParams({code: join()})}); if (r.url.endsWith('/home')) location = '/home' };
            form.oninput = () => { if (join().length === 6) send() };
            form.onsubmit = e => { e.preventDefault(); send() };
            </script>
            """
        case "loose":
            """
            <title>Code</title><div><input id=otp placeholder="6-digit code" autocomplete=one-time-code>
            <button type=button onclick="send()">Verify</button></div><script>
            const send = async () => { const r = await fetch('/code', {method: 'POST',
              body: new URLSearchParams({code: otp.value})}); if (r.url.endsWith('/home')) location = '/home' };
            </script>
            """
        case "late":
            """
            <title>Code</title><main>One moment</main><script>setTimeout(() => document.querySelector('main').innerHTML =
              `<form method=post action=/code>\(field)<input name=zip placeholder="Zip code"><button>Go</button></form>`, 900)
            </script>
            """
        default: "<title>Code</title><form method=post action=/code>\(field)<button>Verify</button></form>"
        }
    }
    /// The username first, then the password in its place, then a cookie and the next page.
    private static let twoSteps = """
        <title>Sign in</title><form method=post action=/session><input name=user autocomplete=username><button>Next</button></form>
        <script>let user; document.forms[0].onsubmit = e => {
          if (user) return; e.preventDefault(); user = e.target.user.value;
          setTimeout(() => { e.target.innerHTML =
            `<input type=hidden name=user value=${user}><input name=password type=password><button>Sign in</button>` }, 300) }
        </script>
        """
    /// No `<form>`: the page's script reads the fields at a click.
    private static let loose = """
        <title>Sign in</title><div><label>Username <input id=user></label><input id=pw type=password>
        <button type=button onclick="send()">Sign in</button></div><script>
        const send = async () => { const ok = (await fetch('/session', {method: 'POST',
          body: new URLSearchParams({user: user.value, password: pw.value})})).ok; if (ok) location = '/home' };
        </script>
        """
    /// The sign-in alone, as a page of another site shows it in a frame.
    private static let bare = """
        <form method=post action=/session><input name=user id=user autocomplete=username>
        <input name=password id=pw type=password><button id=go>Sign in</button></form>
        """
    /// Never leaves its document, and keeps the login in this window's storage.
    private static let app = """
        <title>App</title><main></main><script>
        const draw = () => document.querySelector('main').innerHTML = sessionStorage.token ? '<h1>Inside</h1>' :
          '<form><label>Username <input name=user></label><input name=password type=password><button>Sign in</button></form>';
        draw();
        document.onsubmit = async e => { e.preventDefault();
          const ok = (await fetch('/api', {method: 'POST', body: new URLSearchParams(new FormData(e.target))})).ok;
          if (ok) { sessionStorage.token = 't1'; draw(); } };
        </script>
        """
}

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
