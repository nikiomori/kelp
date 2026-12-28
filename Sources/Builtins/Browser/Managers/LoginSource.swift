import Core
import Foundation
import KelpKit

/// A password manager of the user's whose logins agents may sign in with, each once the user allowed it.
@MainActor protocol LoginSource: AnyObject {
    /// Its name in the questions, in the Passwords tab and for `kelp browser login <name>`.
    var name: String { get }
    var isConnected: Bool { get }
    /// Whether it answers now: a closed one asks the user for its master password first.
    var isOpen: Bool { get }
    /// Whether to offer it to an agent's user: it is on this Mac, and they didn't say no for good.
    var offers: Bool { get }
    func stopOffering()
    /// Connects it, asking the user what that takes. Returns whether it did.
    func connect() async -> Bool
    func unlock(_ password: String) async throws
    /// The logins it has for the page at `origin` that Kelp may type there.
    func logins(at origin: String) async throws -> [FoundLogin]
    func answers(to name: String) -> Bool
}

extension LoginSource {
    /// Whether a sign-in at `origin` may use it, or offer it: its logins are typed on https pages only.
    func mayHelp(at origin: String) -> Bool { origin.hasPrefix("https://") && (isConnected || offers) }
    func answers(to name: String) -> Bool { name.lowercased() == self.name.lowercased() }
}

/// A login as a manager has it. It lives as long as one sign-in.
struct FoundLogin: Equatable, Sendable {
    let login: BrowserPasswords.Login, password: String
    /// What makes the codes of its two-step login, when the manager keeps that.
    var code: OneTimeCode?

    /// A login with the addresses it was saved for.
    struct Saved: Sendable {
        let addresses: [String], username: String?, password: String?
        var code: OneTimeCode?
    }

    /// Those of `saved` that Kelp may type at `origin`: an https page of the site one was saved for. One saved for this
    /// very address comes first, and one of several with the same username.
    static func usable(_ saved: [Saved], at origin: String) -> [FoundLogin] {
        guard origin.hasPrefix("https://"), let site = PageOrigin.of(URL(string: origin)) else { return [] }
        var exact: [FoundLogin] = [], near: [FoundLogin] = []
        for one in saved {
            let addresses = one.addresses.map { URL(string: $0.contains("://") ? $0 : "https://" + $0) }
            guard addresses.contains(where: { PageOrigin.of($0) == site }), let name = one.username,
                let password = one.password, !password.isEmpty,
                let login = BrowserPasswords.Login(site: origin, username: name)
            else { continue }
            let found = FoundLogin(login: login, password: password, code: one.code)
            if addresses.contains(where: { BrowserPasswords.origin($0) == origin }) {
                exact.append(found)
            } else {
                near.append(found)
            }
        }
        var names: Set<BrowserPasswords.Login> = []
        return (exact + near).filter { names.insert($0.login).inserted }
    }
}

/// The user's password managers that Kelp can ask.
@MainActor enum LoginSources {
    static func all(_ app: AppModel) -> [any LoginSource] { [Bitwarden.of(app)] + ChromiumLogins.all(app) }
    static func connected(_ app: AppModel) -> [any LoginSource] { all(app).filter(\.isConnected) }

    /// The managers a sign-in at `origin` would ask, for the agent to read; nil when there is none.
    static func names(at origin: String, _ app: AppModel) -> String? {
        let may = all(app).filter { $0.mayHelp(at: origin) }, connected = may.filter(\.isConnected)
        let asked = connected.isEmpty ? Array(may.prefix(1)) : connected
        return asked.isEmpty ? nil : asked.map(\.name).joined(separator: " or ")
    }

    /// The logins agents were let use from managers that are still connected.
    static func lent(_ passwords: BrowserPasswords, _ app: AppModel) async throws -> [BrowserPasswords.Entry] {
        let names = connected(app).map(\.name)
        return names.isEmpty ? [] : try await passwords.lent().filter { names.contains($0.manager ?? "") }
    }
}
