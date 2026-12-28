import Core
import DesignKit
import KelpKit
import SwiftUI

/// Asks for the master password of a closed password manager, under the login field whose list offered to unlock it.
/// Only the card holds what is typed.
struct UnlockCard: View {
    let manager: any LoginSource
    /// The site to sign in to, as the user knows it.
    let site: String
    /// Whether the manager is open now, or the user put it off.
    let done: (Bool) -> Void
    @State private var password = ""
    @State private var wrong: String?
    @State private var opening = false
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                Image(systemName: LoginSources.symbol(manager.name)).foregroundStyle(Color(nsColor: .themeAccent))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    Text("Unlock \(manager.name) to sign in to \(site)?", comment: "A password manager, then a site")
                        .font(.ui(TextSize.row, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    if let account = manager.account {
                        Text(verbatim: account).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            SecureField("Master password", text: $password).textFieldStyle(.roundedBorder).focused($typing)
                .privacySensitive().onSubmit { unlock() }
            if let wrong {
                Text(verbatim: wrong).font(.ui(TextSize.caption)).foregroundStyle(Color.textRed)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Metrics.gapWide) {
                Spacer(minLength: 0)
                Button("Not Now") { done(false) }
                Button(String(localized: "Unlock (manager)", defaultValue: "Unlock")) { unlock() }
                    .buttonStyle(.borderedProminent).disabled(password.isEmpty || opening)
            }
        }
        .padding(Metrics.inset)
        .frame(width: Metrics.cardWidth)
        .onAppear { typing = true }
        .keptFromAgents()
    }

    private func unlock() {
        guard !password.isEmpty, !opening else { return }
        (opening, wrong) = (true, nil)
        Task {
            do {
                try await manager.unlock(password)
                done(true)
            } catch { wrong = AppModel.message(error) }
            (password, opening) = ("", false)
        }
    }
}
