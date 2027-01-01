import AgentData
import Agents
import Core
import Foundation

/// Opens a chat again under its id: with another model, effort or mode, for the agents that take them only as they
/// start (`SessionTune`), or in a copy of its conversation that ends earlier (`SessionGoBack`).
struct ChatReopening {
    let sessions: Sessions

    /// The chat doesn't rest now: its agent starts, works or asks, or keys are on their way to it.
    private struct Busy: Error {}

    /// Keeps `change` for the chat and opens it again with it once it rests: now, or when its turn is over. What is
    /// chosen meanwhile goes with it. A paused chat wakes with it.
    func tune(_ change: SessionTune) async throws -> Bool {
        try await sessions.offloads.run {
            try sessions.edit(change.id) { $0.chosen = ChatChoice(change, after: $0.chosen) }
        }
        return try await openAtRest(change.id)
    }

    /// Opens the chat again with what is due (`AgentTuning.due`) as soon as it rests, under the same id: its tab, its
    /// name and what is typed for it meanwhile stay. False when the agent didn't come up with it; it is back as it was
    /// then. When opening it would lose something, it stays as it is, and the error says what.
    func openAtRest(_ id: String) async throws -> Bool {
        while let ls = try await running(id), let due = AgentTuning.due(ls.snapshot) {
            if ls.state.withLock({ $0.rests && $0.heardAll }) {
                do { return try await sessions.offloads.run { try reopen(ls, due) } } catch is Busy {} catch {
                    try await sessions.offloads.run {
                        try sessions.edit(id) { if $0.chosen == due { $0.chosen = nil } }
                    }
                    throw error
                }
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        return true   // another change took it along, or the chat's next start does
    }

    /// The chat's agent. None runs for a moment while the chat is opened again: the lock waits for the one that comes.
    private func running(_ id: String) async throws -> LiveSession? {
        if let ls = sessions.existing(id) { return ls }
        return try await sessions.offloads.run { sessions.wakeLocks.withLock(id) { sessions.existing(id) } }
    }

    /// Goes on waiting for a chat taken over from the kelpd this one replaced.
    func waitAgain(_ ls: LiveSession) {
        let session = ls.snapshot
        guard AgentTuning.due(session) != nil else { return }
        _ = Task {
            do { _ = try await openAtRest(session.id) } catch {
                Log.session.error("\(session.id, privacy: .public) wasn't opened again: \(error.rpcMessage)")
            }
        }
    }

    private func reopen(_ ls: LiveSession, _ due: ChatChoice) throws -> Bool {
        let old = ls.snapshot
        guard let tuning = AgentTuning(agent: old.agent) else { return false }
        let conversation = sessions.agentUsage.conversations.conversation(of: old, live: ls)
        let leaves = tuning.keepsPlanning(due) && plans(ls, tuning)
        // Nothing said: it starts over as it did. A /plan alone is nothing said either.
        let unsaid = ls.state.withLock { st in
            let commanded = st.lastSent.isEmpty || LiveSession.State.isCommand(st.lastSent)
            return !st.typedYet || leaves && commanded && st.record.title.isEmpty
        }
        guard conversation != nil || unsaid else {
            throw RPCError.invalidParams("Not changed: the chat has nothing to go on with yet. Send a message first.")
        }
        var asked = AgentTuning.Change(due)
        if tuning == .codex, let model = due.model {
            asked.newer = try AgentsModels(agent: tuning.rawValue, worktreeId: old.worktreeId)
                .newer(than: model, sessions.setup)
        }
        guard AgentTuning.due(ls.snapshot) == due else { throw Busy() }   // more was chosen meanwhile, and goes with it
        if leaves { try leavePlan(ls, tuning) }
        return try startAgain(
            ls, tuning.argv(old.argv, conversation: conversation, asked),
            orBack: tuning.argv(old.argv, conversation: conversation),
            change: { if $0.chosen == due { $0.chosen = nil } }, started: { $0.transcriptPath = $1 })
    }

    /// Whether the agent is in its plan mode: its file says it, or its screen, which comes first for Grok.
    private func plans(_ ls: LiveSession, _ tuning: AgentTuning) -> Bool {
        let read = sessions.agentUsage.conversations.chat(of: ls.snapshot, live: ls, limit: nil)?.setup
        let shown = ls.setupOnScreen(of: tuning)
        return tuning.setup(read, argv: [], started: Date(), answered: read?.mode != nil, shown: shown)?.mode == .plan
    }

    /// Takes the resting agent out of its plan mode, with ⇧⇥ as in its terminal (`AgentTuning.keepsPlanning`). Pressed
    /// once more, as for another choice on its way, it would be back in it, so one presses at a time.
    /// Limit: an agent whose user has another key for that stays in it.
    private func leavePlan(_ ls: LiveSession, _ tuning: AgentTuning) throws {
        try hold(ls)
        defer { ls.state.withLock { $0.tuning = false } }
        guard plans(ls, tuning) else { return }
        ls.write(Data("\u{1B}[Z".utf8))
        let end = Date().addingTimeInterval(5)
        while plans(ls, tuning) {
            guard Date() < end else {
                throw RPCError.invalidParams("Not changed: the agent stays in its plan mode. End that in its terminal.")
            }
            usleep(100_000)
        }
    }

    /// Keeps typing away from the resting agent: what is sent to it waits. One whose turn or question was just closed
    /// has a moment until its prompt is back.
    private func hold(_ ls: LiveSession, ending: [String]? = nil) throws {
        let end = Date().addingTimeInterval(3)
        while Date() < end, !ls.state.withLock({ $0.rests || $0.record.status == .working }) { usleep(50_000) }
        try ls.state.withLock { st in
            guard st.rests else { throw Busy() }
            if let lost = st.loses(ending: ending) { throw lost }
            st.tuning = true
        }
    }

    /// Takes the chat back to the end of the turn `back` names (`SessionGoBack`). False when the agent didn't come up
    /// in the copy; it is back in the conversation it was in then. What is sent while the copy is made, from the phone
    /// or by another agent, would begin a turn in the conversation that is to leave: it waits for the agent that comes,
    /// which gets nothing itself before its files are back.
    func goBack(_ back: SessionGoBack) throws -> Bool {
        guard let ls = sessions.existing(back.id), ls.snapshot.tmux == nil else { throw RPCError.notRunning(back.id) }
        do {
            try hold(ls, ending: back.ends)
            defer { ls.state.withLock { $0.tuning = false } }
            return try goBack(ls, back)
        } catch is Busy { throw RPCError.invalidParams("The agent is busy. Try again after.") }
    }

    private func goBack(_ ls: LiveSession, _ back: SessionGoBack) throws -> Bool {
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
        let files = sessions.agentUsage.conversations.tuning(of: old), pick = files.flatMap(ls.pickAgain)
        return try startAgain(
            ls, argv, held: true, ending: back.ends,
            change: {
                ($0.earlier, $0.plan) = (($0.earlier ?? []) + [left], nil)   // the plan was the turn's that left
                ($0.background, $0.awaiting, $0.answered) = (nil, nil, nil)   // ended with the agent
                $0.nextHeld = $0.next?.count   // what waited for that turn's end is the user's to send now
            },
            started: { again, _ in
                again.state.withLock { $0.tuning = back.undo != nil }
                if let pick { Log.session.attempt("keeping what \(old.id) runs with") { try files?.put(pick) } }
            })
    }

    /// Stops the agent of a resting chat and starts it with `argv` at once, as a pause and a wake do. Nobody hears of
    /// the pause between them, which would show as one, and a turn that was done still is. When it won't start, or ends
    /// by itself, `back` (what a wake of the chat as it was takes, when nil) brings the chat back, and nobody hears of
    /// that end either. This is false then, or fails with why, in the agent's words (`RPCError.notStarted`).
    /// `started` gets the conversation's file the old one said: an agent's hooks name it only at the next turn.
    /// `held` when typing is kept away from the agent (`hold`), which ends here. `ending` names what may end with it.
    private func startAgain(
        _ ls: LiveSession, _ argv: [String], orBack back: [String]? = nil, held: Bool = false, ending: [String]? = nil,
        change: @escaping @Sendable (inout Session) -> Void, started: (LiveSession, String?) -> Void = { _, _ in }
    ) throws -> Bool {
        let old = ls.snapshot, size = ls.pty.size ?? (120, 32), status = old.status == .done ? AgentStatus.done : .idle
        let again: LiveSession? = try sessions.wakeLocks.withLock(old.id) {
            guard sessions.live.letGo(ls, if: { $0.letGoResting(held: held, ending: ending) }) else {
                if let lost = ls.state.withLock({ $0.rests ? $0.loses(ending: ending) : nil }) { throw lost }
                throw Busy()
            }
            defer { sessions.live.letGone(old.id) }
            end(ls)
            sessions.live.letGone(old.id)   // the record says paused now, which is what a wake starts from
            return Log.session.attempt("starting \(old.id) again") {
                _ = try sessions.store.update(ls.update(change))
                let again = try sessions.wake(old.id, size: size, argv: argv, as: status, onTrial: true)
                started(again, ls.transcriptPath)
                return again
            }
        }
        if let again, !refused(again) { return true }
        try sessions.wakeLocks.withLock(old.id) {
            if let again, sessions.live.remove(again) { end(again) }
            guard sessions.live[old.id] == nil else { return }   // someone started it meanwhile
            try sessions.store.update(Session.self, old.id) {
                ($0.argv, $0.status, $0.earlier, $0.plan) = (old.argv, .paused, old.earlier, old.plan)
                if $0.next == old.next { $0.nextHeld = old.nextHeld }
            }
            _ = try sessions.wake(old.id, size: size, argv: back, as: status).transcriptPath = ls.transcriptPath
        }
        if let said = again?.snapshot.summary, said != old.summary { throw RPCError.notStarted(said) }
        return false
    }

    /// Ends the agent of a session let go of, which keeps what it hadn't typed for the next one.
    private func end(_ ls: LiveSession) {
        ls.keepOwed(in: sessions.store)
        sessions.hangUpStreams(ls)
        ls.waitInOrder()   // what it said just before is saved
        ls.finish()
        ls.markHibernated()
        Sessions.waitGone(ls.pty.terminate())
    }

    /// Whether the agent ended by itself as it started: one that refuses an option says so and ends. One that Kelp
    /// stopped meanwhile, with its tab or its workspace, didn't.
    private func refused(_ ls: LiveSession) -> Bool {
        let end = Date().addingTimeInterval(30)
        while Date() < end, !ls.startedUp, !ls.state.withLock(\.ended) { usleep(50_000) }
        return ls.state.withLock { state in
            state.onTrial = state.ended
            return state.ended && !ls.pty.phases.stopped
        }
    }
}

extension LiveSession.State {
    /// Whether the agent rests at its prompt, with nothing on its way to it.
    var rests: Bool { restsForNow && !menuOpen() && inputsInFlight == 0 }
    /// The same when something may be on its way, or a menu of its own is open.
    var restsForNow: Bool {
        [.done, .idle, .error].contains(record.status) && startedUp && !onTrial && !letGo && lineSentUp == nil
            && (atPromptOrMenu || kept.showedField && nothingAsks)
    }

    /// Whether the last line sent has begun its turn, or had the time to: an agent says so a moment later, and some
    /// keep a line sent in the middle of a turn for the next one. A turn just over may still end with a question, as
    /// Codex's plans do.
    var heardAll: Bool {
        let ended = record.statusAt ?? .distantPast, last = turnSent.isEmpty ? lastSentAt : max(lastSentAt, ended)
        return Date().timeIntervalSince(last) > 3 && Date().timeIntervalSince(ended) > 1
    }

    /// Whether something the agent started goes on after its turn: a command it left running, or, when the turn ended
    /// with a question, what it would have waited for.
    var leavesWork: Bool { kept.askedAtWork || record.background?.isEmpty == false }

    /// What starting the resting agent again would lose. nil when nothing, but for the work that is to end (`ending`):
    /// commands, never an agent it started.
    func loses(ending: [String]? = nil) -> RPCError? {
        let ends = ending.map { Set(record.background ?? []).isSubset(of: $0) } == true && !kept.leftAgents
        if leavesWork, !ends {
            return .stillRuns("The chat wasn't opened again: something its agent started still runs, and would end.")
        }
        guard kept.draftWaiting || !kept.typing.isEmpty else { return nil }
        return .halfTyped("The chat wasn't opened again: its prompt has text that isn't sent.")
    }
}

extension LiveSession {
    /// Lets go of the session to start its agent again, if that loses nothing. Terminals may be attached; they are
    /// attached anew.
    func letGoResting(held: Bool, ending: [String]? = nil) -> Bool {
        state.withLock { st in
            if held { st.tuning = false }
            guard st.rests, st.loses(ending: ending) == nil else { return false }
            st.letGo = true
            return true
        }
    }
}

extension SessionGoBack: AsyncHandled {
    static let agents = AgentAccess.none   // the user's own word taken back; an agent's chat is its user's
    func handle(_ chats: ChatReopening) async throws -> Bool {
        let sessions = chats.sessions
        guard try await sessions.offloads.run({ try chats.goBack(self) }) else { return false }
        guard let undo else { return true }
        defer { sessions.existing(id)?.state.withLock { $0.tuning = false } }
        let files = SessionTurnUndo(id: id, turn: undo, apply: true, state: state, databases: databases)
        _ = try await files.handle(sessions.turns)
        return true
    }
}
