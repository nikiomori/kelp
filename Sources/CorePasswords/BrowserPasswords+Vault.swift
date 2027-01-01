import Core
import Foundation

extension BrowserPasswords {
    /// What one Keychain item holds, in the form Kelp 0.28.2 reads: a login's rule is saved as one of the tags that
    /// version starts with, and none while the user hasn't decided.
    /// Limit: 0.28.2 knows no password managers. If it saves anything, `lent`, `manager`, `waits` and
    /// `imported` are gone.
    struct Vault: Codable {
        struct Item: Codable {
            var login: Login, password: String, tags: [String] = []
            var made: Date?
            var used: Date?
            var maker: Chat?, purpose: String?, user: Chat?
            /// When the user answered Always Allow in an earlier Kelp (`rulesFromTags`).
            var allowed: Date?
            var manager: String?
            /// The password manager it moves to once that is open.
            var waits: String?
            /// Whether it came from a file: it never takes the place of a login that manager has.
            var imported: Bool?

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
        /// What agents may do with a login of Kelp's that the user hasn't decided on. Named when passwords had tags.
        var untagged = Rule.ask
        /// The same with one of a password manager: agents ask at the least, as it has all the user's logins at once.
        var untaggedElsewhere: Rule { untagged.atLeast(.ask) }
        /// What agents may do with `item`. One on its way to a manager is that one's already.
        func rule(of item: Item) -> Rule {
            item.rule ?? (item.manager == nil && item.waits == nil ? untagged : untaggedElsewhere)
        }
        /// The sites the user never wants to be asked about saving for. Optional, as a vault from before has none.
        var never: [String]?
        /// Where the user signed in, the latest first. Optional for the same reason.
        var signIns: [SignIn]?
        /// Logins of the user's password manager that they decided on: the rule and when it was used, with no
        /// password. Apart from `items`, so nothing fills, exports or counts one as saved here.
        var lent: [Item]?

        /// Has each of `lent` go by the name its manager lists it under: one the user allowed on another page of its
        /// site was noted under that page's address. Returns whether any changed.
        mutating func settle(_ theirs: [Theirs]) -> Bool {
            var settled = false
            for one in theirs {
                guard let logins = one.logins else { continue }
                let listed = Set(logins)
                for (at, item) in (lent ?? []).enumerated() where item.manager == one.manager {
                    guard !listed.contains(item.login), let site = PageOrigin.of(URL(string: item.login.origin)),
                        let login = logins.first(where: { login in
                            login.username == item.login.username
                                && PageOrigin.of(URL(string: login.origin)) == site
                                && lent?.contains { $0.login == login } == false
                        })
                    else { continue }
                    lent?[at].login = login
                    settled = true
                }
            }
            return settled
        }

        mutating func change(_ login: Login, _ body: (inout Item) -> Void) {
            if let at = items.firstIndex(where: { $0.login == login }) {
                body(&items[at])
            } else if var lent, let at = lent.firstIndex(where: { $0.login == login }) {
                body(&lent[at])
                self.lent = lent
            }
        }

        /// Has a place in `lent` for what is said of a login whose password is in `manager`.
        mutating func note(_ login: Login, in manager: String) {
            guard !items.contains(where: { $0.login == login }) else { return }
            if let at = lent?.firstIndex(where: { $0.login == login }) {
                lent?[at].manager = manager
            } else {
                lent = (lent ?? []) + [.init(login: login, password: "", manager: manager)]
            }
        }

        /// Gives each login the rule its tags have in this vault, where an earlier Kelp may have saved the user's own:
        /// the strictest one's, or the user's Always Allow where none hides it. A tag the vault doesn't know hides the
        /// login, the safe way to be wrong. One this version saved stays as it is.
        mutating func rulesFromTags() {
            func ruled(_ item: Item) -> Item {
                var item = item
                let rule = Rule.strictest(of: item.tags.map { name in tags.first { $0.name == name }?.rule ?? .hidden })
                item.rule = item.allowed != nil && (rule ?? untagged) != .hidden ? .use : rule
                item.allowed = nil
                return item
            }
            (items, lent, tags) = (items.map(ruled), lent?.map(ruled), Tag.all)
        }
    }
}
