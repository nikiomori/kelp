import AppKit
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@testable import Core
@testable import CorePasswords
@_spi(Window) @testable import KelpKit

/// Which of Bitwarden's logins Kelp may type on a page: those saved for its site, over https, that don't want the
/// master password each time.
@Test(arguments: [
    ("https://shop.example", ["https://shop.example/login"], true),
    ("https://admin.shop.example", ["https://shop.example"], true), ("https://shop.example", ["shop.example"], true),
    ("https://shop.example", ["https://other.example", "https://shop.example"], true),
    ("https://shop.example", ["https://evil-shop.example"], false),
    ("https://shop.example", ["http://shop.example"], false),
    ("http://localhost:3000", ["http://localhost:3000"], false),
    ("https://a.vercel.app", ["https://b.vercel.app"], false),
    ("https://shop.example", ["androidapp://shop.example"], false),
    ("https://shop.example", [], false)
])
func bitwardensLoginsAreForTheirOwnSite(page: String, saved: [String], usable: Bool) {
    #expect(
        Bitwarden.usable([bitwardenItem("robin", saved)], at: page).map(\.login.username) == (usable ? ["robin"] : []))
}

func bitwardenItem(
    _ user: String?, _ uris: [String], _ password: String? = "secret", _ more: [String: JSONValue] = [:],
    code: String? = nil
) -> JSONValue {
    .object(
        [
            "login": .object([
                "username": user.map(JSONValue.string) ?? .null, "password": password.map(JSONValue.string) ?? .null,
                "uris": .array(uris.map { .object(["uri": .string($0)]) }),
                "totp": code.map(JSONValue.string) ?? .null
            ])
        ].merging(more) { $1 })
}

@Test func someOfBitwardensLoginsAreLeftOut() {
    let here = ["https://shop.example"]
    let items = [
        bitwardenItem("guarded", here, "x", ["reprompt": 1]),
        bitwardenItem("gone", here, "x", ["deletedDate": "2026-01-01"]),
        bitwardenItem("masked", here, nil), bitwardenItem("empty", here, ""), bitwardenItem(nil, here),
        .object(["secureNote": .object([:])]),
        bitwardenItem("robin", ["https://shop.example"], "for the site"),
        bitwardenItem("robin", ["https://admin.shop.example"], "for this very address"), bitwardenItem("sam", here)
    ]
    let found = Bitwarden.usable(items, at: "https://admin.shop.example")
    #expect(found.map(\.login.username) == ["robin", "sam"])
    #expect(found.first?.password == "for this very address")
}

@Test func anAnswerIsReadOnceItIsWhole() throws {
    let whole = "HTTP/1.1 200 OK\r\nContent-Type: x\r\nContent-Length: 4\r\n\r\nabcd"
    #expect(try BitwardenLine.body(of: Data(whole.utf8)) == Data("abcd".utf8))
    for cut in [1, 5, 30] { #expect(try BitwardenLine.body(of: Data(whole.utf8.dropLast(cut))) == nil) }
    #expect(throws: BitwardenLine.Gone.self) { try BitwardenLine.body(of: Data("HTTP/1.1 200 OK\r\n\r\nab".utf8)) }
}

/// A master password goes to an https server only.
@Test(arguments: [
    ("vault.example.com", "https://vault.example.com"), (" https://vault.example.com ", "https://vault.example.com"),
    ("http://vault.example.com", nil), ("", nil)
])
func bitwardensServerIsAnHTTPSOne(typed: String, address: String?) {
    #expect(BitwardenSheet.address(.own, typed) == address)
    #expect(BitwardenSheet.address(.eu, typed) == "https://vault.bitwarden.eu")
}

/// Kelp runs the tool only as Bitwarden signed it: another program, signed or not, doesn't start.
@Test func onlyBitwardensOwnToolRuns() async throws {
    #expect(!BitwardenTool.isSigned(URL(fileURLWithPath: "/usr/bin/perl")))
    var tool = try standIn()
    defer { drop(tool) }
    tool.trusts = BitwardenTool.isSigned
    await #expect(throws: UntrustedTool.self) { try await tool.run(["lock"]) }
    await #expect(throws: UntrustedTool.self) { try await tool.serve() }
    #expect(heard(tool).isEmpty)
}

extension OneAtATime {
    /// Signs in with the password and the code it asks for, opens, and closes by itself. Neither is on a command line, and
    /// what goes wrong is said in Bitwarden's words.
    @Test(.timeLimit(minutes: 1)) func bitwardenConnectsOpensAndCloses() async throws {
        _ = testHome
        let app = AppModel(), bitwarden = Bitwarden(app), tool = try standIn(["wants-code": ""])
        defer { drop(tool) }
        bitwarden.tool = tool
        func connect(_ password: String, _ code: String?) async -> String? {
            do {
                try await bitwarden.connect(server: "https://v.example", email: "robin@example.com", password: password)
                {
                    $0 == .code ? code : "asked \($0)"
                }
                return nil
            } catch is CancellationError { return "cancelled" } catch { return error.localizedDescription }
        }
        #expect(await connect("wrong", nil) == "Username or password is incorrect. Try again.")
        #expect(await connect(phrase, "1") == "Two-step token is invalid. Try again.")
        #expect(await connect(phrase, nil) == "cancelled")
        // Cancelled while the tool waits for something else, it is stopped too.
        let slow = Task { try await tool.run(["hang"]) }
        #expect(try await waitFor { heard(tool).contains { $0.hasPrefix("hang ") } })
        let pid = try #require(heard(tool).last.flatMap { $0.split(separator: " ").last }.flatMap { pid_t($0) })
        slow.cancel()
        await #expect(throws: CancellationError.self) { try await slow.value }
        #expect(try await waitFor { kill(pid, 0) != 0 })
        #expect(bitwarden.account == nil && !bitwarden.isOpen)
        #expect(await connect(phrase, "123456") == nil)
        #expect(bitwarden.account == "robin@example.com" && bitwarden.isOpen)
        #expect(
            heard(tool).contains("config server https://v.example")
                && heard(tool).contains("login robin@example.com --raw")
        )
        #expect(!heard(tool).joined().contains(phrase) && !heard(tool).joined().contains("123456"))

        bitwarden.lock()
        #expect(!bitwarden.isOpen)
        #expect(try await waitFor { heard(tool).last == "ended" })   // nothing is left running
        await #expect(throws: Bitwarden.Locked.self) { try await bitwarden.logins(at: "https://shop.example") }
        await #expect(throws: BitwardenLine.Said.self) { try await bitwarden.unlock("wrong") }
        #expect(!bitwarden.isOpen)

        bitwarden.idle = .milliseconds(50)
        try await bitwarden.unlock(phrase)
        #expect(try await waitFor { !bitwarden.isOpen })
        try await bitwarden.disconnect()
        #expect(bitwarden.account == nil && heard(tool).last == "logout")
    }
}

extension OneAtATime {
    /// An agent signs in with a login of the user's Bitwarden. It is asked about step by step, the agent hears no
    /// account's name before the user allowed it, and the next time nobody is asked.
    @Test(.timeLimit(minutes: 1)) func anAgentSignsInFromTheUsersBitwarden() async throws {
        try await withSite("/login") { page in
            let app = page.app, bitwarden = Bitwarden.of(app), site = page.site.origin
            let tool = try standIn([
                "items.json": String(
                    decoding: JSONEncoder().encode([
                        bitwardenItem("ada", [site], "pa+ss wörd&1"), bitwardenItem("other", [site]),
                        bitwardenItem("far", ["https://x.example"])
                    ]), as: UTF8.self)
            ])
            defer { drop(tool) }
            bitwarden.tool = tool
            #expect(try await page.run(.login)["accounts"] == .array([]))   // no Bitwarden here: nothing to offer
            bitwarden.isInstalled = { true }
            #expect(try await page.run(.reload)["form"]?["others"] == "Bitwarden")   // so the agent tries `login`
            #expect(!bitwarden.mayHelp(at: "http://localhost:3000"))
            func asked(_ answer: JSONValue, _ kind: PasswordAsk.Kind) -> JSONValue? {
                #expect(answer["ask"]?["kind"] == .string(kind.rawValue), "\(answer)")
                return answer["ask"]
            }
            let offer = try #require(try await asked(page.run(.login), .offer))
            bitwarden.account = "robin@example.com"
            let unlock = try #require(try await asked(page.run(.login, ["allowed": offer]), .unlock))
            let asks = app.part { LoginAsks() }
            #expect(await asks.asks["c1"]?.unlock("wrong") == "That isn’t your master password.")
            #expect(await asks.asks["c1"]?.unlock(phrase) == nil)
            let answer = try await page.run(.login, ["allowed": unlock])
            let pick = try #require(asked(answer, .pick))
            #expect(asks.asks["c1"]?.users == ["ada", "other"])
            #expect(!"\(answer)".contains("ada"))
            // An Allow that says no account, as a phone's would, signs nobody in.
            #expect(await page.refused(.login, ["allowed": pick]).contains("didn't say which account"))
            asks.asks["c1"]?.picked = "ada"
            let signedIn = try await page.run(.login, ["allowed": pick])
            #expect(signedIn["page"]?.string?.contains("Hi, ada") == true, "\(signedIn)")
            #expect(try await !page.finds("pa+ss wörd&1"))

            // The answer is kept in Kelp, the password isn't.
            let lent = try await page.passwords.lent().filter { $0.login.origin == site }
            #expect(lent.map(\.login.username) == ["ada"] && lent.first?.manager == "Bitwarden")
            #expect(lent.first?.user?.title == "Search ranking" && lent.first?.rule == .use)
            #expect(try await page.passwords.entries().allSatisfy { $0.login.origin != site })
            let login = try #require(lent.first?.login)
            await #expect(throws: (any Error).self) { try await page.passwords.password(for: login) }

            try await page.run(.open, ["url": .string(site + "/login")])
            let listed = try await page.run(.login)
            #expect(listed["accounts"] == .array([.object(["user": "ada"])]) && listed["others"] == "Bitwarden")
            #expect(try await page.run(.login, ["account": "ada"])["ask"] == nil)   // not asked again
            #expect(page.site.seen.last == "GET /home")

            // Asked for by its name, it asks about the one the user hasn't allowed yet.
            try await page.run(.open, ["url": .string(site + "/login")])
            let more = try #require(try await asked(page.run(.login, ["account": "bitwarden"]), .login))
            #expect(more["user"] == "other")
            // Closed, it asks to be opened. Hidden from agents, the login isn't there for them.
            bitwarden.lock()
            _ = try await asked(page.run(.login, ["account": "ada"]), .unlock)
            try await page.passwords.set(.hidden, for: [login])
            #expect(await page.refused(.login, ["account": "ada"]).contains("No account ada"))
            try await page.passwords.remove(login)
            let left = try await page.passwords.lent().map(\.login)
            #expect(!left.contains(login))
        }
    }
}

/// A login is listed once, under the first address Kelp may type it at. One without a username or an https address
/// isn't.
@Test func aManagersLoginIsListedUnderOneAddress() {
    let rows: [(uris: [String], user: String?, listed: String?)] = [
        (["https://www.shop.example/login?a=1"], "robin", "https://www.shop.example"),
        (["shop.example"], "robin", "https://shop.example"),
        (["androidapp://a", "http://b.example", "https://c.example", "https://d.example"], "sam", "https://c.example"),
        (["http://plain.example"], "robin", nil), ([], "robin", nil), (["https://shop.example"], nil, nil),
        (["https://shop.example/again"], "robin", nil)   // there already
    ]
    let saved = rows.map { FoundLogin.Saved(addresses: $0.uris, username: $0.user, password: "x") }
    #expect(FoundLogin.listed(saved).map(\.origin) == rows.compactMap(\.listed))
}

/// What a file has is there when Bitwarden has it for the site, with that password. Another password counts only for
/// the very same address: elsewhere on the site it may be another account's, so the file's comes in too.
@Test func aFileIsComparedWithAllOfBitwarden() async throws {
    let items = [
        bitwardenItem("robin", ["https://shop.example/login", "https://pay.example"], "p1"),
        bitwardenItem("guarded", ["https://bank.example"], "p2", ["reprompt": 1]),
        bitwardenItem("gone", ["https://bank.example"], "p3", ["deletedDate": "2026-01-01"])
    ]
    let rows: [(site: String, user: String, password: String, found: String)] = [
        ("shop.example", "robin", "p1", "same"), ("admin.shop.example", "robin", "p1", "same"),
        ("pay.example", "robin", "old", "other"), ("admin.shop.example", "robin", "old", "new"),
        ("shop.example", "sam", "p1", "new"), ("mail.example", "robin", "p1", "new"),
        ("bank.example", "guarded", "p2", "same"), ("bank.example", "gone", "p3", "new")
    ]
    for row in rows {
        let login = try #require(BrowserPasswords.Login(site: row.site, username: row.user))
        let there = await Bitwarden.compare([.init(login: login, password: row.password)], with: items)
        let found = there.same.contains(login) ? "same" : there.other.contains(login) ? "other" : "new"
        #expect(found == row.found, "\(row)")
    }
}

extension OneAtATime {
    /// A file's logins go to Bitwarden as logins of their own, also beside one of the same site and name. When its
    /// server takes no more for now, the rest goes a little later.
    @Test(.timeLimit(minutes: 1)) func aFilesLoginsMoveToBitwardenInRounds() async throws {
        _ = testHome
        _ = NSApplication.shared   // giving up would show a banner
        let app = AppModel(), bitwarden = Bitwarden.of(app), passwords = BrowserPasswords(store: nil)
        try await passwords.removeAll()
        let kept = bitwardenItem("robin", ["https://shop.example"], "mine", ["id": "1"])
        let tool = try standIn([
            "items.json": String(decoding: JSONEncoder().encode([kept]), as: UTF8.self), "takes": "2"
        ])
        defer { drop(tool) }
        (bitwarden.tool, bitwarden.account, bitwarden.pace) = (tool, "robin@example.com", .milliseconds(20))
        try await bitwarden.unlock(phrase)
        await LoginSources.list(app)
        let file = tool.folder.appendingPathComponent("Google Passwords.csv")
        try """
        name,url,username,password,note
        a,https://shop.example/login,robin,mine,
        b,https://admin.shop.example,robin,p1,
        c,https://www.shop.example,robin,p2,
        d,https://mail.example,robin,p3,
        e,https://pay.example,sam,p4,
        f,https://pay.example,ada,p5,
        """.write(to: file, atomically: true, encoding: .utf8)
        let found = try await PasswordImport.read(file, for: nil, beside: bitwarden)
        #expect(found.manager == "Bitwarden" && found.new.count == 5)
        #expect(found.had == [.init(place: "Bitwarden", same: 1, other: 0), .init(place: "Kelp", same: 0, other: 0)])
        // Agents ask about what goes to Bitwarden, also before it is there, and the sheet says so.
        try await passwords.setUndecided(.use)
        let opened = try await PasswordImport.read(file, for: nil, beside: bitwarden)
        #expect(opened.rule(stays: false) == .ask && opened.rule(stays: true) == .use)
        try await passwords.add(found.new, for: found.manager)
        let waiting = try await passwords.entries()
        #expect(waiting.count == 5 && waiting.allSatisfy { $0.rule == .ask })   // safe before the first one moves
        try await passwords.setUndecided(.ask)
        bitwarden.moveIn()
        #expect(try await waitFor(20) { try await passwords.entries().isEmpty })
        #expect(
            try bitwardensOwn(tool).sorted() == [
                "ada: p5", "robin: mine", "robin: p1", "robin: p2", "robin: p3", "sam: p4"
            ])
        let there = Set(bitwarden.saved ?? [])
        #expect(found.new.allSatisfy { there.contains($0.login) })   // what the sheet counts
        try await passwords.removeAll()
    }

    /// A password saved in a space with logins of its own goes to Bitwarden as any other.
    @Test(.timeLimit(minutes: 1)) func aSpacesPasswordMovesToBitwardenToo() async throws {
        let rig = try AskRig(), bitwarden = Bitwarden.of(rig.app), tool = try standIn()
        defer {
            rig.window.orderOut(nil)
            drop(tool)
        }
        rig.place.all.add("Work")
        rig.place.all.change(rig.place.all.current) { $0.ownLogins = true }
        let store = try #require(rig.place.all.logins(of: rig.place.all.current)),
            vault = BrowserPasswords(store: store)
        let ada = try #require(BrowserPasswords.Login(site: "shop.example", username: "ada"))
        (bitwarden.tool, bitwarden.account) = (tool, "robin@example.com")
        try await bitwarden.unlock(phrase)
        try await vault.save("secret", for: ada)
        await bitwarden.take(ada, from: store)
        await bitwarden.moving?.value
        #expect(try bitwardensOwn(tool) == ["ada: secret"])
        #expect(try await vault.entries().isEmpty)
        try await vault.removeAll()
    }

    /// The Passwords tab lists all that Bitwarden has while it is open, but for what Kelp may not type, and what moves
    /// there meanwhile. Closed, it says nothing.
    @Test(.timeLimit(minutes: 1)) func bitwardensLoginsAreListedWhileItIsOpen() async throws {
        _ = testHome
        let app = AppModel(), bitwarden = Bitwarden.of(app), passwords = BrowserPasswords(store: nil)
        try await passwords.removeAll()
        let items = [
            bitwardenItem("robin", ["https://shop.example"]), bitwardenItem("sam", ["https://mail.example"]),
            bitwardenItem("guarded", ["https://bank.example"], "x", ["reprompt": 1]),
            bitwardenItem("gone", ["https://bank.example"], "x", ["deletedDate": "2026-01-01"]),
            bitwardenItem("passkey", ["https://bank.example"], nil),
            bitwardenItem("empty", ["https://bank.example"], "")
        ]
        let tool = try standIn(["items.json": String(decoding: JSONEncoder().encode(items), as: UTF8.self)])
        defer { drop(tool) }
        (bitwarden.tool, bitwarden.account) = (tool, "robin@example.com")
        @MainActor func listed() async throws -> [String] {
            await LoginSources.list(app)
            return try await passwords.entries(with: LoginSources.theirs(app)).map(\.login.username)
        }
        #expect(try await listed().isEmpty && bitwarden.saved == nil)
        try await bitwarden.unlock(phrase)
        #expect(try await listed() == ["sam", "robin"])

        let ada = try #require(BrowserPasswords.Login(site: "https://new.example", username: "ada"))
        try await passwords.save("secret", for: ada)
        try await passwords.set(.ask, for: [ada])
        await bitwarden.take(ada, from: nil)
        await bitwarden.moving?.value
        #expect(try await passwords.entries().isEmpty)
        let entries = try await passwords.entries(with: LoginSources.theirs(app))   // not asked again
        #expect(entries.map(\.login.username) == ["sam", "ada", "robin"] && entries.allSatisfy { $0.manager != nil })
        #expect(try await LoginSources.password(for: ada, in: "Bitwarden", app) == "secret")
        bitwarden.lock()
        #expect(bitwarden.saved == nil)
        #expect(try await passwords.entries(with: LoginSources.theirs(app)).map(\.login) == [ada])
        try await passwords.removeAll()
    }

    /// What the user says of a login in the list holds wherever that login is for, also at another address than the one
    /// it is listed under. A login they didn't decide on follows the setting for those, but is asked about at the least:
    /// "may use" is said of a manager's login itself.
    @Test(.timeLimit(minutes: 1), arguments: [BrowserPasswords.Rule.use, .ask, .hidden], [true, false])
    func aRuleSetInTheListHoldsOnAllOfALoginsSites(rule: BrowserPasswords.Rule, itself: Bool) async throws {
        try await withSite("/login") { page in
            let bitwarden = Bitwarden.of(page.app), site = page.site.origin
            let kept = bitwardenItem("ada", ["https://shop.example", site], "pa+ss wörd&1")
            let tool = try standIn(["items.json": String(decoding: JSONEncoder().encode([kept]), as: UTF8.self)])
            defer { drop(tool) }
            (bitwarden.tool, bitwarden.account) = (tool, "robin@example.com")
            try await bitwarden.unlock(phrase)
            await LoginSources.list(page.app)
            let listed = try await page.passwords.entries(with: LoginSources.theirs(page.app)).filter {
                $0.manager != nil
            }
            let login = try #require(listed.first?.login)
            #expect(listed.count == 1 && login.origin == "https://shop.example" && listed.first?.rule == .ask)
            if itself {
                try await page.passwords.set(rule, for: [login], in: [login: "Bitwarden"])
            } else {
                try await page.passwords.setUndecided(rule)
            }
            let answer = try await page.run(.login)
            switch itself ? rule : (rule == .use ? .ask : rule) {
            case .use:
                #expect(answer["page"]?.string?.contains("Hi, ada") == true, "\(answer)")
                let used = try await page.passwords.entries(with: LoginSources.theirs(page.app)).first {
                    $0.login == login
                }
                #expect(used?.user?.title == "Search ranking" && used?.used != nil)
            case .ask:
                #expect(answer["ask"]?["user"] == "ada", "\(answer)")
                let signedIn = try await page.run(.login, ["allowed": try #require(answer["ask"])])
                #expect(signedIn["page"]?.string?.contains("Hi, ada") == true, "\(signedIn)")
                #expect(try await page.passwords.rules(of: [(login, login)], in: "Bitwarden") == [.use])
            case .hidden:
                #expect(answer["accounts"] == .array([]) && answer["ask"] == nil, "\(answer)")
                #expect(await page.refused(.login, ["account": "ada"]).contains("No account ada"))
            }
            try await page.passwords.setUndecided(.ask)
            try await page.passwords.remove(login)
        }
    }
}

extension OneAtATime {
    /// The code of a two-step login is typed for the agent as the site asks for it, and sent once. A site that asks for
    /// none signs in without it, and a code the site refuses is told as a wrong password is.
    @Test(.timeLimit(minutes: 1), arguments: ["field", "boxes", "loose", "late", "ada", "wrong"])
    func anAgentsSignInTypesTheTwoStepCode(account: String) async throws {
        try await withSite("/login") { page in
            let bitwarden = Bitwarden.of(page.app), site = page.site.origin
            let secret = account == "wrong" ? "MFRGGZDFMZTWQ2LK" : LoginSite.secret
            let kept = bitwardenItem(account, [site], account == "ada" ? "pa+ss wörd&1" : "x", code: secret)
            let tool = try standIn(["items.json": String(decoding: JSONEncoder().encode([kept]), as: UTF8.self)])
            defer { drop(tool) }
            (bitwarden.tool, bitwarden.account) = (tool, "robin@example.com")
            try await bitwarden.unlock(phrase)
            let login = try #require(BrowserPasswords.Login(site: site, username: account))
            try await page.passwords.set(.use, for: [login], in: [login: bitwarden.name])
            if account == "wrong" {
                #expect(
                    await page.refused(.login, ["account": "wrong"]).contains("didn't take it. It says: Wrong code"))
            } else {
                let answer = try await page.run(.login, ["account": .string(account)])
                #expect(answer["page"]?.string?.contains("Hi, \(account)") == true, "\(answer) \(page.site.seen)")
            }
            #expect(page.site.seen.filter { $0 == "POST /code" }.count == (account == "ada" ? 0 : 1))
            try await page.passwords.remove(login)
        }
    }
}

extension OneAtATime {
    /// An account an agent makes while Bitwarden is closed is kept in Kelp, so the agent goes on at once. Once Bitwarden
    /// is open it moves to a folder of its own there, and the agent signs in with it as before. A name Bitwarden has
    /// can't be taken, and one it got meanwhile stays as it is.
    @Test(.timeLimit(minutes: 1)) func anAgentsAccountMovesToBitwardenOnceItIsOpen() async throws {
        try await withSite("/join") { page in
            let bitwarden = Bitwarden.of(page.app), site = page.site.origin
            let kept = bitwardenItem("ben", [site], "the user's", ["id": "1"])
            let tool = try standIn(["items.json": String(decoding: JSONEncoder().encode([kept]), as: UTF8.self)])
            defer { drop(tool) }
            (bitwarden.tool, bitwarden.account) = (tool, "robin@example.com")
            @MainActor func signUp(_ name: String) async throws -> (JSONValue?, String) {
                try await page.run(.open, ["url": .string(site + "/join")])
                _ = try await page.js(
                    """
                    (({elements: f}) => { f.name.value = 'Test Buyer'; f.plan.value = 'team'; f.terms.checked = true;
                      return 1 })(document.forms[0])
                    """)
                do { return (try await page.run(.signup, ["user": .string(name), "for": "an empty cart"]), "") } catch {
                    return (nil, AppModel.message(error))
                }
            }
            for name in ["buyer1", "ben"] {
                #expect(try await signUp(name).0?["page"]?.string?.contains("Hi, \(name)") == true)
                #expect(try await page.entry(name)?.waits == "Bitwarden" && !bitwarden.isOpen)
            }
            let password = try #require(page.site.password(of: "buyer1"))
            try await bitwarden.unlock(phrase)
            await bitwarden.moving?.value
            #expect(try bitwardensOwn(tool) == ["ben: the user's", "buyer1: \(password)"])
            #expect(try bitwardensOwn(tool, "Made by agents") == ["buyer1: \(password)"])
            #expect(try await page.entry("buyer1") == nil)
            let ben = try #require(try await page.entry("ben"))
            #expect(ben.waits == nil)
            let lent = try await page.passwords.lent().first { $0.login.origin == site }
            #expect(lent?.maker?.title == "Search ranking" && lent?.purpose == "an empty cart")

            try await page.run(.open, ["url": .string(site + "/login")])
            let signedIn = try await page.run(.login, ["account": "buyer1"])
            #expect(signedIn["page"]?.string?.contains("Hi, buyer1") == true, "\(signedIn)")
            #expect(try await signUp("buyer1").1.contains("choose another name"))
            // Open, the next one goes there at once, into the same folder.
            #expect(try await signUp("buyer2").0 != nil)
            await bitwarden.moving?.value
            #expect(try bitwardensOwn(tool, "Made by agents").count == 2)
            for name in ["buyer1", "buyer2"] {
                try await page.passwords.remove(try #require(BrowserPasswords.Login(site: site, username: name)))
            }
        }
    }
}

private let phrase = "made-up master"

/// A folder with a program in the tool's place that asks, answers and serves as `bw` does, for the master password
/// `phrase`. `files` go beside it: `items.json` is the account's vault, where it saves too, `wants-code` makes it ask
/// for 123456, and with `offline` or `refuses` it saves nothing. `takes` is how many it saves after each sync; it words
/// the refusal in the tool's two ways by turns. `slow` is the real tool's pace.
func standIn(_ files: [String: String] = [:]) throws -> BitwardenTool {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bw-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let tool = BitwardenTool(folder: folder, trusts: { _ in true })
    for (name, text) in files.merging([tool.program.lastPathComponent: script]) { $1 } {
        try Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.program.path)
    return tool
}
/// What it has saved, as "robin: password".
func bitwardensOwn(_ tool: BitwardenTool, _ folder: String? = nil) throws -> [String] {
    let kept = { (name: String) in
        let file = tool.folder.appendingPathComponent(name + ".json")
        guard FileManager.default.fileExists(atPath: file.path) else { return [JSONValue]() }
        return try JSONDecoder().decode([JSONValue].self, from: Data(contentsOf: file))
    }
    let id = try kept("folders").first { $0["name"]?.string == folder }?["id"]
    return try kept("items").filter { folder == nil || id != nil && $0["folderId"] == id }.map { item in
        "\(item["login"]?["username"]?.string ?? "-"): \(item["login"]?["password"]?.string ?? "-")"
    }
}
func drop(_ tool: BitwardenTool) { try? FileManager.default.removeItem(at: tool.folder) }
/// The commands it was started with, in order, and "ended" for each `serve` that is over.
private func heard(_ tool: BitwardenTool) -> [String] {
    ((try? String(contentsOf: tool.folder.appendingPathComponent("heard"), encoding: .utf8)) ?? "")
        .split(separator: "\n").map(String.init)
}

private let script = #"""
    #!/usr/bin/perl
    use strict;
    use JSON::PP;
    $| = 1;
    my $home = $ENV{BITWARDENCLI_APPDATA_DIR};
    sub note { open(my $f, '>>', "$home/heard"); print $f "@_\n"; close $f; }
    sub kept { open(my $f, '<', "$home/$_[0].json") or return []; local $/; return decode_json(<$f>); }
    # Beside, then renamed: a test that reads meanwhile finds it whole.
    sub keep {
        open(my $f, '>', "$home/$_[0].new"); print $f encode_json($_[1]); close $f;
        rename("$home/$_[0].new", "$home/$_[0].json");
    }
    sub fail { print STDERR "\n\e[2K$_[0]\n"; exit 1; }
    sub ask { print STDERR "? $_[0] \e[37D\e[37C"; my $said = <STDIN>; chomp $said; return $said; }
    if ($ARGV[0] eq 'hang') { note('hang', $$); print STDERR "working"; sleep 60; }
    note(@ARGV);
    if ($ARGV[0] eq 'login') {
        my $said = ask('Master password: [input is hidden]');
        fail('Username or password is incorrect. Try again.') if $said ne 'made-up master';
        my $code = -e "$home/wants-code" ? ask('Two-step login code:') : '123456';
        fail('Two-step token is invalid. Try again.') if $code ne '123456';
    }
    exit 0 if $ARGV[0] ne 'serve';
    my ($open, $took, $refused) = (0, 0, 0);
    my $takes = do { open(my $f, '<', "$home/takes"); <$f> || 0 };
    open(my $out, '>&=', 0);
    $out->autoflush(1);
    while (my $line = <STDIN>) {
        my ($verb, $path) = split / /, $line;
        my $length = 0;
        while (my $head = <STDIN>) { last if $head eq "\r\n"; $length = $1 if $head =~ /^content-length: (\d+)/i; }
        my $body = '';
        read(STDIN, $body, $length) if $length;
        select(undef, undef, undef, 0.1) if -e "$home/slow";
        my ($data, $wrong);
        if ($path eq '/unlock') {
            $open = $body =~ /"made-up master"/;
            $wrong = 'Invalid master password.' if !$open;
        } elsif (!$open) {
            $wrong = 'Vault is locked.';
        } elsif (-e "$home/offline" && $path !~ m{^/list}) {
            $wrong = 'fetch failed';
        } elsif ($path eq '/sync') {
            open(my $f, '>', "$home/synced"); close $f;
            $took = 0;
        } elsif ($path =~ m{^/list/object/(items(?:\?url=https%3A%2F%2F.*)?|folders)$}) {
            $data = {object => 'list', data => kept($1 eq 'folders' ? 'folders' : 'items')};
        } elsif ($takes && $path eq '/object/item' && $took++ >= $takes) {
            $wrong = $refused++ % 2 ? 'Rate limit exceeded. Try again later.'
                : 'CreateCipherError: error in response: status code 429 Too Many Requests: {"object":"error"}';
        } elsif (-e "$home/refuses") {
            $wrong = 'Items belong to the organization here.';
        } elsif ($path =~ m{^/object/(item|folder)(?:/(.+))?$}) {
            my ($all, $id) = (kept("$1s"), $2);
            $data = decode_json($body);
            if ($verb eq 'PUT') { @$all = map { $_->{id} eq $id ? $data : $_ } @$all; }
            else { $data->{id} = "$1-" . @$all; push @$all, $data; }
            keep("$1s", $all);
        }
        my $answer = encode_json($wrong ? {success => JSON::PP::false, message => $wrong}
            : {success => JSON::PP::true, data => $data});
        print $out "HTTP/1.1 200 OK\r\nContent-Length: " . length($answer) . "\r\n\r\n$answer";
    }
    note('ended');
    """#
