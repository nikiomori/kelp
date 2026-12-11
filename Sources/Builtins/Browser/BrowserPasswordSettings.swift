import Core
import DesignKit
import SwiftUI

/// One WebKit store. Only the editor holds a password, and replacement starts with an empty field.
struct BrowserPasswordSettings: View {
    private typealias Login = BrowserPasswords.Login
    let store: UUID?
    let profileName: String?
    let isCurrent: () -> Bool
    @State private var logins: [Login]?
    @State private var revision = 0
    @State private var failure: String?
    @State private var editor: Editor?
    @State private var removing: Login?

    init(store: UUID?, profileName: String?, isCurrent: @escaping () -> Bool) {
        self.store = store
        self.profileName = profileName
        self.isCurrent = isCurrent
    }

    private enum Editor: Hashable, Identifiable {
        case add, replace(Login)
        var id: Self { self }
        var login: Login? {
            if case .replace(let login) = self { return login }
            return nil
        }
    }

    var body: some View {
        TitledSection("Saved Passwords") {
            LabeledContent {
                Button("Add Password…") { editor = .add }.disabled(logins == nil)
            } label: {
                if let profileName { Text("Browser for \(profileName)") } else { Text("Shared browser") }
                Text("Stored in your Mac’s Keychain. Use ⋯ › Fill Saved Password in your own tab.")
                    .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            }
            if let logins {
                if logins.isEmpty { Text("No saved passwords").foregroundStyle(.secondary) }
                ForEach(logins, id: \.self) { login in
                    LabeledContent {
                        HStack(spacing: Metrics.gapWide) {
                            Button("Replace…") { editor = .replace(login) }
                                .accessibilityLabel(Text("Replace password for \(login.username) at \(login.origin)"))
                            Button("Remove…") { removing = login }
                                .accessibilityLabel(Text("Remove password for \(login.username) at \(login.origin)"))
                        }
                    } label: {
                        Text(verbatim: login.origin)
                        Text(verbatim: login.username).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    }
                }
            } else if failure == nil {
                SpinnerView().accessibilityLabel(Text("Loading saved passwords"))
            }
            if let failure {
                LabeledContent {
                    Button("Reload") { revision += 1 }
                } label: {
                    Text(verbatim: failure).foregroundStyle(Color.textRed)
                }
            }
        }
        .task(id: revision) {
            failure = nil
            do {
                let rows = try await BrowserPasswords(store: store).logins()
                if !Task.isCancelled { logins = rows }
            } catch {
                if !Task.isCancelled { failure = String(localized: "Couldn’t load saved passwords from Keychain.") }
            }
        }
        .sheet(item: $editor) { editor in
            PasswordEditor(replacing: editor.login, logins: logins ?? []) { login, password in
                guard isCurrent() else { throw CancellationError() }
                try await BrowserPasswords(store: store).save(password, for: login)
                revision += 1
            }
        }
        .alert(
            "Remove saved password?",
            isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), presenting: removing
        ) { login in
            Button("Remove", role: .destructive) { Task { await remove(login) } }
            Button("Cancel", role: .cancel) {}
        } message: { login in
            Text("Remove the password for \(login.username) at \(login.origin) from Keychain?")
        }
    }

    private func remove(_ login: Login) async {
        guard isCurrent() else { return }
        do {
            try await BrowserPasswords(store: store).remove(login)
            revision += 1
        } catch {
            failure = String(localized: "Couldn’t remove the password from Keychain.")
        }
    }
}

private struct PasswordEditor: View {
    typealias Login = BrowserPasswords.Login
    let replacing: Login?
    let logins: [Login]
    let save: (Login, String) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var site = ""
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var failure: String?

    init(replacing: Login?, logins: [Login], save: @escaping (Login, String) async throws -> Void) {
        self.replacing = replacing
        self.logins = logins
        self.save = save
    }

    var body: some View {
        let login = replacing ?? Login(site: site, username: username)
        let replaces = replacing != nil || login.map(logins.contains) == true
        VStack(alignment: .leading, spacing: Metrics.inset) {
            Group {
                if replacing != nil { Text("Replace Password") } else { Text("Add Password") }
            }.font(.ui(TextSize.body, weight: .semibold))
            Form {
                if let replacing {
                    Text(verbatim: replacing.origin).formField(Text("Site"))
                    Text(verbatim: replacing.username).formField(Text("Username"))
                } else {
                    TextField("Site", text: $site, prompt: Text(verbatim: "example.com")).formField(Text("Site"))
                    TextField("Username", text: $username).formField(Text("Username"))
                }
                SecureField("Password", text: $password)
                    .onSubmit { submit(login) }
                    .privacySensitive()
                    .formField(Text("Password"))
            }
            .formStyle(.columns)
            .disabled(busy)
            if replacing == nil, let login {
                Text("Site: \(login.origin)").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            }
            if let failure {
                Text(verbatim: failure).font(.ui(TextSize.caption)).foregroundStyle(Color.textRed)
            }
            HStack(spacing: Metrics.gapWide) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button {
                    submit(login)
                } label: {
                    if replaces { Text("Replace Password") } else { Text("Save") }
                }
                .keyboardShortcut(.defaultAction)
            }
            .disabled(busy)
        }
        .interactiveDismissDisabled(busy)
        .padding(Metrics.sheetInset)
        .frame(width: Metrics.sheetWidth)
    }

    private func submit(_ login: Login?) {
        guard !busy else { return }
        guard let login else {
            failure = String(localized: "Enter an HTTPS site or hostname and a username.")
            return
        }
        guard !password.isEmpty else {
            failure = String(localized: "Enter a password.")
            return
        }
        busy = true
        failure = nil
        Task {
            do {
                try await save(login, password)
                password = ""
                dismiss()
            } catch {
                failure = String(localized: "Couldn’t save the password to Keychain.")
            }
            busy = false
        }
    }
}
