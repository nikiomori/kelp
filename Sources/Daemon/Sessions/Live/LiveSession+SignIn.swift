import Agents
import Foundation

// An agent that asks for its sign-in: it said so as it started, its report does, or its screen shows it.

extension LiveSession.State {
    /// Whether that is a sign-in: it reported one, or its screen shows it.
    var signsIn: Bool { waits && (dialog.isSignIn || dialog.menu?.isSignIn == true) }
    /// One on the screen is over at a key typed there, not before: an agent that draws on and on (Codex's logo in a
    /// wide window) pushes its words out of the output that is kept.
    var signInStands: Bool { dialog.menu?.isSignIn == true && !typedYet }

    /// Looks for a sign-in in the last `count` bytes an agent printed, until something is typed into it, and all of its
    /// first half a minute: on a busy Mac a message may go in before it drew the sign-in.
    mutating func noteSignIn(in count: Int) {
        guard !typedYet || Date().timeIntervalSince(started) < 30, readsDialogs, !dialog.saysSignIn else { return }
        // With what came before, as the words may be cut in two.
        dialog.saysSignIn = StartupQuestion.saysSignIn(ring.suffix(count + 200), agent: agent.id)
    }
}

extension LiveSession {
    /// Whether the agent waits for a sign-in.
    var signsIn: Bool { state.withLock(\.signsIn) }
}
