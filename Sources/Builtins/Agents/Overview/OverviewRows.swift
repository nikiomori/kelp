import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// A row of Now: the chat's logo with its state, and what the row says of it. A click anywhere on it opens the chat.
struct NowRow<Content: View>: View {
    /// Where a row's words start.
    static var indent: CGFloat { Metrics.inset + TextSize.of(Metrics.appIcon) + Metrics.gapWide }
    let session: Session, app: AppModel
    @ViewBuilder let content: () -> Content

    var body: some View {
        Button {
            app.workbench.focus(session: session.id)
        } label: {
            HStack(alignment: .top, spacing: Metrics.gapWide) {
                let side = TextSize.of(Metrics.appIcon)
                Face(session: session, icon: app.catalog.icon(session.agent, size: side), side: side)
                    .frame(width: side, height: side)
                VStack(alignment: .leading, spacing: Metrics.lineGap) { content() }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapWide)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PointerButtonStyle(flush: true))
    }

    /// The logo as the sidebar marks it, and a mark while the agent works.
    private struct Face: NSViewRepresentable {
        let session: Session, icon: NSImage?, side: CGFloat
        func makeNSView(context: Context) -> AgentFace { AgentFace(side: side) }
        func updateNSView(_ face: AgentFace, context: Context) {
            face.image = icon ?? .symbol("person.crop.circle")
            face.mark.status = session.shownStatus == .working ? .working : session.cornerStatus
            face.mark.follow(session)
            face.cut()
        }
    }
}

/// A chat's name with its project after it, which gives way first, and what stands at the row's end.
private struct NowTitle<End: View>: View {
    let name: String
    var weight = NSFont.Weight.regular
    let ink: Color
    let place: String?
    @ViewBuilder let end: () -> End

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
            Text(name).font(.ui(TextSize.body, weight: weight)).foregroundStyle(ink).layoutPriority(1)
            if let place { Text(place).font(.ui(TextSize.caption)).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
            end().font(.ui(TextSize.caption).monospacedDigit()).foregroundStyle(.secondary)
        }
        .lineLimit(1)
    }
}

/// A chat that asks or failed: the whole question, and its answers at the row's end. A question only the terminal can
/// answer, and a failure, have none: a click on the row opens the chat.
struct AskRow: View {
    let session: Session, app: AppModel, project: String?
    /// Whether its question has been answered and the agent hasn't moved on yet.
    let sent: Bool
    let answer: (String) -> Void

    private var kind: StripCardKind { StripCardKind.of(session) }

    var body: some View {
        let merge = MergeAsk(session.summary)
        NowRow(session: session, app: app) {
            NowTitle(
                name: session.role == .overview ? String(localized: "Agents Overview") : session.displayTitle,
                weight: .semibold, ink: session.shownStatus == .error ? .textRed : .textOrange,
                place: merge?.project ?? project
            ) {
                Text(shortAgo(session.since)).fixedSize()
            }
            let (says, asked) =
                kind == .permission
                ? StripModel.permission(session.summary)
                : (session.summary.isEmpty ? session.statusWords : session.summary, nil)
            let detail = merge?.what ?? asked   // a merge names its project beside the title
            Text(verbatim: says).font(.ui(TextSize.body)).fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(verbatim: detail).font(.uiMono(TextSize.row)).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.gap)
                    .frame(maxWidth: .infinity, alignment: .leading).groupCard()
                    .padding(.top, Metrics.gapTight)
            }
            answers.hidden().accessibilityHidden(true)   // the room of those over the row
        }
        // Over the row rather than in it: a button inside a button never gets its click.
        .overlay(alignment: .bottomTrailing) {
            answers.padding(.horizontal, Metrics.inset).padding(.bottom, Metrics.gapWide).disabled(sent)
        }
    }

    @ViewBuilder private var answers: some View {
        switch kind {
        case .permission:
            // In a narrow page they stand one under another, so no word is cut.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Metrics.gapWide) { permission }
                VStack(alignment: .trailing, spacing: Metrics.gap) { permission }
            }
            .padding(.top, Metrics.gap)
        case .choices(let labels):
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Metrics.gapWide) { choices(labels).fixedSize() }
                VStack(alignment: .trailing, spacing: Metrics.gap) { choices(labels) }
            }
            .padding(.top, Metrics.gap)
        case .reply, .look: EmptyView()
        }
    }

    @ViewBuilder private var permission: some View {
        Button(String(localized: "Deny")) { answer("deny") }.fixedSize()
        if let kept = session.allowsForSession {
            Button(String(localized: "This Session")) { answer("session") }.fixedSize()
                .help(String(localized: "This Session allows \(kept) until this chat ends."))
        }
        Button(StripModel.allow(session.summary)) { answer("allow") }.buttonStyle(.borderedProminent).fixedSize()
    }

    private func choices(_ labels: [String]) -> some View {
        ForEach(Array(labels.enumerated()), id: \.offset) { _, label in Button(label) { answer(label) } }
    }
}

/// A chat that a plan limit stopped, with the ways to go on that its own strip offers (`LimitStrip`). The chat it is
/// handed to starts without taking the page's place.
/// Limit: a paused chat can't be told to go on later, because its agent isn't running to be told.
struct LimitRow: View {
    let session: Session, app: AppModel, project: String?
    /// Whether an answer has been given and the row hasn't moved yet.
    let sent: Bool
    let act: (@escaping @MainActor () async -> Bool) -> Void

    var body: some View {
        let name = app.catalog.name(session.agent)
        NowRow(session: session, app: app) {
            NowTitle(name: session.displayTitle, weight: .semibold, ink: .textOrange, place: project) {
                Text(shortAgo(session.since)).fixedSize()
            }
            Text(verbatim: LimitStop.sentence(name, session)).font(.ui(TextSize.body))
                .fixedSize(horizontal: false, vertical: true)
            answers.hidden().accessibilityHidden(true)   // the room of those over the row
        }
        .overlay(alignment: .bottomTrailing) {   // over the row, as `AskRow`'s are
            answers.padding(.horizontal, Metrics.inset).padding(.bottom, Metrics.gapWide).disabled(sent)
        }
    }

    private var answers: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Metrics.gapWide) { buttons }
            VStack(alignment: .trailing, spacing: Metrics.gap) { buttons }
        }
        .padding(.top, Metrics.gap)
    }

    @ViewBuilder private var buttons: some View {
        let session = session, app = app, passed = session.limitHit?.resetAt.map { $0 <= Date() } ?? false
        if let later = LimitStop.laterTitle(session), passed || session.status != .paused {
            Button(later) { act { await LimitStop.continueLater(session, app) } }.fixedSize()
        }
        if let taker = LimitStop.pick(LimitStop.takers(for: session, app)) {
            Button(LimitStop.handOffTitle(taker)) {
                act {
                    let method = SessionHandoff(
                        id: session.id, agent: taker.id, full: false, prompt: SessionHandoff.goOn, draft: false)
                    guard let next = await app.call(method) else { return false }
                    app.upsert(next)
                    return true
                }
            }
            .buttonStyle(.borderedProminent).fixedSize()
        }
    }
}

/// A chat that finished today: bold until it is looked at, what it changed or its pull request, and its last words.
struct FinishedRow: View {
    let card: OverviewCard, app: AppModel
    private var s: Session { card.session }

    var body: some View {
        NowRow(session: s, app: app) {
            NowTitle(
                name: s.displayTitle, weight: s.isNews ? .news : .regular, ink: .primary,
                place: Self.place(card.project, card.branch)
            ) {
                HStack(alignment: .firstTextBaseline, spacing: Metrics.gapTight) {
                    if let pr = card.pr {
                        Text(verbatim: "#\(pr.number)")
                        if pr.state == "OPEN", let check = CheckMark.State(pr.checks) {
                            // A drawn mark has no baseline of its own.
                            CheckIcon(check).frame(width: Metrics.mark, height: Metrics.mark)
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - Metrics.lineGap }
                        }
                        Text(verbatim: "·")
                    } else if card.added + card.removed > 0 {
                        Text(verbatim: "+\(card.added)").foregroundStyle(Color.textGreen)
                        Text(verbatim: "−\(card.removed)").foregroundStyle(Color.textRed)
                        Text(verbatim: "·")
                    }
                    Text(shortAgo(s.since))
                }
                .fixedSize()
            }
            if !says.isEmpty {
                Text(verbatim: says).font(.ui(TextSize.row)).foregroundStyle(.secondary).lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
    }

    private var says: String {
        s.limitHit.map { String(localized: "Limit · \($0.resets ?? "")") } ?? s.summary
    }

    /// "webshop · emails": a branch that is the project's main one says nothing.
    static func place(_ project: String, _ branch: String?) -> String {
        [project, branch ?? ""].filter { !$0.isEmpty && !["main", "master"].contains($0) }.joined(separator: " · ")
    }
}

/// A chat at work, in one quiet line: the step of its plan, or what it runs now, and what it has cost so far when the
/// API is paid for it. One set to go on at its limit's reset says when, and a right-click takes that back.
struct WorkingRow: View {
    let card: OverviewCard, app: AppModel
    var dollars = 0.0
    private var s: Session { card.session }
    private var continues: String? {
        LimitStop.continues(s).map { String(localized: "Continues at \(LimitStop.clock($0))") }
    }

    var body: some View {
        NowRow(session: s, app: app) {
            NowTitle(name: s.displayTitle, ink: .secondary, place: card.project) {
                HStack(spacing: Metrics.gapWide) {
                    HStack(spacing: Metrics.gapTight) {
                        let does = continues ?? s.planWords ?? s.running ?? s.stepWords ?? ""
                        Text(verbatim: does)
                        if dollars > 0 {
                            Text(verbatim: (does.isEmpty ? "" : "· ") + OverviewSpent.money(dollars)).fixedSize()
                        }
                    }
                    Text(shortAgo(s.since)).fixedSize()
                }
            }
        }
        .contextMenu {
            if s.continueAt != nil {
                Button(String(localized: "Cancel")) {
                    Task { await app.call(SessionContinueAt(id: s.id, at: nil)) }
                }
            }
        }
    }
}
