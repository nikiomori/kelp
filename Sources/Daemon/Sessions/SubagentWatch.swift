import AgentData
import Agents
import Core
import Foundation

/// A turn whose subagents go on isn't over. Claude Code's Stop says what goes on after it; for any other agent that is
/// the subagents on the row.
extension Sessions {
    /// How often a held turn is looked at: two looks with nothing heard between them end it.
    private static let subagentLook: TimeInterval = 2

    /// Those at work as a turn ends whose Stop doesn't say, the way Claude Code's tells of them.
    func subagentsAtWork(of ls: LiveSession) -> [JSONValue] {
        guard ls.snapshot.agent != Session.claudeAgent else { return [] }   // the end of one that failed
        lookAtSubagents(of: ls)
        return ls.snapshot.runningSubagents.map {
            .object(["id": .string($0.id), "type": "subagent", "status": "running"])
        }
    }

    /// Puts Codex's subagents on the row as its files have them (`SubagentTranscript.codexAtWork`).
    /// Limit: the files on a host aren't read, so one that failed there holds the turn till `releaseStale` ends it.
    private func lookAtSubagents(of ls: LiveSession) {
        let session = ls.snapshot, known = session.subagents ?? [:]
        guard session.agent == Session.codexAgent, let path = ls.transcriptPath else { return }
        let work = SubagentTranscript.codexAtWork(parent: URL(fileURLWithPath: path), known: Set(known.keys))
        let ended = known.keys.filter { work[$0] == nil }, more = work.filter { known[$0.key] == nil }
        guard !ended.isEmpty || !more.isEmpty else { return }
        for id in ended { _ = ls.subagent(id, kind: nil, task: nil) }
        for (id, task) in more { _ = ls.subagent(id, kind: "", task: task) }
        publish(ls)
    }

    /// Ends the turn that is held for subagents once they are done. The end of the last one starts most agents again;
    /// Codex goes on only with the user's next message.
    func watchSubagents(of ls: LiveSession, quiet: Date? = nil) {
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.subagentLook) { [weak self] in
            guard let self, ls.holds else { return }
            lookAtSubagents(of: ls)
            let done = ls.subagentsDone
            if let done, done == quiet { return ls.release(done) }
            watchSubagents(of: ls, quiet: done)
        }
    }
}
