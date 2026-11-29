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
        (card.popover.contentViewController as? NSHostingController<SummaryCardView>)?.rootView = view(kind, counts)
    }

    func close() { card.close() }

    private func show(_ segment: SummarySegment, _ counts: SummaryCounts) {
        guard segment.window != nil, !counts[segment.kind].isEmpty else { return close() }
        let host = NSHostingController(rootView: view(segment.kind, counts))
        host.sizingOptions = .preferredContentSize
        card.show(host, relativeTo: segment.bounds, of: segment, edge: .minY)
        kind = segment.kind
        changed()
    }

    private func view(_ kind: SummaryKind, _ counts: SummaryCounts) -> SummaryCardView {
        SummaryCardView(
            heading: Self.heading(kind), rows: counts[kind].map { row($0, kind) },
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

    private func row(_ session: Session, _ kind: SummaryKind) -> SummaryCardView.Row {
        let place = app.worktree(session.worktreeId).flatMap { app.projectName($0.repoId) }
        let now: String
        switch kind {
        case .working:
            let subagents = session.runningSubagents.count
            now =
                session.running.map { String(localized: "Running \($0)") }
                ?? (subagents > 0 ? String(localized: "\(subagents) subagents") : nil)
                ?? (session.summary.isEmpty ? session.statusWords : session.summary)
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
            id: session.id, icon: app.catalog.icon(session.agent, size: Metrics.tileRow),
            title: app.catalog.displayName(session),
            line: [place, now].compactMap { $0 }.joined(separator: " · "),
            time: kind == .limit ? "" : shortAgo(SummaryCounts.since(session, kind)))
    }
}

struct SummaryCardView: View {
    struct Row: Identifiable {
        let id: String
        let icon: NSImage?
        let title: String, line: String, time: String
    }
    let heading: String
    let rows: [Row]
    let foot: String
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.lineGap) {
            Text(heading).font(.ui(TextSize.caption, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.bottom, Metrics.gapTight)
            ForEach(rows) { row in
                Button {
                    open(row.id)
                } label: {
                    line(row)
                }.buttonStyle(PointerButtonStyle(flush: true))   // its words on the column's edge, its plate past it
            }
            Divider().padding(.vertical, Metrics.gapTight)
            Text(foot).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
        }
        .frame(width: Metrics.popoverWidth)   // the text column, as HelpMark's
        .padding(Metrics.inset)
    }

    private func line(_ row: Row) -> some View {
        HStack(alignment: .top, spacing: Metrics.gapWide) {
            if let icon = row.icon { Image(nsImage: icon).padding(.top, 1) }
            VStack(alignment: .leading, spacing: Metrics.lineGap) {
                Text(row.title).font(.ui(TextSize.row)).lineLimit(1)
                Text(row.line).font(.ui(TextSize.caption)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Metrics.gapWide)
            Text(row.time).font(.ui(TextSize.caption).monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.vertical, Metrics.gapTight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
