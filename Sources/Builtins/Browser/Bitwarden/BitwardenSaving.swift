// New passwords go to the connected Bitwarden. Kelp saves each itself first and forgets it once Bitwarden has it, so
// none is lost while Bitwarden is closed or can't be reached, or should Kelp quit.
import Core
import CorePasswords
import Foundation
import KelpKit
import os

extension Bitwarden {
    /// Why the rest of a move waits: Bitwarden's server can't be reached, without which the tool takes nothing new, or
    /// it takes no more for now. bitwarden.com takes 60 a minute.
    private enum Later: Error { case unreachable, tooMany }
    /// How the tool words "too many": it has two ways of saving, with words of their own.
    private static let tooMany = ["status code 429", "Rate limit exceeded"]

    /// The Bitwarden that new passwords of `origin` go to; nil when they stay in Kelp. Kelp types its logins on https
    /// pages only, so those of a dev server on this Mac stay too.
    static func keeper(at origin: String, _ app: AppModel) -> Bitwarden? {
        let bitwarden = of(app)
        return bitwarden.isConnected && bitwarden.mayHelp(at: origin) ? bitwarden : nil
    }

    /// The logins it has for `origin`, with those that Kelp doesn't type; none while it is closed.
    func known(at origin: String) async -> [(login: BrowserPasswords.Login, password: String)] {
        guard isOpen else { return [] }
        do { return try await Self.found(items(at: origin), at: origin).map { ($0.login, $0.password) } } catch {
            Logger.kelp("browser").error("looking in Bitwarden: \(error)")
            return []
        }
    }

    /// Takes over a password that is saved in Kelp's `store`: now, or once it is open.
    func take(_ login: BrowserPasswords.Login, from store: UUID?) async {
        await app.part { PasswordBook() }.change(store) { try await $0.wait(login, for: name) }
        moveIn()
    }

    /// Moves in what Kelp keeps for it, one round after another: two at once would save a login twice.
    func moveIn() {
        guard isOpen else { return }
        again?.cancel()
        moving = Task { [weak self, moving] in
            await moving?.value
            do { try await self?.moveAll() } catch let why as Later { self?.tryAgain(why) } catch {
                // Locked meanwhile: the next unlock moves the rest.
                Logger.kelp("browser").info("moving passwords to Bitwarden: \(error)")
            }
        }
    }

    private func tryAgain(_ why: Later) {
        again = Task { [weak self, wait = why == .tooMany ? pace : patience] in
            try await Task.sleep(for: wait, clock: .continuous)   // until it is locked, or tried since
            self?.moveIn()
        }
    }

    private func moveAll() async throws {
        let book = app.part { PasswordBook() }
        var synced = false
        for store in stores {
            for one in try await BrowserPasswords(store: store).waiting(for: name) {
                if !synced {
                    do { _ = try await ask("POST", "/sync") } catch is BitwardenLine.Said { throw Later.unreachable }
                    synced = true
                }
                var moved = false
                do { moved = try await save(one) } catch let error as BitwardenLine.Said {
                    let site = one.login.host, why = AppModel.message(error)
                    if Self.tooMany.contains(where: why.contains) { throw Later.tooMany }
                    Banner.show(
                        String(localized: "Bitwarden didn’t take the password for \(site), so Kelp keeps it: \(why)"),
                        style: .error)
                }
                used()
                if moved, saved?.contains(one.login) == false { saved?.append(one.login) }
                await book.change(store) {
                    if moved {
                        try await $0.moved(one.login, with: one.password)
                    } else {
                        try await $0.wait(one.login, for: nil)
                    }
                }
            }
        }
    }

    /// Saves a password, or replaces that of the login Bitwarden has. Returns whether it is there now. One an agent
    /// made never replaces the user's, nor does one from a file, which may be for another address of the site.
    private func save(_ one: BrowserPasswords.Waiting) async throws -> Bool {
        let login = one.login, password = one.password
        let items = try await items(at: login.origin)
        let old = Self.found(items, at: login.origin).first { $0.login == login }
        if old?.password == password { return true }
        if let old, old.isExact || !one.imported {
            guard !one.byAgent, !one.imported,
                let item = items.first(where: { Self.found([$0], at: login.origin) == [old] }),
                let id = item["id"]?.string, case .object(var fields) = item, case .object(var parts)? = item["login"]
            else { return false }
            parts["password"] = .string(password)
            fields["login"] = .object(parts)
            _ = try await ask("PUT", "/object/item/" + id, .object(fields))
            return true
        }
        let folder = one.byAgent ? try await agentsFolder() : .null
        _ = try await ask(
            "POST", "/object/item",
            .object([
                "type": 1, "name": .string(login.host), "folderId": folder, "organizationId": .null, "notes": .null,
                "favorite": false, "fields": .array([]), "reprompt": 0,
                "login": .object([
                    "username": .string(login.username), "password": .string(password), "totp": .null,
                    "uris": .array([.object(["match": .null, "uri": .string(login.origin)])])
                ])
            ]))
        return true
    }

    /// Which of `rows` it has: with the same password, and with another for the very same address. All of its logins
    /// count, also those Kelp doesn't type.
    func compare(_ rows: [PasswordFile.Row]) async throws -> (
        same: Set<BrowserPasswords.Login>, other: Set<BrowserPasswords.Login>
    ) {
        used()
        return await Self.compare(rows, with: try await ask("GET", "/list/object/items")["data"]?.array ?? [])
    }
    @concurrent nonisolated static func compare(
        _ rows: [PasswordFile.Row], with items: [JSONValue]
    ) async -> (same: Set<BrowserPasswords.Login>, other: Set<BrowserPasswords.Login>) {
        var sites: [String: [FoundLogin.Saved]] = [:]
        for one in saved(items) {
            for site in Set(one.urls.compactMap(PageOrigin.of)) { sites[site, default: []].append(one) }
        }
        var same: Set<BrowserPasswords.Login> = [], other = same
        for row in rows {
            let there = PageOrigin.of(URL(string: row.login.origin)).flatMap { sites[$0] } ?? []
            guard let old = FoundLogin.usable(there, at: row.login.origin).first(where: { $0.login == row.login })
            else { continue }
            if old.password == row.password { same.insert(row.login) } else if old.isExact { other.insert(row.login) }
        }
        return (same, other)
    }

    /// The id of the folder for the accounts agents make, new if there is none.
    private func agentsFolder() async throws -> JSONValue {
        let name = String(localized: "Made by agents", comment: "The folder in Bitwarden for accounts agents make")
        let folders = try await ask("GET", "/list/object/folders")["data"]?.array ?? []
        if let id = folders.first(where: { $0["name"]?.string == name })?["id"] { return id }
        return try await ask("POST", "/object/folder", .object(["name": .string(name)]))["id"] ?? .null
    }

    /// What waits for it stays in Kelp for good: the user signed out, and the next account may be another one.
    func keepHere() async {
        for store in stores {
            await app.part { PasswordBook() }.change(store) { passwords in
                for one in try await passwords.waiting(for: name) { try await passwords.wait(one.login, for: nil) }
            }
        }
    }

    /// The browser stores that hold passwords: the one profiles share, and each profile's and each space's own.
    private var stores: [UUID?] {
        let profiles = Profile.list(stored: app.settings[SettingKeys.kelpProfiles]).filter(\.ownBrowser)
        return [nil] + profiles.map(\.browserStore) + BrowserPlace.ownStores(app)
    }
}
