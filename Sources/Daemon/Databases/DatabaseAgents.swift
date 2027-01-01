import Core
import CoreDatabases
import Foundation
import os

/// Which chats work with databases now, and which the user let change them without asking. It is all in memory, so a
/// kelpd that restarts asks again.
final class DatabaseAgents: Sendable {
    private let all = OSAllocatedUnfairLock(initialState: [String: AgentDatabases]())
    private let watches: Watches
    init(watches: Watches) { self.watches = watches }

    var event: AgentDatabasesEvent {
        AgentDatabasesEvent(agents: all.withLock { $0.values.sorted { $0.session < $1.session } })
    }
    func allowsAll(_ session: String?) -> Bool {
        session.map { id in all.withLock { $0[id]?.allowsAll == true } } ?? false
    }

    /// Changes what is known of `session`, and forgets it when nothing is left to say.
    private func change(_ session: String, _ body: @Sendable (inout AgentDatabases) -> Void) {
        let changed = all.withLock { all in
            let was = all[session]
            var now = was ?? AgentDatabases(session: session)
            body(&now)
            all[session] = now.places.isEmpty && !now.allowsAll ? nil : now
            return all[session] != was
        }
        if changed { watches.touched(.init(topic: .agentDatabases, key: ""), tag: UUID().uuidString) }
    }

    /// Counts one more (or, with -1, one less) statement of `run`'s chat that runs on its database now.
    func running(_ run: DatabaseRun, in worktreeId: String, _ by: Int) {
        guard let session = run.session else { return }
        change(session) { $0.at(worktreeId, run.database) { $0.running = max(0, $0.running + by) } }
    }

    /// Adds a statement that ran to what its chat did.
    func did(_ run: DatabaseRun, in worktreeId: String, _ step: AgentDatabases.Step) {
        guard let session = run.session else { return }
        change(session) {
            $0.at(worktreeId, run.database) { place in
                if step.kind == .reads { place.reads += 1 } else { place.changes += 1 }
                place.steps = Array(([step] + place.steps).prefix(AgentDatabases.keptSteps))
            }
        }
    }

    func allow(_ session: String, _ on: Bool) {
        change(session) {
            $0.allowsAll = on
            if !on { $0.places.removeAll { $0.running == 0 && $0.steps.isEmpty } }   // kept only for Allow All
        }
    }

    /// Follows the chats' records. What a chat did goes when its turn ends (what still runs stays), and all of it,
    /// Allow All included, when the chat is closed. While Allow All holds, the last database stays, for the panel to
    /// say it there.
    func heard(_ session: Session, closed: Bool) {
        guard all.withLock({ $0[session.id] != nil }) else { return }
        if closed || session.status == .exited {
            change(session.id) { $0 = AgentDatabases(session: $0.session) }
        } else if ![.working, .waiting].contains(session.status) {
            change(session.id) { agent in
                let last = agent.allowsAll ? agent.places.first?.database : nil
                agent.places.removeAll { $0.running == 0 && $0.database != last }
                for i in agent.places.indices { (agent.places[i].reads, agent.places[i].changes) = (0, 0) }
                for i in agent.places.indices { agent.places[i].steps = [] }
            }
        }
    }
}

extension AgentDatabases {
    /// Changes the chat's place at that database, which becomes its latest.
    fileprivate mutating func at(_ worktreeId: String, _ database: String, _ body: (inout Place) -> Void) {
        let index = places.firstIndex { $0.worktreeId == worktreeId && $0.database == database }
        var place = index.map { places.remove(at: $0) } ?? Place(worktreeId: worktreeId, database: database, at: Date())
        place.at = Date()
        body(&place)
        places.insert(place, at: 0)
    }
}

extension Databases {
    /// Allows every change `session` asks for from now on, with those that wait, or ends that (`DatabaseAllowAll`).
    func allowAll(_ session: String, _ on: Bool, shown: String?) -> Bool {
        guard on else {
            agents.allow(session, false)
            return true
        }
        guard live[session] != nil, let first = asking(session).first(where: { $0.id == shown }),
            permissions.answerKelp(session, question: nil, "allow", run: first.id)
        else { return false }
        agents.allow(session, true)
        // Read after the switch is on: a change that isn't listed by now sees it (`answered`).
        for run in asking(session) where run.id != first.id {
            permissions.answerKelp(session, question: nil, "allow", run: run.id)
        }
        return true
    }
}
