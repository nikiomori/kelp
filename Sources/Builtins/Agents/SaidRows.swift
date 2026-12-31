import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// ⌘P's lines of what was said in any chat, also one that has no row in Kelp, under their own heading. ↩ opens the
/// chat with its find on the words. One without a row gets one, to read: its agent starts once it is written to.
@MainActor
final class SaidRows {
    private let app: AppModel
    private var isReading = false, asked = ""

    init(_ app: AppModel) { self.app = app }

    static func section(_ app: AppModel) -> QuickSection {
        let rows = SaidRows(app)
        return QuickSection("In Chats", isMore: { rows.isReading }) { await rows.found($0) }
    }

    func found(_ typed: String) async -> [QuickItem] {
        let query = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        // Asked again for the same words, it has shown what is read so far and waits for the rest.
        let isMore = isReading && query == asked
        (isReading, asked) = (false, query)
        guard let found = await app.quiet(ChatFind(query: query, whole: isMore)), query == asked else { return [] }
        isReading = found.isReading
        return found.chats.map { hit in
            QuickItem(
                hit.title.isEmpty ? app.catalog.name(hit.agent) : hit.title, detail: hit.id,
                image: app.catalog.icon(hit.agent, size: Metrics.iconMenu), note: Self.day(hit.at),
                line: hit.isUsers ? String(localized: "You: \(hit.line)") : hit.line,
                open: { [app] in Task { await Self.open(app, hit, query, split: false) } },
                split: { [app] in Task { await Self.open(app, hit, query, split: true) } })
        }
    }

    static func open(_ app: AppModel, _ hit: ChatHit, _ query: String, split: Bool) async {
        var session = hit.session.flatMap(app.session)
        if session == nil {
            session = await app.call(ChatOpen(agent: hit.agent, id: hit.id))
            session.map(app.upsert)
        }
        guard let session else { return }
        let uri = TabURI.session(session.id)
        if split {
            app.workbench.open(uri, split: .right, workspace: session.worktreeId)
        } else {
            if let workspace = session.worktreeId { app.workbench.show(workspace: workspace) }
            app.workbench.open(uri)
        }
        guard let tab = app.workbench.focusedContent as? SessionTab, tab.uri == uri else { return }
        tab.pane.findSaid(query)
    }

    /// The time today, "Yesterday", or the day, with its year once that is another.
    static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        if let before = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: before) {
            return String(localized: "Yesterday")
        }
        let isThisYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        let day = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return date.formatted(isThisYear ? day : day.year())
    }
}
