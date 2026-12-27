import Core
import DesignKit
import KelpKit
import SwiftUI

/// The card that offers agents' updates: one agent as any agent's banner, several as a row each under one title, with
/// Update All. A row then says how its update goes. The banner draws the card's ground and its ✕.
struct UpdateCard: View {
    let offer: UpdateOffer
    let app: AppModel
    let openInTerminal: (UpdateOffer.Row) -> Void
    /// Whether the card came with one agent: it keeps that look when it has one left of several.
    private let single: Bool

    init(offer: UpdateOffer, app: AppModel, openInTerminal: @escaping (UpdateOffer.Row) -> Void) {
        self.offer = offer
        self.app = app
        self.openInTerminal = openInTerminal
        single = offer.rows.count == 1
    }

    var body: some View {
        if single, let row = offer.rows.first {
            one(row)
        } else {
            list
        }
    }

    private func one(_ row: UpdateOffer.Row) -> some View {
        VStack(alignment: .trailing, spacing: Metrics.gapWide) {
            HStack(alignment: .top, spacing: Metrics.gapWide) {
                icon(row, Metrics.bannerIcon)
                VStack(alignment: .leading, spacing: Metrics.lineGap) {
                    Text(Self.title([row])).font(.ui(TextSize.body, weight: .semibold))
                    words(row).font(.ui(TextSize.row))
                }
                Spacer(minLength: Metrics.iconSlot)   // the ✕
            }
            action(row).frame(minHeight: Metrics.iconSlot)
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            Text(Self.title(offer.rows)).font(.ui(TextSize.body, weight: .semibold))
                .padding(.trailing, Metrics.iconSlot)   // the ✕
            VStack(spacing: 0) {
                ForEach(offer.rows) { row in
                    HStack(spacing: Metrics.gapWide) {
                        icon(row, Metrics.iconMenu)
                        VStack(alignment: .leading, spacing: Metrics.lineGap) {
                            Text(row.name).font(.ui(TextSize.row))
                            words(row).font(.ui(TextSize.caption))
                        }
                        Spacer(minLength: 0)
                        action(row)
                    }
                    .frame(minHeight: TextSize.of(Metrics.rowTwoLine))
                }
            }
            if offer.offered.count > 1 {
                HStack {
                    Spacer()
                    button(String(localized: "Update All")) { offer.update(offer.offered.map(\.id)) }
                }
            }
        }
    }

    private func icon(_ row: UpdateOffer.Row, _ size: CGFloat) -> some View {
        Image(nsImage: app.catalog.icon(row.id, size: size) ?? NSImage()).resizable().frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private func words(_ row: UpdateOffer.Row) -> some View {
        Text(Self.words(row, chats: Self.chats(row.id, app)))
            .foregroundStyle(Color(nsColor: row.state == .failed ? .textRed : .secondaryLabelColor))
            .lineLimit(1).truncationMode(.tail)
    }

    @ViewBuilder private func action(_ row: UpdateOffer.Row) -> some View {
        switch row.state {
        case .offered:
            button(String(localized: "Update")) { offer.update([row.id]) }
                .accessibilityLabel(String(localized: "Update \(row.name)"))
        case .waiting: EmptyView()
        case .updating: SpinnerView()
        case .updated:
            Image(systemName: "checkmark.circle").font(.symbol()).foregroundStyle(Color(nsColor: .systemGreen))
                .accessibilityHidden(true)   // the words say it
        case .failed: button(String(localized: "Open in Terminal")) { openInTerminal(row) }
        }
    }

    private func button(_ title: String, _ click: @escaping () -> Void) -> some View {
        Button(title, action: click).controlSize(.small)
    }

    /// The card's title: what is offered, then that it is being done, then what didn't work.
    static func title(_ rows: [UpdateOffer.Row]) -> String {
        if rows.count == 1, let row = rows.first {   // the line under it says how the update goes
            return row.state == .offered ? String(localized: "\(row.name) update available") : row.name
        }
        if rows.contains(where: { $0.state == .offered }) {
            return String(localized: "\(rows.count) agent updates available")
        }
        let failed = rows.filter { $0.state == .failed }.count
        if rows.contains(where: { $0.state == .waiting || $0.state == .updating }) {
            return String(localized: "Updating \(rows.count) agents")
        }
        return failed > 0
            ? String(localized: "Updates that failed: \(failed) of \(rows.count)")
            : String(localized: "Agents are up to date")
    }

    /// The line under an agent's name. `chats` is how many of its chats still run the version before.
    static func words(_ row: UpdateOffer.Row, chats: Int) -> String {
        switch row.state {
        case .offered: "\(row.from) → \(row.to)"
        case .waiting: String(localized: "Waiting for its turn")
        case .updating: String(localized: "Updating to \(row.to)…")
        case .updated where chats > 0: String(localized: "Updated · \(chats) open chats still on \(row.from)")
        case .updated: String(localized: "Updated to \(row.to)")
        case .failed: String(localized: "Couldn’t update")
        }
    }

    /// The agent's chats that run on this Mac now. A paused one starts as the new version.
    static func chats(_ agent: String, _ app: AppModel) -> Int {
        app.sessions.filter {
            $0.agent == agent && $0.status != .exited && $0.status != .paused
                && AgentCatalog.host(app.worktree($0.worktreeId)) == nil
        }.count
    }
}
