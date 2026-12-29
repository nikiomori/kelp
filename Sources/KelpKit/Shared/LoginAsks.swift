import Core
import Observation

/// What Kelp asks on an agent's row about a login of the user's, by session. The browser puts it here
/// with what the answers do, and the card over the agent's terminal shows it. A row's words alone never bring up a
/// field for the master password: an agent can word its own question the same way.
@MainActor @Observable
package final class LoginAsks {
    package struct Ask {
        /// `manager`: the password manager the login is in; nil for one that Kelp keeps.
        package let kind: PasswordAsk.Kind, site: String, manager: String?
        /// The accounts to pick from (`PasswordAsk.Kind.pick`), else the one that is asked about.
        package let users: [String]
        /// Whether the manager asks the user itself as it is opened, so the card has no field for a master password.
        package let asksItself: Bool
        /// Opens the manager with the master password. Returns what went wrong, for the card to say.
        package let unlock: @MainActor (String) async -> String?
        /// Connects the manager in a sheet. Returns whether it did.
        package let connect: @MainActor () async -> Bool
        package let stopOffering: @MainActor () -> Void
        /// The account picked on the card.
        package var picked: String?

        package init(
            _ kind: PasswordAsk.Kind, site: String, manager: String?, users: [String], asksItself: Bool = false,
            unlock: @escaping @MainActor (String) async -> String?, connect: @escaping @MainActor () async -> Bool,
            stopOffering: @escaping @MainActor () -> Void
        ) {
            (self.kind, self.site, self.manager, self.users) = (kind, site, manager, users)
            self.asksItself = asksItself
            (self.unlock, self.connect, self.stopOffering) = (unlock, connect, stopOffering)
        }

        package var question: String {
            PasswordAsk.question(kind, site: site, user: users.first, manager: manager)
        }
    }
    package var asks: [String: Ask] = [:]

    package init() {}

    /// What is asked on the session's row now, when it is one of these.
    package func current(_ session: Session?) -> Ask? {
        guard let session, session.status == .waiting, let ask = asks[session.id], ask.question == session.summary
        else { return nil }
        return ask
    }
}
