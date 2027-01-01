import Core
import CorePasswords
import DesignKit
import SwiftUI

/// The sheet that adds a password, or replaces a saved one: it starts with an empty field, and only it holds what is
/// typed.
struct PasswordEditor: View {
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
