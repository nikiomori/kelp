import Core
import DesignKit
import KelpKit
import SwiftUI

/// What a card asks to open a closed password manager. Only the card holds what is typed.
@MainActor @Observable
final class UnlockPassword {
    var typed = ""
    private(set) var wrong: String?
    private var opening = false
    var isReady: Bool { !typed.isEmpty && !opening }

    /// Opens `manager` with what was typed, then runs `done`; what went wrong is said under the field.
    func unlock(_ manager: any LoginSource, then done: @escaping () -> Void) {
        guard isReady else { return }
        (opening, wrong) = (true, nil)
        Task {
            do {
                try await manager.unlock(typed)
                done()
            } catch { wrong = AppModel.message(error) }
            (typed, opening) = ("", false)
        }
    }
}

struct UnlockField: View {
    @Bindable var password: UnlockPassword
    /// Whether it takes the keys as it appears.
    var takesKeys = false
    let submit: () -> Void
    @FocusState private var typing: Bool

    var body: some View {
        SecureField("Master password", text: $password.typed).textFieldStyle(.roundedBorder).focused($typing)
            .privacySensitive().onSubmit(submit).onAppear { typing = takesKeys }
        if let wrong = password.wrong {
            Text(verbatim: wrong).font(.ui(TextSize.caption)).foregroundStyle(Color.textRed)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Asks for the master password of a closed password manager: under the login field whose list offered to unlock it, or
/// over the Passwords tab.
struct UnlockCard: View {
    let manager: any LoginSource
    /// The site to sign in to, as the user knows it; nil in the Passwords tab.
    var site: String?
    /// Whether the manager is open now, or the user put it off.
    let done: (Bool) -> Void
    @State private var password = UnlockPassword()

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                Image(systemName: LoginSources.symbol(manager.name)).foregroundStyle(Color(nsColor: .themeAccent))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    title
                        .font(.ui(TextSize.row, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    if let account = manager.account {
                        Text(verbatim: account).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            UnlockField(password: password, takesKeys: true, submit: unlock)
            HStack(spacing: Metrics.gapWide) {
                Spacer(minLength: 0)
                Button("Not Now") { done(false) }.keyboardShortcut(.cancelAction)
                Button(String(localized: "Unlock (manager)", defaultValue: "Unlock"), action: unlock)
                    .buttonStyle(.borderedProminent).disabled(!password.isReady)
            }
        }
        .padding(Metrics.inset)
        .frame(width: Metrics.cardWidth)
        .keptFromAgents()
    }

    private var title: Text {
        guard let site else { return Text("Unlock \(manager.name)", comment: "A password manager") }
        return Text("Unlock \(manager.name) to sign in to \(site)?", comment: "A password manager, then a site")
    }

    private func unlock() { password.unlock(manager) { done(true) } }
}
