import Agents
import Core
import Foundation
import os

/// Whether an agent's screen says that its request to the model fails (`FailingRequest`), for its row and its chat.
final class FailingOnScreen: Sendable {
    private struct Kept {
        var turn: Date?, read = 0, looked = Date.distantPast
        /// The line as read last and as it is told, when it last stood there, and what the agent had said by then.
        var line: Line?, told: Line?, seen = Date.distantPast, said: String?
        /// Words of such a line are on the screen: of a first try, which isn't told, or of the agent's own.
        var stands = false
    }
    /// `wait`: in how many seconds the request is sent again, by the line's words.
    private struct Line {
        var failing: ConversationEvent.Failing, wait: Double?
        init(_ failing: ConversationEvent.Failing, at now: Date) {
            (self.failing, wait) = (failing, failing.again?.timeIntervalSince(now).rounded())
        }
        /// It counts whole seconds down, so the moment it means moves a little with each look. Hermes' says the whole
        /// wait until that is over.
        /// Limit: a chat opened amid such a wait counts it from then on.
        func isStill(_ last: Line?) -> Bool {
            guard let last, (failing.why, failing.times) == (last.failing.why, last.failing.times) else { return false }
            guard wait != last.wait else { return true }
            return abs(failing.again?.timeIntervalSince(last.failing.again ?? .distantPast) ?? 2) < 1.5
        }
    }
    private let kept = OSAllocatedUnfairLock(initialState: Kept())

    /// The whole screen is drawn for a look, so not at each of its changes.
    private static var pause: TimeInterval { 1 }
    /// Some take the line away while the request is on its way, and draw it again when that one fails too.
    private static var onItsWay: TimeInterval { 5 }

    /// What the screen says of it now. `said`: the agent's last words, which are new once a request got through. They
    /// are asked for only while one fails.
    func look(
        at live: LiveSession, said: @autoclosure @Sendable () throws -> String?, now: Date = Date()
    ) throws -> ConversationEvent.Failing? {
        try kept.withLock { kept in
            guard let turn = live.turnStarted, let size = live.pty.size else {
                kept = Kept()
                return nil
            }
            if turn != kept.turn { kept = Kept(turn: turn) }
            // Its first words end it, or its next step, at once.
            if kept.told != nil, try live.state.withLock(\.wentOn) > kept.seen || said() != kept.said {
                kept.told = nil
            }
            guard now.timeIntervalSince(kept.looked) >= Self.pause else { return kept.told?.failing }
            let (new, printed, agent, inTmux) = live.state.withLock { [read = kept.read] st in
                (
                    Data(st.ring.suffix(max(0, st.turnDrawn - read))), st.turnDrawn, st.record.agent,
                    st.record.tmux != nil
                )
            }
            (kept.looked, kept.read) = (now, printed)
            guard kept.told != nil || kept.stands || FailingRequest.mayStand(in: new, of: agent) else { return nil }
            let screen = try Screen.text(of: live.state.withLock(\.drawn), cols: size.cols, rows: size.rows)
            kept.stands = FailingRequest.mayStand(in: Data(screen.utf8), of: agent)
            if let failing = FailingRequest.read(screen, of: agent, now: now) {
                let line = Line(failing, at: now)
                // tmux doesn't say where a frame ends, so half of this line can stand over half of another: it counts
                // once two looks read the same.
                if line.isStill(kept.told) {
                    kept.told?.wait = line.wait
                } else if !inTmux || line.isStill(kept.line) {
                    kept.told = line
                }
                (kept.line, kept.seen, kept.said) = (line, now, try said())
            } else if now.timeIntervalSince(kept.seen) > Self.onItsWay {
                kept.told = nil
            } else {
                kept.told?.failing.again = nil
                kept.told?.wait = nil
            }
            return kept.told?.failing
        }
    }
}
