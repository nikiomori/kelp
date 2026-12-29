import Agents
import Core
import Foundation
import os

/// Whether an agent's screen says that its request to the model fails (`FailingRequest`), for who watches its chat.
final class FailingOnScreen: Sendable {
    private struct Kept {
        var turn: Date?, read = 0, looked = Date.distantPast
        /// What the line said, in how many seconds the request is sent again by its words, when it last stood there,
        /// and what the agent had said by then.
        var failing: ConversationEvent.Failing?, wait: Double?, seen = Date.distantPast, said: String?
        /// Words of such a line are on the screen: of a first try, which isn't told, or of the agent's own.
        var stands = false
    }
    private let kept = OSAllocatedUnfairLock(initialState: Kept())

    /// The whole screen is drawn for a look, so not at each of its changes.
    private static var pause: TimeInterval { 1 }
    /// Some take the line away while the request is on its way, and draw it again when that one fails too.
    private static var onItsWay: TimeInterval { 5 }

    /// What the screen says of it now. `said`: the agent's last words, which are new once a request got through.
    func look(at live: LiveSession, said: String?, now: Date = Date()) throws -> ConversationEvent.Failing? {
        try kept.withLock { kept in
            guard let turn = live.turnStarted, let size = live.pty.size else {
                kept = Kept()
                return nil
            }
            if turn != kept.turn { kept = Kept(turn: turn) }
            if said != kept.said { kept.failing = nil }   // its first words end it, at once
            guard now.timeIntervalSince(kept.looked) >= Self.pause else { return kept.failing }
            let (new, printed, agent) = live.state.withLock { [read = kept.read] st in
                (Data(st.ring.suffix(max(0, st.turnDrawn - read))), st.turnDrawn, st.record.agent)
            }
            (kept.looked, kept.read) = (now, printed)
            guard kept.failing != nil || kept.stands || FailingRequest.mayStand(in: new, of: agent) else { return nil }
            let screen = try Screen.text(of: live.state.withLock(\.drawn), cols: size.cols, rows: size.rows)
            kept.stands = FailingRequest.mayStand(in: Data(screen.utf8), of: agent)
            if var failing = FailingRequest.read(screen, of: agent, now: now) {
                // It counts whole seconds down, so the moment it means moves a little with each look. Hermes' says the
                // whole wait until that is over.
                // Limit: a chat opened amid such a wait counts it from then on.
                let wait = failing.again?.timeIntervalSince(now).rounded()
                let isSame = (failing.times, wait) == (kept.failing?.times, kept.wait)
                if let known = kept.failing?.again,
                    isSame || abs(failing.again?.timeIntervalSince(known) ?? 2) < 1.5
                {
                    failing.again = known
                }
                (kept.failing, kept.wait, kept.seen, kept.said) = (failing, wait, now, said)
            } else if now.timeIntervalSince(kept.seen) > Self.onItsWay {
                kept.failing = nil
            } else {
                kept.failing?.again = nil
            }
            return kept.failing
        }
    }
}
