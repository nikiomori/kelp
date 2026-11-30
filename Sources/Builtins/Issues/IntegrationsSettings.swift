import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// One row per service, so what's connected reads at a glance. Fields that are filled in once open in a sheet.
struct IntegrationsSettings: View {
    let app: AppModel
    init(app: AppModel) { self.app = app }
    @State private var gh = CLIState()
    @State private var glab = CLIState()
    @State private var linear = Connection()
    @State private var jira = Connection()
    @State private var bitbucket = Connection()
    @State private var connecting: Account?

    /// What a service with credentials of its own says about itself: "Checking…" until its status is read.
    struct Connection: Equatable {
        var status = String(localized: "Checking…"), on = false
    }

    var body: some View {
        Group {
            TitledSection("Code hosting") {
                cliRow(
                    "GitHub", gh,
                    "Through the GitHub CLI and its login. Project boards need `gh auth refresh -s read:project`.")
                cliRow("GitLab", glab, "Through the GitLab CLI (glab) and its login, self-managed hosts too.")
                linkRow(.bitbucket, bitbucket, "For repos whose origin is on bitbucket.org.")
            }
            TitledSection("Issues") {
                linkRow(.jira, jira, "Issues from your Jira site.")
                linkRow(.linear, linear, "Issues from your Linear workspace.")
            }
        }
        .sheet(item: $connecting) { a in ConnectSheet(account: a) { try await connect(a, $0) } }
        // Read as decoration, each on its own: a slow or failed read says so on its row, never in a banner.
        .task {
            let status = await app.quiet(LinearStatus())
            linear = Self.connection(status?.connected, String(localized: "Connected as \(status?.name ?? "")"))
        }
        .task {
            let status = await app.quiet(JiraStatus())
            jira = Self.connection(
                status?.connected,
                String(localized: "Connected to \(status?.site ?? "") as \(status?.name ?? "")"))
        }
        .task {
            bitbucket = Self.connection(
                await app.quiet(BitbucketStatus())?.connected, String(localized: "Credentials saved"))
        }
        .task { await check() }
    }

    private static var off: String { String(localized: "Not connected") }

    /// A service's row for whether it's `connected`, saying `said` when it is. A status that couldn't be read (no
    /// daemon, or the read failed) says so, not "Not connected", which it may not be.
    static func connection(_ connected: Bool?, _ said: String) -> Connection {
        switch connected {
        case nil: Connection(status: String(localized: "Couldn’t check"))
        case false?: Connection(status: off)
        case true?: Connection(status: said, on: true)
        }
    }

    /// What gh or glab can do now, and the button that sets it up in a terminal tab.
    struct CLIState { var status = String(localized: "Checking…"), on = false, setup: Forge.Setup? }

    private func row(
        _ name: String, on: Bool, status: String, about: LocalizedStringKey, @ViewBuilder actions: () -> some View
    ) -> some View {
        LabeledContent {
            HStack {
                StateDot(on: on)   // the status beside it says the same in words
                Text(status).foregroundStyle(.secondary)
                actions()
            }
        } label: {
            Text(name)
            Text(about).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
        }
    }

    private func cliRow(_ name: String, _ cli: CLIState, _ about: LocalizedStringKey) -> some View {
        row(name, on: cli.on, status: cli.status, about: about) {
            if let setup = cli.setup {
                Button(setup.title) { Forge.run(setup, in: app) }.help(setup.command)
                Button("Check Again") { Task { await check() } }
            }
        }
    }

    private func linkRow(_ account: Account, _ connection: Connection, _ about: LocalizedStringKey) -> some View {
        row(account.title, on: connection.on, status: connection.status, about: about) {
            if connection.on {
                Button("Disconnect…") {
                    Task {
                        let sure = await confirm(
                            String(localized: "Disconnect \(account.title)?"),
                            detail: String(
                                localized: "Kelp forgets what it kept to sign in. Connecting again asks for it."),
                            action: String(localized: "Disconnect"), destructive: true)
                        if sure { await disconnect(account) }
                    }
                }
            } else {
                Button("Connect…") { connecting = account }
            }
        }
    }

    private func disconnect(_ account: Account) async {
        switch account {
        case .jira:
            if await app.call(JiraSetCredentials(site: "", email: "", token: "")) != nil {
                jira = Connection(status: Self.off)
            }
        case .bitbucket:
            if await app.call(BitbucketSetCredentials(user: "", token: "")) != nil {
                bitbucket = Connection(status: Self.off)
            }
        case .linear: if await app.call(LinearSetKey(key: "")) != nil { linear = Connection(status: Self.off) }
        }
    }

    /// Connects with the sheet's values, in its fields' order. What went wrong is thrown, for the sheet to say on its
    /// own line: a banner would come up behind it.
    private func connect(_ account: Account, _ values: [String]) async throws {
        switch account {
        case .jira:
            let me = try await app.get(JiraSetCredentials(site: values[0], email: values[1], token: values[2]))
            jira = Connection(status: String(localized: "Connected as \(me?.name ?? "")"), on: true)
        case .bitbucket:
            _ = try await app.get(BitbucketSetCredentials(user: values[0], token: values[1]))
            bitbucket = Connection(status: String(localized: "Credentials saved"), on: true)
        case .linear:
            let me = try await app.get(LinearSetKey(key: values[0]))
            linear = Connection(status: String(localized: "Connected as \(me?.name ?? "")"), on: true)
        }
    }

    private func check() async {
        func state(_ status: GitHubStatus.Result?, _ cli: String) -> CLIState {
            guard let status else { return CLIState(status: String(localized: "Couldn’t check")) }
            if !status.installed {
                return CLIState(status: String(localized: "Not installed"), setup: Forge.install(cli))
            }
            if let user = status.user { return CLIState(status: String(localized: "Signed in as \(user)"), on: true) }
            return CLIState(status: String(localized: "Not signed in"), setup: Forge.signIn(cli))
        }
        async let github = app.quiet(GitHubStatus()), gitlab = app.quiet(GitLabStatus())
        (gh, glab) = await (state(github, "gh"), state(gitlab, "glab"))
    }
}

/// A service Kelp logs in to with a token of its own.
private enum Account: String, Identifiable {
    case jira, bitbucket, linear
    var id: String { rawValue }
    var title: String { rawValue == "jira" ? "Jira" : rawValue == "linear" ? "Linear" : "Bitbucket" }

    struct Field { let title: LocalizedStringKey, prompt: LocalizedStringKey, secret: Bool }
    var fields: [Field] {
        switch self {
        case .jira:
            [
                Field(title: "Site", prompt: "acme.atlassian.net", secret: false),
                Field(title: "Email", prompt: "you@acme.com", secret: false),
                Field(title: "API token", prompt: "Paste the token", secret: true)
            ]
        case .bitbucket:
            [
                Field(title: "Username or email", prompt: "you@acme.com", secret: false),
                Field(title: "API token / app password", prompt: "Paste the token", secret: true)
            ]
        case .linear: [Field(title: "Personal API key", prompt: "Paste the key", secret: true)]
        }
    }
    var help: LocalizedStringKey {
        switch self {
        case .jira: "API token from id.atlassian.com › Security. Stored in your login keychain."
        case .bitbucket: "Used for pull requests in repos whose origin is on bitbucket.org."
        case .linear: "Create a key in Linear › Settings › Security & access. It’s stored in your login keychain."
        }
    }
}

private struct ConnectSheet: View {
    let account: Account
    let connect: ([String]) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String] = []
    @State private var busy = false
    /// What went wrong the last time Connect was pressed.
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {   // a sheet's blocks stand apart as SheetForm's
            Text("Connect \(account.title)").font(.ui(TextSize.body, weight: .semibold))
            Form {
                ForEach(values.indices, id: \.self) { index in
                    let field = account.fields[index]
                    Group {
                        if field.secret {
                            SecureField(field.title, text: $values[index], prompt: Text(field.prompt))
                        } else {
                            TextField(field.title, text: $values[index], prompt: Text(field.prompt))
                        }
                    }
                    .formField(Text(field.title))
                }
            }
            .formStyle(.columns)
            Text(account.help).font(.ui(TextSize.caption)).foregroundStyle(.secondary).fixedSize(
                horizontal: false, vertical: true)
            if let failure {
                // In the sheet, where the eyes are: a banner would come up in the window behind it.
                Text(failure).font(.ui(TextSize.caption)).foregroundStyle(Color.textRed)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Metrics.gapWide) {
                Spacer()
                // The service is asked, which takes a moment or several: the spinner shows it is.
                if busy { ProgressView().controlSize(.small).accessibilityLabel(Text("Connecting…")) }
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Connect") {
                    busy = true
                    failure = nil
                    Task {
                        do {
                            try await connect(values)
                            dismiss()
                        } catch {
                            failure = AppModel.message(error)
                        }
                        busy = false
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(busy || values.contains(where: \.isEmpty))
            }
        }
        .padding(Metrics.sheetInset)
        .frame(width: Metrics.sheetWidth)
        .onAppear { values = account.fields.map { _ in "" } }
    }
}
