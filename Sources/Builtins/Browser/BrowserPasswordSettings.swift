import Core
import DesignKit
import KelpKit
import SwiftUI

/// Settings › Browser's way to the Passwords tab, and what agents may do with a login until the user decides on it
/// there. One WebKit store.
struct BrowserPasswordSettings: View {
    let app: AppModel
    let store: UUID?
    let profileName: String?
    private var book: PasswordBook { app.part { PasswordBook() } }
    @State private var undecided: BrowserPasswords.Rule?
    @State private var failed = false
    @State private var retries = 0

    var body: some View {
        TitledSection("Saved Passwords") {
            LabeledContent {
                Button("Open Passwords") {
                    app.workbench.open("passwords:")
                    app.workbench.bringToFront()
                }
            } label: {
                if let profileName { Text("Browser for \(profileName)") } else { Text("Shared browser") }
                Text("Stored in your Mac’s Keychain. Use ⋯ › Fill Saved Password in your own tab.")
                    .font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            }
            if failed {
                LabeledContent {
                    Button("Try Again") { retries += 1 }
                } label: {
                    Text("Couldn’t load saved passwords from Keychain.").foregroundStyle(Color.textRed)
                }
            } else if let undecided {
                Picker("Logins you haven’t decided on", selection: choice(undecided)) {
                    ForEach(BrowserPasswords.Rule.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
                }
            }
        }
        .task(id: [book.changes, retries]) { await read() }
    }

    private func choice(_ now: BrowserPasswords.Rule) -> Binding<BrowserPasswords.Rule> {
        Binding {
            now
        } set: { next in
            Task { await book.change(store) { try await $0.setUndecided(next) } }
        }
    }

    private func read() async {
        do {
            let rule = try await BrowserPasswords(store: store).undecided()
            if !Task.isCancelled { (undecided, failed) = (rule, false) }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
