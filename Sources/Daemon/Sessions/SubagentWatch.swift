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
    /// The chat of a Crush or a Hermes, and what was read of the agents it sent.
    struct Chat {
        let file: URL
        var crush = CrushChat.Sent()
    }

    /// Those at work as a turn ends whose Stop doesn't say, the way Claude Code's tells of them.
    static func atWork(_ ls: LiveSession, _ sessions: Sessions) -> [JSONValue] {
        guard ls.snapshot.agent != Session.claudeAgent else { return [] }   // the end of one that failed
        look(at: ls, sessions)
        return tasks(of: ls.snapshot)
    }

    fileprivate static func tasks(of session: Session) -> [JSONValue] {
        session.runningSubagents.map { .object(["id": .string($0.id), "type": "subagent", "status": "running"]) }
    }

    /// Takes what one of `untold` told once its subagents are looked at: the end of a turn that they go on after holds
    /// it for them.
    static func settle(_ ls: LiveSession, _ sessions: Sessions) {
        guard ls.state.withLock({ $0.shown.unsettled != nil }) else { return }
        look(at: ls, sessions, turnEnds: true)
        if ls.settle() { start(ls, sessions) }
    }

    /// Puts the subagents that the agent's files have at work on the row.
    private static func look(at ls: LiveSession, _ sessions: Sessions, turnEnds: Bool = false) {
        let known = ls.snapshot.subagents ?? [:]
        guard let work = inFiles(of: ls, known: Set(known.keys), sessions, turnEnds: turnEnds) else { return }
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
        of ls: LiveSession, known: Set<String>, _ sessions: Sessions, turnEnds: Bool
    ) -> [String: String]? {
        let session = ls.snapshot, conversations = sessions.agentUsage.conversations
        let began = Conversations.began(session)
        if session.agent == Session.codexAgent {
            return ls.transcriptPath.map {
                SubagentTranscript.codexAtWork(parent: URL(fileURLWithPath: $0), known: known, since: began)
            }
        }
        guard ["crush", "hermes"].contains(session.agent), conversations.host(of: session) == nil else { return nil }
        // Which chat a Hermes is in takes a process listing: asked as a turn ends, not at each look.
        let before = ls.state.withLock(\.shown.chat)
        let now = turnEnds || before == nil ? conversations.chatFile(of: session, live: ls) : nil
        guard var chat = now.map({ Chat(file: $0) }) ?? before else { return nil }
        if let before, before.file == chat.file { chat = before }
        let work =
            session.agent == "crush"
            ? chat.crush.atWork(chat.file, since: began) : HermesChat.atWork(chat.file, since: began)
        ls.state.withLock { [chat] in $0.shown.chat = chat }
        return work
    }

    /// Ends the turn that is held for subagents once they are done. The end of the last one starts most agents again;
    /// Codex goes on only with the user's next message.
    static func start(_ ls: LiveSession, _ sessions: Sessions) {
        let isWatched = ls.state.withLock { st in
            defer { st.shown.isWatched = true }
            return st.shown.isWatched
        }
        if !isWatched { lookAgain(ls, sessions, quiet: nil) }
    }

    private static func lookAgain(_ ls: LiveSession, _ sessions: Sessions, quiet: Date?) {
        DispatchQueue.global().asyncAfter(deadline: .now() + pause) { [weak sessions] in
            guard let sessions, ls.isWatched() else { return }
            look(at: ls, sessions)
            let done = ls.subagentsDone
            if let done, done == quiet { ls.release(done) }
            lookAgain(ls, sessions, quiet: done)
        }
    }
}

extension ProgramStatus.Report {
    /// Whether it says that a turn is over.
    var isEnd: Bool { ["idle", "done"].contains(state) }
}

extension LiveSession.State {
    /// Grok says by itself that its turn is over and what it started goes on: "2 subagents still running". A turn that
    /// waits for them says what they do. What one of them asks meanwhile changes nothing of that.
    mutating func noteHeld(_ report: ProgramStatus.Report) {
        guard report.state != "blocked" else { return }
        let isHeld = report.state == "working" && report.msg?.hasSuffix(" still running") == true
        if isHeld, !kept.holding { record.unread = true }
        (kept.holding, record.answered) = (isHeld, isHeld ? true : nil)
    }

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

    /// It printed that the user cut its turn short. What it sent may go on.
    mutating func saysStopped() {
        guard isUnsettled(by: .init(state: "idle"), looked: false) else { return stoppedByUser() }
        (interruptArmed, stopKeyAt) = (nil, Date())
    }
}

extension LiveSession {
    /// `SubagentWatch.settle` once the row has the subagents at work. Returns whether the turn is held for them.
    fileprivate func settle() -> Bool {
        state.withLock { st in
            guard let report = st.shown.unsettled else { return false }   // it said something else meanwhile
            // Told once more as the last of them ends, it isn't news: the agent may go on by itself in a moment.
            guard report.isEnd, st.record.subagents != nil || st.kept.holding else {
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
                (st.kept.cut, st.kept.unheard) = (st.stopsNow, [])
                if st.kept.cut {
                    st.record.nextHeld = st.record.next?.count   // what waited is the user's to send now
                } else {
                    st.record.unread = true
                }
            }
            emit(st.sync() ?? st.record)
            return true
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

extension LiveSession {
    /// Ends the turn of Claude Code that a stop or a "No" cut short while agents it started go on. No hook comes then,
    /// and it reports that it works as long as they do. Its conversation tells, or else the message it was stopped
    /// over, which stands in its field again (`isBack`).
    /// Limit: a conversation on a host isn't read, so there the screen has to tell.
    func endCutTurn(isBack: Bool = false) {
        let armed = state.withLock { $0.interruptArmed?.at }, session = snapshot
        guard isBack || armed != nil, session.agent == Session.claudeAgent, session.subagents != nil else { return }
        var at: TimeInterval?
        if !isBack, let armed {
            guard let path = transcriptPath,
                ClaudeHistory.stopped(transcript: URL(fileURLWithPath: path), since: armed)
            else { return }
            at = ProcessInfo.processInfo.systemUptime - Date().timeIntervalSince(armed)   // on the hooks' clock
        }
        let shells = (session.background ?? []).map { JSONValue.object(["type": "shell", "command": .string($0)]) }
        _ = stop(SubagentWatch.tasks(of: session) + shells, goal: nil, cutShort: true, at: at)
    }
}
