import AppKit
import Core
import CorePasswords
import DesignKit
import KelpKit
import SwiftUI

/// Where the sheet behind the Passwords tab's "+" is, also while the user is at Google for the file.
@MainActor @Observable
final class AddingPasswords {
    enum Step { case sources, google, typed, unlock(URL), file(PasswordImportSheet.Content) }
    var isOpen = false
    var step = Step.sources

    /// The tab is on show again: the sheet goes on where the user left it for Google.
    func comeBack() { if case .google = step { isOpen = true } }
}

/// The Passwords tab's "+": where logins come from. The user's own managers, which Kelp reads where they are, a file
/// that another one exported, or a login typed in. A choice that asks more goes on in the same sheet.
struct AddPasswordsSheet: View {
    let app: AppModel, store: UUID?
    /// The logins there are, and what to do with one typed in.
    let logins: [BrowserPasswords.Login], added: (BrowserPasswords.Login) async -> Void
    let adding: AddingPasswords
    @Environment(\.dismiss) private var dismiss
    /// The browsers that keep passwords on this Mac.
    @State private var here: Set<String> = []
    private var bitwarden: Bitwarden { .of(app) }
    private var onePassword: OnePassword { .of(app) }

    var body: some View {
        switch adding.step {
        case .sources: sources.onAppear { here = Set(ChromiumLogins.all(app).filter(\.isHere).map(\.name)) }
        case .google: google
        case .typed:
            PasswordEditor(replacing: nil, logins: logins) { login, password in
                try await BrowserPasswords(store: store).save(password, for: login)
                await Bitwarden.keeper(at: login.origin, app)?.take(login, from: store)
                await added(login)
            }
        case .unlock(let file): UnlockCard(manager: bitwarden) { _ in Task { await read(file) } }
        case .file(let content): PasswordImportSheet(app: app, store: store, content: content)
        }
    }

    // MARK: the sources

    /// Limit: Bitwarden is always offered, as it needs no app on this Mac. The other managers are when they are here.
    private var sources: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            Text("Add passwords").font(.ui(TextSize.body, weight: .semibold))
            VStack(spacing: Metrics.gapWide) {
                row(LoginSources.symbol(bitwarden.name), Text(verbatim: bitwarden.name), bitwardensState) {
                    toggle(bitwarden) { disconnectBitwarden() }
                }
                if onePassword.isConnected || onePassword.isInstalled() {
                    row(LoginSources.symbol(onePassword.name), Text(verbatim: onePassword.name), onePasswordsState) {
                        toggle(onePassword) { onePassword.disconnect() }
                    }
                }
                ForEach(browsers, id: \.name) { browser in
                    let name = browser.name == ChromiumLogins.chrome ? "Google" : browser.name
                    row(LoginSources.symbol(browser.name), Text(verbatim: name), state(browser)) {
                        if isThere(browser) {
                            toggle(browser) { browser.disconnect() }
                        } else {
                            Button("Import…") { adding.step = .google }
                        }
                    }
                }
                row(
                    "doc", Text("Another manager"),
                    Text("From a file that 1Password, Apple Passwords or Firefox exported"), isManager: false
                ) { Button("Import…") { Task { await bringIn() } } }
                row("key", Text("A single password"), Text("Type it in yourself"), isManager: false) {
                    Button("Add…") { adding.step = .typed }
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(Metrics.sheetInset)
        .frame(width: Metrics.sheetWidth)
    }

    /// One place logins come from. The managers' marks are blue, as in the list.
    private func row(
        _ symbol: String, _ name: Text, _ state: Text, isManager: Bool = true, @ViewBuilder _ button: () -> some View
    ) -> some View {
        VStack(spacing: Metrics.gapWide) {
            Divider()
            HStack(spacing: Metrics.gapWide) {
                Image(systemName: symbol).font(.ui(TextSize.row))
                    .foregroundStyle(isManager ? AnyShapeStyle(Color(nsColor: .textBlue)) : AnyShapeStyle(.primary))
                    .frame(width: TextSize.of(Metrics.iconSlot)).accessibilityHidden(true)
                Self.words(name, state)
                button().fixedSize()
            }
        }
    }

    private static func words(_ title: Text, _ detail: Text) -> some View {
        VStack(alignment: .leading, spacing: Metrics.lineGap) {
            title
            detail.font(.ui(TextSize.caption)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func toggle(_ manager: any LoginSource, disconnect: @escaping () -> Void) -> some View {
        if manager.isConnected {
            Button("Disconnect", action: disconnect).accessibilityLabel(Text("Disconnect \(manager.name)"))
        } else {
            Button("Connect…") { Task { _ = await manager.connect() } }
                .accessibilityLabel(Text("Connect \(manager.name)"))
        }
    }

    /// Google's is always there to be found, the others where there is something to connect.
    private var browsers: [ChromiumLogins] {
        let all = ChromiumLogins.all(app)
        return all.filter { $0.name == ChromiumLogins.chrome }
            + all.filter { $0.name != ChromiumLogins.chrome && isThere($0) }
    }
    private func isThere(_ browser: ChromiumLogins) -> Bool { browser.isConnected || here.contains(browser.name) }

    private func state(_ browser: ChromiumLogins) -> Text {
        guard browser.name == ChromiumLogins.chrome else { return Text("Read when needed, nothing is copied") }
        return isThere(browser)
            ? Text("Read when needed, as Chrome last synced them")
            : Text("Chrome isn’t on this Mac, so they come from a file")
    }

    private var bitwardensState: Text {
        guard let account = bitwarden.account else {
            return Text("Its logins are listed here, and new ones go there")
        }
        return bitwarden.isOpen
            ? Text("\(account) · open, closes after 8 hours without use", comment: "An account's email")
            : Text("\(account) · locked", comment: "An account's email")
    }

    private var onePasswordsState: Text {
        guard let account = onePassword.account else { return Text("Read when needed, nothing is copied") }
        return Text("\(account). 1Password asks you itself when Kelp needs a login.", comment: "An account's email")
    }

    private func disconnectBitwarden() {
        Task {
            do { try await bitwarden.disconnect() } catch {
                Banner.show(
                    String(localized: "Couldn’t sign out of Bitwarden: \(AppModel.message(error))"), style: .error)
            }
        }
    }

    // MARK: a file

    private var google: some View {
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            Text("Bring your Google passwords").font(.ui(TextSize.body, weight: .semibold))
            numbered(
                1, Text("Export them at Google"), Text("In its password manager: Settings, then Export passwords")
            ) { Button("Open Google", action: openGoogle) }
            numbered(
                2, Text("Choose the file it saved"), Text("Usually “Google Passwords.csv” in Downloads")
            ) { Button("Choose…") { Task { await bringIn(from: .downloadsDirectory) } } }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    adding.step = .sources
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(Metrics.sheetInset)
        .frame(width: Metrics.sheetWidth)
    }

    /// A sheet keeps the user from the window's tabs, so it goes, and comes back with the Passwords tab.
    private func openGoogle() {
        adding.isOpen = false
        app.workbench.open("https://passwords.google.com")
    }

    private func numbered(
        _ number: Int, _ title: Text, _ detail: Text, @ViewBuilder _ button: () -> some View
    ) -> some View {
        VStack(spacing: Metrics.gapWide) {
            Divider()
            HStack(spacing: Metrics.gapWide) {
                Text(number, format: .number).font(.ui(TextSize.caption, weight: .semibold))
                    .frame(width: TextSize.of(Metrics.iconSlot), height: TextSize.of(Metrics.iconSlot))
                    .background(Color(nsColor: .fillSelected), in: Circle())
                Self.words(title, detail)
                button().fixedSize()
            }
        }
    }

    /// Asks for a file. A locked Bitwarden is opened first: only then can Kelp say what it has already.
    private func bringIn(from folder: URL? = nil) async {
        guard let file = await PasswordImport.choose(in: folder) else { return }
        if bitwarden.isConnected, !bitwarden.isOpen { adding.step = .unlock(file) } else { await read(file) }
    }

    private func read(_ file: URL) async {
        do {
            adding.step = .file(.found(try await PasswordImport.read(file, for: store, beside: bitwarden)))
        } catch let error as PasswordFile.Unreadable {
            adding.step = .file(.refused(error))
        } catch {
            dismiss()
            Banner.show(error.localizedDescription, style: .error)
        }
    }
}
