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

    /// What one Keychain item holds, in the form Kelp 0.28.2 reads: a login's rule is saved as one of the tags that
    /// version starts with, and none while the user hasn't decided.
    /// Limit: 0.28.2 knows no password managers. If it saves anything, `lent`, `manager` and `waits` are gone.
    private struct Vault: Codable {
        struct Item: Codable {
            var login: Login, password: String, tags: [String] = []
            var made: Date?
            var used: Date?
            var maker: Chat?, purpose: String?, user: Chat?
            /// When the user answered Always Allow in an earlier Kelp (`settle`).
            var allowed: Date?
            var manager: String?
            /// The password manager it moves to once that is open.
            var waits: String?

            /// What agents may do with it; nil until the user says so (`untagged`).
            var rule: Rule? {
                get { tags.isEmpty ? nil : Tag.all.first { [$0.name] == tags }?.rule ?? .hidden }
                set { tags = Tag.names(newValue) }
            }
        }
        struct Tag: Codable {
            let name: String, rule: Rule
            /// Those of a new vault in 0.28.2, one for each rule.
            static let all = [
                Tag(name: "Work", rule: .ask), Tag(name: "Test accounts", rule: .use),
                Tag(name: "Private", rule: .hidden)
            ]
            static func names(_ rule: Rule?) -> [String] { all.filter { $0.rule == rule }.map(\.name) }
        }
        var items: [Item] = [], tags = Tag.all
        /// What agents may do with a login the user hasn't decided on. Named when passwords had tags.
        var untagged = Rule.ask
        /// The sites the user never wants to be asked about saving for. Optional, as a vault from before has none.
        var never: [String]?
        /// Where the user signed in, the latest first. Optional for the same reason.
        var signIns: [SignIn]?
        /// Logins of the user's password manager that they decided on: the rule and when it was used, with no
        /// password. Apart from `items`, so nothing fills, exports or counts one as saved here.
        var lent: [Item]?

        /// Gives each login the rule its tags have in this vault, where an earlier Kelp may have saved the user's own:
        /// the strictest one's, or the user's Always Allow where none hides it. A tag the vault doesn't know hides the
        /// login, the safe way to be wrong. One this version saved stays as it is.
        mutating func settle() {
            func ruled(_ item: Item) -> Item {
                var item = item
                let rule = item.tags.map { name in tags.first { $0.name == name }?.rule ?? .hidden }.max()
                item.rule = item.allowed != nil && (rule ?? untagged) != .hidden ? .use : rule
                item.allowed = nil
                return item
            }
            (items, lent, tags) = (items.map(ruled), lent?.map(ruled), Tag.all)
        }
    }

    package func entries() throws -> [Entry] {
        let vault = try read()
        return Self.listed(vault.items, in: vault)
    }

    /// The logins of the user's password manager that they decided on. One saved in Kelp too is Kelp's.
    package func lent() throws -> [Entry] {
        let vault = try read(), saved = Set(vault.items.map(\.login))
        return Self.listed((vault.lent ?? []).filter { !saved.contains($0.login) }, in: vault)
    }

    /// Notes that the user let agents use `login`, whose password stays in `manager`.
    package func lend(_ login: Login, from manager: String) throws {
        try change { vault in
            var item = vault.lent?.first { $0.login == login } ?? .init(login: login, password: "", made: .now)
            (item.manager, item.rule) = (manager, .use)
            vault.lent = (vault.lent ?? []).filter { $0.login != login } + [item]
        }
    }

    private static func listed(_ items: [Vault.Item], in vault: Vault) -> [Entry] {
        items.map { item in
            Entry(
                login: item.login, made: item.made, used: item.used, maker: item.maker, purpose: item.purpose,
                user: item.user, rule: item.rule ?? vault.untagged, manager: item.manager, waits: item.waits)
        }.sorted { ($0.login.origin, $0.login.username) < ($1.login.origin, $1.login.username) }
    }

    package func logins(for origin: String? = nil) throws -> [Login] {
        try entries().map(\.login).filter { origin == nil || $0.origin == origin }
    }

    /// Saves the password of a new login, or replaces that of one already there, which keeps its rule.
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
            vault.items.append(
                .init(
                    login: login, password: password, tags: Vault.Tag.names(.use), made: .now, maker: maker,
                    purpose: purpose))
            kept = true
        }
        return kept
    }

    /// Notes that a saved password belongs in the user's `manager` and is here until that takes it; nil: it stays here.
    package func wait(_ login: Login, for manager: String?) throws { try change(login) { $0.waits = manager } }

    /// The passwords that wait for `manager`, and whether an agent made the account.
    package func waiting(for manager: String) throws -> [(login: Login, password: String, byAgent: Bool)] {
        try read().items.filter { $0.waits == manager }.map { ($0.login, $0.password, $0.maker != nil) }
    }

    /// Forgets a password that its manager has now, unless it was changed here since. What agents may do with the login
    /// stays, as for any of the manager's that the user let them use.
    package func moved(_ login: Login, with password: String) throws {
        try change { vault in
            guard let at = vault.items.firstIndex(where: { $0.login == login && $0.password == password }),
                let manager = vault.items[at].waits
            else { return }
            var item = vault.items.remove(at: at)
            guard item.maker != nil || item.rule != nil else { return }
            (item.password, item.manager, item.waits) = ("", manager, nil)
            vault.lent = (vault.lent ?? []).filter { $0.login != login } + [item]
        }
    }

    /// Which of `rows` aren't saved yet, and how many are, with another password.
    package func unsaved(_ rows: [PasswordFile.Row]) throws -> (new: [PasswordFile.Row], differing: Int) {
        let saved = Dictionary(try read().items.map { ($0.login, $0.password) }, uniquingKeysWith: { $1 })
        return (
            rows.filter { saved[$0.login] == nil },
            rows.count { row in saved[row.login].map { $0 != row.password } ?? false }
        )
    }

    /// Takes in another manager's passwords, which the user hasn't decided on yet. One that is saved already stays as
    /// it is. Returns how many came in.
    @discardableResult
    package func add(_ rows: [PasswordFile.Row]) throws -> Int {
        var added = 0
        try change { vault in
            let saved = Set(vault.items.map(\.login)), new = rows.filter { !saved.contains($0.login) }
            vault.items += new.map { .init(login: $0.login, password: $0.password, made: .now) }
            added = new.count
        }
        return added
    }

    /// The login to save `typed` under, and whether that is a new one. Nil when there is nothing to ask: it is saved
    /// as it is, its user can't be told, or the site is one never to ask about. `theirs` are the site's logins in the
    /// user's password manager; one that is saved here too is this one's.
    /// Limit: a form without a username, on a site with no saved login, is never offered.
    package func offer(
        for typed: Typed, beside theirs: [(login: Login, password: String)] = []
    ) throws -> (login: Login, isNew: Bool)? {
        let vault = try read(), mine = vault.items.filter { $0.login.origin == typed.origin }
        let here =
            mine.map { (login: $0.login, password: $0.password) }
            + theirs.filter { one in !mine.contains { $0.login == one.login } }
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

    package func password(for login: Login) throws -> String {
        guard let item = try read().items.first(where: { $0.login == login }) else {
            throw Keychain.error(errSecItemNotFound)
        }
        return item.password
    }

    func saved() throws -> [(login: Login, password: String)] { try read().items.map { ($0.login, $0.password) } }

    /// Notes that the password was filled into a page just now, for the agent of `chat` or for the user.
    package func used(_ login: Login, by chat: Chat? = nil) throws {
        try change(login) { ($0.used, $0.user) = (.now, chat) }
    }

    package func remove(_ login: Login) throws {
        try change { vault in
            vault.items.removeAll { $0.login == login }
            vault.lent?.removeAll { $0.login == login }
        }
    }

    /// Says what agents may do with each of `logins`.
    package func set(_ rule: Rule, for logins: Set<Login>) throws {
        func ruled(_ item: Vault.Item) -> Vault.Item {
            var item = item
            if logins.contains(item.login) { item.rule = rule }
            return item
        }
        try change { ($0.items, $0.lent) = ($0.items.map(ruled), $0.lent?.map(ruled)) }
    }

    /// What agents may do with a login the user hasn't decided on.
    package func undecided() throws -> Rule { try read().untagged }
    package func setUndecided(_ rule: Rule) throws { try change { $0.untagged = rule } }

    /// Deleting a profile also forgets the passwords of its own browser store, even if it is no longer in use.
    package func removeAll() throws { try Self.turn.withLockUnchecked { try delete(account: nil) } }

    /// One reader or writer at a time, whichever store and handle: a change reads the item and writes it back.
    /// Limit: within this app. Two Kelps on one home could still overwrite each other's change.
    private static let turn = OSAllocatedUnfairLock()
    private static let account = "passwords"   // never a login's: those hold a newline

    private func change(_ login: Login, _ body: (inout Vault.Item) -> Void) throws {
        try change { vault in
            if let at = vault.items.firstIndex(where: { $0.login == login }) {
                body(&vault.items[at])
            } else if var lent = vault.lent, let at = lent.firstIndex(where: { $0.login == login }) {
                body(&lent[at])
                vault.lent = lent
            }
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
        vault.settle()
        let old = try oldItems()
        guard !old.isEmpty else { return vault }
        // They go into the vault first and are deleted once they are there, so a stop in between loses nothing. One
        // that is in both was saved later by an older Kelp.
        for (login, made) in old {
            let password = try Keychain.read(matching: Keychain.query(service: service, account: login.account))
            vault.items.removeAll { $0.login == login }
            vault.items.append(.init(login: login, password: password, tags: Vault.Tag.names(.hidden), made: made))
        }
        try store(vault)
        for (login, _) in old { try delete(account: login.account) }
        return vault
    }

    /// The passwords saved before the vault, an item each with its site and username in the open. Agents couldn't use
    /// any of them, so they come in hidden.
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
