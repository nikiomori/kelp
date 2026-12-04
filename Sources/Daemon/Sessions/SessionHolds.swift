import Core
import Foundation
import os

/// The sessions whose tab was just closed, kept running out of sight for a minute so Undo brings back the same process
/// (`session.hold`, `session.unhold`). A held session isn't listed, and its changes reach no window, phone or extension
/// (`Sessions.said`), so it neither shows nor notifies. Past the minute it ends as `session.kill` ends it (`whenOver`,
/// which the daemon sets).
/// Limit: a hold lives in the daemon's memory. A daemon that restarts during the minute forgets it, and the session
/// goes on running as if Undo had been chosen: its row shows again, its tab stays closed.
final class SessionHolds: Sendable {
    /// How long a closed session waits for Undo. Tests shorten it.
    let wait = OSAllocatedUnfairLock(initialState: 60.0)
    private let held = OSAllocatedUnfairLock<[String: UUID]>(initialState: [:])
    private let over = OSAllocatedUnfairLock<(@Sendable (String) -> Void)?>(initialState: nil)
    func whenOver(_ end: @escaping @Sendable (String) -> Void) { over.withLock { $0 = end } }

    func contains(_ id: String) -> Bool { held.withLock { $0[id] != nil } }

    /// Holds `id` for the wait. Holding a held session again starts its wait over.
    func start(_ id: String) {
        let token = UUID()
        held.withLock { $0[id] = token }
        DispatchQueue.global().asyncAfter(deadline: .now() + wait.withLock { $0 }) { [weak self] in
            guard let self, end(id, token: token) else { return }
            over.withLock { $0 }?(id)
        }
    }

    /// Ends the hold of `id` (only the hold `token` names, when given) and says whether there was one.
    func end(_ id: String, token: UUID? = nil) -> Bool {
        held.withLock { held in
            guard let now = held[id], token == nil || now == token else { return false }
            held[id] = nil
            return true
        }
    }

    /// Whether a change of `session` stays untold. An ended session's isn't: its hold is over with it, and every window
    /// hears that it ended, as after a kill.
    func hides(_ session: Session) -> Bool {
        guard session.status == .exited else { return contains(session.id) }
        _ = end(session.id)
        return false
    }
}

/// What holding a closed session takes: the running sessions, their records, and the windows to tell when one is back.
struct Holding: Sendable {
    let live: SessionTable, store: Store, clients: Clients
    init(_ live: SessionTable, _ store: Store, _ clients: Clients) {
        self.live = live
        self.store = store
        self.clients = clients
    }

    /// The session's record as it is now, unless it ended.
    func running(_ id: String) throws -> Session? {
        guard let record = try live[id]?.snapshot ?? store.session(id), record.status != .exited else { return nil }
        return record
    }
}

extension SessionHold: Handled {
    var fence: Fence { Fence(actsOn: id) }
    func handle(_ holding: Holding) throws -> Done {
        guard let record = try holding.running(id) else { return Done() }   // nothing runs that could come back
        holding.live.holds.start(id)
        if record.isAgent, record.status == .working {
            holding.live[id]?.write(Data("\u{1B}".utf8))   // Esc, as typed: the turn stops, the conversation stays
        }
        return Done()
    }
}

extension SessionKill {
    /// Ends a held session whose minute is over, as a kill ends it (`SessionHolds.whenOver`, which the daemon sets).
    static func endHeld(_ id: String, _ sessions: Sessions?) {
        guard let sessions else { return }
        do { _ = try SessionKill(id: id).handle(sessions) } catch {
            Log.session.error("couldn't end held session \(id, privacy: .public): \(error)")
        }
    }
}

extension SessionUnhold: Handled {
    func handle(_ holding: Holding) throws -> Session? {
        guard holding.live.holds.end(id), let record = try holding.running(id) else { return nil }
        holding.clients.notify(record)   // its changes meanwhile were saved but not told
        return record
    }
}
