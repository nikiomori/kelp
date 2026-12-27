import AgentData
import Agents
import Core
import Foundation

/// Opens a chat again under its id: with another model, effort or mode, for the agents that take them only as they
/// start (`AgentTuning`), or in a copy of its conversation that ends earlier (`SessionGoBack`).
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
        return try startAgain(
            ls, tuning.argv(old, conversation: conversation, asked), started: { $0.transcriptPath = $1 })
    }

    /// Takes the chat back to the end of the turn `back` names (`SessionGoBack`). False when the agent didn't come up
    /// in the copy; it is back in the conversation it was in then.
    func goBack(_ back: SessionGoBack) throws -> Bool {
        guard let ls = sessions.existing(back.id), ls.snapshot.tmux == nil else { throw RPCError.notRunning(back.id) }
        let old = ls.snapshot, at = Date()   // before the copy is made, which is younger than this
        let manifest = try sessions.setup.manifest(old.agent, command: nil, fallbackArgv: old.argv)
        let copy = ForkCopy(old: old, live: ls, manifest: manifest, setup: sessions.setup)
        guard let conversation = copy.conversation else {
            throw RPCError.invalidParams("\(manifest.name)'s chat has no conversation here to go back in.")
        }
        let argv =
            if let after = back.after {
                try copy.argv(after: after, title: old.title.isEmpty ? manifest.name : old.title) {
                    try SessionFork.argv(old, manifest, sessions)
                }
            } else {
                manifest.afresh(old.argv) + (manifest.sessionIdFlag.map { [$0, UUID().uuidString.lowercased()] } ?? [])
            }
        let left = EarlierChat(conversation: conversation, at: at, answers: back.answers, files: back.files)
        return try startAgain(
            ls, argv,
            change: {
                ($0.earlier, $0.plan) = (($0.earlier ?? []) + [left], nil)   // the plan was the turn's that left
            })
    }

    /// Stops the agent of a resting chat and starts it with `argv` at once, as a pause and a wake do. Nobody hears of
    /// the pause between them, which would show as one. When it won't start, or ends by itself, what it was started
    /// with before brings the chat back, and this is false. `started` gets the conversation's file the old one said:
    /// an agent's hooks name it only at the next turn.
    private func startAgain(
        _ ls: LiveSession, _ argv: [String], change: @escaping @Sendable (inout Session) -> Void = { _ in },
        started: (LiveSession, String?) -> Void = { _, _ in }
    ) throws -> Bool {
        let old = ls.snapshot, size = ls.pty.size ?? (120, 32)
        let again: LiveSession? = try sessions.wakeLocks.withLock(old.id) {
            guard sessions.live.letGo(ls, if: { $0.letGoResting() }) else {
                throw RPCError.invalidParams(
                    "Not changed: the agent is busy, or its prompt has text that isn't sent. Try again after.")
            }
            defer { sessions.live.letGone(old.id) }
            ls.keepOwed(in: sessions.store)
            sessions.hangUpStreams(ls)
            ls.waitInOrder()   // what it said just before is saved
            ls.finish()
            ls.markHibernated()
            Sessions.waitGone(ls.pty.terminate())
            sessions.live.letGone(old.id)   // the record says paused now, which is what a wake starts from
            return Log.session.attempt("starting \(old.id) again") {
                _ = try sessions.store.update(ls.update(change))
                let again = try sessions.wake(old.id, cols: size.cols, rows: size.rows, argv: argv)
                started(again, ls.transcriptPath)
                return again
            }
        }
        if let again, cameUp(again) { return true }
        try sessions.wakeLocks.withLock(old.id) {
            guard sessions.live[old.id] == nil else { return }   // someone started it meanwhile
            try sessions.edit(old.id, held: true) {
                ($0.argv, $0.status, $0.earlier) = (old.argv, .paused, old.earlier)
            }
            _ = try sessions.wake(old.id).transcriptPath = ls.transcriptPath
        }
        return false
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
                [.done, .idle, .error].contains(st.record.status), (st.record.background ?? []).isEmpty
            else { return false }
            st.letGo = true
            return true
        }
    }
}

extension SessionGoBack: AsyncHandled {
    static let agents = AgentAccess.none   // the user's own word taken back; an agent's chat is its user's
    func handle(_ chats: ChatReopening) async throws -> Bool {
        try await chats.sessions.offloads.run { try chats.goBack(self) }
    }
}
