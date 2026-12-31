import AgentData
import Agents
import Core
import Foundation

/// What Codex does that none of its hooks tell: a turn toward its goal (/goal) begins with no prompt, one after
/// another, and a /review ends with no Stop. What it reports of itself has them all.
extension LiveSession {
    /// The goal that Codex goes on with at once, now that a turn of it ended. nil for any other agent, and for a Codex
    /// that reports nothing, as nothing would say when it is through.
    func codexsGoal() -> GoalStatus? {
        let chat = state.withLock { st in
            st.record.agent == Session.codexAgent && st.kept.ownTurn == .runs ? st.kept.transcript : nil
        }
        return chat.flatMap { CodexGoal.atWork(in: URL(fileURLWithPath: $0)) }
            .map { GoalStatus(met: false, condition: $0, id: "") }
    }

    /// Looks for what no hook told, twice a second while Codex works or reported something new.
    func followCodex() {
        followGoal()
        followReport()
    }

    /// Keeps the goal on the row as Codex has it. The user may change or drop it in the middle of a turn.
    private func followGoal() {
        let (chat, seen) = state.withLock { ($0.record.goal == nil ? nil : $0.kept.transcript, $0.goalsSeen) }
        guard let chat = chat.map(URL.init(fileURLWithPath:)), let goals = CodexGoal.database(beside: chat) else {
            return
        }
        let changed = FileManager.default.modified(goals.path + "-wal")
        guard changed != seen else { return }
        let goal = CodexGoal.atWork(in: chat)
        state.withLock { st in
            st.goalsSeen = changed
            guard st.record.goal != nil, st.record.goal != goal else { return }   // its turn may be over by now
            st.record.goal = goal
            emit(st.record)
        }
    }

    /// Looks into what Codex reported of its turn a moment before: whether a hook told it too (`State.missesTurn`), and
    /// which goal it works toward.
    private func followReport() {
        let look = state.withLock { st -> (misses: Bool, chat: String?, heard: Date)? in
            guard let at = st.turnToldAt, at.timeIntervalSinceNow < -0.7 else { return nil }
            st.turnToldAt = nil
            return (st.missesTurn, st.kept.transcript, st.lastHookAt)
        }
        guard let look else { return }
        DispatchQueue.global().async { [self] in
            // Where no hook told whose turn it is, two programs find its file.
            let chat = look.misses ? callbacks.chatFile(self) : look.chat.map(URL.init(fileURLWithPath:))
            chat.map { settle(by: $0, heard: look.heard) }
        }
    }

    /// Takes over what Codex reported of its turn if `chat`, its file, and its goal say the same: it reports of the
    /// chat on its screen, which may be one of its agents'. What a hook told since `heard` is newer.
    func settle(by chat: URL, heard: Date? = nil) {
        let goal = CodexGoal.atWork(in: chat), runs = goal != nil || SubagentTranscript.codexEnd(chat) == nil
        state.withLock { st in
            guard let turn = st.kept.ownTurn, runs == (turn == .runs) else { return }
            let before = st.record
            if st.missesTurn, heard ?? st.lastHookAt == st.lastHookAt {
                switch turn {
                case .runs:
                    st.hook(.working)
                    st.lineSentUp = nil   // no hook answers it
                    st.detector.program("working", by: Session.codexAgent)
                case .over: st.detector.program("done", by: Session.codexAgent)
                case .cut: st.stoppedByUser()
                }
            }
            if [.working, .waiting].contains(st.detector.status) { st.record.goal = goal }
            emit(st.sync() ?? (st.record == before ? nil : st.record))
        }
    }
}
