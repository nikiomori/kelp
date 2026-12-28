import AppKit
import Core
import KelpKit
import os

/// The user's Bitwarden, once they connected it: agents sign in with its logins, each one the user allowed. It stays
/// open until 8 hours without use, Lock Now, or Kelp quits. The master password goes to Bitwarden's tool and isn't
/// kept.
/// Limit: one account for all of Kelp's profiles.
@MainActor @Observable
final class Bitwarden {
    nonisolated static let name = "Bitwarden"
    private static let accountKey = "browser.bitwarden", offerKey = "browser.bitwardenUnwanted"

    /// A login as Bitwarden has it. It lives as long as one sign-in.
    struct Found: Equatable, Sendable { let login: BrowserPasswords.Login, password: String }
    struct Locked: Error {}

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored var tool = BitwardenTool(folder: Paths.root.appendingPathComponent("bitwarden"))
    @ObservationIgnored var idle: Duration = .seconds(8 * 3600)
    @ObservationIgnored private var closing: Task<Void, Never>?
    private var line: BitwardenLine?

    init(_ app: AppModel) { self.app = app }
    static func of(_ app: AppModel) -> Bitwarden { app.part { Bitwarden(app) } }

    /// The connected account's email; nil when none is.
    var account: String? {
        get {
            _ = changes
            return app.uiState[Self.accountKey]?.string
        }
        set {
            app.uiState[Self.accountKey] = newValue.map(JSONValue.string)
            changes += 1
        }
    }
    /// Counts the changes of `account`, for what shows it: the daemon's state isn't followed.
    private var changes = 0
    var isOpen: Bool { line != nil }

    /// Whether to offer it to an agent's user: it is on this Mac, and they didn't say no for good.
    var offers: Bool { account == nil && isInstalled() && app.uiState[Self.offerKey]?.bool != true }
    @ObservationIgnored var isInstalled = {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.bitwarden.desktop") != nil
    }
    /// Whether a sign-in at `origin` may use it, or offer it: its logins are typed on https pages only.
    func mayHelp(at origin: String) -> Bool { origin.hasPrefix("https://") && (account != nil || offers) }
    func stopOffering() { app.uiState[Self.offerKey] = true }

    /// Signs the tool in to the account and opens it. `code` asks the user for a two-step code.
    func connect(
        server: String, email: String, password: String,
        code: @escaping @Sendable (BitwardenTool.Question) async -> String?
    ) async throws {
        lock()
        account = nil
        try await tool.fetch { [app] file, folder in
            await Shell.exec(app, ["/usr/bin/ditto", "-x", "-k", file.path, folder.path])
        }
        // It refuses another server or account while it is signed in, and fails when it isn't.
        do { try await tool.run(["logout"]) } catch let error as BitwardenLine.Said {
            Logger.kelp("browser").info("signing out of the last Bitwarden: \(error)")
        }
        try await tool.run(["config", "server", server])
        try await tool.run(["login", email, "--raw"]) { question in
            switch question {
            case .password: password
            case .method: ""   // the first it lists, the one Bitwarden prefers
            case .code, .device: await code(question)
            }
        }
        try await tool.run(["lock"])   // signing in made a session key, which went nowhere: end it
        account = email
        try await unlock(password)
    }

    func unlock(_ password: String) async throws {
        let line = try await tool.serve()
        do { _ = try await line.request("POST", "/unlock", .object(["password": .string(password)])) } catch let error
            as BitwardenLine.Said
        {
            // The tool speaks of a cryptography error.
            Logger.kelp("browser").info("opening Bitwarden: \(error)")
            throw BitwardenLine.Said(errorDescription: String(localized: "That isn’t your master password."))
        }
        self.line = line
        used()
    }

    /// Ends the tool, and with it all it had open.
    func lock() {
        closing?.cancel()
        (line, closing) = (nil, nil)
    }

    func disconnect() async throws {
        lock()
        account = nil
        try await tool.run(["logout"])
    }

    private func used() {
        closing?.cancel()
        closing = Task { [weak self, idle] in
            do { try await Task.sleep(for: idle, clock: .continuous) } catch { return }   // used again, or locked
            self?.lock()
        }
    }

    /// The logins Bitwarden has for the page at `origin`, as its own rules match them.
    func logins(at origin: String) async throws -> [Found] {
        guard let line else { throw Locked() }
        used()
        do {
            // One added on the phone a minute ago. Without the network it answers from what it has.
            do { _ = try await line.request("POST", "/sync") } catch let error as BitwardenLine.Said {
                Logger.kelp("browser").error("syncing Bitwarden: \(error)")
            }
            let url = origin.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            let items = try await line.request("GET", "/list/object/items?url=" + url)["data"]?.array ?? []
            return Self.usable(items, at: origin)
        } catch is BitwardenLine.Gone {
            if self.line === line { lock() }
            throw Locked()
        }
    }

    /// The logins of `items` that Kelp may type at `origin`: an https page of the site one was saved for. Left out are
    /// those Bitwarden wants the master password for each time, and those it hides the password of.
    /// One saved for this very address comes first, and one of several with the same username.
    nonisolated static func usable(_ items: [JSONValue], at origin: String) -> [Found] {
        guard origin.hasPrefix("https://"), let site = PageOrigin.of(URL(string: origin)) else { return [] }
        var exact: [Found] = [], near: [Found] = []
        for item in items where item["reprompt"]?.int ?? 0 == 0 && item["deletedDate"]?.string == nil {
            let saved = (item["login"]?["uris"]?.array ?? []).compactMap { $0["uri"]?.string }
                .map { URL(string: $0.contains("://") ? $0 : "https://" + $0) }
            guard saved.contains(where: { PageOrigin.of($0) == site }),
                let name = item["login"]?["username"]?.string, let password = item["login"]?["password"]?.string,
                !password.isEmpty, let login = BrowserPasswords.Login(site: origin, username: name)
            else { continue }
            let found = Found(login: login, password: password)
            if saved.contains(where: { BrowserPasswords.origin($0) == origin }) {
                exact.append(found)
            } else {
                near.append(found)
            }
        }
        var names: Set<BrowserPasswords.Login> = []
        return (exact + near).filter { names.insert($0.login).inserted }
    }
}
