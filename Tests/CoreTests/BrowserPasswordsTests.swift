import Foundation
import Security
import TestSupport
import Testing

@testable import Core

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
private typealias Tag = BrowserPasswords.Tag

/// The attributes of every Keychain item of `store`'s service, as any program of the user's can list them.
private func listed(_ store: UUID) -> [[String: Any]] {
    var query = Keychain.query(service: service(store))
    query[kSecReturnAttributes as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitAll
    var found: CFTypeRef?
    _ = SecItemCopyMatching(query as CFDictionary, &found)
    return found as? [[String: Any]] ?? []
}
private func service(_ store: UUID) -> String {
    "\(Keychain.service).browser-passwords.\(Paths.root.standardizedFileURL.path).\(store.uuidString)"
}

/// Runs `body` on a store of its own, and leaves nothing of it in the Keychain.
private func withStore(_ body: (UUID, BrowserPasswords) async throws -> Void) async throws {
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
    try await withStore { id, vault in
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

/// What an earlier Kelp saved, an item each with its site and username in the open, moves in as Private: agents
/// couldn't use any of it before.
@Test func browserPasswordsSavedEarlierMoveInAsPrivate() async throws {
    try await withStore { id, vault in
        let ada = try #require(Login(site: "example.test", username: "ada"))
        let ben = try #require(Login(site: "example.test", username: "ben"))
        func saveOld(_ password: String, _ login: Login) throws {
            try Keychain.write(
                password, matching: Keychain.query(service: service(id), account: login.origin + "\n" + login.username),
                accessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly, label: login.origin)
        }
        try saveOld("one", ada)
        try saveOld("two", ben)
        let moved = try await vault.entries()
        #expect(moved.map(\.login) == [ada, ben])
        #expect(moved.allSatisfy { $0.tags == [Tag.hidden] && $0.rule == .hidden && $0.made != nil })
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

@Test(
    arguments: [
        ([], .ask, nil), ([Tag.work], .ask, Tag.work), ([Tag.test], .use, Tag.test),
        ([Tag.test, Tag.work], .ask, Tag.work), ([Tag.work, Tag.hidden, Tag.test], .hidden, Tag.hidden),
        ([Tag.test, "gone"], .hidden, "gone")
    ] as [([String], BrowserPasswords.Rule, String?)])
func theStricterTagRules(_ tags: [String], _ rule: BrowserPasswords.Rule, _ from: String?) async throws {
    try await withStore { _, vault in
        let login = try #require(Login(site: "example.test", username: "ada"))
        try await vault.save("secret", for: login)
        try await vault.setTags(tags, for: login)
        let entry = try #require(try await vault.entries().first)
        #expect(entry.rule == rule && entry.ruledBy == from)
    }
}

/// What the user let agents do holds until they take it back, and never for a password a tag hides.
@Test func anAllowedPasswordIsUsedWithoutAskingUnlessHidden() async throws {
    try await withStore { _, vault in
        let login = try #require(Login(site: "example.test", username: "ada"))
        try await vault.save("secret", for: login)
        let ruling = { try await vault.entries().first?.ruling }
        #expect(try await ruling() == .ask)
        try await vault.allow(login, true)
        #expect(try await ruling() == .use)
        try await vault.save("another", for: login)
        #expect(try await ruling() == .use)
        try await vault.setTags([Tag.hidden], for: login)
        #expect(try await ruling() == .hidden)
        try await vault.setTags([], for: login)
        try await vault.allow(login, false)
        #expect(try await ruling() == .ask)
    }
}

/// A password made for an agent says whose it is and what for; a login that is saved already stays as it was.
@Test func aPasswordMadeForAnAgentNeverReplacesOne() async throws {
    try await withStore { _, vault in
        let chat = BrowserPasswords.Chat(title: "Search ranking", agent: "claude")
        let ada = try #require(Login(site: "example.test", username: "ada"))
        let buyer = try #require(Login(site: "example.test", username: "buyer"))
        try await vault.save("mine", for: ada)
        try await vault.setTags([Tag.hidden], for: ada)
        #expect(try await !vault.keep("theirs", for: ada, by: chat, purpose: "x"))
        #expect(try await vault.password(for: ada) == "mine")
        #expect(try await vault.keep("theirs", for: buyer, by: chat, purpose: "an empty cart"))
        let entry = try #require(try await vault.entries().first { $0.login == buyer })
        #expect(entry.maker == chat && entry.purpose == "an empty cart")
        #expect(entry.tags == [Tag.test] && entry.ruling == .use)
        try await vault.used(buyer, by: chat)
        #expect(try await vault.entries().first { $0.login == buyer }?.user == chat)
        try await vault.used(buyer)   // the user, in a page of theirs
        #expect(try await vault.entries().first { $0.login == buyer }?.user == nil)
    }
}

@Test func passwordTagsKeepTheirRules() async throws {
    try await withStore { _, vault in
        let login = try #require(Login(site: "example.test", username: "ada"))
        try await vault.save("old", for: login)
        try await vault.set(.hidden, for: "Family")
        try await vault.setTags(["Family"], for: login)
        try await vault.save("new", for: login)   // another password, the same tags
        #expect(try await vault.entries().first?.rule == .hidden)
        try await vault.removeTag("Family")   // worn, so it stays
        #expect(try await vault.rules().tags.map(\.name) == Tag.first.map(\.name) + ["Family"])
        try await vault.setTags([], for: login)
        try await vault.removeTag("Family")
        #expect(try await vault.rules().tags == Tag.first)
        try await vault.set(.use, for: nil)
        #expect(try await vault.entries().first?.rule == .use)
    }
}

/// Every change reads the one item and writes it back, so two at once must not lose either.
@Test func browserPasswordsSavedAtOnceAreAllKept() async throws {
    try await withStore { id, vault in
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
    try await withStore { _, vault in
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
    try await withStore { _, vault in
        let login = { (name: String) in try #require(Login(site: "example.test", username: name)) }
        try await vault.save("one", for: login("ada"))
        let typed = Typed(origin: "https://example.test", name: name, password: password, current: current)
        let offer = try await vault.offer(for: typed, beside: [(login("ada"), "other"), (login("cleo"), "three")])
        #expect(offer?.login.username == offered && (offer?.isNew ?? false) == isNew)
    }
}

/// A password waits here for the user's manager, and goes once that has it. What agents may do with it stays.
@Test func aPasswordWaitsForItsManager() async throws {
    try await withStore { _, vault in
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
        #expect(lent.first?.maker == chat && lent.first?.purpose == "an empty cart" && lent.first?.ruling == .use)
        await #expect(throws: (any Error).self) { try await vault.password(for: buyer) }

        try await vault.save("again", for: ada)
        try await vault.wait(ada, for: "Bitwarden")
        try await vault.wait(ada, for: nil)
        #expect(try await vault.waiting(for: "Bitwarden").isEmpty)
    }
}

@Test func aSiteNeverToAskAboutIsAskedAboutAgainOnceSavedByHand() async throws {
    try await withStore { _, vault in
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
    try await withStore { id, vault in
        try Keychain.write(
            """
            {"items": [{"login": {"origin": "https://example.test", "username": "ada"}, "password": "one", "tags": []}],
             "tags": [], "untagged": 1}
            """,
            matching: Keychain.query(service: service(id), account: "passwords"),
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
    try await withStore { _, vault in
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
