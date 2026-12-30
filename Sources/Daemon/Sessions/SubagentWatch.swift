import AgentData
import Agents
import Core
import Foundation

/// A turn whose subagents go on isn't over. Claude Code's Stop says what goes on after it; for any other agent that is
/// the subagents on the row.
enum SubagentWatch {
    /// How often a held turn is looked at: two looks with nothing heard between them end it.
    private static let pause: TimeInterval = 2

    /// Those at work as a turn ends whose Stop doesn't say, the way Claude Code's tells of them.
    static func atWork(_ ls: LiveSession, _ sessions: Sessions) -> [JSONValue] {
        guard ls.snapshot.agent != Session.claudeAgent else { return [] }   // the end of one that failed
        look(at: ls, sessions)
        return tasks(of: ls.snapshot)
    }

    fileprivate static func tasks(of session: Session) -> [JSONValue] {
        session.runningSubagents.map { .object(["id": .string($0.id), "type": "subagent", "status": "running"]) }
    }

    /// Puts Codex's subagents on the row as its files have them (`SubagentTranscript.codexAtWork`).
    /// Limit: the files on a host aren't read, so one that failed there holds the turn till `releaseStale` ends it.
    private static func look(at ls: LiveSession, _ sessions: Sessions) {
        let session = ls.snapshot, known = session.subagents ?? [:]
        guard session.agent == Session.codexAgent, let path = ls.transcriptPath else { return }
        let work = SubagentTranscript.codexAtWork(
            parent: URL(fileURLWithPath: path), known: Set(known.keys), since: Conversations.began(session))
        let ended = known.keys.filter { work[$0] == nil }, more = work.filter { known[$0.key] == nil }
        guard !ended.isEmpty || !more.isEmpty else { return }
        for id in ended { _ = ls.subagent(id, kind: nil, task: nil) }
        for (id, task) in more { _ = ls.subagent(id, kind: "", task: task) }
        sessions.publish(ls)
    }

    /// Ends the turn that is held for subagents once they are done. The end of the last one starts most agents again;
    /// Codex goes on only with the user's next message.
    static func start(_ ls: LiveSession, _ sessions: Sessions, quiet: Date? = nil) {
        DispatchQueue.global().asyncAfter(deadline: .now() + pause) { [weak sessions] in
            guard let sessions, ls.holds else { return }
            look(at: ls, sessions)
            let done = ls.subagentsDone
            if let done, done == quiet { return ls.release(done) }
            start(ls, sessions, quiet: done)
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
