import Foundation
import Security
import Testing

@testable import Core
@testable import CorePasswords

/// How Kelp 0.28.2 stores the passwords, word for word from Sources/Core/System/BrowserPasswords.swift at the tag
/// v0.28.2, without the access levels, the initialisers of `Login` and `Chat`, and the names `Tag` gives its three.
private enum Kelp0282 {
    struct Login: Codable, Hashable, Sendable {
        let origin: String
        let username: String
    }

    enum Rule: Int, Codable, CaseIterable, Sendable, Comparable {
        case use, ask, hidden
        static func < (a: Rule, b: Rule) -> Bool { a.rawValue < b.rawValue }
    }

    struct Tag: Codable, Hashable, Sendable {
        let name: String
        var rule: Rule
        init(_ name: String, _ rule: Rule) { (self.name, self.rule) = (name, rule) }

        static let first = [Tag("Work", .ask), Tag("Test accounts", .use), Tag("Private", .hidden)]
    }

    struct Chat: Codable, Hashable, Sendable {
        let title: String, agent: String?
    }

    struct SignIn: Codable, Hashable, Sendable { let origin: String, name: String? }

    struct Vault: Codable {
        struct Item: Codable {
            var login: Login, password: String, tags: [String] = []
            var made: Date?
            var used: Date?
            var maker: Chat?, purpose: String?, user: Chat?, allowed: Date?
        }
        var items: [Item] = [], tags = Tag.first
        var untagged = Rule.ask
        var never: [String]?
        var signIns: [SignIn]?

        func ruling(_ names: [String]) -> (rule: Rule, tag: String?) {
            names.map { name in (tags.first { $0.name == name }?.rule ?? .hidden, name) }
                .max { $0.0 < $1.0 } ?? (untagged, nil)
        }
    }

    /// What an agent that wants each login meets there (`Entry.ruling`), by username.
    static func rulings(_ vault: Vault) -> [String: Int] {
        Dictionary(
            uniqueKeysWithValues: vault.items.map { item in
                let rule = vault.ruling(item.tags).rule
                return (item.login.username, (rule == .ask && item.allowed != nil ? .use : rule).rawValue)
            })
    }
}

private typealias Rule = BrowserPasswords.Rule

private func query(_ store: UUID) -> [String: Any] {
    Keychain.query(service: passwordService(store), account: "passwords")
}
private func write(_ vault: String, _ store: UUID) throws {
    try Keychain.write(vault, matching: query(store), accessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
}
private func readBy0282(_ store: UUID) throws -> Kelp0282.Vault {
    try JSONDecoder().decode(Kelp0282.Vault.self, from: Data(Keychain.read(matching: query(store)).utf8))
}
private func rules(_ entries: [BrowserPasswords.Entry]) -> [String: Rule] {
    Dictionary(uniqueKeysWithValues: entries.map { ($0.login.username, $0.rule) })
}

/// The user may go back to 0.28.2 and come again: it reads every password and what agents may do with it, and what it
/// saves is read here, its new tags too. What it can't keep is what the user decided about a manager's logins.
@Test(arguments: BrowserPasswords.Rule.allCases)
func kelp0282ReadsThePasswordsAndIsReadAgain(_ undecided: BrowserPasswords.Rule) async throws {
    try await withPasswordStore { id, vault in
        let decided: [(String, Rule?)] = [("use", .use), ("ask", .ask), ("hidden", .hidden), ("undecided", nil)]
        for (name, rule) in decided {
            let login = try #require(BrowserPasswords.Login(site: "example.test", username: name))
            try await vault.save("password of \(name)", for: login)
            if let rule { try await vault.set(rule, for: [login]) }
        }
        let theirs = try #require(BrowserPasswords.Login(site: "example.test", username: "theirs"))
        try await vault.set(.hidden, for: [theirs], in: [theirs: "Bitwarden"])
        try await vault.wait(try #require(try await vault.logins().first), for: "Bitwarden")
        try await vault.setUndecided(undecided)
        let expected = Dictionary(uniqueKeysWithValues: decided.map { ($0, $1 ?? undecided) })
        #expect(try await rules(vault.entries()) == expected)

        var old = try readBy0282(id)
        #expect(Kelp0282.rulings(old) == expected.mapValues(\.rawValue))
        #expect(old.items.allSatisfy { $0.password == "password of \($0.login.username)" })
        #expect(old.tags == Kelp0282.Tag.first)

        // The user goes on there: new logins with a tag of their own, with one that is gone, and one always allowed.
        old.tags.append(.init("Shared", .ask))
        for (name, tags, allowed) in [
            ("shared", ["Shared"], nil), ("gone", ["gone"], nil), ("always", ["Work"], Date.now)
        ] {
            old.items.append(
                .init(
                    login: .init(origin: "https://example.test", username: name), password: "x", tags: tags,
                    allowed: allowed))
        }
        try write(String(decoding: JSONEncoder().encode(old), as: UTF8.self), id)
        let after = expected.merging(["shared": .ask, "gone": .hidden, "always": .use]) { $1 }
        #expect(try await rules(vault.entries()) == after)
        #expect(try await vault.lent().isEmpty)
        #expect(try await vault.waiting(for: "Bitwarden").isEmpty)
        // The one the user hasn't decided on is still that, and no other.
        for next in Rule.allCases {
            try await vault.setUndecided(next)
            #expect(try await rules(vault.entries()) == after.merging(["undecided": next]) { $1 })
        }
    }
}

/// A vault that a Kelp with password managers and tags saved (`main` at the end of December 2026), where the user gave
/// the first tags other rules and made their own. Each login keeps what its tag said there, never what a tag of that
/// name says in a new vault.
@Test func aVaultWithTheUsersOwnTagsKeepsWhatTheySaid() async throws {
    let tags: [(String, Rule)] = [
        ("Work", .hidden), ("Test accounts", .hidden), ("Private", .ask), ("Shared", .use), ("Family", .ask)
    ]
    let logins: [(name: String, tags: [String], allowed: Bool, rule: Rule)] = [
        ("work", ["Work"], false, .hidden), ("test", ["Test accounts"], false, .hidden),
        ("test-allowed", ["Test accounts"], true, .hidden), ("private", ["Private"], false, .ask),
        ("shared", ["Shared"], false, .use), ("shared-test", ["Shared", "Test accounts"], false, .hidden),
        ("family", ["Family"], false, .ask), ("family-allowed", ["Family"], true, .use),
        ("renamed", ["Old name"], false, .hidden), ("renamed-allowed", ["Old name"], true, .hidden),
        ("shared-renamed", ["Shared", "Old name"], false, .hidden), ("none", [], false, .ask)
    ]
    try await withPasswordStore { id, vault in
        func items(_ user: String, _ more: String) -> String {
            logins.map { one in
                """
                {"login": {"origin": "https://example.test", "username": "\(user)\(one.name)"}, "tags": \(one.tags),
                 "made": 1\(one.allowed ? ", \"allowed\": 2" : ""), \(more)}
                """
            }.joined(separator: ",")
        }
        let named = tags.map { "{\"name\": \"\($0)\", \"rule\": \($1.rawValue)}" }.joined(separator: ",")
        try write(
            """
            {"items": [\(items("", "\"password\": \"one\", \"waits\": \"Bitwarden\""))],
             "lent": [\(items("their-", "\"password\": \"\", \"manager\": \"Bitwarden\""))],
             "tags": [\(named)], "untagged": 1, "never": ["https://never.test"]}
            """, id)
        let mine = Dictionary(uniqueKeysWithValues: logins.map { ($0.name, $0.rule) })
        let theirs = Dictionary(uniqueKeysWithValues: logins.map { ("their-" + $0.name, $0.rule) })
        #expect(try await rules(vault.entries()) == mine)
        #expect(try await rules(vault.lent()) == theirs)

        try await vault.neverAsk("https://other.test")   // any change saves it this version's way
        #expect(try await rules(vault.entries()) == mine)
        #expect(try await rules(vault.lent()) == theirs)
        #expect(try await vault.waiting(for: "Bitwarden").count == logins.count)
        #expect(try Kelp0282.rulings(readBy0282(id)) == mine.mapValues(\.rawValue))
    }
}
