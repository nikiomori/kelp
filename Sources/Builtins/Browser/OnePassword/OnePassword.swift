import AppKit
import Core
import CorePasswords
import KelpKit
import os

/// The user's 1Password, once they connected it: agents sign in with its logins, each one the user allowed. 1Password
/// asks the user itself, in its own window, and stays open for Kelp until 10 minutes without use. Kelp keeps no
/// password of it.
/// Limit: one account for all of Kelp's profiles.
/// Limit: the tool doesn't say which logins are set to be filled nowhere, or on one address only.
@MainActor @Observable
final class OnePassword: LoginSource {
    let name = "1Password"
    let asksItself = true
    private static let accountKey = "browser.onePassword", offerKey = "browser.onePasswordUnwanted"

    struct Account: Hashable { let id: String, name: String }
    /// A login as the list has it: all but the password.
    struct Item: Equatable { let id: String, vault: String, addresses: [String], username: String? }

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored var tool = OnePasswordTool(folder: Paths.root.appendingPathComponent("1password"))
    /// 1Password's own time without use. Tests shorten it.
    @ObservationIgnored var idle: Duration = .seconds(600)
    /// Whether what kelpd runs counts as Kelp for 1Password too.
    @ObservationIgnored var isShared: () -> Bool
    @ObservationIgnored private var closing: Task<Void, any Error>?
    @ObservationIgnored private var running: Task<JSONValue, any Error>?
    /// All logins, while 1Password is open for Kelp: what the list under a field shows without asking the user.
    private var items: [Item]?

    init(_ app: AppModel) {
        self.app = app
        isShared = { [unowned app] in app.isDaemonsParent }
    }
    static func of(_ app: AppModel) -> OnePassword { app.part { OnePassword(app) } }

    // MARK: connecting

    /// The connected account; nil when none is.
    var connected: Account? {
        get {
            _ = changes
            let kept = app.uiState[Self.accountKey]
            return kept?["id"]?.string.map { Account(id: $0, name: kept?["name"]?.string ?? "") }
        }
        set {
            app.uiState[Self.accountKey] = newValue.map {
                JSONValue.object(["id": .string($0.id), "name": .string($0.name)])
            }
            changes += 1
        }
    }
    /// Counts the changes of `connected`, for what shows it: the daemon's state isn't followed.
    private var changes = 0
    var account: String? { connected?.name }
    var isConnected: Bool { connected != nil }
    var isOpen: Bool { items != nil }
    var saved: [BrowserPasswords.Login]? { items.map { FoundLogin.listed($0.map(Self.named)) } }
    var home: URL? { Self.installed }

    @ObservationIgnored var isInstalled = { OnePassword.installed != nil }
    static var installed: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.1password.1password") }
    var offers: Bool { !isConnected && isInstalled() && app.uiState[Self.offerKey]?.bool != true }
    func stopOffering() { app.uiState[Self.offerKey] = true }

    func connect() async -> Bool { await OnePasswordSheet.run(app) }

    /// The accounts in the app, with the tool fetched to ask for them.
    func accounts() async throws -> [Account] {
        try await tool.fetch { [app] file, folder in
            await Shell.exec(app, ["/usr/bin/ditto", "-x", "-k", file.path, folder.path])
        }
        let all = try await run(["account", "list"], within: Self.patience).array ?? []
        return all.compactMap { one in
            // The same email can have an account at home and one at work.
            let name = [one["email"]?.string, all.count > 1 ? one["url"]?.string : nil].compactMap { $0 }
            return one["account_uuid"]?.string.map { Account(id: $0, name: name.joined(separator: " · ")) }
        }
    }

    /// Connects `account` once 1Password let Kelp in, which is asked now and not when an agent waits.
    func connect(_ account: Account) async throws {
        let items = try await list(account, within: Self.patience)
        try Task.checkCancellation()
        connected = account
        opened(items)
    }

    func disconnect() {
        closing?.cancel()
        let wasOpen = isOpen, id = connected?.id
        (items, connected) = (nil, nil)
        guard wasOpen, let id else { return }
        Task {   // or 1Password would let Kelp in for the rest of its time
            do { _ = try await run(["signout", "--account", id], within: Self.moment) } catch {
                Logger.kelp("browser").info("signing out of 1Password: \(error)")
            }
        }
    }

    /// Has 1Password ask the user. `password` is for those whose master password Kelp asks for.
    func unlock(_ password: String) async throws { try await read(within: Self.patience) }

    // MARK: reading

    func logins(at origin: String) async throws -> [FoundLogin] {
        guard let account = connected else { return [] }
        do {
            // Its address alone says whether one is for this site. The name is read with the password.
            let here = try await read().filter { item in
                let any = FoundLogin.Saved(addresses: item.addresses, username: "-", password: "-")
                return !FoundLogin.usable([any], at: origin).isEmpty
            }
            var saved: [FoundLogin.Saved] = []
            for item in here {
                let words = ["item", "get", item.id, "--vault", item.vault, "--reveal", "--account", account.id]
                saved.append(Self.saved(try await run(words, within: Self.moment)))
            }
            return FoundLogin.usable(saved, at: origin)
        } catch OnePasswordTool.Failure.refused {
            throw RPCError.refused("The user didn't let Kelp into their 1Password: go on without it.")
        } catch OnePasswordTool.Failure.unreachable {
            throw RPCError.refused(
                "Kelp can't reach the user's 1Password: ask them to open it and to turn on Settings › Developer › "
                    + "Integrate with 1Password CLI there, or go on without it.")
        }
    }

    /// From what was read last: asking 1Password now could bring up its window over the page.
    /// Limit: once the user locks 1Password itself, the names stay listed until the 10 minutes are over.
    func accounts(at origin: String) async throws -> [BrowserPasswords.Login] {
        FoundLogin.usable((items ?? []).map(Self.named), at: origin).map(\.login)
    }
    private static func named(_ item: Item) -> FoundLogin.Saved {
        .init(addresses: item.addresses, username: item.username, password: "-")
    }

    @discardableResult private func read(within seconds: TimeInterval = moment) async throws -> [Item] {
        guard let account = connected else { return [] }
        do {
            let items = try await list(account, within: seconds)
            if connected == account { opened(items) }
            return items
        } catch {
            items = nil   // the user locked 1Password meanwhile, or quit it
            throw error
        }
    }

    private func opened(_ items: [Item]) {
        self.items = items
        closing?.cancel()
        closing = Task { [weak self, idle] in
            try await Task.sleep(for: idle, clock: .continuous)   // until it is used again, or disconnected
            self?.items = nil
        }
    }

    private func list(_ account: Account, within seconds: TimeInterval) async throws -> [Item] {
        try await run(["item", "list", "--categories", "Login", "--account", account.id], within: seconds)
            .array?.compactMap(Self.item) ?? []
    }

    /// How long 1Password may ask the user: when they opened it themselves, and when it closed under a sign-in. kelpd
    /// waits a minute for an agent's.
    private static let patience: TimeInterval = 120, moment: TimeInterval = 45

    /// Runs the tool, one command after another: two at once would have 1Password ask twice.
    private func run(_ words: [String], within seconds: TimeInterval) async throws -> JSONValue {
        // An agent's command that kelpd runs would be let in with Kelp then.
        guard !isShared() else { throw Shared() }
        let task = Task { [tool, running] in
            _ = await running?.result
            return try await tool.run(words, within: seconds)
        }
        running = task
        return try await task.value
    }
    struct Shared: LocalizedError {
        var errorDescription: String? {
            String(
                localized:
                    "Allow Kelp in System Settings › General › Login Items, then open Kelp again. Until then, 1Password can’t tell Kelp from what your agents run."
            )
        }
    }

    // MARK: what the tool prints

    nonisolated static func item(_ json: JSONValue) -> Item? {
        guard let id = json["id"]?.string, let vault = json["vault"]?["id"]?.string else { return nil }
        // One without a username says "—" there.
        let name = json["additional_information"]?.string.flatMap { ["", "—"].contains($0) ? nil : $0 }
        return Item(id: id, vault: vault, addresses: addresses(json), username: name)
    }
    private nonisolated static func addresses(_ json: JSONValue) -> [String] {
        (json["urls"]?.array ?? []).compactMap { $0["href"]?.string }
    }

    nonisolated static func saved(_ json: JSONValue) -> FoundLogin.Saved {
        let fields = json["fields"]?.array ?? []
        let text = { (use: String) in fields.first { $0["purpose"]?.string == use }?["value"]?.string }
        return .init(
            addresses: addresses(json), username: text("USERNAME"), password: text("PASSWORD"),
            code: fields.lazy.filter { $0["type"]?.string == "OTP" }.compactMap { $0["value"]?.string }
                .compactMap(OneTimeCode.init).first)
    }
}
