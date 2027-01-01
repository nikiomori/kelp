import Foundation
import Security
import TestSupport
import Testing

@testable import Core
@testable import CorePasswords

/// A password is for one exact origin: an https one, or a dev server on this Mac over http, each port its own.
@Test func browserPasswordsMatchOnlyTheExactHTTPSOrigin() throws {
    typealias Login = BrowserPasswords.Login
    let login = try #require(Login(site: " Example.COM:443/sign-in?next=/a#b ", username: " ada "))
    #expect(login.origin == "https://example.com" && login.username == "ada")
    #expect(Login(site: "https://EXAMPLE.com/other", username: "ada") == login)
    #expect(Login(site: "https://sub.example.com", username: "ada") != login)
    #expect(Login(site: "example.com:8443", username: "ada")?.origin == "https://example.com:8443")
    #expect(Login(site: "https://[::1]:8443/page", username: "ada")?.origin == "https://[::1]:8443")
    for (site, origin) in [
        ("localhost:3000", "http://localhost:3000"), ("http://127.0.0.1:8080/login", "http://127.0.0.1:8080"),
        ("http://Shop.localhost/", "http://shop.localhost"), ("http://[::1]:5173", "http://[::1]:5173"),
        ("http://localhost:80", "http://localhost"), ("https://localhost:3000", "https://localhost:3000")
    ] {
        #expect(Login(site: site, username: "ada")?.origin == origin, "Dev server: \(site)")
    }
    #expect(BrowserPasswords.site("http://localhost:3000") == "localhost:3000")
    #expect(BrowserPasswords.site("https://example.com") == "example.com")
    for site in [
        "", "http://example.com", "http://localhost.example.com", "http://127.0.0.2", "file:///tmp/login", "https://",
        "https://user@example.com",
        "https://a:b@example.com", "example.com:65536", "a b", "example.com\\elsewhere"
    ] {
        #expect(Login(site: site, username: "ada") == nil, "Rejected address: \(site)")
    }
    #expect(Login(site: "example.com", username: " \n") == nil)
}

/// Two fresh handles to the same Keychain service behave like two launches. Another profile and the shared browser
/// are separate even for identical origins and usernames; replacing one password never loses the other accounts.
@Test func browserPasswordsPersistUpdateAndForgetOnlyTheChosenLogin() async throws {
    _ = TestIsolation.root
    let id = UUID(), vault = BrowserPasswords(store: id), reopened = BrowserPasswords(store: id)
    let other = BrowserPasswords(store: UUID()), shared = BrowserPasswords(store: nil)
    let site = "\(UUID().uuidString.lowercased()).example.test"
    let ada = try #require(BrowserPasswords.Login(site: site, username: "ada"))
    let ben = try #require(BrowserPasswords.Login(site: site, username: "ben"))
    let port = try #require(BrowserPasswords.Login(site: site + ":8443", username: "ada"))
    do {
        try await vault.save("old", for: ada)
        try await vault.save("second account", for: ben)
        try await vault.save("other port", for: port)
        try await other.save("other profile", for: ada)
        try await reopened.save("  a '\"\\\nпароль  ", for: ada)
        #expect(try await reopened.logins() == [ada, ben, port])
        #expect(try await vault.logins(for: ada.origin) == [ada, ben])
        #expect(try await vault.password(for: ada) == "  a '\"\\\nпароль  ")
        #expect(try await shared.logins(for: ada.origin).isEmpty)
        await #expect(throws: NSError.self) { try await vault.save("", for: ada) }
        try await vault.remove(ada)
        #expect(try await reopened.logins(for: ada.origin) == [ben])
        await #expect(throws: NSError.self) { try await reopened.password(for: ada) }
        #expect(try await reopened.password(for: ben) == "second account")
        try await vault.removeAll()
        #expect(try await reopened.logins().isEmpty)
        #expect(try await other.password(for: ada) == "other profile")
    } catch {
        try await vault.removeAll()
        try await other.removeAll()
        throw error
    }
    try await other.removeAll()
}

private typealias Login = BrowserPasswords.Login

/// The attributes of every Keychain item of `store`'s service, as any program of the user's can list them.
private func listed(_ store: UUID) -> [[String: Any]] {
    var query = Keychain.query(service: passwordService(store))
    query[kSecReturnAttributes as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitAll
    var found: CFTypeRef?
    _ = SecItemCopyMatching(query as CFDictionary, &found)
    return found as? [[String: Any]] ?? []
}
func passwordService(_ store: UUID) -> String {
    "\(Keychain.service).browser-passwords.\(Paths.root.standardizedFileURL.path).\(store.uuidString)"
}

/// Runs `body` on a store of its own, and leaves nothing of it in the Keychain.
func withPasswordStore(_ body: (UUID, BrowserPasswords) async throws -> Void) async throws {
    _ = TestIsolation.root
    let id = UUID(), vault = BrowserPasswords(store: id)
    do { try await body(id, vault) } catch {
        try await vault.removeAll()
        throw error
    }
    try await vault.removeAll()
    #expect(listed(id).isEmpty)
}

@Test func browserPasswordsShowNoSiteOrUsernameInTheKeychain() async throws {
    try await withPasswordStore { id, vault in
        let login = try #require(Login(site: "hidden-site.example.test", username: "hidden-name"))
        try await vault.save("secret", for: login)
        let items = listed(id)
        #expect(items.count == 1)
        let open = items.flatMap(\.values).map { value in
            (value as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "\(value)"
        }.joined(separator: " ")
        for word in ["hidden-site", "hidden-name", "secret"] { #expect(!open.contains(word)) }
    }
}

/// What an earlier Kelp saved, an item each with its site and username in the open, moves in hidden: agents couldn't
/// use any of it before.
@Test func browserPasswordsSavedEarlierMoveInHidden() async throws {
    try await withPasswordStore { id, vault in
        let ada = try #require(Login(site: "example.test", username: "ada"))
        let ben = try #require(Login(site: "example.test", username: "ben"))
        func saveOld(_ password: String, _ login: Login) throws {
            try Keychain.write(
                password,
                matching: Keychain.query(service: passwordService(id), account: login.origin + "\n" + login.username),
                accessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly, label: login.origin)
        }
        try saveOld("one", ada)
        try saveOld("two", ben)
        let moved = try await vault.entries()
        #expect(moved.map(\.login) == [ada, ben])
        #expect(moved.allSatisfy { $0.rule == .hidden && $0.made != nil })
        #expect(try await vault.password(for: ada) == "one")
        #expect(try await vault.password(for: ben) == "two")
        #expect(listed(id).count == 1)
        // An older Kelp run again in between saves its own way: the later password holds.
        try saveOld("three", ada)
        #expect(try await vault.password(for: ada) == "three")
        #expect(try await vault.entries().count == 2)
        #expect(listed(id).count == 1)
    }
}

/// What each login of a vault with tags allows once the tags are gone: the strictest one's rule, or the user's Always
/// Allow where none hid it. The ones nothing was said about follow the choice for those, and only they do.
@Test(
    arguments: [
        ([], false, nil), (["Work"], false, .ask), (["Test accounts"], false, .use),
        (["Test accounts", "Work"], false, .ask), (["Work", "Private", "Test accounts"], false, .hidden),
        (["Test accounts", "gone"], false, .hidden), ([], true, .use), (["Work"], true, .use),
        (["Private"], true, .hidden)
    ] as [([String], Bool, BrowserPasswords.Rule?)])
func aTagsRuleStaysWithItsLogins(_ tags: [String], _ allowed: Bool, _ rule: BrowserPasswords.Rule?) async throws {
    try await withPasswordStore { id, vault in
        func item(_ site: String, _ more: String) -> String {
            """
            {"login": {"origin": "https://\(site)", "username": "ada"}, "tags": \(tags)\(more)\(allowed ? ", \"allowed\": 1" : "")}
            """
        }
        try Keychain.write(
            """
            {"items": [\(item("own.test", ", \"password\": \"one\""))],
             "lent": [\(item("theirs.test", ", \"password\": \"\", \"manager\": \"Bitwarden\""))], "untagged": 1,
             "tags": [{"name": "Work", "rule": 1}, {"name": "Test accounts", "rule": 0}, {"name": "Private", "rule": 2}]}
            """,
            matching: Keychain.query(service: passwordService(id), account: "passwords"),
            accessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
        func rules() async throws -> [BrowserPasswords.Rule] {
            try await (vault.entries() + vault.lent()).map(\.rule)
        }
        #expect(try await rules() == [rule ?? .ask, rule ?? .ask])
        for undecided in BrowserPasswords.Rule.allCases {   // the first saves the vault this version's way
            try await vault.setUndecided(undecided)
            #expect(try await vault.undecided() == undecided)
            #expect(try await rules() == [rule ?? undecided, rule ?? (undecided == .use ? .ask : undecided)])   // a manager's asks at the least
        }
        #expect(try await vault.password(for: vault.logins()[0]) == "one")
    }
}

/// What the user says agents may do holds for each login they said it of, in Kelp or their manager, through a new
/// password too, and for no other.
@Test func whatAgentsMayDoIsSaidOfSeveralLoginsAtOnce() async throws {
    try await withPasswordStore { _, vault in
        let logins = try ["ada", "ben", "cleo", "dora"].map {
            try #require(Login(site: "example.test", username: $0))
        }
        for login in logins.dropLast() { try await vault.save("secret", for: login) }
        try await vault.set(.use, for: [logins[3]], in: [logins[3]: "Bitwarden"])
        func rules() async throws -> [BrowserPasswords.Rule] {
            try await (vault.entries() + vault.lent()).map(\.rule)
        }
        #expect(try await rules() == [.ask, .ask, .ask, .use])
        try await vault.set(.hidden, for: [logins[0], logins[2], logins[3]])
        #expect(try await rules() == [.hidden, .ask, .hidden, .hidden])
        try await vault.save("another", for: logins[0])
        #expect(try await rules() == [.hidden, .ask, .hidden, .hidden])
        try await vault.set(.use, for: [logins[0]])
        #expect(try await rules() == [.use, .ask, .hidden, .hidden])
    }
}

/// A password made for an agent says whose it is and what for; a login that is saved already stays as it was.
@Test func aPasswordMadeForAnAgentNeverReplacesOne() async throws {
    try await withPasswordStore { _, vault in
        let chat = BrowserPasswords.Chat(title: "Search ranking", agent: "claude")
        let ada = try #require(Login(site: "example.test", username: "ada"))
        let buyer = try #require(Login(site: "example.test", username: "buyer"))
        try await vault.save("mine", for: ada)
        try await vault.set(.hidden, for: [ada])
        #expect(try await !vault.keep("theirs", for: ada, by: chat, purpose: "x"))
        #expect(try await vault.password(for: ada) == "mine")
        #expect(try await vault.keep("theirs", for: buyer, by: chat, purpose: "an empty cart"))
        let entry = try #require(try await vault.entries().first { $0.login == buyer })
        #expect(entry.maker == chat && entry.purpose == "an empty cart")
        #expect(entry.rule == .use)
        #expect(try await vault.entries().first { $0.login == ada }?.rule == .hidden)
        try await vault.used(buyer, by: chat)
        #expect(try await vault.entries().first { $0.login == buyer }?.user == chat)
        try await vault.used(buyer)   // the user, in a page of theirs
        #expect(try await vault.entries().first { $0.login == buyer }?.user == nil)
    }
}

/// Every change reads the one item and writes it back, so two at once must not lose either.
@Test func browserPasswordsSavedAtOnceAreAllKept() async throws {
    try await withPasswordStore { id, vault in
        let logins = try (0..<12).map { try #require(Login(site: "example.test", username: "user\($0)")) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for login in logins {
                group.addTask { try await BrowserPasswords(store: id).save(login.username, for: login) }
            }
            try await group.waitForAll()
        }
        #expect(Set(try await vault.logins()) == Set(logins))
    }
}

private typealias Typed = BrowserPasswords.Typed

/// What is asked after a sign-in at a site with ada ("one") and ben ("two") saved.
@Test(
    arguments: [
        ("cleo", "three", nil, "cleo", true),   // a new account
        ("ada", "one", nil, nil, false),   // saved as it is
        ("ada", "new", nil, "ada", false), (nil, "new", "two", "ben", false),   // told by the password it replaces
        (nil, "new", "unknown", nil, false), (nil, "new", nil, nil, false)   // whose it is can't be told
    ] as [(String?, String, String?, String?, Bool)])
func onlyANewOrChangedPasswordIsOffered(
    _ name: String?, _ password: String, _ current: String?, _ offered: String?, _ isNew: Bool
) async throws {
    try await withPasswordStore { _, vault in
        for (name, password) in [("ada", "one"), ("ben", "two")] {
            try await vault.save(password, for: try #require(Login(site: "example.test", username: name)))
        }
        let typed = Typed(origin: "https://example.test", name: name, password: password, current: current)
        let offer = try await vault.offer(for: typed)
        #expect(offer?.login.username == offered && (offer?.isNew ?? false) == isNew)
    }
}

/// The same with ada ("one") saved here, and ada ("other") and cleo ("three") in the user's password manager.
@Test(
    arguments: [
        ("cleo", "three", nil, nil, false), ("cleo", "new", nil, "cleo", false), (nil, "new", "three", "cleo", false),
        ("ada", "one", nil, nil, false),   // in both: this one counts
        ("ada", "other", nil, "ada", false), ("dora", "x", nil, "dora", true)
    ] as [(String?, String, String?, String?, Bool)])
func aPasswordTheManagerHasIsNotOfferedAgain(
    _ name: String?, _ password: String, _ current: String?, _ offered: String?, _ isNew: Bool
) async throws {
    try await withPasswordStore { _, vault in
        let login = { (name: String) in try #require(Login(site: "example.test", username: name)) }
        try await vault.save("one", for: login("ada"))
        let typed = Typed(origin: "https://example.test", name: name, password: password, current: current)
        let offer = try await vault.offer(for: typed, beside: [(login("ada"), "other"), (login("cleo"), "three")])
        #expect(offer?.login.username == offered && (offer?.isNew ?? false) == isNew)
    }
}

/// A password waits here for the user's manager, and goes once that has it. What agents may do with it stays.
@Test func aPasswordWaitsForItsManager() async throws {
    try await withPasswordStore { _, vault in
        let chat = BrowserPasswords.Chat(title: "Search ranking", agent: "claude")
        let ada = try #require(Login(site: "example.test", username: "ada"))
        let buyer = try #require(Login(site: "example.test", username: "buyer"))
        try await vault.save("mine", for: ada)
        _ = try await vault.keep("theirs", for: buyer, by: chat, purpose: "an empty cart")
        try await vault.moved(ada, with: "mine")
        #expect(try await vault.password(for: ada) == "mine")   // it waits for nothing
        for login in [ada, buyer] { try await vault.wait(login, for: "Bitwarden") }
        let waiting = try await vault.waiting(for: "Bitwarden")
        #expect(waiting.map(\.login) == [ada, buyer] && waiting.map(\.byAgent) == [false, true])
        #expect(try await vault.waiting(for: "Other").isEmpty)
        #expect(try await vault.entries().allSatisfy { $0.waits == "Bitwarden" })

        try await vault.save("changed", for: ada)
        try await vault.moved(ada, with: "mine")   // changed since: the new one still has to go
        #expect(try await vault.password(for: ada) == "changed")
        try await vault.moved(ada, with: "changed")
        try await vault.moved(buyer, with: "theirs")
        #expect(try await vault.entries().isEmpty)
        let lent = try await vault.lent()
        #expect(lent.map(\.login) == [buyer] && lent.first?.manager == "Bitwarden" && lent.first?.waits == nil)
        #expect(lent.first?.maker == chat && lent.first?.purpose == "an empty cart" && lent.first?.rule == .use)
        await #expect(throws: (any Error).self) { try await vault.password(for: buyer) }

        try await vault.save("again", for: ada)
        try await vault.wait(ada, for: "Bitwarden")
        try await vault.wait(ada, for: nil)
        #expect(try await vault.waiting(for: "Bitwarden").isEmpty)
    }
}

/// One list has Kelp's logins and those of the user's managers, each with what the user decided on it or what goes for
/// the undecided. A closed manager is there with the decided ones, and one that Kelp has too is Kelp's.
@Test func theListHasKelpsLoginsAndTheManagers() async throws {
    try await withPasswordStore { _, vault in
        func login(_ site: String, _ name: String = "robin") throws -> Login {
            try #require(Login(site: site, username: name))
        }
        func rows(_ theirs: BrowserPasswords.Theirs...) async throws -> [String] {
            try await vault.entries(with: theirs).map {
                "\(BrowserPasswords.site($0.login.origin)) \($0.rule) \($0.manager ?? "Kelp")"
            }
        }
        let own = try login("a.example"), both = try login("b.example"), shop = try login("shop.example")
        let bank = try login("bank.example"), gone = try login("gone.example")
        for one in [own, both] { try await vault.save("x", for: one) }
        try await vault.set(.use, for: [own, shop], in: [shop: "Bitwarden"])
        try await vault.set(.hidden, for: [bank, gone], in: [bank: "Bitwarden", gone: "Bitwarden"])
        let open = [both, shop, bank, try login("news.example")]
        #expect(
            try await rows(.init(manager: "Bitwarden", logins: open)) == [
                "a.example use Kelp", "b.example ask Kelp", "bank.example hidden Bitwarden",
                "news.example ask Bitwarden",
                "shop.example use Bitwarden"
            ])
        try await vault.setUndecided(.use)   // of Kelp's own; one of a manager's is asked about all the same
        #expect(
            try await rows(.init(manager: "Bitwarden", logins: open)) == [
                "a.example use Kelp", "b.example use Kelp", "bank.example hidden Bitwarden",
                "news.example ask Bitwarden", "shop.example use Bitwarden"
            ])
        let news = try login("news.example")
        #expect(try await vault.rules(of: [(news, news), (shop, shop)], in: "Bitwarden") == [.ask, .use])
        try await vault.setUndecided(.hidden)
        #expect(try await vault.rules(of: [(news, news), (shop, shop)], in: "Bitwarden") == [.hidden, .use])
        #expect(
            try await rows(.init(manager: "Bitwarden", logins: nil), .init(manager: "Dia", logins: [shop, both])) == [
                "a.example use Kelp", "b.example hidden Kelp", "bank.example hidden Bitwarden",
                "gone.example hidden Bitwarden", "shop.example use Bitwarden"
            ])
        #expect(try await rows() == ["a.example use Kelp", "b.example hidden Kelp"])
    }
}

/// A login the user allowed on another page of its site goes by the address its manager lists it under from then on, so
/// it is one row. A namesake on the same site with a row of its own keeps its own rule.
@Test func aLoginAllowedOnAnotherPageOfItsSiteIsTheListedOne() async throws {
    try await withPasswordStore { _, vault in
        func login(_ site: String) throws -> Login { try #require(Login(site: site, username: "robin")) }
        let page = try login("id.shop.example"), listed = try login("shop.example"), other = try login("b.corp.example")
        let a = try login("a.corp.example")
        try await vault.set(.use, for: [page], in: [page: "Bitwarden"])
        try await vault.set(.hidden, for: [a], in: [a: "Bitwarden"])
        #expect(try await vault.rules(of: [(listed, page), (listed, listed)], in: "Bitwarden") == [.use, .ask])
        #expect(try await vault.rules(of: [(page, page)], in: "Dia") == [.ask])
        let all = try await vault.entries(with: [.init(manager: "Bitwarden", logins: [a, other, listed])])
        #expect(all.map(\.login) == [a, other, listed] && all.map(\.rule) == [.hidden, .ask, .use])
        #expect(try await vault.lent().map(\.login) == [a, listed])
        #expect(try await vault.rules(of: [(listed, page), (listed, listed)], in: "Bitwarden") == [.use, .use])
    }
}

@Test func aSiteNeverToAskAboutIsAskedAboutAgainOnceSavedByHand() async throws {
    try await withPasswordStore { _, vault in
        let ada = try #require(Login(site: "example.test", username: "ada"))
        let typed = Typed(origin: ada.origin, name: "ada", password: "one")
        try await vault.neverAsk(ada.origin)
        #expect(try await vault.offer(for: typed) == nil)
        let elsewhere = Typed(origin: "https://other.example.test", name: "ada", password: "one")
        #expect(try await vault.offer(for: elsewhere)?.isNew == true)
        try await vault.save("one", for: ada)
        #expect(try await vault.offer(for: Typed(origin: ada.origin, name: "ben", password: "two"))?.isNew == true)
    }
}

/// The item a Kelp without "never ask" wrote is read, not taken for a broken one.
@Test func aVaultFromBeforeNeverAskIsStillRead() async throws {
    try await withPasswordStore { id, vault in
        try Keychain.write(
            """
            {"items": [{"login": {"origin": "https://example.test", "username": "ada"}, "password": "one", "tags": []}],
             "tags": [], "untagged": 1}
            """,
            matching: Keychain.query(service: passwordService(id), account: "passwords"),
            accessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
        #expect(try await vault.logins().map(\.username) == ["ada"])
        #expect(try await vault.offer(for: Typed(origin: "https://example.test", name: "ben", password: "x")) != nil)
    }
}

@Test func aStrongPasswordPassesSitesRules() {
    let made = (0..<200).map { _ in BrowserPasswords.strong() }
    #expect(Set(made).count == made.count)
    for password in made {
        #expect(
            password.count == BrowserPasswords.strongLength && password.split(separator: "-").map(\.count) == [6, 6, 6])
        #expect(password.filter(\.isUppercase).count == 1 && password.filter(\.isNumber).count == 1)
    }
}

/// The latest sign-in comes first, and takes the place of the one before on that site. One without a name is of the
/// same user again.
@Test func signInsAreKeptUntilTheUserIsSignedOut() async throws {
    try await withPasswordStore { _, vault in
        let shop = "https://shop.example", id = "https://id.shop.example", bank = "https://bank.example"
        let kept = { try await vault.signIns().map { "\($0.origin) \($0.name ?? "-")" } }
        try await vault.signedIn(nil, at: [bank])
        try await vault.signedIn("ada", at: [shop, id])
        try await vault.signedIn(nil, at: [bank])
        #expect(try await kept() == ["\(bank) -", "\(id) ada", "\(shop) ada"])
        try await vault.signedIn(nil, at: [shop])
        #expect(try await kept() == ["\(shop) ada", "\(bank) -", "\(id) ada"])
        try await vault.signedIn("ben", at: [id])
        #expect(try await kept() == ["\(id) ben", "\(shop) ada", "\(bank) -"])
        try await vault.signedOut { $0.contains("shop") }
        #expect(try await kept() == ["\(bank) -"])
    }
}
