import AppKit
import Core
import CorePasswords
import KelpKit
import os

/// The user's Bitwarden, once they connected it: agents sign in with its logins, each one the user allowed. It stays
/// open until 8 hours without use, Lock Now, or Kelp quits. The master password goes to Bitwarden's tool and isn't
/// kept.
/// Limit: one account for all of Kelp's profiles.
@MainActor @Observable
final class Bitwarden: LoginSource {
    let name = "Bitwarden"
    private static let accountKey = "browser.bitwarden", offerKey = "browser.bitwardenUnwanted"

    struct Locked: Error {}

    @ObservationIgnored let app: AppModel
    @ObservationIgnored var tool = BitwardenTool(folder: Paths.root.appendingPathComponent("bitwarden"))
    @ObservationIgnored var idle: Duration = .seconds(8 * 3600)
    @ObservationIgnored private var closing: Task<Void, Never>?
    private(set) var line: BitwardenLine?
    /// Its logins while it is open, once the Passwords tab asked (`list`).
    var saved: [BrowserPasswords.Login]?
    /// The move of what Kelp keeps for it (`BitwardenSaving.swift`): the round that runs, and the next try.
    @ObservationIgnored var moving: Task<Void, Never>?
    @ObservationIgnored var again: Task<Void, any Error>?
    /// How long until it is tried again without a network. Tests shorten it.
    @ObservationIgnored var patience: Duration = .seconds(300)
    /// How long until it is tried again when its server took too many at once.
    @ObservationIgnored var pace: Duration = .seconds(15)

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

    var isConnected: Bool { account != nil }
    var offers: Bool { account == nil && isInstalled() && app.uiState[Self.offerKey]?.bool != true }
    var home: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.bitwarden.desktop") }
    @ObservationIgnored lazy var isInstalled = { [unowned self] in home != nil }
    func stopOffering() { app.uiState[Self.offerKey] = true }

    func connect() async -> Bool { await BitwardenSheet.run(app) }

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
        moveIn()
    }

    /// Ends the tool, and with it all it had open.
    func lock() {
        closing?.cancel()
        again?.cancel()
        (line, closing, saved) = (nil, nil, nil)
    }

    func disconnect() async throws {
        lock()
        account = nil
        await keepHere()
        try await tool.run(["logout"])
    }

    func used() {
        guard isOpen else { return }
        closing?.cancel()
        closing = Task { [weak self, idle] in
            do { try await Task.sleep(for: idle, clock: .continuous) } catch { return }   // used again, or locked
            self?.lock()
        }
    }

    /// The logins Bitwarden has for the page at `origin`, as its own rules match them.
    func logins(at origin: String) async throws -> [FoundLogin] {
        used()
        // One added on the phone a minute ago. Without the network it answers from what it has.
        do { _ = try await ask("POST", "/sync") } catch let error as BitwardenLine.Said {
            Logger.kelp("browser").error("syncing Bitwarden: \(error)")
        }
        return try await Self.usable(items(at: origin), at: origin)
    }
    func accounts(at origin: String) async throws -> [BrowserPasswords.Login] {
        used()
        return try await Self.usable(items(at: origin), at: origin).map(\.login)
    }

    /// Reads what it has on this Mac, and once more when it has asked its server for the latest.
    func list() async throws {
        guard isOpen else { return }
        used()
        try await read()
        do { _ = try await ask("POST", "/sync") } catch let error as BitwardenLine.Said {
            return Logger.kelp("browser").info("syncing Bitwarden: \(error)")   // no network
        }
        try await read()
    }
    private func read() async throws {
        let logins = await Self.listed(try await ask("GET", "/list/object/items")["data"]?.array ?? [])
        if isOpen, saved != logins { saved = logins }
    }
    /// Left out are the ones Bitwarden wants the master password for each time, as Kelp types and shows none of them,
    /// and those without a password: they have a passkey only.
    @concurrent private nonisolated static func listed(_ items: [JSONValue]) async -> [BrowserPasswords.Login] {
        FoundLogin.listed(
            saved(items.filter { $0["reprompt"]?.int ?? 0 == 0 }).filter { $0.password?.isEmpty == false })
    }

    func items(at origin: String) async throws -> [JSONValue] {
        let url = origin.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return try await ask("GET", "/list/object/items?url=" + url)["data"]?.array ?? []
    }

    /// Asks the open tool; one that is gone counts as locked.
    func ask(_ method: String, _ path: String, _ body: JSONValue? = nil) async throws -> JSONValue {
        guard let line else { throw Locked() }
        do { return try await line.request(method, path, body) } catch is BitwardenLine.Gone {
            if self.line === line { lock() }
            throw Locked()
        }
    }

    /// The logins of `items` that Kelp may type at `origin`. Left out are those Bitwarden wants the master password for
    /// each time, and those it hides the password of.
    nonisolated static func usable(_ items: [JSONValue], at origin: String) -> [FoundLogin] {
        found(items.filter { $0["reprompt"]?.int ?? 0 == 0 }, at: origin)
    }

    /// The logins of `items` for `origin`, also those that Kelp doesn't type.
    nonisolated static func found(_ items: [JSONValue], at origin: String) -> [FoundLogin] {
        FoundLogin.usable(saved(items), at: origin)
    }

    nonisolated static func saved(_ items: [JSONValue]) -> [FoundLogin.Saved] {
        items.filter { $0["deletedDate"]?.string == nil }.map { item in
            FoundLogin.Saved(
                addresses: (item["login"]?["uris"]?.array ?? []).compactMap { $0["uri"]?.string },
                username: item["login"]?["username"]?.string, password: item["login"]?["password"]?.string,
                code: item["login"]?["totp"]?.string.flatMap(OneTimeCode.init))
        }
    }
}
