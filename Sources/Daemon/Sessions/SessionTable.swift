import Core
import Foundation
import os

/// The sessions whose program runs now, by id, and where every other session is in its life (`phase`). Paused and ended
/// sessions are only in the store.
final class SessionTable: Sendable {
    /// Where a session is in its life: what decides whether input may wake it.
    enum Phase: Equatable, Sendable {
        /// The program runs, and the session is in the table.
        case running
        /// Out of the table, with its program stopping for an idle pause (`letGo`). Input waits for the pause, then
        /// wakes it.
        case lettingGo
        /// Not running, and a wake brings it back. `saved` is false when the pause couldn't be written (a full disk),
        /// so the record says otherwise, though nothing runs all the same.
        case paused(saved: Bool)
        /// Not running, and nothing brings it back: it ended (or its record says it ran, and no program does).
        case ended
        /// No record.
        case deleted
    }

    private struct State {
        var live: [String: LiveSession] = [:], closed = false
        /// What the store can't tell: `lettingGo`, and `paused(saved: false)`.
        var held: [String: Phase] = [:]
        /// Each session's trail, also once it left the table: its last lines may still be on their way to the file, and
        /// a hook that comes late goes after them.
        var trails: [String: StatusTrail] = [:]
    }
    private let table = OSAllocatedUnfairLock(initialState: State())
    /// The sessions whose tab was closed, running out of sight until Undo or their minute is over (SessionHolds.swift).
    let holds = SessionHolds()
    /// Called when the table goes from no session to one, so the daemon's ticker speeds up again (`Daemon.pace`).
    private let firstAdded = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(initialState: nil)
    func whenFirstAdded(_ tell: @escaping @Sendable () -> Void) { firstAdded.withLock { $0 = tell } }

    subscript(id: String) -> LiveSession? { table.withLock { $0.live[id] } }
    var all: [LiveSession] { table.withLock { Array($0.live.values) } }
    /// Adds a running session. It is refused once the daemon is stopping (`close`), because a session started then
    /// would outlive it, running with nobody to pause it.
    func add(_ ls: LiveSession) throws {
        let first = try table.withLock { state in
            guard !state.closed else { throw RPCError.internalError("Kelp's background service is stopping") }
            let id = ls.snapshot.id
            defer { (state.live[id], state.trails[id]) = (ls, ls.trail) }
            return state.live.isEmpty
        }
        if first { firstAdded.withLock { $0 }?() }
    }
    /// Closes the table to new sessions and returns what runs, for the daemon to pause as it stops.
    func close() -> [LiveSession] {
        table.withLock {
            $0.closed = true
            return Array($0.live.values)
        }
    }
    /// Takes `id` out of the table (paused, deleted) and returns what was there.
    func remove(_ id: String) -> LiveSession? { table.withLock { $0.live.removeValue(forKey: id) } }
    /// Takes `ls` out only if it is still the one there.
    func remove(_ ls: LiveSession) -> Bool {
        table.withLock { state in
            let id = ls.snapshot.id
            guard state.live[id] === ls else { return false }
            state.live[id] = nil
            return true
        }
    }

    /// `remove(_:)` for an idle pause, when `ok` says so (checked under the same lock): takes the session out and marks
    /// it `lettingGo` in one step, so input never finds it in neither place.
    func letGo(_ ls: LiveSession, if ok: (LiveSession) -> Bool) -> Bool {
        table.withLockUnchecked { state in
            let id = ls.snapshot.id
            guard state.live[id] === ls, ok(ls) else { return false }
            state.live[id] = nil
            state.held[id] = .lettingGo
            return true
        }
    }

    /// Ends the idle pause. The record now says paused (or `saved` says it couldn't be written).
    func letGone(_ id: String) { table.withLock { if $0.held[id] == .lettingGo { $0.held[id] = nil } } }

    /// Notes a record of `id` that was saved (`written`) or not, and says paused or not. A pause that couldn't be saved
    /// still counts as a pause here.
    func saved(_ id: String, paused: Bool, written: Bool) {
        table.withLock { state in
            if paused && !written {
                state.held[id] = .paused(saved: false)
            } else if state.held[id] != .lettingGo {
                state.held[id] = nil   // a status saved while it lets go is one queued before the pause
            }
        }
    }

    /// Forgets a deleted session, so nothing of it is kept here.
    func forget(_ id: String) { table.withLock { ($0.held[id], $0.trails[id]) = (nil, nil) } }

    /// The trail of a session that runs or ran since the daemon started.
    func trail(_ id: String) -> StatusTrail? { table.withLock { $0.trails[id] } }

    /// Where `id` is now. `record` reads its record, only when it isn't running (and not under this lock).
    func phase(_ id: String, record: () throws -> Session?) rethrows -> Phase {
        let (running, held) = table.withLock { ($0.live[id] != nil, $0.held[id]) }
        if running { return .running }
        guard let record = try record() else { return .deleted }
        if let held { return held }
        return record.status == .paused ? .paused(saved: true) : .ended
    }
}
