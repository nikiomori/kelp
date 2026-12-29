import Agents
import Core
import Foundation

// What Crush doesn't tell. It reports a permission, its form and a sign-in, but not what it asks once its turn is over,
// nor a dialog of its own over its field ("/compact" opens two). What is typed then would answer the one and be words
// for the other.

extension LiveSession.State {
    /// Whether what Crush asks, if it asks anything, is something it doesn't tell (`AgentMenu.crushs(untold:)`). While
    /// it works that matters only to words that wait to go in.
    var isCrushsUntold: Bool {
        guard record.agent == "crush" else { return false }
        if dialog.before != nil { return true }
        guard !waits else { return false }
        return [.idle, .done, .error].contains(record.status) || dialog.answered == nil && !pendingPrompts.isEmpty
    }

    /// Whether to look for that on its screen: its cursor is away, words wait, or what went in last may have opened a
    /// dialog, which is drawn by now. One that the user opens in the terminal is theirs.
    var crushMayAsk: Bool {
        guard isCrushsUntold, inputsInFlight == 0 else { return false }
        return isAway || !pendingPrompts.isEmpty
            || lastSentAt > lastInputAt ?? .distantPast && Date().timeIntervalSince(lastOutputAt ?? started) > 1
    }

    /// Whether `state`, which Crush reports as its turn ends and as its terminal gets the focus, changes nothing yet:
    /// what only its screen shows stands until that ends it.
    mutating func restsBehindDialog(_ state: String) -> Bool {
        guard record.agent == "crush", let before = dialog.before, ["idle", "done", "error"].contains(state) else {
            return false
        }
        if before == .working { dialog.before = state == "error" ? .error : .done }
        return true
    }
}

extension LiveSession {
    /// What is over Crush's field now without its telling, and would take what is typed.
    func overCrushsField() -> AgentMenu? {
        let drawn = state.withLock { state in
            state.record.agent == "crush" ? state.size.map { (state.drawn, $0) } : nil
        }
        guard let (drawn, size) = drawn else { return nil }
        let screen = Log.session.attempt("reading what is over Crush's field") {
            try Screen.text(of: drawn, cols: size.cols, rows: size.rows)
        }
        return screen.flatMap(AgentMenu.crushs(untold:))
    }

    /// Waits after a command's Enter until Crush has drawn what that opens: what is typed next would go into it.
    func waitForDialog(after text: String) {
        guard State.isCommand(text), state.withLock({ $0.record.agent == "crush" }) else { return }
        pty.waitForWrites()
        let printed = state.withLock(\.logSize)
        look { isTime in isTime && state.withLock(\.logSize) > printed }
    }
}
