import AgentData
import Agents
import Core
import Foundation

/// Changes what a chat runs with by opening it again, for the agents that take it only as they start (`AgentTuning`).
struct ChatReopening {
    let sessions: Sessions

    /// Opens the chat again in the conversation it's in, with `change`, under the same id: its tab, its name and what
    /// is typed for it meanwhile stay. False when the agent didn't come up with it; it is back as it was then.
    func reopen(_ change: SessionTune) throws -> Bool {
        guard let ls = sessions.existing(change.id), let tuning = AgentTuning(agent: ls.snapshot.agent),
            ls.snapshot.tmux == nil
        else { return false }
        guard let conversation = sessions.agentUsage.conversations.conversation(of: ls.snapshot, live: ls) else {
            throw RPCError.invalidParams("Not changed: the chat has nothing to go on with yet. Send a message first.")
        }
        let old = ls.snapshot.argv
        var asked = AgentTuning.Change(model: change.model, effort: change.effort, mode: change.mode)
        if tuning == .codex, let model = change.model {
            asked.newer = try AgentsModels(agent: tuning.rawValue, worktreeId: ls.snapshot.worktreeId)
                .newer(than: model, sessions.setup)
        }
        if let again = try startAgain(ls, tuning.argv(old, conversation: conversation, asked)), cameUp(again) {
            return true
        }
        // It wouldn't start, or ended by itself: what it was started with before brings the chat back.
        try sessions.wakeLocks.withLock(change.id) {
            guard sessions.live[change.id] == nil else { return }   // someone started it meanwhile
            try sessions.edit(change.id, held: true) { ($0.argv, $0.status) = (old, .paused) }
            _ = try sessions.wake(change.id).transcriptPath = ls.transcriptPath
        }
        return false
    }

    /// Stops the agent of a resting chat and starts it with `argv` at once, as a pause and a wake do. Nobody hears of
    /// the pause between them, which would show as one. nil when it didn't start: its record then says paused.
    private func startAgain(_ ls: LiveSession, _ argv: [String]) throws -> LiveSession? {
        let id = ls.snapshot.id, size = ls.pty.size ?? (120, 32)
        return try sessions.wakeLocks.withLock(id) {
            guard sessions.live.letGo(ls, if: { $0.letGoResting() }) else {
                throw RPCError.invalidParams(
                    "Not changed: the agent is busy, or its prompt has text that isn't sent. Try again after.")
            }
            defer { sessions.live.letGone(id) }
            ls.keepOwed(in: sessions.store)
            sessions.hangUpStreams(ls)
            ls.waitInOrder()   // what it said just before is saved
            ls.finish()
            ls.markHibernated()
            Sessions.waitGone(ls.pty.terminate())
            sessions.live.letGone(id)   // the record says paused now, which is what a wake starts from
            return Log.session.attempt("starting \(id) again with other options") {
                _ = try sessions.store.update(ls.update { $0.argv = argv })
                let again = try sessions.wake(id, cols: size.cols, rows: size.rows)
                again.transcriptPath = ls.transcriptPath   // its hooks name the chat only at the next turn
                return again
            }
        }
    }

    /// Whether the agent is at its prompt and stays: one that refuses an option says so and ends.
    private func cameUp(_ ls: LiveSession) -> Bool {
        let end = Date().addingTimeInterval(30)
        while Date() < end, !ls.startedUp, sessions.existing(ls.snapshot.id) === ls { usleep(50_000) }
        return sessions.existing(ls.snapshot.id) === ls && !ls.state.withLock(\.ended)
    }
}

extension LiveSession {
    /// Lets go of the session to start its agent again, if that loses nothing: it rests at an empty prompt, with
    /// nothing left running in the background. Terminals may be attached; they are attached anew.
    func letGoResting() -> Bool {
        state.withLock { st in
            guard st.startedUp, st.inputsInFlight == 0, st.readyForText(submits: true), !st.kept.askedAtWork,
                [.done, .idle].contains(st.record.status), (st.record.background ?? []).isEmpty
            else { return false }
            st.letGo = true
            return true
        }
    }
}
