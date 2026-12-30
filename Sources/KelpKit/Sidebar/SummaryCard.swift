import AppKit
import Core
import DesignKit
import SwiftUI

/// The card under a count in the row above the projects, shown when the pointer rests on the count. It lists the chats
/// the count counts, each with its project, what it does now and for how long. A row opens its chat. The card comes
/// and goes as a row's hover card does.
@MainActor
final class SummaryCard {
    private let app: AppModel
    private let card = HoverPopover()
    /// The count whose card is up.
    private(set) var kind: SummaryKind?
    /// Called when the card opened or closed, so the rows it lists light up while it's there.
    var changed: () -> Void = {}

    init(app: AppModel) {
        self.app = app
        card.onClose = { [weak self] in
            guard let self, kind != nil else { return }
            kind = nil
            changed()
        }
    }

    /// Called when the pointer came onto a count (`segment`) or left it (nil). The card stays while the pointer is in
    /// it, because its rows are for clicking.
    func hover(_ segment: SummarySegment?, _ counts: SummaryCounts) {
        guard let segment else { return card.closeSoon(unlessInside: true) }
        card.open { [weak self, weak segment] in
            if let segment, segment.hovering { self?.show(segment, counts) }
        }
    }

    /// Updates the card when what it lists changed while it's up.
    func refresh(_ counts: SummaryCounts) {
        guard let kind, card.isShown else { return }
        guard !counts[kind].isEmpty else { return close() }
        let host = card.popover.contentViewController as? NSHostingController<HeldToTop<SummaryCardView>>
        host?.rootView.content = view(kind, counts)
    }

    func close() { card.close() }

    private func show(_ segment: SummarySegment, _ counts: SummaryCounts) {
        guard segment.window != nil, !counts[segment.kind].isEmpty else { return close() }
        card.show(
            Popover.host(view(segment.kind, counts)), relativeTo: segment.bounds, of: segment, edge: .minY)
        kind = segment.kind
        changed()
    }

    private func view(_ kind: SummaryKind, _ counts: SummaryCounts) -> SummaryCardView {
        SummaryCardView(
            heading: Self.heading(kind),
            rows: counts[kind].map { row($0, kind) },
            foot: String(localized: "Click: the next one")
        ) { [weak self] id in
            self?.close()
            self?.app.workbench.focus(session: id)
        }
    }

    private static func heading(_ kind: SummaryKind) -> String {
        switch kind {
        case .working: String(localized: "Working")
        case .limit: String(localized: "At a limit")
        case .quiet: String(localized: "No news")
        case .done: String(localized: "Done, not looked at")
        }
    }

    /// What a chat at work does.
    static func does(_ session: Session) -> String {
        let subagents = session.runningSubagents.count
        return session.failing?.words ?? session.running.map { String(localized: "Running \($0)") }
            ?? (subagents > 0 ? String(localized: "\(subagents) subagents") : nil)
            ?? (session.summary.isEmpty ? session.statusWords : session.summary)
    }

    private func row(_ session: Session, _ kind: SummaryKind) -> SummaryCardView.Row {
        let now: String
        switch kind {
        case .working: now = Self.does(session)
        case .limit:
            let line = app.extensions.all.plans?.rowLine(session).map { "\($0.word) \($0.text)" }
            now = line ?? String(localized: "At its limit")
        case .quiet:
            now = String(
                localized: "No news for \(shortSpan(Date().timeIntervalSince(SummaryCounts.since(session, kind))))")
        case .done:
            now = session.summary.isEmpty ? session.statusWords : session.summary
        }
        return SummaryCardView.Row(
            session, app, now: now, time: kind == .limit ? "" : shortAgo(SummaryCounts.since(session, kind)),
            profile: app.arrangement.otherProfile(of: session))
    }
}

/// A list of chats under a heading, in the card of a count (`SummaryCard`) or of a profile (`ProfileCard`).
struct SummaryCardView: View {
    struct Row: Identifiable {
        let id: String
        let icon: NSImage?
        let title: String, line: String, time: String
        /// The profile whose icon the row ends with: the chat's, when the sidebar lists another one's projects.
        let profile: Profile?

        /// The row of `session`: its name, then its project and what it does or says `now`.
        @MainActor init(_ session: Session, _ app: AppModel, now: String, time: String, profile: Profile? = nil) {
            id = session.id
            icon = app.catalog.icon(session.agent, size: Metrics.tileRow)
            title = app.catalog.displayName(session)
            let place = app.worktree(session.worktreeId).flatMap { app.projectName($0.repoId) }
            line = [place, now].compactMap { $0 }.joined(separator: " · ")
            self.time = time
            self.profile = profile
        }
    }
    let heading: String
    /// The profile the card is about, its icon before the heading.
    var profile: Profile?
    let rows: [Row]
    var foot: String?
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.lineGap) {
            HStack(spacing: Metrics.gap) {
                if let profile { mark(profile).accessibilityHidden(true) }   // the heading is its name
                Text(heading).sectionTitle()
            }
            .padding(.bottom, Metrics.gapTight)
            ForEach(rows) { row in
                Button {
                    open(row.id)
                } label: {
                    line(row)
                }.buttonStyle(PointerButtonStyle(flush: true))   // its words on the column's edge, its plate past it
            }
            if let foot {
                Divider().padding(.vertical, Metrics.gapTight)
                Text(foot).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
            }
        }
        .frame(width: Metrics.popoverWidth)   // the text column, as HelpMark's
        .padding(Metrics.inset)
    }

    /// A profile's icon in its colour, as the sidebar's foot shows it.
    private func mark(_ profile: Profile) -> some View {
        Image(nsImage: profile.glyph).renderingMode(.template).foregroundStyle(Color(nsColor: profile.hue.color))
    }

    private func line(_ row: Row) -> some View {
        HStack(alignment: .top, spacing: Metrics.gapWide) {
            if let icon = row.icon { Image(nsImage: icon).padding(.top, 1) }
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text(row.title).font(.ui(TextSize.row)).lineLimit(1)
                Text(row.line).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Metrics.gapWide)
            if let profile = row.profile {
                mark(profile).accessibilityLabel(String(localized: "Profile: \(profile.title)"))
            }
            Text(row.time).font(.ui(TextSize.caption).monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.vertical, Metrics.gapTight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
