import Agents
import Core
import Foundation
import GitKit

// An agent's turns: the tree when one starts, and what it changed by the time it stops.

extension LiveSession {
    /// Whose turn runs (`TurnRights`).
    var turnRights: TurnRights { state.withLock { $0.kept.turnRights } }

    /// What the last Stop said of the routine's run this chat is.
    var runVerdict: RunVerdict? { state.withLock { $0.kept.verdict } }

    /// One turn of the agent: the tree when it started working, and what it changed by the time it stopped.
    struct Turn: Codable, Sendable {
        struct File: Codable, Sendable {
            var path: String, added: Int, removed: Int
        }
        var files: [File]
        var seconds: Double
    }

    /// The folder's tree when the last turn started.
    var turnBase: String? { state.withLock { $0.turnTree } }
    /// Where the agent worked when its last turn started: `turnBase` is a snapshot of that folder.
    var turnDir: String? { state.withLock { $0.turnFolder } }
    /// How the last turn left its folder: a snapshot, nil while it runs.
    var turnEnd: String? { state.withLock { $0.turnEndTree } }
    var lastTurn: Turn? { state.withLock { $0.turnResult } }
    /// When the turn the agent is in began, or nil between turns.
    var turnStarted: Date? { state.withLock { $0.inTurn ? $0.turnStart : nil } }

    /// Waits for the work of the status changes so far: a turn that just began is listed once its snapshot is taken.
    func turnWorkDone() async {
        await withCheckedContinuation { done in inOrder { self.turnWork.async { done.resume() } } }
    }

    /// Called with every status change: a snapshot when work starts, the changes when it stops (git work off the lock).
    func noteTurn(_ status: AgentStatus, remotes: Remotes = .none) {
        let (shell, starting, ending, start, cwd, prompt, id, sent) = state.withLock { st in
            // A shell or a plain command (a dev server, a script) has no turns: its output comes and goes, and each change
            // would copy the index and hash the tree again. A bot's folder is OpenBot's.
            let shell = !st.record.isAgent || st.record.bot != nil
            let (starting, ending) = st.turnMoved(to: status)
            if starting { st.turnPrompt = st.lastSent }
            return (
                shell, starting, ending, st.turnStart, st.turnFolder ?? st.record.cwd, st.turnPrompt, st.record.id,
                st.turnSent
            )
        }
        guard !shell, starting || ending else { return }
        // One after another, per session: a short turn's end waits for its own start snapshot instead of diffing against
        // the previous turn's (which credited it with that turn's changes), and snapshots can't land out of order.
        turnWork.async { [weak self] in
            if starting {
                // A folder without git has no snapshot, which is no failure. A snapshot git couldn't take is one: the
                // turn has no diff and no Undo, and the log says why.
                let snapshot =
                    Log.session.attempt("a turn's snapshot in \(cwd)") { try Git.turnSnapshot(cwd, remotes: remotes) }
                    ?? nil
                let head = snapshot.flatMap { _ in
                    Log.session.attempt("a turn's HEAD") { try Git.head(cwd, remotes: remotes) } ?? nil
                }
                let mark = snapshot.map {
                    SessionTurns.Mark(
                        session: id, tree: $0.tree, head: head, folder: cwd, prompt: prompt, at: start ?? Date())
                }
                self?.state.withLock { ($0.turnTree, $0.turnMark) = (snapshot?.tree, mark?.id) }
                if let snapshot, let mark { self?.callbacks.turnStarted?(mark, snapshot.staged) }
            } else if let start {
                // With no snapshot to compare with, or a diff that failed, this turn has no result. It isn't shown as a
                // turn that changed nothing, and the turn before's result isn't left standing as the last.
                let changes = self?.turnBase.flatMap { base in
                    Log.session.attempt("what a turn changed in \(cwd)") {
                        try Git.changesSince(tree: base, cwd: cwd, remotes: remotes)
                    }
                }
                let turn = changes.map { changes in
                    Turn(
                        files: changes.files.map { Turn.File(path: $0.path, added: $0.added, removed: $0.removed) },
                        seconds: Date().timeIntervalSince(start))
                }
                // Its diff ends here: what changes in the folder after it isn't the turn's.
                let mark = self?.state.withLock { st in
                    (st.turnResult, st.turnEndTree) = (turn, changes?.now)
                    return st.turnMark
                }
                if let mark, let end = changes?.now { self?.callbacks.turnStopped?(mark, end) }
            }
            if ending { self?.callbacks.turnEnded?(prompt, sent) }
        }
    }
}
