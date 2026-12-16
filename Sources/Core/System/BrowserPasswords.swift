import Foundation
import Security
import os

/// The passwords a person explicitly saves for Kelp's browser. A browser store has a Keychain service of its own, and
/// one item there holds everything, the sites and usernames too: any program of the user's can list an item's label
/// and account without being asked, but not what is encrypted in it. There is no daemon method for reading a browser
/// password, nor for the list of them.
/// Limit: the whole item is written again at each change, which is nothing for a few thousand passwords.
package actor BrowserPasswords {
    package struct Login: Codable, Hashable, Sendable {
        package let origin: String
        package let username: String

        package init?(site: String, username: String) {
            let site = site.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !site.isEmpty, !site.contains(where: \.isWhitespace), !site.contains("\\"),
                !name.isEmpty, name.rangeOfCharacter(from: .controlCharacters) == nil,
                let origin = BrowserPasswords.origin(
                    URL(string: site.contains("://") ? site : Self.scheme(site) + site))
            else { return nil }
            self.origin = origin
            self.username = name
        }

        /// The scheme a site typed without one gets: http for this Mac's own dev servers, https for the rest.
        private static func scheme(_ site: String) -> String {
            BrowserWords.isLoopback(host: URL(string: "https://" + site)?.host) ? "http://" : "https://"
        }

        // The account (not the label) is part of the Keychain item's primary key. Neither part can contain a newline.
        fileprivate var account: String { origin + "\n" + username }
        fileprivate init?(account: String) {
            guard let split = account.firstIndex(of: "\n") else { return nil }
            self.init(site: String(account[..<split]), username: String(account[account.index(after: split)...]))
        }
    }

    private let service: String

    package init(store: UUID?) {
        service =
            "\(Keychain.service).browser-passwords.\(Paths.root.standardizedFileURL.path).\(store?.uuidString ?? "shared")"
    }

    /// A password is for the exact origin, not for the wider site of an agent's cookie grant (`PageOrigin`): an HTTPS
    /// one, or a dev server on this Mac over http (localhost, 127.0.0.1, *.localhost), which browsers trust the same.
    package static func origin(_ url: URL?) -> String? {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let scheme = parts.scheme?.lowercased(), parts.user == nil, parts.password == nil,
            let host = parts.encodedHost?.lowercased(), !host.isEmpty, !host.contains("%"),
            scheme == "https" || scheme == "http" && BrowserWords.isLoopback(host: host)
        else { return nil }
        if let port = parts.port, port != (scheme == "https" ? 443 : 80) {
            guard (1...65535).contains(port) else { return nil }
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    /// An origin as the user knows it, without its scheme: `shop.example`, `localhost:3000`.
    package static func site(_ origin: String) -> String {
        origin.range(of: "://").map { String(origin[$0.upperBound...]) } ?? origin
    }

    /// What agents may do with a password, the laxest first.
    package enum Rule: Int, Codable, CaseIterable, Sendable, Comparable {
        case use, ask, hidden
        package static func < (a: Rule, b: Rule) -> Bool { a.rawValue < b.rawValue }
    }

    /// A label on passwords that says what agents may do with them.
    package struct Tag: Codable, Hashable, Sendable {
        package let name: String
        package var rule: Rule
        package init(_ name: String, _ rule: Rule) { (self.name, self.rule) = (name, rule) }

        package static let work = "Work", test = "Test accounts", hidden = "Private"
        package static let first = [Tag(work, .ask), Tag(test, .use), Tag(hidden, .hidden)]
    }

    /// The chat whose agent made a password or signed in with it.
    package struct Chat: Codable, Hashable, Sendable {
        package let title: String, agent: String?
        package init(title: String, agent: String?) { (self.title, self.agent) = (title, agent) }
    }

    /// A saved password as it is listed: everything but the password.
    package struct Entry: Hashable, Sendable, Identifiable {
        package let login: Login, tags: [String], made: Date?, used: Date?
        /// The chat that made it and what for, and the chat that used it last; nil for the user.
        package var maker: Chat?, purpose: String?, user: Chat?
        /// When the user let agents use it without asking again.
        package var allowed: Date?
        /// What agents may do with it, and the tag that says so (nil: it has no tag).
        package let rule: Rule, ruledBy: String?
        package var id: Login { login }
        /// What an agent that wants it meets now: an answer given once holds, unless a tag hides the password.
        package var ruling: Rule { rule == .ask && allowed != nil ? .use : rule }
    }

    /// What one Keychain item holds.
    private struct Vault: Codable {
        struct Item: Codable {
            var login: Login, password: String, tags: [String] = []
            var made: Date?
            var used: Date?
            var maker: Chat?, purpose: String?, user: Chat?, allowed: Date?
        }
        var items: [Item] = [], tags = Tag.first
        /// What agents may do with a password without a tag.
        var untagged = Rule.ask
        /// The sites the user never wants to be asked about saving for. Optional, as a vault from before has none.
        var never: [String]?
        /// Where the user signed in, the latest first. Optional for the same reason.
        var signIns: [SignIn]?

        /// The strictest of `names`' tags. A tag the vault doesn't know hides the password, the safe way to be wrong.
        func ruling(_ names: [String]) -> (rule: Rule, tag: String?) {
            names.map { name in (tags.first { $0.name == name }?.rule ?? .hidden, name) }
                .max { $0.0 < $1.0 } ?? (untagged, nil)
        }
    }

    package func entries() throws -> [Entry] {
        let vault = try read()
        return vault.items.map { item in
            let (rule, tag) = vault.ruling(item.tags)
            return Entry(
                login: item.login, tags: item.tags, made: item.made, used: item.used, maker: item.maker,
                purpose: item.purpose, user: item.user, allowed: item.allowed, rule: rule, ruledBy: tag)
        }.sorted { ($0.login.origin, $0.login.username) < ($1.login.origin, $1.login.username) }
    }

    package func logins(for origin: String? = nil) throws -> [Login] {
        try entries().map(\.login).filter { origin == nil || $0.origin == origin }
    }

    /// Saves the password of a new login, or replaces that of one already there, which keeps its tags.
    package func save(_ password: String, for login: Login) throws {
        guard !password.isEmpty else { throw Keychain.error(errSecParam) }
        try change { vault in
            if let at = vault.items.firstIndex(where: { $0.login == login }) {
                vault.items[at].password = password
            } else {
                vault.items.append(.init(login: login, password: password, made: .now))
            }
            vault.never?.removeAll { $0 == login.origin }   // saving one there takes a Never back
        }
    }

    /// Keeps a password Kelp made for an agent's new account, which agents use again without asking. Returns whether
    /// it was kept: a login that is saved already stays as it is.
    package func keep(_ password: String, for login: Login, by maker: Chat, purpose: String) throws -> Bool {
        var kept = false
        try change { vault in
            guard !vault.items.contains(where: { $0.login == login }) else { return }
            let tags = vault.tags.map(\.name).filter { $0 == Tag.test }   // the user may have taken the tag away
            vault.items.append(
                .init(
                    login: login, password: password, tags: tags, made: .now, maker: maker, purpose: purpose,
                    allowed: .now))
            kept = true
        }
        return kept
    }

    /// Which of `rows` aren't saved yet, and how many are, with another password.
    package func unsaved(_ rows: [PasswordFile.Row]) throws -> (new: [PasswordFile.Row], differing: Int) {
        let saved = Dictionary(try read().items.map { ($0.login, $0.password) }, uniquingKeysWith: { $1 })
        return (
            rows.filter { saved[$0.login] == nil },
            rows.count { row in saved[row.login].map { $0 != row.password } ?? false }
        )
    }

    /// Takes in another manager's passwords, each as Private, so agents don't know of it, beside its own tags. One
    /// that is saved already stays as it is. Returns how many came in.
    @discardableResult
    package func add(_ rows: [PasswordFile.Row]) throws -> Int {
        var added = 0
        try change { vault in
            let saved = Set(vault.items.map(\.login)), new = rows.filter { !saved.contains($0.login) }
            added = new.count
            guard !new.isEmpty else { return }
            // Private hides here whatever became of the tag since: a password is never shown to agents by an import.
            if let at = vault.tags.firstIndex(where: { $0.name == Tag.hidden }) {
                vault.tags[at].rule = .hidden
            } else {
                vault.tags.append(Tag(Tag.hidden, .hidden))
            }
            for row in new {
                for tag in row.tags where !vault.tags.contains(where: { $0.name == tag }) {
                    vault.tags.append(Tag(tag, .ask))
                }
                vault.items.append(
                    .init(
                        login: row.login, password: row.password,
                        tags: row.tags.filter { $0 != Tag.hidden } + [Tag.hidden], made: .now))
            }
        }
        return added
    }

    /// Lets agents use the password without asking again, or takes that back.
    package func allow(_ login: Login, _ on: Bool) throws { try change(login) { $0.allowed = on ? .now : nil } }

    /// What the user typed into a site's form and sent.
    package struct Typed: Equatable, Sendable {
        package let origin: String, name: String?, password: String
        /// The password it replaces, where the form asked for that too.
        package let current: String?
        package init(origin: String, name: String?, password: String, current: String? = nil) {
            (self.origin, self.name, self.password, self.current) = (origin, name, password, current)
        }
    }

    /// The login to save `typed` under, and whether that is a new one. Nil when there is nothing to ask: it is saved
    /// as it is, its user can't be told, or the site is one never to ask about.
    /// Limit: a form without a username, on a site with no saved login, is never offered.
    package func offer(for typed: Typed) throws -> (login: Login, isNew: Bool)? {
        let vault = try read(), here = vault.items.filter { $0.login.origin == typed.origin }
        let named = typed.name.flatMap { Login(site: typed.origin, username: $0) }
        let current = here.first { typed.current != nil && $0.password == typed.current }
        guard let login = named ?? current?.login ?? (here.count == 1 ? here.first?.login : nil) else { return nil }
        if let saved = here.first(where: { $0.login == login }) {
            return saved.password == typed.password ? nil : (login, false)
        }
        return vault.never?.contains(typed.origin) == true ? nil : (login, true)
    }

    /// Never asks again whether to save a password typed at `origin`, until one is saved there by hand.
    package func neverAsk(_ origin: String) throws {
        try change { vault in vault.never = (vault.never ?? []).filter { $0 != origin } + [origin] }
    }

    /// A site that took the user's password, and the username sent with it when the form had one. It is kept here, as
    /// agents may read Kelp's other state and don't hear of every account.
    package struct SignIn: Codable, Hashable, Sendable { package let origin: String, name: String? }

    package func signIns() throws -> [SignIn] { try read().signIns ?? [] }

    /// Notes that the user signed in at `origins`. Without a name, as when a site asks only for the password again, it
    /// is the one who was signed in there before.
    package func signedIn(_ name: String?, at origins: [String]) throws {
        let before = try signIns(), who = name ?? before.first { origins.contains($0.origin) }?.name
        let now = Set(origins).sorted().map { SignIn(origin: $0, name: who) }
        let after = now + before.filter { !origins.contains($0.origin) }
        if after != before { try change { $0.signIns = after } }
    }

    /// Forgets the sign-ins at the origins that `gone` picks.
    package func signedOut(of gone: @Sendable (String) -> Bool) throws {
        let before = try signIns(), after = before.filter { !gone($0.origin) }
        if after != before { try change { $0.signIns = after } }
    }

    /// A password nobody has to remember: 20 characters, three groups of six with a capital and a digit among them, as
    /// Apple's are, which sites' rules accept. Letters and digits that look alike are left out.
    package static func strong() -> String {
        let letters = Array("abcdefghijkmnpqrstuvwxyz"), capitals = Array("ABCDEFGHJKLMNPQRSTUVWXYZ")
        var random = SystemRandomNumberGenerator()   // the system's secure one
        func pick(_ from: [Character]) -> Character { from[Int.random(in: from.indices, using: &random)] }
        var characters = (0..<strongLength - 2).map { _ in pick(letters) }
        let places = characters.indices.shuffled(using: &random)
        characters[places[0]] = pick(capitals)
        characters[places[1]] = pick(Array("23456789"))
        return stride(from: 0, to: characters.count, by: 6).map { String(characters[$0..<$0 + 6]) }
            .joined(separator: "-")
    }
    package static let strongLength = 20

    package func password(for login: Login) throws -> String {
        guard let item = try read().items.first(where: { $0.login == login }) else {
            throw Keychain.error(errSecItemNotFound)
        }
        return item.password
    }

    func saved() throws -> [(login: Login, password: String, tags: [String])] {
        try read().items.map { ($0.login, $0.password, $0.tags) }
    }

    /// Notes that the password was filled into a page just now, for the agent of `chat` or for the user.
    package func used(_ login: Login, by chat: Chat? = nil) throws {
        try change(login) { ($0.used, $0.user) = (.now, chat) }
    }

    package func remove(_ login: Login) throws { try change { $0.items.removeAll { $0.login == login } } }

    package func setTags(_ tags: [String], for login: Login) throws { try change(login) { $0.tags = tags } }

    /// The tags there are, and what agents may do with a password that has none.
    package func rules() throws -> (tags: [Tag], untagged: Rule) {
        let vault = try read()
        return (vault.tags, vault.untagged)
    }

    /// Sets what agents may do with the passwords under `tag` (nil: those without a tag). A new name makes a new tag.
    package func set(_ rule: Rule, for tag: String?) throws {
        try change { vault in
            guard let tag else { return vault.untagged = rule }
            if let at = vault.tags.firstIndex(where: { $0.name == tag }) {
                vault.tags[at].rule = rule
            } else {
                vault.tags.append(Tag(tag, rule))
            }
        }
    }

    /// Forgets a tag nobody wears. One on a password stays, or the password would lose its rule unawares.
    package func removeTag(_ name: String) throws {
        try change { vault in
            guard !vault.items.contains(where: { $0.tags.contains(name) }) else { return }
            vault.tags.removeAll { $0.name == name }
        }
    }

    /// Deleting a profile also forgets the passwords of its own browser store, even if it is no longer in use.
    package func removeAll() throws { try Self.turn.withLockUnchecked { try delete(account: nil) } }

    /// One reader or writer at a time, whichever store and handle: a change reads the item and writes it back.
    /// Limit: within this app. Two Kelps on one home could still overwrite each other's change.
    private static let turn = OSAllocatedUnfairLock()
    private static let account = "passwords"   // never a login's: those hold a newline

    private func change(_ login: Login, _ body: (inout Vault.Item) -> Void) throws {
        try change { vault in
            guard let at = vault.items.firstIndex(where: { $0.login == login }) else { return }
            body(&vault.items[at])
        }
    }
    private func change(_ body: (inout Vault) -> Void) throws {
        try Self.turn.withLockUnchecked {
            var vault = try load()
            body(&vault)
            try store(vault)
        }
    }
    private func read() throws -> Vault { try Self.turn.withLockUnchecked { try load() } }

    /// What is saved. An item that can't be read is thrown, never taken for an empty one, which a save would write
    /// over it.
    private func load() throws -> Vault {
        let found = try Keychain.find(matching: Keychain.query(service: service, account: Self.account))
        var vault = try found.map { try JSONDecoder().decode(Vault.self, from: Data($0.utf8)) } ?? Vault()
        let old = try oldItems()
        guard !old.isEmpty else { return vault }
        // They go into the vault first and are deleted once they are there, so a stop in between loses nothing. One
        // that is in both was saved later by an older Kelp.
        for (login, made) in old {
            let password = try Keychain.read(matching: Keychain.query(service: service, account: login.account))
            vault.items.removeAll { $0.login == login }
            vault.items.append(.init(login: login, password: password, tags: [Tag.hidden], made: made))
        }
        try store(vault)
        for (login, _) in old { try delete(account: login.account) }
        return vault
    }

    /// The passwords saved before the vault, an item each with its site and username in the open. Agents couldn't use
    /// any of them, so they come in as Private.
    private func oldItems() throws -> [(Login, Date?)] {
        var query = Keychain.query(service: service)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw Keychain.error(status) }
        guard let rows = result as? [[String: Any]] else { throw Keychain.error(errSecDecode) }
        return rows.compactMap { row in
            (row[kSecAttrAccount as String] as? String).flatMap(Login.init(account:))
                .map { ($0, row[kSecAttrCreationDate as String] as? Date) }
        }
    }

    private func store(_ vault: Vault) throws {
        try Keychain.write(
            String(decoding: JSONEncoder().encode(vault), as: UTF8.self),
            matching: Keychain.query(service: service, account: Self.account),
            accessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly, label: "Kelp browser passwords")
    }

    private func delete(account: String?) throws {
        var query = Keychain.query(service: service, account: account)
        // The Mac's file-based login keychain otherwise removes only the first matching account.
        if account == nil { query[kSecMatchLimit as String] = kSecMatchLimitAll }
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Keychain.error(status) }
    }
}
