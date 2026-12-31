import Core
import DesignKit
import KelpKit
import SwiftUI

/// The chats that finished today, those not looked at yet in bold. The rest are behind a line.
struct FinishedChats: View {
    static let fold = 6
    let cards: [OverviewCard], app: AppModel
    @State private var unfolded = false

    var body: some View {
        let most = FoldLine.shown(cards.count, most: max(Self.fold, cards.count { $0.session.isNews }))
        ForEach(unfolded ? cards : Array(cards.prefix(most))) { FinishedChat(card: $0, app: app) }
        if cards.count > most {
            FoldLine(
                rest: unfolded ? 0 : cards.count - most, indent: Metrics.chatGap,
                height: TextSize.of(Metrics.rowSection)
            ) {
                unfolded.toggle()
            }
        }
    }
}

/// A chat that finished, and when. Its last words and what it changed are in its tooltip. One that was put away with
/// its workspace says under the pointer that a click brings it back.
struct FinishedChat: View {
    let card: OverviewCard, app: AppModel
    @State private var hovered = false
    private var s: Session { card.session }

    var body: some View {
        let away = OverviewDesk.isPutAway(s, app)
        RowButton {
            Task { await OverviewDesk.open(s, app) }
        } label: {
            OverviewRow(
                app: app, agent: s.agent, name: name, weight: s.isNews ? .semibold : .regular, project: card.project,
                does: away && hovered ? String(localized: "Bring Back") : "", time: LimitStop.clock(card.since))
        }
        .onHover { hovered = $0 }
        .accessibilityHint(away ? String(localized: "Bring Back") : "")
        .help([name, Self.changed(card), Self.says(card)].filter { !$0.isEmpty }.joined(separator: "\n"))
        .contextMenu {
            if Self.follows(card, app.sessions) {
                Button(String(localized: "Follow to Merge")) { Task { await app.call(SessionFollow(id: s.id)) } }
            }
        }
    }

    private var name: String { s.role == .overview ? String(localized: "Agents Overview") : s.displayTitle }

    /// Whether it can be told to see its pull request through: open on GitHub, no draft, and no other chat's already.
    static func follows(_ card: OverviewCard, _ chats: [Session]) -> Bool {
        guard let pr = card.pr, pr.state == "OPEN", !pr.isDraft, pr.url.contains("/pull/"), card.session.isAgent
        else { return false }
        return !chats.contains { $0.follow?.url == pr.url && $0.status != .exited }
    }
    /// Its branch, and its pull request or the lines it changed: "tide · night, #12".
    static func changed(_ card: OverviewCard) -> String {
        let place = place(card.project, card.branch)
        if let pr = card.pr { return place + ", #\(pr.number)" }
        return card.added + card.removed > 0 ? place + ", +\(card.added) −\(card.removed)" : place
    }
    /// The chat's last words, and how many checks of its pull request failed.
    static func says(_ card: OverviewCard) -> String {
        let s = card.session
        if let hit = s.limitHit { return String(localized: "Limit · \(hit.resets ?? "")") }
        guard let pr = card.pr, pr.state == "OPEN", pr.checks.failed > 0 else { return s.summary }
        let all = pr.checks.passed + pr.checks.failed + pr.checks.pending
        let failed = String(localized: "\(pr.checks.failed) of \(all) checks failed.")
        guard let last = s.summary.last else { return failed }
        return s.summary + (last.isPunctuation ? " " : ". ") + failed
    }
    /// "webshop · emails": a branch that is the project's main one says nothing.
    static func place(_ project: String, _ branch: String?) -> String {
        [project, branch ?? ""].filter { !$0.isEmpty && !["main", "master"].contains($0) }.joined(separator: " · ")
    }
}
