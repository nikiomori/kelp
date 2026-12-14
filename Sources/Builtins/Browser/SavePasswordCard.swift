import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The card over a page that asks, after a sign-in, whether to save the password or update the saved one. It stays
/// until it is answered.
struct SavePasswordCard: View {
    enum Answer { case save, notNow, never }
    let login: BrowserPasswords.Login, isNew: Bool
    let answer: (Answer) -> Void

    /// Takes no Return: the page has the keys.
    static func floating(_ login: BrowserPasswords.Login, isNew: Bool, _ answer: @escaping (Answer) -> Void) -> NSView {
        FloatingCard(NSHostingView(rootView: SavePasswordCard(login: login, isNew: isNew, answer: answer)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.inset) {
            HStack(spacing: Metrics.gapWide) {
                Image(nsImage: IconTile.site(login.host, size: Metrics.control)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    Group {
                        if isNew { Text("Save this password?") } else { Text("Update the saved password?") }
                    }.font(.ui(TextSize.row, weight: .semibold))
                    Text(verbatim: login.username).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
            }
            HStack(spacing: Metrics.gapWide) {
                if isNew {
                    Button("Never Here") { answer(.never) }.buttonStyle(.plain).foregroundStyle(.secondary)
                        .font(.ui(TextSize.row))
                }
                Spacer(minLength: 0)
                Button("Not Now") { answer(.notNow) }
                Button {
                    answer(.save)
                } label: {
                    if isNew { Text("Save") } else { Text("Update") }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(Metrics.inset)
        .frame(width: Metrics.cardWidth)
        .keptFromAgents()
    }
}
