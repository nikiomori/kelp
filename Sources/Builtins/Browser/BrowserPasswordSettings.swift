import Core
import CorePasswords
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
    /// How many passwords Kelp keeps, for the question before they are exported.
    @State private var saved = 0
    @State private var exporting = false

    var body: some View {
        TitledSection("Passwords") {
            LabeledContent {
                Button("Export…") { exporting = true }.disabled(saved == 0)
                    .accessibilityLabel(Text("Export Passwords…"))
                Button("Open Passwords") {
                    app.workbench.open("passwords:")
                    app.workbench.bringToFront()
                }
            } label: {
                if let profileName { Text("Browser for \(profileName)") } else { Text("Passwords") }
                Group {
                    if Bitwarden.of(app).isConnected {
                        Text("Kelp’s own and Bitwarden’s, and what agents may do")
                    } else {
                        Text("Kelp’s own and those of your managers, and what agents may do")
                    }
                }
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
        .sheet(isPresented: $exporting) {
            PasswordExportSheet(count: saved) { Task { await book.export(store) } }
        }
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
            let passwords = BrowserPasswords(store: store)
            let rule = try await passwords.undecided(), count = try await passwords.logins().count
            if !Task.isCancelled { (undecided, saved, failed) = (rule, count, false) }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
