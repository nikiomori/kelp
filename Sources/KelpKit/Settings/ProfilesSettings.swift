import Agents
import AppKit
import Core
import DesignKit
import SwiftUI
import WebKit
import os

/// Settings › Profiles: the Kelp profiles (`Profile`), each the accounts its projects' agents run under, a commit
/// identity, a GitHub login and variables. With one profile it shows the default one and New Profile; nothing else in
/// Kelp shows profiles until there is a second.
struct ProfilesSettings: View {
    @Environment(AppModel.self) private var app
    @State private var profiles = [Profile.personal]
    /// The account profiles of each agent (Settings › Agents › Accounts), by agent id.
    @State private var accounts: [String: [String]] = [:]
    /// True once the profiles were read. Until then, or when the read failed, nothing is saved, so no list overwrites
    /// the one in settings.json.
    @State private var loaded = false
    @State private var selection = Profile.defaultId
    @State private var github: GitHubStatus.Result?

    var body: some View {
        Section {
            TileGrid {
                ForEach(profiles) { profile in
                    PictureTile(name: profile.title, on: profile.id == selection, pick: { selection = profile.id }) {
                        Self.art { Image(nsImage: profile.avatar) }
                    }
                }
                PictureTile(name: String(localized: "New Profile"), on: false, pick: add) {
                    Self.art { SymbolIcon("plus", size: Metrics.iconLarge).foregroundStyle(.secondary) }
                }
                .disabled(!loaded)
            }
        }
        .task { await load() }
        .task(id: selection) { github = await app.quiet(ProfileGitHub(profile: selection)) }
        .onChange(of: profiles) { _, now in save(now) }
        if let index = profiles.firstIndex(where: { $0.id == selection }) {
            form($profiles[index])
        }
    }

    /// A tile's picture: the avatar in the middle of the tile.
    private static func art(@ViewBuilder _ content: () -> some View) -> some View {
        content().frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary)
    }

    @ViewBuilder private func form(_ profile: Binding<Profile>) -> some View {
        // The fields are bordered, as Settings' text rows are (`CommitField`): borderless, a name read as fixed text.
        TitledSection("Profile") {
            // Each field saves when editing ends, and is the selected profile's own, so a click on another tile
            // saves what was typed to the one it was typed for. Its id names the field too: a form keeps one row an
            // id, so two fields with the profile's id alone showed the second twice.
            SettingField("Name", text: profile.name).id(profile.wrappedValue.id + ".name")
            Picker("Color", selection: profile.color) {
                Text("Automatic").tag(String?.none)
                ForEach(ProjectColor.allCases, id: \.self) { Text($0.title).tag(String?.some($0.rawValue)) }
            }
            Picker("Icon", selection: profile.symbol) {
                Text("Initials").tag(String?.none)
                ForEach(Profile.symbols, id: \.self) { Image(systemName: $0).tag(String?.some($0)) }
            }
        }
        TitledSection("Agents") {
            ForEach(app.catalog.all.filter(\.profiles), id: \.id) { agent in
                Picker(agent.name, selection: Self.account(profile, agent.id)) {
                    Text("Its Own Login").tag(String?.none)
                    ForEach(accounts[agent.id] ?? [], id: \.self) { Text($0).tag(String?.some($0)) }
                }
            }
            Text("The profile’s projects run each agent on this account. Accounts are added in Settings › Agents.")
                .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
        }
        TitledSection("Git and GitHub") {
            SettingField("Commit name", text: Self.text(profile, \.gitName), prompt: Text("Git’s own"))
                .id(profile.wrappedValue.id + ".gitName")
            SettingField("Commit email", text: Self.text(profile, \.gitEmail), prompt: Text("Git’s own"))
                .id(profile.wrappedValue.id + ".gitEmail")
            LabeledContent("GitHub") {
                let row = Self.gitHubRow(github)
                HStack(spacing: Metrics.gapWide) {
                    Text(row.said).foregroundStyle(.secondary)
                    if let button = row.button { Button(button) { login(profile.wrappedValue) } }
                }
            }
        }
        if !profile.wrappedValue.isDefault {
            TitledSection("Browser") {
                Toggle(
                    "Own logins and cookies",
                    isOn: Binding(
                        get: { profile.wrappedValue.browserSeparate == true },
                        set: { profile.wrappedValue.browserSeparate = $0 }))
                Text(
                    "On, its projects’ browser tabs keep sign-ins of their own. Off, they share them with the other profiles, and its own are kept."
                )
                .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            }
        }
        TitledSection("Environment Variables") {
            LabeledContent {
                Button("Edit…") { Task { await editVariables(profile.wrappedValue) } }.disabled(!loaded)
            } label: {
                if let names = profile.wrappedValue.env, !names.isEmpty {
                    Text(verbatim: names.joined(separator: ", "))
                } else {
                    Text("None").foregroundStyle(.secondary)
                }
            }
            Text("The profile’s agents and terminals get them. Their values are kept in your login keychain.")
                .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
        }
        if !profile.wrappedValue.isDefault {
            Section {
                Button("Delete Profile…", role: .destructive) { Task { await delete(profile.wrappedValue) } }
            }
        }
    }

    /// Deletes the profile's own browser store. Its data goes first, so a tab still open on it is signed out too.
    /// Limit: WebKit keeps a store a tab still has open, so its emptied folder stays (and the failure is logged).
    static func removeBrowser(_ profile: Profile) async throws {
        try await BrowserPasswords(store: profile.browserStore).removeAll()
        await WKWebsiteDataStore(forIdentifier: profile.browserStore).removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        do { try await WKWebsiteDataStore.remove(forIdentifier: profile.browserStore) } catch {
            Logger.kelp("profiles").error("removing the browser store of a profile: \(error)")
        }
    }

    /// What the GitHub row says for `profile.github` (the install command in code face), and its button, which runs
    /// `gh auth login`: none without gh. Before the status is known, the row offers Log In… alone.
    static func gitHubRow(_ status: GitHubStatus.Result?) -> (said: AttributedString, button: String?) {
        let logIn = String(localized: "Log In…")
        guard let status else { return ("", logIn) }
        guard status.installed else {
            return (AttributedString(localized: "Needs the GitHub CLI: `brew install gh`"), nil)
        }
        guard let user = status.user else { return (AttributedString(localized: "Not signed in"), logIn) }
        return (AttributedString(localized: "Signed in as \(user)"), String(localized: "Switch Account…"))
    }

    /// An optional text field of the profile as a field's text: empty is none.
    private static func text(_ profile: Binding<Profile>, _ key: WritableKeyPath<Profile, String?>) -> Binding<String> {
        Binding(
            get: { profile.wrappedValue[keyPath: key] ?? "" },
            set: { profile.wrappedValue[keyPath: key] = $0.isEmpty ? nil : $0 })
    }

    private static func account(_ profile: Binding<Profile>, _ agent: String) -> Binding<String?> {
        Binding(
            get: { profile.wrappedValue.accounts?[agent] },
            set: {
                var all = profile.wrappedValue.accounts ?? [:]
                all[agent] = $0
                profile.wrappedValue.accounts = all.isEmpty ? nil : all
            })
    }

    /// Reads the profiles and the agents' accounts from the daemon, not the app's copy of the settings, because that
    /// copy may come from a read that failed. A list it can't read is left alone, and a banner says why.
    private func load() async {
        guard let settings = await app.call(SettingsGet()) else { return }
        do {
            profiles = Profile.list(try SettingKeys.kelpProfiles.read(in: settings).map { try $0.decode(Profile.self) })
        } catch {
            let why = error.localizedDescription
            Banner.show(String(localized: "Kelp can’t read the profiles in settings.json: \(why)"), style: .error)
            return
        }
        for entry in SettingKeys.accounts.read(in: settings) {
            if let agent = entry["agent"]?.string, let name = entry["name"]?.string {
                accounts[agent, default: []].append(name)
            }
        }
        loaded = true
    }

    /// Saves the list the way every setting is saved (`SettingsStore.set`), the default profile once it was changed.
    private func save(_ list: [Profile]) {
        guard loaded else { return }
        do {
            app.settings.set(
                SettingKeys.kelpProfiles, try list.filter { $0 != .personal }.map { try JSONValue.from($0) })
        } catch {
            Banner.show(AppModel.message(error), style: .error)
        }
    }

    private func add() {
        let used = Set(profiles.compactMap(\.color))
        let color = ProjectColor.allCases.first { !used.contains($0.rawValue) } ?? .blue
        let profile = Profile(name: String(localized: "New Profile"), color: color.rawValue)
        profiles.append(profile)
        selection = profile.id
    }

    /// Runs `gh auth login` in a terminal in the workspace on screen, with the profile's own gh folder (gh's own for
    /// the default profile, whose empty GH_CONFIG_DIR gh reads as none).
    private func login(_ profile: Profile) {
        guard let starter = app.workbench.starter else {
            Banner.show(String(localized: "Open a chat to log in to GitHub for \(profile.title) there."))
            return
        }
        starter.run(
            command: "gh auth login", title: String(localized: "GitHub: \(profile.title)"),
            env: ["GH_CONFIG_DIR": Profile.ghConfigDir(profile.id, home: Paths.root) ?? ""])
        app.workbench.bringToFront()
    }

    /// Asks for the profile's variables, one NAME=value a line, a value kept in the keychain as its mark. The values go
    /// to the keychain (`profile.setSecret`), the names to the profile.
    private func editVariables(_ profile: Profile) async {
        let kept = AgentManifest.keychainValue
        let shown = (profile.env ?? []).map { "\($0)=\(kept)" }.joined(separator: "\n")
        let field = NSScrollView.readOnly(shown, lines: 8)
        let text = field.documentView as? NSTextView
        text?.isEditable = true
        let alert = NSAlert(
            question: String(localized: "Variables of \(profile.title)"),
            detail: String(localized: "One NAME=value a line. A value is kept in your login keychain."),
            action: String(localized: "Save"))
        alert.accessoryView = field
        alert.window.initialFirstResponder = text
        guard await runSheet(alert) == .alertFirstButtonReturn else { return }
        let typed = Self.variables(text?.string ?? "")
        for (name, value) in typed where value != kept {
            guard await app.call(ProfileSetSecret(profile: profile.id, name: name, value: value)) != nil else { return }
        }
        for name in profile.env ?? [] where !typed.contains(where: { $0.name == name }) {
            await app.call(ProfileSetSecret(profile: profile.id, name: name))
        }
        guard let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[index].env = typed.isEmpty ? nil : typed.map(\.name)
    }

    /// The variables in `text`, one NAME=value a line, in order: a later line of a name wins, and a line that names no
    /// variable is left out.
    static func variables(_ text: String) -> [(name: String, value: String)] {
        var out: [(name: String, value: String)] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(parts[0]).trimmingCharacters(in: .whitespaces)
            guard parts.count == 2, RemoteHost.isName(name) else { continue }
            out.removeAll { $0.name == name }
            out.append((name, String(parts[1])))
        }
        return out
    }

    /// Deletes the profile once asked: its projects belong to the default profile again, its values leave the
    /// keychain, and its browser store goes, if it ever had one.
    private func delete(_ profile: Profile) async {
        let home = profiles.first(where: \.isDefault)?.title ?? Profile.personal.name
        let browser = profile.browserSeparate != nil
        guard
            await confirm(
                String(localized: "Delete the profile “\(profile.title)”?"),
                detail: browser
                    ? String(
                        localized:
                            "Its projects move to \(home), its variables’ values leave the keychain, and its browser logins and cookies are deleted."
                    )
                    : String(localized: "Its projects move to \(home), and its variables’ values leave the keychain."),
                action: String(localized: "Delete"), destructive: true)
        else { return }
        if browser {
            do { try await Self.removeBrowser(profile) } catch {
                Banner.show(AppModel.message(error), style: .error)
                return
            }
        }
        for name in profile.env ?? [] { await app.call(ProfileSetSecret(profile: profile.id, name: name)) }
        selection = Profile.defaultId
        profiles.removeAll { $0.id == profile.id }
    }
}
