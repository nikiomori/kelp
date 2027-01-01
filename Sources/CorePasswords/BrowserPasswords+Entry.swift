import Core
import Foundation

// A saved password as it is listed, what agents may do with it, and a new one made up.
extension BrowserPasswords {
    /// What agents may do with a login, the laxest first.
    package enum Rule: Int, Codable, CaseIterable, Sendable {
        case use, ask, hidden
        /// The strictest of them, nil of none. Not `Comparable`: a part's own `<` makes every file that compares
        /// anything compile again.
        package static func strictest(of rules: [Rule]) -> Rule? { rules.max { $0.rawValue < $1.rawValue } }
        /// This rule, or `floor` where that is stricter.
        package func atLeast(_ floor: Rule) -> Rule { rawValue < floor.rawValue ? floor : self }
    }

    /// The chat whose agent made a password or signed in with it.
    package struct Chat: Codable, Hashable, Sendable {
        package let title: String, agent: String?
        package init(title: String, agent: String?) { (self.title, self.agent) = (title, agent) }
    }

    /// What the user typed into a site's form and sent.
    package struct Typed: Equatable, Sendable {
        package let origin: String, name: String?, password: String
        /// The password it replaces, where the form asked for that too.
        package let current: String?
        package init(origin: String, name: String?, password: String, current: String? = nil) {
            (self.origin, self.name, self.password, self.current) = (origin, name, password, current)
        }
    }

    /// A saved password as it is listed: everything but the password.
    package struct Entry: Hashable, Sendable, Identifiable {
        package let login: Login, made: Date?, used: Date?
        /// The chat that made it and what for, and the chat that used it last; nil for the user.
        package var maker: Chat?, purpose: String?, user: Chat?
        package let rule: Rule
        /// The password manager that holds the password, for a login of one; nil for Kelp.
        package var manager: String?
        /// The password manager that Kelp keeps the password for, until that is open.
        package var waits: String?
        package var id: Login { login }
    }

    /// The logins of a password manager of the user's, each under one address; nil while it can't say, as it is closed.
    package struct Theirs: Equatable, Sendable {
        package let manager: String, logins: [Login]?
        package init(manager: String, logins: [Login]?) { (self.manager, self.logins) = (manager, logins) }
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
}
