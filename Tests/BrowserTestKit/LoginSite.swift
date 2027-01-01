import Foundation
import Network
import TestSupport
import Testing

@testable import BuiltinBrowser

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
