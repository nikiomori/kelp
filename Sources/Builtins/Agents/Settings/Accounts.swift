import Agents
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// An account profile for an agent whose manifest supports profiles (Claude Code, Codex). Each profile has its own
/// config folder, set through the variable that `AgentHome` names, so logins sit side by side and switching accounts
/// just means a different environment.
struct AccountProfile: Codable, Hashable, Identifiable {
    var name: String
    var agent: String
    var dir: String
    var id: String { agent + "/" + name }
    static func defaultDir(agent: String, name: String) -> String {
        Paths.root.appendingPathComponent("accounts/\(agent)/\(name)").path
    }
}

@MainActor
enum Accounts {
    /// Reads the saved profiles. Returns nil and shows a banner when the settings can't be read, because saving after
    /// an empty list was read in place of the real one would overwrite the existing profiles. It reads from the daemon,
    /// not the app's copy of the settings, because that copy may come from a read that failed.
    static func load(_ app: AppModel) async -> [AccountProfile]? {
        guard let settings = await app.call(SettingsGet()) else { return nil }
        guard let saved = settings[SettingKeys.accounts.key] else { return [] }
        do { return try saved.decode([AccountProfile].self) } catch {
            let why = error.localizedDescription
            Banner.show(String(localized: "Kelp can’t read the accounts in settings.json: \(why)"), style: .error)
            return nil
        }
    }
    /// Saves the list the way every setting is saved (`SettingsStore.set`). The change shows at once, and a banner says
    /// so if settings.json refused it.
    static func save(_ app: AppModel, _ list: [AccountProfile]) {
        do { app.settings.set(SettingKeys.accounts, try list.map { try JSONValue.from($0) }) } catch {
            Banner.show(AppModel.message(error), style: .error)
        }
    }
    /// Whether the agent has logged in to the account in `dir`: Codex keeps its login in auth.json, and Claude Code
    /// names the account in .claude.json (the secret itself is in the keychain). Other agents don't say.
    nonisolated static func loggedIn(agent: String, dir: String) -> Bool {
        let folder = URL(fileURLWithPath: dir)
        switch agent {
        case Session.codexAgent:
            return FileManager.default.fileExists(atPath: folder.appendingPathComponent("auth.json").path)
        case Session.claudeAgent:
            let config = FileManager.default.contents(atPath: folder.appendingPathComponent(".claude.json").path)
            return config.map { String(decoding: $0, as: UTF8.self).contains("\"oauthAccount\"") } ?? false
        default: return false
        }
    }
}

/// The accounts, as rows like the other lists of Settings: the account's name, its agent and whether it is logged in,
/// and a ⋯ menu with what can be done to it. A new one is added under them.
struct AccountsSettings: View {
    private static let nameField: CGFloat = 110   // a new account's name
    let app: AppModel
    init(app: AppModel) { self.app = app }
    @State private var profiles: [AccountProfile] = []
    /// True once the profiles were read. Until then, or when the read failed, nothing is saved, so no list overwrites
    /// the one in settings.json.
    @State private var loaded = false
    @State private var newName = ""
    @State private var newAgent = Session.claudeAgent
    /// The accounts logged in, and those whose folder is there yet, read off the main thread as the list changes.
    @State private var loggedIn: Set<String> = []
    @State private var made: Set<String> = []

    var body: some View {
        TitledSection("Accounts") {
            if profiles.isEmpty {
                EmptyState(String(localized: "No Accounts Yet"), symbol: "person.2", lifted: false) {
                    Text("Agents use their own login.")
                }
            }
            ForEach(profiles) { row($0) }
            HStack {
                Picker("Agent", selection: $newAgent) {
                    ForEach(app.catalog.all.filter(\.profiles), id: \.id) { Text($0.name).tag($0.id) }
                }.labelsHidden().fixedSize()
                TextField("Account name", text: $newName, prompt: Text("Account name")).labelsHidden().textFieldStyle(
                    .roundedBorder
                ).frame(minWidth: Self.nameField)
                Button("Add") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return }
                    profiles.append(
                        AccountProfile(
                            name: name, agent: newAgent, dir: AccountProfile.defaultDir(agent: newAgent, name: name)))
                    newName = ""
                    Accounts.save(app, profiles)
                }
                .disabled(!loaded || newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text(
                "Log in once per account; afterwards pick the account when starting an agent. Usage and limits per account show in Window › Usage."
            )
            .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
        }
        .task {
            guard let read = await Accounts.load(app) else { return }
            profiles = read
            loaded = true
        }
        .task(id: profiles) {
            let list = profiles
            (loggedIn, made) = await Task.detached {
                (
                    Set(list.filter { Accounts.loggedIn(agent: $0.agent, dir: $0.dir) }.map(\.id)),
                    Set(list.filter { FileManager.default.fileExists(atPath: $0.dir) }.map(\.id))
                )
            }.value
        }
    }

    private func row(_ profile: AccountProfile) -> some View {
        let state =
            loggedIn.contains(profile.id)
            ? String(localized: "Logged in") : String(localized: "Not logged in")
        return HStack(spacing: Metrics.gap) {
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text(verbatim: profile.name)
                Text(verbatim: "\(app.catalog.name(profile.agent)) · \(state)")
                    .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            }
            Spacer(minLength: Metrics.gap)
            MoreMenu { menu in
                menu.autoenablesItems = false
                menu.add(String(localized: "Log In…")) { login(profile) }
                menu.add(String(localized: "Reveal Folder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: profile.dir)])
                }.isEnabled = made.contains(profile.id)   // made at the first login
                menu.addItem(.separator())
                menu.add(String(localized: "Remove…")) { remove(profile) }.isEnabled = loaded
            }
        }
    }

    /// Opens the agent in the profile, so the user can run the agent's login flow once.
    private func login(_ profile: AccountProfile) {
        guard let wid = app.workbench.workspaceId else {
            Banner.show(String(localized: "Open a chat to log in to \(profile.name) there."))
            return
        }
        Task {
            guard
                let session = await app.call(
                    app.workbench.sized(
                        SessionCreate(
                            worktreeId: wid, agent: profile.agent, title: String(localized: "Log in: \(profile.name)"),
                            profile: profile.name)))
            else { return }
            app.upsert(session)
            app.workbench.open(TabURI.session(session.id))
            app.workbench.bringToFront()
        }
    }

    /// Makes Kelp forget the account. Its folder, with the login in it, stays where it is.
    private func remove(_ profile: AccountProfile) {
        Task {
            guard
                await confirm(
                    String(localized: "Remove the account “\(profile.name)”?"),
                    detail: String(localized: "Its login stays in \(profile.dir)."), action: String(localized: "Remove")
                )
            else { return }
            profiles.removeAll { $0.id == profile.id }
            Accounts.save(app, profiles)
        }
    }
}
