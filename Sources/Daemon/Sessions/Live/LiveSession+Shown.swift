import Agents
import Foundation
import os

// The state of an agent that says nothing of it to the terminal and shows it there (`ProgramStatus.showing`). What its
// screen shows counts as if the agent had reported it.

/// That screen, kept from one look to the next: only what was printed since is drawn on it. So it also has what fell
/// out of the history: Hermes draws the line over its field again only where it changes, and a tool can run for half
/// an hour.
final class StateOnScreen: Sendable {
    private let kept = OSAllocatedUnfairLock<(screen: Screen.Terminal, read: Int)?>(uncheckedState: nil)

    func text(of live: LiveSession) throws -> String? {
        guard let size = live.pty.size else { return nil }   // it died
        return try kept.withLockUnchecked { kept in
            let read = kept?.read
            let (new, printed, goesOn) = live.state.withLock { st in
                // Fewer than were read: the log was cut.
                let new = read.map { st.logSize - $0 }.flatMap { (0...st.ring.count).contains($0) ? $0 : nil }
                return (new.map { Data(st.ring.suffix($0)) } ?? st.drawn, st.logSize, new != nil)
            }
            let screen = try (goesOn ? kept?.screen : nil) ?? .init(cols: size.cols, rows: size.rows)
            screen.resize(cols: size.cols, rows: size.rows)
            screen.write(new)
            kept = (screen, printed)
            return try screen.text()
        }
    }
}

/// The state an agent's screen showed last (`LiveSession.readState`), and what was printed by then.
struct ShownState {
    var state: ProgramStatus.Report?, read = -1
    /// What an agent without hooks told of its turn, until its subagents are looked at (`SubagentWatch.settle`).
    var unsettled: ProgramStatus.Report?
    /// Whether subagents are looked after since (`SubagentWatch.start`), and the chat that sent them.
    var isWatched = false, chat: SubagentWatch.Chat?
}

extension LiveSession.State {
    var showsState: Bool { ProgramStatus.showing.contains(agent.id) }

    /// Whether Hermes was told something in the last 10 s and isn't seen at work yet. Told more as its turn begins, it
    /// drops the first message unread.
    var beginsTurn: Bool {
        showsState && !turnRuns && !kept.unheard.isEmpty && Date().timeIntervalSince(lastSentAt) < 10
    }

    /// Whether the agent itself is at work. A turn that is held for its subagents is over.
    var turnRuns: Bool { record.status == .working && !kept.holding }

    /// Whether anything was printed since the last look at the state its screen shows.
    fileprivate mutating func stateDue() -> Bool {
        guard showsState, logSize != shown.read else { return false }
        shown.read = logSize
        return true
    }
}

extension LiveSession {
    /// Looks at the screen for what the agent does and what it asks, on every tick.
    func readScreen() {
        readState()
        readFailing()
        readDialog()
    }

    /// Notes on its row that its request to the model fails, or got through. What ends its work ends that as well
    /// (`Session.status`).
    private func readFailing() {
        guard state.withLock({ $0.record.status == .working }) else { return }
        let read = Log.session.attempt("reading whether an agent's request fails") {
            try failing.look(at: self, said: self.words().last)
        }
        state.withLock { st in
            guard let now = read, now != st.record.failing, st.record.status == .working else { return }
            st.record.failing = now
            emit(st.record)
        }
    }

    func readState() {
        guard state.withLock({ $0.stateDue() }) else { return }
        let report = Log.session.attempt("reading an agent's state off its screen") {
            ProgramStatus.shown(on: try stateScreen.text(of: self) ?? "")
        }
        state.withLock { st in
            guard let report = report ?? nil, report != st.shown.state else { return }
            st.shown.state = report
            st.apply(report)
            emit(st.sync())
        }
    }
}
