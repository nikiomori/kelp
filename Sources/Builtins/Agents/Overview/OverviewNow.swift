import Core
import DesignKit
import KelpKit
import SwiftUI

/// The chats of Now, each in one place: those that need the user, those that finished today, those at work, set to go
/// on at their limit's reset or with a pull request kelpd sees through.
struct NowGroups {
    let needs: [Session]
    let finished: [OverviewCard]
    let working: [OverviewCard]

    /// `needing` is what the sidebar counts (`Session.needingYou`), oldest first, so both say the same number. `beside`
    /// is the chat open beside the page, which asks there. A chat that only stood by today, neither working nor with
    /// news, isn't one that finished.
    init(_ cards: [OverviewCard], needing: [Session], beside: String? = nil) {
        func asks(_ s: Session) -> Bool { [.waiting, .error].contains(s.shownStatus) }
        needs = needing.filter { asks($0) && $0.id != beside }
        let rest = cards.filter { !asks($0.session) }
        func works(_ s: Session) -> Bool {
            s.shownStatus == .working || s.limitHit != nil && s.continueAt != nil || s.followed
        }
        working = rest.filter { works($0.session) }
        // Not looked at yet first, then the latest.
        finished = rest.filter {
            !works($0.session) && ($0.worked || $0.session.shownStatus == .done)
        }.sorted {
            ($0.session.isNews ? 1 : 0, $0.session.since) > ($1.session.isNews ? 1 : 0, $1.session.since)
        }
    }

    var sessions: [Session] { needs + (finished + working).map(\.session) }
    var isEmpty: Bool { sessions.isEmpty }
}

/// The answers given on Now's rows.
@MainActor @Observable
final class NowAnswers {
    /// When the questions last changed places. A click right after was meant for the row that stood there before, so it
    /// answers nothing, as on the strip's card (`StripCard.arming`).
    @ObservationIgnored var moved = Date()
    /// The question answered in each chat, which the chat goes on showing until its agent moves on.
    private var answered: [String: String] = [:]

    /// One question of a chat: what it asks, and since when, because it may ask the same again.
    static func question(_ s: Session) -> String {
        "\(s.followAsks ? s.follow?.head ?? "" : s.summary)|\(s.since.timeIntervalSince1970)"
    }
    func sent(_ s: Session) -> Bool { answered[s.id] == Self.question(s) }

    /// Gives a chat its answer. One it didn't take (answered in its terminal, or another question is up) opens instead.
    func give(_ s: Session, _ answer: String, app: AppModel, now: Date = Date()) {
        act(s, app: app, now: now) {
            await StripCard.choose(app, SessionChoose(id: s.id, answer: answer, question: s.summary))
        }
    }

    /// Does what the user chose on a chat's row, once. The chat opens when it couldn't be done.
    func act(_ s: Session, app: AppModel, now: Date = Date(), _ work: @escaping @MainActor () async -> Bool) {
        guard !sent(s), now.timeIntervalSince(moved) >= StripCard.arming else { return }
        answered[s.id] = Self.question(s)
        Task {
            if await !work() {
                answered[s.id] = nil
                app.workbench.focus(session: s.id)
            }
        }
    }
}

/// Now: what needs the user, answered on its row, then what finished and what is at work. A click on a row opens its
/// chat, and a group with nothing in it isn't there. Last is what Agents Overview comes back to by itself.
struct OverviewNow: View {
    static let column: CGFloat = 720   // the page's one column: a question and its answers read as one
    static let fold = 5   // the finished chats shown before the rest fold, so Working stays in sight
    let groups: NowGroups
    var later: [Routine] = []
    let app: AppModel
    /// What each chat at work has cost so far, once that is read.
    var costs: OverviewCosts?
    /// The project of a chat, by its id.
    let project: (String) -> String?
    @State private var unfolded = false
    @State private var answers = NowAnswers()

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.blockGap) {
            if !groups.needs.isEmpty {
                group(String(localized: "Needs You"), groups.needs.count, ink: .textOrange) {
                    rows(groups.needs) { s in
                        if s.followAsks, let follow = s.follow, !s.stoppedAtLimit {
                            FollowRow(
                                session: s, follow: follow, app: app, project: project(s.id), sent: answers.sent(s)
                            ) {
                                answers.act(s, app: app, $0)
                            }
                        } else if s.stoppedAtLimit {
                            LimitRow(session: s, app: app, project: project(s.id), sent: answers.sent(s)) {
                                answers.act(s, app: app, $0)
                            }
                        } else {
                            AskRow(session: s, app: app, project: project(s.id), sent: answers.sent(s)) {
                                answers.give(s, $0, app: app)
                            }
                        }
                    }
                }
            }
            if !groups.finished.isEmpty {
                let most = max(Self.fold, groups.finished.count { $0.session.isNews })
                let shown = unfolded ? groups.finished : Array(groups.finished.prefix(most))
                group(String(localized: "Finished"), groups.finished.count) {
                    rows(shown) { FinishedRow(card: $0, app: app) }
                    if shown.count < groups.finished.count { more(groups.finished.count - shown.count) }
                }
            }
            if !groups.working.isEmpty {
                group(String(localized: "Working"), groups.working.count) {
                    rows(groups.working) { WorkingRow(card: $0, app: app, dollars: costs?.dollars(of: $0.id) ?? 0) }
                }
            }
            if !later.isEmpty {
                group(String(localized: "Later"), later.count) { rows(later) { LaterRow(routine: $0, app: app) } }
            }
        }
        .onChange(of: groups.needs.map { $0.id + NowAnswers.question($0) }) { answers.moved = Date() }
        .animation(
            Motion.reduced ? nil : .easeOut(duration: Motion.appear), value: groups.sessions.map(\.id) + later.map(\.id)
        )
    }

    private func group(
        _ title: String, _ count: Int, ink: Color = .primary, @ViewBuilder _ content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            HStack(spacing: Metrics.gap) {
                Text(title).font(.ui(TextSize.body, weight: .semibold)).foregroundStyle(ink)
                CountCapsuleView(count)
            }
            VStack(alignment: .leading, spacing: 0) { content() }
                .groupCard()
                // A row lit under the pointer keeps to the card's edge and corners.
                .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
                .overlay {
                    if ink == .textOrange {
                        RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous)
                            .strokeBorder(Color.needsYou, lineWidth: Metrics.hairline).allowsHitTesting(false)
                    }
                }
        }
    }

    /// Rows with a line between neighbours that starts under their words.
    private func rows<Item: Identifiable>(
        _ items: [Item], @ViewBuilder _ row: @escaping (Item) -> some View
    ) -> some View where Item.ID == String {
        ForEach(items) { item in
            if item.id != items.first?.id { Divider().padding(.leading, NowRow<EmptyView>.indent) }
            row(item)
        }
    }

    private func more(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider().padding(.leading, NowRow<EmptyView>.indent)
            Button {
                unfolded = true
            } label: {
                Text("\(count) more").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    .padding(.leading, NowRow<EmptyView>.indent).padding(.vertical, Metrics.gapWide)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(PointerButtonStyle(flush: true))
        }
    }
}
