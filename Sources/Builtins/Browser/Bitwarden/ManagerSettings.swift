import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// Settings › Browser › Password Managers: the user's own manager, whose logins agents may ask for.
struct ManagerSettings: View {
    let app: AppModel
    private var bitwarden: Bitwarden { .of(app) }

    var body: some View {
        TitledSection("Password Managers") {
            Text(
                "Agents can sign in with your logins there. You’re asked about each, and they never see a password."
            )
            .foregroundStyle(.secondary)
            LabeledContent {
                if bitwarden.account == nil {
                    Button("Connect…") { Task { _ = await BitwardenSheet.run(app) } }
                } else {
                    if bitwarden.isOpen { Button("Lock Now") { bitwarden.lock() } }
                    Button("Disconnect") { disconnect() }
                }
            } label: {
                Label {
                    Text(verbatim: Bitwarden.name)
                    state.font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "shield.lefthalf.filled").foregroundStyle(Color(nsColor: .themeAccent))
                }
            }
        }
    }

    private var state: Text {
        guard let account = bitwarden.account else {
            return bitwarden.isInstalled() ? Text("Installed on this Mac") : Text("Not installed")
        }
        return bitwarden.isOpen
            ? Text("Open · closes after 8 hours without use")
            : Text("Locked · \(account). Kelp asks for your master password when an agent needs it.")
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
