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

extension Session {
    /// Its title on Now's rows, where Overview's chat goes by the page's name.
    fileprivate var nameOnNow: String {
        role == .overview ? String(localized: "Agents Overview") : displayTitle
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
        let ask = OverviewAsk(session.summary), routine = RoutineAsk(session.summary)
        // What Overview wants to come back to: its place stands beside the name and its times in the question.
        let plan = session.role == .overview ? routine : nil
        NowRow(session: session, app: app) {
            NowTitle(
                name: session.nameOnNow,
                weight: .semibold, ink: session.shownStatus == .error ? .textRed : .textOrange,
                place: ask?.project ?? plan?.place ?? project
            ) {
                Text(shortAgo(session.since)).fixedSize()
            }
            let (says, asked) =
                kind == .permission
                ? StripModel.permission(session.summary)
                : (session.summary.isEmpty ? session.statusWords : session.summary, nil)
            let detail = ask?.what ?? asked   // its project is beside the title
            Text(verbatim: plan.map(Self.asks) ?? says).font(.ui(TextSize.body))
                .fixedSize(horizontal: false, vertical: true)
            if let routine {
                RoutineAsked(ask: routine, named: plan == nil).padding(.top, Metrics.gapTight)
            } else if let detail {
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

    /// "Allow this routine? Weekdays at 9:00, on your Claude Code plan."
    static func asks(_ plan: RoutineAsk) -> String {
        String(localized: "Allow this routine? \(plan.when), on your \(plan.agent) plan.")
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
        Button(StripModel.deny(session.summary)) { answer("deny") }.fixedSize()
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

/// A chat whose followed pull request waits for the user (`PRFollow`): green, it asks once whether to merge it. Not Now
/// and Stop Following end the following, and the pull request stays open.
struct FollowRow: View {
    let session: Session, follow: PRFollow, app: AppModel, project: String?
    /// Whether an answer has been given and the row hasn't moved yet.
    let sent: Bool
    let act: (@escaping @MainActor () async -> Bool) -> Void

    var body: some View {
        NowRow(session: session, app: app) {
            NowTitle(name: session.displayTitle, weight: .semibold, ink: .textOrange, place: project) {
                Text(shortAgo(follow.since)).fixedSize()
            }
            Text(verbatim: session.followWords ?? "").font(.ui(TextSize.body))
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: "#\(follow.number) \(follow.title) → \(follow.base)").font(.uiMono(TextSize.row))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Metrics.gapWide).padding(.vertical, Metrics.gap)
                .frame(maxWidth: .infinity, alignment: .leading).groupCard()
                .padding(.top, Metrics.gapTight)
            answers.hidden().accessibilityHidden(true)   // the room of those over the row
        }
        .overlay(alignment: .bottomTrailing) {   // over the row, as `AskRow`'s are
            answers.padding(.horizontal, Metrics.inset).padding(.bottom, Metrics.gapWide).disabled(sent)
        }
    }

    private var answers: some View {
        HStack(spacing: Metrics.gapWide) {
            let id = session.id, app = app
            Button(follow.state == .ready ? String(localized: "Not Now") : String(localized: "Stop Following")) {
                act { await app.call(SessionFollow(id: id, on: false)) != nil }
            }
            if follow.state == .ready, let workspace = session.worktreeId {
                let merge = GitHubPRMerge(worktreeId: workspace, pr: follow.number, method: "squash", head: follow.head)
                Button(String(localized: "Merge")) {
                    act {
                        guard await app.call(merge) != nil else { return false }
                        return await app.call(SessionFollow(id: id, on: false)) != nil
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .fixedSize()
        .padding(.top, Metrics.gap)
    }
}

/// A chat that finished today: bold until it is looked at, what it changed or its pull request, and its last words.
struct FinishedRow: View {
    let card: OverviewCard, app: AppModel
    private var s: Session { card.session }

    var body: some View {
        NowRow(session: s, app: app) {
            NowTitle(
                name: s.nameOnNow, weight: s.isNews ? .news : .regular, ink: .primary,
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
            if follows { follow.hidden().accessibilityHidden(true) }   // the room of the one over the row
        }
        .overlay(alignment: .bottomTrailing) {   // over the row, as `AskRow`'s are
            if follows { follow.padding(.horizontal, Metrics.inset).padding(.bottom, Metrics.gapWide) }
        }
    }

    private var follow: some View {
        Button(String(localized: "Follow to Merge")) {
            Task { await app.call(SessionFollow(id: s.id)) }
        }
        .fixedSize().padding(.top, Metrics.gap)
        .help(String(localized: "Kelp gives this chat each failed check, and asks you once it can be merged."))
    }

    /// Whether the row offers to see its pull request through: open on GitHub, no draft, and no other chat's already.
    private var follows: Bool { Self.follows(card, app.sessions) }
    static func follows(_ card: OverviewCard, _ chats: [Session]) -> Bool {
        guard let pr = card.pr, pr.state == "OPEN", !pr.isDraft, pr.url.contains("/pull/"), card.session.isAgent
        else { return false }
        return !chats.contains { $0.follow?.url == pr.url && $0.status != .exited }
    }

    private var says: String { Self.says(card) }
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

/// A chat at work, in one quiet line: the step of its plan, or what it runs now, and what it has cost so far when the
/// API is paid for it. One set to go on at its limit's reset says when, one whose pull request kelpd sees
/// through says how that goes, and a right-click ends either.
struct WorkingRow: View {
    let card: OverviewCard, app: AppModel
    var dollars = 0.0
    private var s: Session { card.session }
    private var continues: String? {
        LimitStop.continues(s).map { String(localized: "Continues at \(LimitStop.clock($0))") }
    }

    var body: some View {
        NowRow(session: s, app: app) {
            NowTitle(
                name: s.displayTitle, ink: .secondary,
                place: s.follow == nil ? card.project : FinishedRow.place(card.project, card.branch)
            ) {
                HStack(spacing: Metrics.gapWide) {
                    HStack(spacing: Metrics.gapTight) {
                        let does = continues ?? s.followLine ?? s.planWords ?? s.running ?? s.stepWords ?? ""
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
            if s.followed {
                Button(String(localized: "Stop Following")) {
                    Task { await app.call(SessionFollow(id: s.id, on: false)) }
                }
            }
            if s.continueAt != nil {
                Button(String(localized: "Cancel")) {
                    Task { await app.call(SessionContinueAt(id: s.id, at: nil)) }
                }
            }
        }
    }
}
