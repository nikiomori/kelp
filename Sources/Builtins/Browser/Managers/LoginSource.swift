import Core
import CorePasswords
import Foundation
import KelpKit
import os

/// A password manager of the user's whose logins agents may sign in with, each once the user allowed it.
@MainActor protocol LoginSource: AnyObject {
    /// Its name in the questions, in the Passwords tab and for `kelp browser login <name>`.
    var name: String { get }
    /// The account it is connected to, where it has one.
    var account: String? { get }
    var isConnected: Bool { get }
    /// Whether it answers now: a closed one asks the user for its master password first.
    var isOpen: Bool { get }
    /// Whether `unlock` has it ask the user in a window of its own, so that Kelp asks for no master password.
    var asksItself: Bool { get }
    /// Whether to offer it to an agent's user: it is on this Mac, and they didn't say no for good.
    var offers: Bool { get }
    func stopOffering()
    /// Connects it, asking the user what that takes. Returns whether it did.
    func connect() async -> Bool
    func unlock(_ password: String) async throws
    /// The logins it has for the page at `origin` that Kelp may type there.
    func logins(at origin: String) async throws -> [FoundLogin]
    /// Those it would list under a field of the user's own page: at once, and without asking them anything.
    func accounts(at origin: String) async throws -> [BrowserPasswords.Login]
    /// All its logins, each under the first address Kelp may type it at; nil while it can't say: it is closed, or
    /// `list` didn't ask it yet.
    var saved: [BrowserPasswords.Login]? { get }
    /// Reads `saved` afresh, asking the user nothing.
    func list() async throws
    /// Its app, where the user changes what it keeps; nil when that isn't on this Mac.
    var home: URL? { get }
    func answers(to name: String) -> Bool
}

extension LoginSource {
    var account: String? { nil }
    var asksItself: Bool { false }
    func list() async throws {}
    /// Whether a sign-in at `origin` may use it, or offer it: its logins are typed on https pages only.
    func mayHelp(at origin: String) -> Bool { origin.hasPrefix("https://") && (isConnected || offers) }
    func answers(to name: String) -> Bool { name.lowercased() == self.name.lowercased() }
}

/// A login as a manager has it. It lives as long as one sign-in.
struct FoundLogin: Equatable, Sendable {
    let login: BrowserPasswords.Login, password: String
    /// The login as the Passwords tab lists it, under an address that may be another one than the page's.
    let listed: BrowserPasswords.Login
    /// Whether it was saved for the page's very address, not only for its site.
    let isExact: Bool
    /// What makes the codes of its two-step login, when the manager keeps that.
    var code: OneTimeCode?

    /// A login with the addresses it was saved for.
    struct Saved: Sendable {
        let addresses: [String], username: String?, password: String?
        var code: OneTimeCode?

        var urls: [URL?] { addresses.map { URL(string: $0.contains("://") ? $0 : "https://" + $0) } }
        /// The login under the first address that Kelp may type it at.
        var listed: BrowserPasswords.Login? {
            urls.lazy.compactMap(BrowserPasswords.origin).first { $0.hasPrefix("https://") }
                .flatMap { .init(site: $0, username: username ?? "") }
        }
    }

    /// All of `saved` as the Passwords tab lists them, each once.
    /// Limit: one without a username or an https address isn't listed: Kelp couldn't type it anywhere.
    static func listed(_ saved: [Saved]) -> [BrowserPasswords.Login] {
        var seen: Set<BrowserPasswords.Login> = []
        return saved.compactMap(\.listed).filter { seen.insert($0).inserted }
    }

    /// Those of `saved` that Kelp may type at `origin`: an https page of the site one was saved for. One saved for this
    /// very address comes first, and one of several with the same username.
    static func usable(_ saved: [Saved], at origin: String) -> [FoundLogin] {
        guard origin.hasPrefix("https://"), let site = PageOrigin.of(URL(string: origin)) else { return [] }
        var exact: [FoundLogin] = [], near: [FoundLogin] = []
        for one in saved {
            let addresses = one.urls
            guard addresses.contains(where: { PageOrigin.of($0) == site }), let name = one.username,
                let password = one.password, !password.isEmpty,
                let login = BrowserPasswords.Login(site: origin, username: name)
            else { continue }
            let isExact = addresses.contains { BrowserPasswords.origin($0) == origin }
            let found = FoundLogin(
                login: login, password: password, listed: one.listed ?? login, isExact: isExact, code: one.code)
            if isExact { exact.append(found) } else { near.append(found) }
        }
        var names: Set<BrowserPasswords.Login> = []
        return (exact + near).filter { names.insert($0.login).inserted }
    }
}

/// The user's password managers that Kelp can ask.
@MainActor enum LoginSources {
    static func all(_ app: AppModel) -> [any LoginSource] {
        [Bitwarden.of(app), OnePassword.of(app)] + ChromiumLogins.all(app)
    }
    static func connected(_ app: AppModel) -> [any LoginSource] { all(app).filter(\.isConnected) }

    /// The managers a sign-in at `origin` would ask, for the agent to read.
    static func names(at origin: String, _ app: AppModel) -> [String] {
        let may = all(app).filter { $0.mayHelp(at: origin) }, connected = may.filter(\.isConnected)
        return (connected.isEmpty ? Array(may.prefix(1)) : connected).map(\.name)
    }

    /// Those whose accounts belong under the fields of the user's own pages. A manager's own extension shows its own.
    static func inTabs(_ app: AppModel) -> [any LoginSource] {
        connected(app).filter { $0 is ChromiumLogins || !hasExtension(of: $0.name, app) }
    }
    private static func hasExtension(of manager: String, _ app: AppModel) -> Bool {
        guard #available(macOS 15.4, *) else { return false }
        let extensions = WebExtensions.of(app)
        extensions.recall()
        return extensions.added.contains { $0.on && $0.name.localizedCaseInsensitiveContains(manager) }
    }

    /// The accounts of `managers` for the user's own page at `origin`. One that can't be read now has none to show.
    /// Limit: Bitwarden answers one thing at a time, so the list waits while an agent's sign-in syncs it.
    static func accounts(at origin: String, in managers: [any LoginSource]) async -> [LoginChoices.Theirs] {
        var all: [LoginChoices.Theirs] = []
        for manager in managers where manager.isOpen && manager.mayHelp(at: origin) {
            do {
                all += try await manager.accounts(at: origin).map { .init(login: $0, manager: manager.name) }.filter {
                    one in
                    !all.contains { $0.login == one.login }
                }
            } catch { Logger.kelp("browser").error("listing \(manager.name)'s accounts: \(error)") }
        }
        return all
    }

    /// The password `manager` has for `login` now; nil when it has the login no more.
    static func password(
        for login: BrowserPasswords.Login, in manager: String, _ app: AppModel
    ) async throws -> String? {
        try await connected(app).first { $0.name == manager }?.logins(at: login.origin)
            .first { $0.login == login }?.password
    }

    /// What stands for a manager beside its name.
    static func symbol(_ manager: String) -> String {
        ["Bitwarden": "shield.lefthalf.filled", "1Password": "1.circle"][manager] ?? "globe"
    }

    /// The logins the user decided on in managers that are still connected.
    static func lent(_ passwords: BrowserPasswords, _ app: AppModel) async throws -> [BrowserPasswords.Entry] {
        let names = connected(app).map(\.name)
        return names.isEmpty ? [] : try await passwords.lent().filter { names.contains($0.manager ?? "") }
    }

    /// What is known of the logins for the page at `origin`, without asking a manager: Kelp's own for that address, and
    /// those the user decided on in a manager, which are for the whole site. A username that Kelp has too is Kelp's.
    static func known(
        at origin: String, _ passwords: BrowserPasswords, _ app: AppModel
    ) async throws -> [BrowserPasswords.Entry] {
        let site = PageOrigin.of(URL(string: origin))
        let own = try await passwords.entries().filter { $0.login.origin == origin }
        var names = Set(own.map(\.login.username))
        return try await own
            + lent(passwords, app).filter {
                PageOrigin.of(URL(string: $0.login.origin)) == site && names.insert($0.login.username).inserted
            }
    }

    /// What the connected managers have, for the Passwords tab.
    static func theirs(_ app: AppModel) -> [BrowserPasswords.Theirs] {
        connected(app).map { .init(manager: $0.name, logins: $0.saved) }
    }
    /// Asks them all. One that can't be read stays as it was.
    static func list(_ app: AppModel) async {
        let asking = connected(app).map { manager in
            Task {
                do { try await manager.list() } catch {
                    Logger.kelp("browser").info("listing \(manager.name)'s logins: \(error)")
                }
            }
        }
        for one in asking { await one.value }
    }
}
