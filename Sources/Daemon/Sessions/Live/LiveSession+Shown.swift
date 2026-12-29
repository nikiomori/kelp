import Agents
import Foundation

// The state of an agent that says nothing of it to the terminal and shows it there (`ProgramStatus.showing`). What its
// screen shows counts as if the agent had reported it.

extension LiveSession.State {
    var showsState: Bool { ProgramStatus.showing.contains(agent.id) }

    /// What the screen is drawn from, if anything was printed since the last look at the state it shows.
    fileprivate mutating func stateDue() -> Data? {
        guard showsState, logSize != shown.read else { return nil }
        shown.read = logSize
        return drawn
    }
}

extension LiveSession {
    /// Looks at the screen for the agent's state, on every tick.
    func readState() {
        guard let size = pty.size, let drawn = state.withLock({ $0.stateDue() }) else { return }
        let report = Log.session.attempt("reading an agent's state off its screen") {
            ProgramStatus.shown(on: try Screen.text(of: drawn, cols: size.cols, rows: size.rows))
        }
        state.withLock { st in
            guard let report = report ?? nil, report != st.shown.state else { return }
            st.shown.state = report
            st.apply(report)
            emit(st.sync())
        }
    }
}
