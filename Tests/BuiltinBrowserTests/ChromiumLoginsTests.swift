import CommonCrypto
import Core
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

/// What Chrome wrote for the password "made-up-chrome-secret", with the key of its `--use-mock-keychain`.
private let chromes = "763130448D62B9D80453245B5189925016F863FC56EA6D67A1A1496DAE0D25F1B69129"
private let secret = "mock_password"

@Test func aPasswordOpensAsChromeLockedIt() throws {
    let key = ChromiumLogins.key(secret)
    #expect(ChromiumLogins.open(chromes, key) == "made-up-chrome-secret")
    #expect(ChromiumLogins.open(chromes, ChromiumLogins.key("another")) == nil)
    #expect(ChromiumLogins.open(chromes.replacingOccurrences(of: "763130", with: "763131"), key) == nil)   // "v11"
    #expect(ChromiumLogins.open("", key) == nil)
    #expect(try ChromiumLogins.open(locked("pa+ss wörd&1"), key) == "pa+ss wörd&1")
}

/// How the user answers when macOS asks about the browser's key, and how often it asked.
private final class Keys: @unchecked Sendable {
    private let lock = NSLock()
    private var said: Result<String?, any Error> = .success(secret), count = 0
    var answer: Result<String?, any Error> {
        get { lock.withLock { said } }
        set { lock.withLock { said = newValue } }
    }
    var asked: Int { lock.withLock { count } }
    func forget() { lock.withLock { count = 0 } }
    func read() throws -> String? {
        lock.withLock { count += 1 }
        return try answer.get()
    }
}

extension OneAtATime {
    /// A site's logins come from every profile and both of its files, the newest password for each username. The key is
    /// asked for only when the browser has one for the site.
    @Test(.timeLimit(minutes: 1)) func aBrowsersLoginsComeFromItsFiles() async throws {
        let rig = try await AppRig(), folder = rig.root.appending(path: "Any Browser #1"), keys = Keys()
        defer { rig.done() }
        let browser = ChromiumLogins(
            "Arc", in: folder, rig.app, secret: { _ in try keys.read() }, hasSecret: { _ in true })
        #expect(!browser.isHere)
        #expect(try await browser.logins(at: "https://shop.example").isEmpty)
        try save(
            [
                Row("https://shop.example/login", "robin", try locked("an old one"), changed: 1),
                Row("https://admin.shop.example/", "sam", try locked("sam's"), changed: 9),
                Row("https://shop.example/", "never", chromes, never: true),
                Row("https://shop.example/", "basic", chromes, scheme: 1), Row("https://shop.example/", "none", ""),
                Row("http://shop.example/", "plain", chromes), Row("https://notshop.example/", "far", chromes)
            ], in: folder.appending(path: "Default/Login Data"))
        let account = folder.appending(path: "Profile 1/Login Data For Account")
        try save([Row("https://shop.example/", "robin", chromes, changed: 5)], in: account)
        #expect(browser.isHere && !browser.offers)   // only Chrome is offered in a chat

        // The names for the user's own list need no key: macOS could ask about it at each click in a field.
        #expect(try await browser.accounts(at: "https://shop.example").map(\.username) == ["robin", "sam"])
        // Nor do all of them, for the Passwords tab, which lists them once it is connected.
        try await browser.list()
        #expect(browser.saved == nil)
        #expect(await browser.connect() && keys.asked == 1)
        try await browser.list()
        #expect(browser.saved?.map(\.username).sorted() == ["far", "robin", "sam"] && keys.asked == 1)
        browser.disconnect()
        #expect(browser.saved == nil)
        keys.forget()
        let found = try await browser.logins(at: "https://shop.example")
        #expect(found.map(\.login.username) == ["robin", "sam"])
        #expect(found.map(\.password) == ["made-up-chrome-secret", "sam's"])
        #expect(keys.asked == 1)
        #expect(try await browser.logins(at: "https://tide.example").isEmpty && keys.asked == 1)

        func refusal() async -> String {
            do { return "found \(try await browser.logins(at: "https://shop.example").count)" } catch {
                return AppModel.message(error)
            }
        }
        keys.answer = .success("another")
        #expect(await refusal().contains("can't open the passwords Arc keeps"))
        keys.answer = .failure(Keychain.Denied())
        #expect(await refusal().contains("didn't let Kelp read Arc's key"))
        try Data("no database".utf8).write(to: account)
        #expect(await refusal().contains("can't read the passwords Arc keeps"))
    }

    /// An agent signs in with a login Chrome keeps: offered once, connected with macOS's own question, asked about by
    /// name, and gone for agents once disconnected. A closed Bitwarden isn't opened for a login Chrome has.
    @Test(.timeLimit(minutes: 1)) func anAgentSignsInFromTheUsersChrome() async throws {
        let rig = try await AppRig(), folder = rig.root.appending(path: "Chrome"), keys = Keys()
        defer { rig.done() }
        await rig.app.uiState.load()
        try await withSite("/login", app: rig.app) { page in
            let app = page.app, site = page.site.origin, asks = app.part { LoginAsks() }
            let chrome = ChromiumLogins(
                "Chrome", in: folder, app, secret: { _ in try keys.read() }, hasSecret: { _ in true })
            app.part { ChromiumLogins.All(app) }.browsers = [chrome]
            #expect(try await page.run(.login)["accounts"] == .array([]))   // no Chrome here: nothing to offer
            try save(
                [Row(site + "/login", "ada", try locked("pa+ss wörd&1"))],
                in: folder.appending(path: "Default/Login Data"))
            #expect(try await page.run(.reload)["form"]?["others"] == "Chrome")
            let offer = try #require(try await page.run(.login)["ask"])
            #expect(offer["kind"] == "offer" && offer["manager"] == "Chrome" && keys.asked == 0)

            keys.answer = .failure(Keychain.Denied())
            #expect(await asks.asks["c1"]?.connect() == false && !chrome.isConnected)
            keys.answer = .success(secret)
            #expect(await asks.asks["c1"]?.connect() == true && chrome.isConnected)
            Bitwarden.of(app).account = "robin@example.com"
            let ask = try #require(try await page.run(.login, ["allowed": offer])["ask"])
            #expect(ask["kind"] == "login" && ask["user"] == "ada" && ask["manager"] == "Chrome", "\(ask)")
            let signedIn = try await page.run(.login, ["allowed": ask])
            #expect(signedIn["page"]?.string?.contains("Hi, ada") == true, "\(signedIn)")
            #expect(try await !page.finds("pa+ss wörd&1"))
            let lent = try await LoginSources.lent(page.passwords, app).filter { $0.login.origin == site }
            #expect(lent.map(\.manager) == ["Chrome"])

            try await page.run(.open, ["url": .string(site + "/login")])
            #expect(try await page.run(.login)["others"] == "Bitwarden or Chrome")
            #expect(try await page.run(.login, ["account": "ada"])["ask"] == nil)   // not asked again
            Bitwarden.of(app).account = nil
            // Asked for as Google, it has no more than the user allowed already.
            try await page.run(.open, ["url": .string(site + "/login")])
            #expect(await page.refused(.login, ["account": "google"]).contains("No account google"))
            chrome.disconnect()
            #expect(try await LoginSources.lent(page.passwords, app).isEmpty)
            chrome.stopOffering()
            #expect(try await page.run(.login)["accounts"] == .array([]))
            for entry in lent { try await page.passwords.remove(entry.login) }
        }
    }
}

private struct Row {
    let address: String, user: String, locked: String, changed: Int, scheme: Int, never: Bool
    init(_ address: String, _ user: String, _ locked: String, changed: Int = 1, scheme: Int = 0, never: Bool = false) {
        (self.address, self.user, self.locked) = (address, user, locked)
        (self.changed, self.scheme, self.never) = (changed, scheme, never)
    }
}

/// Writes `rows` as Chrome 161 keeps them, in the columns Kelp reads.
private func save(_ rows: [Row], in file: URL) throws {
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let values = rows.map {
        "('\($0.address)', '\($0.user)', x'\($0.locked)', \($0.changed), \($0.never ? 1 : 0), \($0.scheme))"
    }
    let sqlite = Process()
    sqlite.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    sqlite.arguments = [
        file.path,
        """
        create table logins (origin_url VARCHAR NOT NULL, username_value VARCHAR, password_value BLOB,
        date_created INTEGER NOT NULL, blacklisted_by_user INTEGER NOT NULL, scheme INTEGER NOT NULL,
        date_password_modified INTEGER NOT NULL DEFAULT 0);
        insert into logins(origin_url, username_value, password_value, date_created, blacklisted_by_user, scheme)
        values \(values.joined(separator: ", "));
        """
    ]
    try sqlite.run()
    sqlite.waitUntilExit()
    try #require(sqlite.terminationStatus == 0)
}

/// `text` locked as the browser does, in hex.
private func locked(_ text: String) throws -> String {
    let key = Array(ChromiumLogins.key(secret)), input = Array(text.utf8), iv = [UInt8](repeating: 32, count: 16)
    var out = [UInt8](repeating: 0, count: input.count + 16), size = 0
    let status = CCCrypt(
        CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), key, key.count, iv,
        input, input.count, &out, out.count, &size)
    try #require(status == kCCSuccess)
    return (Array("v10".utf8) + out.prefix(size)).map { String(format: "%02X", $0) }.joined()
}
