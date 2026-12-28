import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// Settings › Browser › Password Managers: the user's own managers, whose logins agents may ask for.
struct ManagerSettings: View {
    let app: AppModel
    /// The browsers that keep passwords on this Mac.
    @State private var here: Set<String> = []
    private var bitwarden: Bitwarden { .of(app) }
    private var onePassword: OnePassword { .of(app) }

    var body: some View {
        TitledSection("Password Managers") {
            Text(
                "Agents can sign in with your logins there. You’re asked about each, and they never see a password."
            )
            .foregroundStyle(.secondary)
            row(Text(verbatim: bitwarden.name), state) {
                if bitwarden.account == nil {
                    Button("Connect…") { Task { _ = await bitwarden.connect() } }
                } else {
                    if bitwarden.isOpen { Button("Lock Now") { bitwarden.lock() } }
                    Button("Disconnect") { disconnect() }
                }
            }
            row(Text(verbatim: onePassword.name), onePasswordsState, onePassword.name) {
                if onePassword.isConnected {
                    Button("Disconnect") { onePassword.disconnect() }
                } else if onePassword.isInstalled() {
                    Button("Connect…") { Task { _ = await onePassword.connect() } }
                }
            }
            // Google's is always there to be found, the others where there is something to connect.
            ForEach(browsers, id: \.name) { browser in
                let isChrome = browser.name == ChromiumLogins.chrome
                row(isChrome ? Text("Google, from Chrome") : Text(verbatim: browser.name), state(browser), browser.name)
                {
                    if browser.isConnected {
                        Button("Disconnect") { browser.disconnect() }
                    } else if here.contains(browser.name) {
                        Button("Connect…") { Task { _ = await browser.connect() } }
                    }
                }
            }
        }
        .task { here = Set(ChromiumLogins.all(app).filter(\.isHere).map(\.name)) }
    }

    private func row(
        _ name: Text, _ state: Text, _ manager: String = "Bitwarden", @ViewBuilder _ buttons: () -> some View
    ) -> some View {
        LabeledContent(content: buttons) {
            Label {
                name
                state.font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            } icon: {
                Image(systemName: LoginSources.symbol(manager)).foregroundStyle(Color(nsColor: .themeAccent))
            }
        }
    }

    private var browsers: [ChromiumLogins] {
        let shown = ChromiumLogins.all(app).filter {
            $0.name == ChromiumLogins.chrome || $0.isConnected || here.contains($0.name)
        }
        return shown.filter { $0.name == ChromiumLogins.chrome } + shown.filter { $0.name != ChromiumLogins.chrome }
    }

    private func state(_ browser: ChromiumLogins) -> Text {
        guard browser.isConnected || here.contains(browser.name) else { return Text("Not installed") }
        return browser.name == ChromiumLogins.chrome
            ? Text("Read when needed, as Chrome last synced them") : Text("Read when needed")
    }

    private var state: Text {
        guard let account = bitwarden.account else {
            return bitwarden.isInstalled() ? Text("Installed on this Mac") : Text("Not installed")
        }
        return bitwarden.isOpen
            ? Text("Open · closes after 8 hours without use")
            : Text("Locked · \(account). Kelp asks for your master password when an agent needs it.")
    }

    private var onePasswordsState: Text {
        guard let account = onePassword.account else {
            return onePassword.isInstalled() ? Text("Installed on this Mac") : Text("Not installed")
        }
        return Text("\(account). 1Password asks you itself when Kelp needs a login.", comment: "An account's email")
    }

    private func disconnect() {
        Task {
            do { try await bitwarden.disconnect() } catch {
                Banner.show(
                    String(localized: "Couldn’t sign out of Bitwarden: \(AppModel.message(error))"), style: .error)
            }
        }
    }
}
