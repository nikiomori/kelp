// An agent's card in Settings › Agent Catalog: its install state, launch fields, and saving them.
import Agents
import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

extension AgentsSettings {
    /// The row for an agent found after its installer ended. New Agent offers the agent from now on.
    func started(_ agentManifest: AgentManifest) -> some View {
        HStack {
            Label {
                status(
                    String(localized: "\(agentManifest.name) is installed"), String(localized: "Offered in New Agent."))
            } icon: {
                Image(systemName: "checkmark.circle.fill").font(.symbol()).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Start \(agentManifest.name)") {
                guard let starter = app.workbench.starter else {
                    Banner.show(String(localized: "Open a chat to start \(agentManifest.name) there."))
                    return
                }
                starter.newAgent(agentManifest.id)
                app.workbench.bringToFront()
            }
        }
    }

    func status(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: Metrics.lineGap) {
            Text(title)   // 500 is for what is selected
            Text(detail).font(.ui(TextSize.caption)).foregroundStyle(.secondary).fixedSize(
                horizontal: false, vertical: true)
        }
    }

    /// A command as it runs, to read or copy.
    func commandLine(_ cmd: String) -> some View {
        HStack(alignment: .top) {
            Text(cmd).font(.uiMono(TextSize.caption)).textSelection(.enabled).fixedSize(
                horizontal: false, vertical: true)
            Spacer()
            Button {
                copyText(cmd)
            } label: {
                Image(systemName: "doc.on.doc")
            }.buttonStyle(IconButtonStyle(String(localized: "Copy")))
        }
        .padding(Metrics.gapWide)
        .groupCard()
    }

    @ViewBuilder func versionRow(_ agentManifest: AgentManifest) -> some View {
        let versionInfo = versions[agentManifest.id]
        HStack {
            if let installed = versionInfo?.version {
                Text("Version \(installed)")
                    + Text(newer(versionInfo) ? String(localized: " · \(versionInfo?.latest ?? "") available") : "")
                    .foregroundColor(.secondary)   // an update is news: no colour
            } else if versions.isEmpty {
                Text("Checking…").foregroundStyle(.secondary)
            }
            Spacer()
            // The page reads the versions as it opens: a button only when there's something newer to get.
            switch Self.offer(versionInfo) {
            case .update:
                if let cmd = agentManifest.update {
                    Button(String(localized: "Update")) {
                        run(cmd, String(localized: "Update \(agentManifest.name)"))
                    }.help(cmd)
                }
            case .upToDate: Text("Up to date").foregroundStyle(.secondary)
            case .nothing: EmptyView()
            }
        }
        // The agents of SSH projects run on their hosts, so Update on Hosts runs the same command there, in one
        // terminal per host.
        if let cmd = agentManifest.update, !hosts.isEmpty {
            HStack {
                let names = hosts.map(\.host).joined(separator: ", ")
                Text("SSH hosts: \(names)").foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail).help(names)
                Spacer()
                Button("Update on Hosts") {
                    for host in hosts {
                        run(cmd, String(localized: "Update \(agentManifest.name) on \(host.host)"), in: host.folder)
                    }
                }.help(cmd)
            }
        }
    }

    /// The Launch section: how Kelp starts the agent, with its binary, arguments and environment (and a provider's
    /// variables). The fields are bordered and near as wide as the text settings' fields, with room for a longer name
    /// ("Argumentos") beside them; the environment's is as wide as the card, because an agent's environment lines are
    /// long.
    func launch(_ agentManifest: AgentManifest) -> some View {
        Section {
            input("Command", $command, .command)
            input("Arguments", $args, .args, prompt: "space separated")
            input("Environment", $env, .env, prompt: "KEY=value, one per line", lines: 3...6)
            HStack {
                if !agentManifest.providers.isEmpty {
                    PresetsMenu(providers: agentManifest.providers, pick: addLines).fixedSize()
                }
                Spacer()
                Button("Reset to Default…") { reset(agentManifest) }
            }
        } header: {
            Text("Launch").font(.ui(TextSize.body, weight: .semibold))
        } footer: {
            // As a plain string: read as Markdown, two *_ in a row turned to italics in Japanese and Chinese.
            Text(
                String(
                    localized:
                        "Values of *_KEY, *_TOKEN and *_SECRET are kept in your login keychain, not in the agent’s file. Agents are JSON files in ~/.kelp/agents — add a file to add any CLI agent."
                )
            )
            .font(.ui(TextSize.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A bordered field beside its name, with its text aligned left, because a form otherwise puts a field's text at
    /// the trailing end. A one-line field and its name are centred on each other, as a setting's row is: by baseline,
    /// the name rode above the field's text. A taller field keeps its name at its first line.
    private func input(
        _ title: LocalizedStringKey, _ text: Binding<String>, _ which: LaunchField, prompt: LocalizedStringKey? = nil,
        lines: ClosedRange<Int> = 1...1
    ) -> some View {
        let line: @Sendable (ViewDimensions) -> CGFloat = {
            lines.upperBound > 1 ? $0[.firstTextBaseline] : $0[VerticalAlignment.center]
        }
        let short = Metrics.settingField - Metrics.pageInset   // every name fits beside it, so the fields line up
        return LabeledContent {
            TextField(
                "", text: text, prompt: prompt.map { Text($0) }, axis: lines.upperBound > 1 ? .vertical : .horizontal
            )
            .lineLimit(lines).textFieldStyle(.roundedBorder).multilineTextAlignment(.leading)
            .labelsHidden()   // the border on the row's edge (`settingFieldWidth`)
            .frame(
                minWidth: lines.upperBound > 1 ? Metrics.settingField : short,
                maxWidth: lines.upperBound > 1 ? .infinity : short
            )
            .focused($field, equals: which).onSubmit(persist)
            .alignmentGuide(.firstTextBaseline, computeValue: line)
        } label: {
            Text(title).alignmentGuide(.firstTextBaseline, computeValue: line)
        }
    }

    /// One remote project's folder per host. A command run in that folder runs on the host, in the host's login shell.
    private var hosts: [(host: String, folder: String)] {
        var seen = Set<String>()
        return app.repos.compactMap { repo in
            RemoteHost.of(repo.path).flatMap { seen.insert($0.host).inserted ? ($0.host, repo.path) : nil }
        }
    }

    func install(_ agentManifest: AgentManifest) {
        guard let starter = app.workbench.starter else {
            run(agentManifest.install ?? "", String(localized: "Install \(agentManifest.name)"))
            return
        }   // with no workspace, run() says what to do on a banner
        app.catalog.install(agentManifest, in: starter)
        app.workbench.bringToFront()
    }

    func show(_ tab: String) {
        app.workbench.focus(session: tab)
        app.workbench.bringToFront()
    }

    /// Runs the agent's own command in a terminal in the workspace on screen, so what it does is in plain sight.
    private func run(_ cmd: String, _ title: String, in folder: String? = nil) {
        UpdateNotices.runInTab(cmd, title: title, in: folder, app)
    }

    func loadVersions() async {
        // Uses `quiet`, because a version beside each agent is only decoration (npm may be offline, say). Unknown
        // versions just stay blank.
        let rows = await app.quiet(AgentsVersions(), timeout: 60) ?? []
        var byId: [String: (String?, String?)] = [:]
        for row in rows { byId[row.id] = (row.version, row.latest) }
        for a in agents where byId[a.id] == nil { byId[a.id] = (nil, nil) }
        versions = byId
        // Checks for the tools installers run with. When one is missing, Install says what to get first. When the
        // check fails, nothing is held back.
        if let found = await app.quiet(ProcessWhich(commands: ["npm", "brew"])) {
            lacking = Set(["npm", "brew"].filter { found[$0] == nil })
        }
    }

    private func addLines(_ lines: [String]) {
        var have = env.split(separator: "\n").map(String.init)
        for line in lines
        where !have.contains(where: { $0.hasPrefix(line.split(separator: "=").first.map { $0 + "=" } ?? line) }) {
            have.append(line)
        }
        env = have.joined(separator: "\n")
    }

    var current: AgentManifest? { agents.first { $0.id == selection } }
    private static func envText(_ agentManifest: AgentManifest) -> String {
        agentManifest.env.map { "\($0)=\($1)" }.sorted().joined(separator: "\n")
    }
    func load() {
        guard let agent = current else { return }
        loaded = agent.id
        command = agent.command
        args = agent.args.joined(separator: " ")
        env = Self.envText(agent)
    }
    private func reload() {
        files = AgentManifest.load(dir: Paths.agents)
        load()
    }

    private func reset(_ agentManifest: AgentManifest) {
        Task {
            guard
                await confirm(
                    String(localized: "Reset how \(agentManifest.name) starts?"),
                    detail: String(localized: "Its command, arguments and environment go back to Kelp’s."),
                    action: String(localized: "Reset"))
            else { return }
            guard await app.call(AgentSave(agent: agentManifest.id)) != nil else { return }
            reload()
        }
    }

    /// Saves only when something changed, because just looking at an agent mustn't leave an override behind. The
    /// values are copied now, since the fields may hold another agent by the time the keychain answers.
    func persist() {
        guard let agent = agents.first(where: { $0.id == loaded }) else { return }
        guard command != agent.command || args != agent.args.joined(separator: " ") || env != Self.envText(agent) else {
            return
        }
        let (c, a, e) = (command, args, env)
        Task { await save(agent, command: c, args: a, env: e) }
    }

    /// Saves the launch settings. When the keychain refuses a secret or the file can't be written, a banner says why.
    private func save(_ agent: AgentManifest, command: String, args: String, env: String) async {
        var manifest = agent
        manifest.command = command
        manifest.args = args.split(separator: " ").map(String.init)
        var pairs = Dictionary(
            env.split(separator: "\n").compactMap { line -> (String, String)? in
                let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                return parts.count == 2
                    ? (String(parts[0]).trimmingCharacters(in: .whitespaces), String(parts[1])) : nil
            }, uniquingKeysWith: { $1 })
        // The daemon puts secrets in the keychain, and the file only says where they are.
        for (key, value) in pairs
        where AgentManifest.isSecret(key) && value != AgentManifest.keychainValue && !value.isEmpty {
            guard await app.call(AgentSetSecret(agent: manifest.id, key: key, value: value)) != nil else { return }
            pairs[key] = AgentManifest.keychainValue
        }
        for key in manifest.env.keys where pairs[key] == nil && manifest.env[key] == AgentManifest.keychainValue {
            await app.call(AgentSetSecret(agent: manifest.id, key: key))   // the secret was removed, so forget it
        }
        manifest.env = pairs.filter { !$0.value.isEmpty }   // drops a preset's blank line until it is filled in
        let file: JSONValue
        do { file = try JSONValue.from(manifest) } catch {
            Banner.show(
                String(localized: "Couldn’t save \(manifest.name): \(error.localizedDescription)"), style: .error)
            return
        }
        guard await app.call(AgentSave(agent: manifest.id, manifest: file)) != nil else { return }
        files = AgentManifest.load(dir: Paths.agents)
        if field == nil { load() }   // reloads so a secret shows the keychain's mark, but not while someone types
        app.agents = AgentManifest.load(dir: Paths.agents)
        app.availability.refresh(force: true)
    }
}

/// Provider Presets: a bordered pull-down, as Reset to Default… beside it is, with its edge on the titles' column. A
/// SwiftUI Menu in a grouped form draws its borderless look, its title 12 pt in from the titles, whatever its style.
struct PresetsMenu: NSViewRepresentable {
    let providers: [AgentManifest.Provider]
    let pick: @MainActor ([String]) -> Void

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.bezelStyle = .automatic   // bordered on macOS 26, where .push draws a pull-down borderless
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        button.font = .ui(TextSize.body)
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "Provider Presets"), action: nil, keyEquivalent: "")   // the title
        for provider in providers { menu.add(provider.name) { pick(provider.env) } }
        button.menu = menu
    }
}
