import CryptoKit
import Foundation
import os

/// A Kelp profile (Settings › Profiles): a named set of identities, as a browser has profiles, so Work and Personal
/// run their agents under accounts of their own. Every project belongs to one (`repo.profiles`). A project with none
/// belongs to the default profile, which is there from the start without being saved. The list is kept in settings.json
/// (`SettingKeys.kelpProfiles`), and the values of its variables in the login keychain.
package struct Profile: Codable, Sendable, Equatable, Identifiable {
    package var id: String
    package var name: String
    /// A `ProjectColor`'s name. nil, or one a later build dropped, picks a colour from the name.
    package var color: String?
    /// An SF Symbol shown in place of the initials.
    package var symbol: String?
    /// The account profile (`SettingKeys.accounts`, by name) each agent runs under, by agent id. An agent not listed
    /// runs on its own login.
    package var accounts: [String: String]?
    /// Who the commits of its sessions, and of Kelp's own git runs in its projects, are by. Empty: git's own config.
    package var gitName: String?, gitEmail: String?
    /// The names of the variables its agents and terminals get. Their values are in the keychain (`secretAccount`).
    package var env: [String]?
    /// Whether its projects' browser tabs keep logins and cookies of their own (`ownBrowser`). nil until the switch is
    /// first turned, and false once it's turned off, when its own store stays for later.
    package var browserSeparate: Bool?

    package init(id: String = UUID().uuidString, name: String, color: String? = nil) {
        self.id = id
        self.name = name
        self.color = color
    }

    package static let defaultId = "default"
    package var isDefault: Bool { id == Self.defaultId }
    /// The default profile as it is before anything about it was changed.
    package static let personal = Profile(id: defaultId, name: "Personal")

    /// `saved` with the default profile first, there even when it was never saved.
    package static func list(_ saved: [Profile]) -> [Profile] {
        [saved.first(where: \.isDefault) ?? personal] + saved.filter { !$0.isDefault }
    }

    /// The profiles that settings.json lists, read as `list` does. An entry that can't be read is logged and left out.
    package static func list(stored: [JSONValue]) -> [Profile] {
        list(stored.compactMap { entry in profileLog.attempt("reading a profile") { try entry.decode(Profile.self) } })
    }

    /// gh's own folder for profile `id` (GH_CONFIG_DIR), where `gh auth login` keeps its login. The default profile
    /// has none: gh's own.
    package static func ghConfigDir(_ id: String, home: URL) -> String? {
        id == defaultId ? nil : home.appendingPathComponent("profiles/\(id)/gh").path
    }

    /// Whether its projects' browser tabs use its own WebKit store (`browserStore`). The default profile's always use
    /// the store every profile shares.
    package var ownBrowser: Bool { !isDefault && browserSeparate == true }
    /// The id of its own WebKit store (`WKWebsiteDataStore(forIdentifier:)`), made from the profile's id, so it's the
    /// same at every launch.
    package var browserStore: UUID {
        UUID(uuid: Insecure.MD5.hash(data: Data(id.utf8)).withUnsafeBytes { $0.load(as: uuid_t.self) })
    }

    /// The keychain account that holds the value of variable `name` of profile `id`.
    package static func secretAccount(_ id: String, _ name: String) -> String { "profile.\(id).\(name)" }

    /// What git reads for the commit identity, from `gitName` and `gitEmail`: none of the two left empty.
    package var gitIdentity: [String: String] {
        var env: [String: String] = [:]
        if let name = gitName?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            env["GIT_AUTHOR_NAME"] = name
            env["GIT_COMMITTER_NAME"] = name
        }
        if let email = gitEmail?.trimmingCharacters(in: .whitespaces), !email.isEmpty {
            env["GIT_AUTHOR_EMAIL"] = email
            env["GIT_COMMITTER_EMAIL"] = email
        }
        return env
    }
}

private let profileLog = Logger.kelp("profiles")

/// What Kelp's own git and gh runs get in a folder on top of their own environment: the commit identity and
/// GH_CONFIG_DIR of the Kelp profile whose project holds the folder. Each daemon answers for the folders it keeps
/// (`answer`), and GitKit and Integrations ask here, because their functions are handed no daemon.
package enum ProjectEnv {
    private static let answers = OSAllocatedUnfairLock<[ObjectIdentifier: @Sendable (String) -> [String: String]]>(
        initialState: [:])

    /// Lets `owner` answer for the folders it keeps until it's gone (`forget`).
    package static func answer(for owner: AnyObject, _ answer: @escaping @Sendable (String) -> [String: String]) {
        let key = ObjectIdentifier(owner)
        answers.withLock { $0[key] = answer }
    }
    package static func forget(_ owner: AnyObject) {
        let key = ObjectIdentifier(owner)
        _ = answers.withLock { $0.removeValue(forKey: key) }
    }

    /// The variables for `folder`: the first answer that has any. Asked outside the lock: an answer reads a store.
    package static func of(_ folder: String) -> [String: String] {
        answers.withLock { Array($0.values) }.lazy.map { $0(folder) }.first { !$0.isEmpty } ?? [:]
    }
}
