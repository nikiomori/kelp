import AgentData
import Agents
import Core
import Foundation

/// A turn whose subagents go on isn't over. Claude Code's Stop says what goes on after it; for any other agent that is
/// the subagents on the row.
enum SubagentWatch {
    /// How often a held turn is looked at: two looks with nothing heard between them end it.
    private static let pause: TimeInterval = 2
    /// The agents with no hooks whose turn may end before the agents it sent. fx says that it works until those end.
    static let untold: Set<String> = ["crush", "hermes", "muse"]

    /// Those at work as a turn ends whose Stop doesn't say, the way Claude Code's tells of them.
    static func atWork(_ ls: LiveSession, _ sessions: Sessions) -> [JSONValue] {
        guard ls.snapshot.agent != Session.claudeAgent else { return [] }   // the end of one that failed
        look(at: ls, sessions)
        return ls.snapshot.runningSubagents.map {
            .object(["id": .string($0.id), "type": "subagent", "status": "running"])
        }
    }

    /// Takes what one of `untold` told once its subagents are looked at: the end of a turn that they go on after holds
    /// it for them.
    static func settle(_ ls: LiveSession, _ sessions: Sessions) {
        guard ls.state.withLock({ $0.shown.unsettled != nil }) else { return }
        look(at: ls, sessions)
        if ls.settle() { start(ls, sessions) }
    }

    /// Puts the subagents that the agent's files have at work on the row.
    private static func look(at ls: LiveSession, _ sessions: Sessions) {
        let known = ls.snapshot.subagents ?? [:]
        guard let work = inFiles(of: ls, known: Set(known.keys), sessions) else { return }
        let ended = known.keys.filter { work[$0] == nil }, more = work.filter { known[$0.key] == nil }
        guard !ended.isEmpty || !more.isEmpty else { return }
        for id in ended { _ = ls.subagent(id, kind: nil, task: nil) }
        for (id, task) in more { _ = ls.subagent(id, kind: "", task: task) }
        sessions.publish(ls)
    }

    /// Those at work by the files of an agent, each with what it is there for. nil when the agent tells of them itself.
    /// Limit: the files on a host aren't read. There one of Codex's that failed holds the turn till `releaseStale` ends
    /// it, and Crush's and Hermes' hold none.
    private static func inFiles(
        of ls: LiveSession, known: Set<String>, _ sessions: Sessions
    ) -> [String: String]? {
        let session = ls.snapshot, conversations = sessions.agentUsage.conversations
        if session.agent == Session.codexAgent {
            return ls.transcriptPath.map {
                SubagentTranscript.codexAtWork(parent: URL(fileURLWithPath: $0), known: known)
            }
        }
        guard ["crush", "hermes"].contains(session.agent), conversations.host(of: session) == nil,
            let chat = conversations.chatFile(of: session, live: ls)
        else { return nil }
        let began = Conversations.began(session)
        return session.agent == "crush"
            ? CrushChat.atWork(chat, since: began) : HermesChat.atWork(chat, since: began)
    }

    /// Ends the turn that is held for subagents once they are done. The end of the last one starts most agents again;
    /// Codex goes on only with the user's next message.
    static func start(_ ls: LiveSession, _ sessions: Sessions, quiet: Date? = nil) {
        DispatchQueue.global().asyncAfter(deadline: .now() + pause) { [weak sessions] in
            guard let sessions, ls.isWatched() else { return }
            look(at: ls, sessions)
            let done = ls.subagentsDone
            if let done, done == quiet { ls.release(done) }
            start(ls, sessions, quiet: done)
        }
    }
}

extension ProgramStatus.Report {
    /// Whether it says that a turn is over.
    var isEnd: Bool { ["idle", "done"].contains(state) }
}

extension LiveSession.State {
    /// Whether `id` is a subagent on the row.
    func isAtWork(_ id: String?) -> Bool { id.map { record.subagents?[$0] != nil } ?? false }

    /// Whether `report` waits until the subagents were looked at (`SubagentWatch.settle`), as the end of a turn does,
    /// and all that is told while one is held. What is told then ends the hold, but for a question.
    mutating func isUnsettled(by report: ProgramStatus.Report, looked: Bool) -> Bool {
        guard SubagentWatch.untold.contains(agent.id) else { return false }
        let waits = !looked && detector.status.isAtWork && (report.isEnd || kept.holding)
        shown.unsettled = waits ? report : nil
        if !waits, report.state != "blocked" { (kept.holding, record.answered) = (false, nil) }
        return waits
    }
}

extension LiveSession {
    /// `SubagentWatch.settle` once the row has the subagents at work. Returns whether they aren't looked after yet.
    fileprivate func settle() -> Bool {
        state.withLock { st in
            guard let report = st.shown.unsettled else { return false }   // it said something else meanwhile
            guard report.isEnd, st.record.subagents != nil else {
                st.apply(report, looked: true)
                emit(st.sync() ?? st.record)
                return false
            }
            let isNew = !st.kept.holding
            // What it asked is answered. A question that only its screen shows may be one of theirs, and stays.
            if st.detector.status == .waiting, st.dialog.before == nil {
                st.apply(.init(state: "working"), looked: true)
            }
            (st.shown.unsettled, st.kept.holding, st.record.answered) = (nil, true, true)
            if isNew {
                st.trail.add("its turn is over, and agents it sent go on")
                (st.record.unread, st.kept.unheard) = (true, [])
            }
            emit(st.sync() ?? st.record)
            defer { st.shown.isWatched = true }
            return !st.shown.isWatched
        }
    }

    /// Whether the row's subagents are looked after still: while the turn is held for them, and in the turn that the
    /// end of one began, whose agent says nothing of the others.
    fileprivate func isWatched() -> Bool {
        state.withLock { st in
            let isUntold = SubagentWatch.untold.contains(st.agent.id) && st.record.subagents != nil
            st.shown.isWatched = st.record.status.isAtWork && (st.kept.holding || isUntold)
            return st.shown.isWatched
        }
    }
}
