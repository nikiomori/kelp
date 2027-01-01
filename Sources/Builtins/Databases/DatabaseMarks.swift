// What an agent's work with databases shows outside the Databases panel: a mark on its tab and its row, a section in
// its card, and the glow of the database's tab.
import AppKit
import Core
import CoreDatabases
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

extension AgentDatabasesEvent: Pushed {
    package var key: String { "" }
    package static var forgottenWith: WatchTopic? { .agentDatabases }
}

/// Follows which agents work with databases now (`AgentDatabasesEvent`). A database is lit for `litFor` seconds after
/// an agent's last statement there: most take a few milliseconds, and a light for each would blink. The app has one.
@MainActor
@Observable
final class AgentsAtDatabases {
    static func of(_ app: AppModel) -> AgentsAtDatabases { app.part { AgentsAtDatabases(app: app) } }

    /// How long a database stays lit after a statement, as an agent's page does after an action.
    static let litFor: TimeInterval = 10

    struct Spot: Hashable { let session: String, worktree: String, database: String }
    /// Where an agent works now, or did in the last `litFor` seconds.
    private(set) var lit: Set<Spot> = []
    @ObservationIgnored private var dimming: Task<Void, any Error>?
    @ObservationIgnored private var watched: Watched?
    @ObservationIgnored private unowned let app: AppModel

    init(app: AppModel) { self.app = app }

    /// Starts following them, once, as Kelp starts.
    func follow() {
        watched = Watched(.agentDatabases, in: app)
        watched?.key = ""
        track(owner: self) { [app] in
            app.latest(AgentDatabasesEvent.self)?.agents ?? []
        } changed: { [weak self] _ in
            self?.light()
        }
    }

    private var agents: [AgentDatabases] { app.latest(AgentDatabasesEvent.self)?.agents ?? [] }

    /// Lights the databases worked with lately, and comes back when the next one goes dark.
    private func light() {
        let (now, next) = Self.lit(agents, at: Date())
        if now != lit { lit = now }
        dimming?.cancel()
        dimming = next.map { wait in
            Task { [weak self] in
                try await Task.sleep(for: .seconds(wait))   // newer news cancels it
                self?.light()
            }
        }
    }

    /// What is lit at `date`, and in how many seconds the first of it goes dark (nil when nothing does by itself: a
    /// statement that still runs stays lit).
    static func lit(_ agents: [AgentDatabases], at date: Date) -> (Set<Spot>, TimeInterval?) {
        var lit: Set<Spot> = [], next: TimeInterval?
        for agent in agents {
            for place in agent.places {
                let left = litFor - date.timeIntervalSince(place.at)
                guard place.running > 0 || left > 0 else { continue }
                lit.insert(Spot(session: agent.session, worktree: place.worktreeId, database: place.database))
                if place.running == 0 { next = min(next ?? left, left) }
            }
        }
        return (lit, next)
    }

    /// What the mark of a chat says: whether it works with a database now, and whether it changes them without asking.
    struct Mark: Equatable { let lit: Bool, allowsAll: Bool, place: AgentDatabases.Place? }

    /// Returns a chat's mark: from its first statement until its turn ends, and for as long as Allow All holds.
    func mark(_ session: String) -> Mark? {
        guard let agent = agents.first(where: { $0.session == session }) else { return nil }
        let lit = lit.contains { $0.session == session }
        let inTurn = [.working, .waiting].contains(app.session(session)?.status)
        guard lit || agent.allowsAll || (inTurn && !agent.places.isEmpty) else { return nil }
        return Mark(lit: lit, allowsAll: agent.allowsAll, place: agent.places.first)
    }

    /// The chats that work now with the database `name` of `worktree`.
    func working(at name: String, in worktree: String) -> [Session] {
        lit.filter { $0.database == name && $0.worktree == worktree }.map(\.session).sorted().compactMap(app.session)
    }

    /// The chats that change databases without asking, by the database of `worktree` they worked with last.
    func allowed(in worktree: String) -> [String: [String]] {
        let here = agents.filter {
            $0.allowsAll && $0.places.first?.worktreeId == worktree && app.session($0.session) != nil
        }
        return Dictionary(grouping: here) { $0.places.first?.database ?? "" }.mapValues { $0.map(\.session) }
    }

    /// Ends Allow All for a chat.
    func askAgain(_ session: String) {
        Task { _ = await app.call(DatabaseAllowAll(session: session, on: false)) }
    }
}

@MainActor
enum DatabaseMarks {
    /// Returns the database mark of an agent: on its tab, and on its row beside its other marks. It is lit in the
    /// agent's colour while it works with a database, grey for the rest of the turn, and has a check while its changes
    /// go through without asking. A click shows what it ran.
    static func row(_ row: SidebarItem.Kind, _ app: AppModel) -> [RowMark] {
        guard case .agent(let sid) = row, let mark = AgentsAtDatabases.of(app).mark(sid) else { return [] }
        let color = app.catalog.vivid(app.session(sid)?.agent), name = mark.place?.database ?? ""
        let doing =
            mark.lit ? String(localized: "Works with \(name)") : String(localized: "Worked with \(name)")
        let tip = [name.isEmpty ? nil : doing, mark.allowsAll ? String(localized: "Changes rows without asking") : nil]
            .compactMap { $0 }.joined(separator: " · ")
        let open: @MainActor () -> Void = { DatabasesPanel.show(sid, in: mark.place?.worktreeId, app) }
        let tint = mark.lit ? color : .secondaryLabelColor
        return [
            RowMark(.tab, symbol: DatabaseLook.symbol, tint: tint, tip: tip, checked: mark.allowsAll, open: open),
            RowMark(
                .button, symbol: DatabaseLook.symbol, tint: tint, glow: mark.lit ? color : nil, tip: tip, open: open)
        ]
    }

    /// The glow of a database's tab: the colour of an agent that works with it now.
    static func glow(_ uri: String, _ app: AppModel) -> NSColor? {
        guard let address = DatabaseURI(uri) else { return nil }
        return AgentsAtDatabases.of(app).working(at: address.name, in: address.worktree).first.map {
            app.catalog.vivid($0.agent)
        }
    }

    static func card(_ session: Session, _ app: AppModel) -> AnyView? {
        guard let mark = AgentsAtDatabases.of(app).mark(session.id) else { return nil }
        return AnyView(
            AgentDatabaseCard(mark: mark, color: app.catalog.vivid(session.agent)) {
                AgentsAtDatabases.of(app).askAgain(session.id)
            })
    }
}

/// The part of an agent's card about the database it works with: how much it read and changed there this turn, that its
/// changes go through without asking (with Ask Again), and its last steps.
struct AgentDatabaseCard: View {
    let mark: AgentsAtDatabases.Mark, color: NSColor
    let askAgain: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.gap) {
            if let place = mark.place {
                HStack(spacing: Metrics.gap) {
                    Image(systemName: DatabaseLook.symbol).font(.symbol(Metrics.iconSmall))
                        .foregroundStyle(mark.lit ? Color(nsColor: color) : .secondary)
                        .accessibilityHidden(true)
                    Text(place.database).font(.ui(TextSize.row, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: Metrics.gapWide)
                    Text(Self.counts(place)).font(.ui(TextSize.caption).monospacedDigit()).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            if mark.allowsAll {
                HStack(spacing: Metrics.gap) {
                    Text("Changes rows without asking").font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Metrics.gapWide)
                    Button("Ask Again", action: askAgain).controlSize(.small)
                }
            }
            ForEach(Array((mark.place?.steps ?? []).enumerated()), id: \.offset) { _, step in
                HStack(spacing: Metrics.gap) {
                    Text(Self.words(step)).font(.ui(TextSize.caption)).lineLimit(1)
                    Spacer(minLength: Metrics.gapWide)
                    Text(shortAgo(step.at)).font(.ui(TextSize.caption).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// "12 reads · 1 change"; what there was none of is left out.
    static func counts(_ place: AgentDatabases.Place) -> String {
        let reads = place.reads == 1 ? String(localized: "1 read") : String(localized: "\(place.reads) reads")
        let changes = place.changes == 1 ? String(localized: "1 change") : String(localized: "\(place.changes) changes")
        return [place.reads > 0 ? reads : nil, place.changes > 0 ? changes : nil].compactMap { $0 }
            .joined(separator: " · ")
    }

    /// "reads orders", "changes 3 rows of orders": what a step did, as far as its statement says.
    static func words(_ step: AgentDatabases.Step) -> String {
        switch (step.kind, step.table, step.rows) {
        case (.reads, let table?, _): String(localized: "reads \(table)")
        case (.reads, nil, _): String(localized: "reads")
        case (.changes, let table?, 1?): String(localized: "changes 1 row of \(table)")
        case (.changes, let table?, let rows?): String(localized: "changes \(rows) rows of \(table)")
        case (.changes, let table?, nil): String(localized: "changes \(table)")
        case (.changes, nil, 1?): String(localized: "changes 1 row")
        case (.changes, nil, let rows?) where rows > 0: String(localized: "changes \(rows) rows")
        case (.changes, nil, _): String(localized: "changes the database")
        }
    }
}
