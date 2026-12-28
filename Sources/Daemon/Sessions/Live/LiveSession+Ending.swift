import Agents
import Core
import Foundation

extension LiveSession {
    /// Why its agent ended with an error, in the agent's own words. nil for one that ended well or that a signal
    /// stopped, and for a command, whose output is in sight. `code` is what `waitpid` gave.
    func whyEnded(_ code: Int32) -> String? {
        let (record, drawn, startedUp) = state.withLock { ($0.record, $0.drawn, $0.startedUp) }
        guard code & 0x7f == 0, code >> 8 != 0, record.isAgent, record.status != .paused else { return nil }
        return Log.session.attempt("reading why an agent ended") {
            // Wider than any window, so that no line is cut in two.
            ExitReason.line(on: try Screen.text(of: drawn, cols: 1000, rows: 100), startedUp: startedUp)
        } ?? nil
    }
}
