import AppKit
import Core
import CorePasswords
import DesignKit
import KelpKit
import SwiftUI

/// The card over a page that asks, after a sign-in, whether to save the password or update the saved one. It stays
/// until it is answered.
struct SavePasswordCard: View {
    enum Answer { case save, notNow, never }
    let login: BrowserPasswords.Login
    /// The login's site, when it isn't the one in the address bar.
    var site: String?
    let isNew: Bool
    /// The password manager it goes to; nil: it stays in Kelp. A closed one is unlocked on the card.
    var manager: (any LoginSource)?
    let answer: (Answer) -> Void
    @State private var password = UnlockPassword()

    /// Takes no Return: the page has the keys.
    static func floating(
        _ login: BrowserPasswords.Login, on site: String? = nil, isNew: Bool, to manager: (any LoginSource)? = nil,
        _ answer: @escaping (Answer) -> Void
    ) -> NSView {
        FloatingCard(
            NSHostingView(
                rootView: SavePasswordCard(login: login, site: site, isNew: isNew, manager: manager, answer: answer)))
    }

    private var isLocked: Bool { manager?.isOpen == false }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {
            HStack(spacing: Metrics.gapWide) {
                Group {
                    if let manager {
                        Image(systemName: LoginSources.symbol(manager.name))
                            .foregroundStyle(Color(nsColor: .themeAccent))
                    } else {
                        Image(nsImage: IconTile.site(login.host, size: Metrics.control))
                    }
                }.accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    question.font(.ui(TextSize.row, weight: .semibold))
                    Group {
                        if let site {
                            Text("\(login.username) on \(site)", comment: "A username, then its site")
                        } else {
                            Text(verbatim: login.username)
                        }
                    }.font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
            }
            if isLocked { UnlockField(password: password, submit: save) }
            HStack(spacing: Metrics.gapWide) {
                if isNew {
                    Button("Never Here") { answer(.never) }.buttonStyle(.plain).foregroundStyle(.secondary)
                        .font(.ui(TextSize.row))
                }
                Spacer(minLength: 0)
                Button("Not Now") { answer(.notNow) }
                Button(action: save) {
                    if isLocked { Text("Unlock and Save") } else if isNew { Text("Save") } else { Text("Update") }
                }
                .buttonStyle(.borderedProminent).disabled(isLocked && !password.isReady)
            }
        }
        .padding(Metrics.inset)
        .frame(width: Metrics.cardWidth)
        .keptFromAgents()
    }

    private var question: Text {
        guard let manager else { return isNew ? Text("Save this password?") : Text("Update the saved password?") }
        return isNew
            ? Text("Save this password to \(manager.name)?", comment: "A password manager")
            : Text("Update this password in \(manager.name)?", comment: "A password manager")
    }

    private func save() {
        guard let manager, isLocked else { return answer(.save) }
        password.unlock(manager) { answer(.save) }
    }
}
