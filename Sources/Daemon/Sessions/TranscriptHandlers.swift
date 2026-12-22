import AgentData
import Core
import Foundation

// What an agent's transcript says: its context window and what fills it, its subagents' steps.

extension SessionContextWindow: Handled {
    static let agents = AgentAccess.reads
    func handle(_ sessions: Sessions) throws -> Usage? {
        // For a remote session, read the end of its conversation on the host, which holds its last turn's usage.
        let conversations = sessions.agentUsage.conversations, ls = sessions.existing(id)
        guard
            let transcript = ls.flatMap(conversations.transcript(of:))
                ?? ls.flatMap({ conversations.hostTail(of: $0.snapshot, bytes: Conversations.remoteTailBytes) }),
            let context = ClaudeContext.usage(transcript: transcript)
        else { return nil }
        return Usage(
            used: context.used, window: sessions.agentUsage.contextWindow(model: context.model, peak: context.peak),
            cacheUntil: context.cacheUntil)
    }
}

extension SessionContextParts: Handled {
    static let agents = AgentAccess.reads
    func handle(_ sessions: Sessions) throws -> Parts? {
        guard let ls = sessions.existing(id), let transcript = sessions.agentUsage.conversations.transcript(of: ls),
            let context = ClaudeContext.usage(transcript: transcript),
            case let data = try Data(contentsOf: transcript, options: .mappedIfSafe),
            var parts = ClaudeContext.parts(data, used: context.used)
        else { return nil }
        parts.setup = sessions.setup.claudeSetup(ls.snapshot).map { ClaudeContext.fit($0, to: parts.base) }
        parts.rewrites = ClaudeContext.rewrites(data)
        return parts
    }
}

extension SessionSubagentSteps: Handled {
    static let agents = AgentAccess.reads
    func handle(_ sessions: Sessions) throws -> Result {
        guard let ls = sessions.existing(id), let parent = sessions.agentUsage.conversations.transcript(of: ls) else {
            return [:]
        }
        var last: Result = [:]
        for run in ls.snapshot.runningSubagents {
            guard let file = SubagentTranscript.file(parent: parent, id: run.id),
                let step = sessions.agentUsage.subagentTails.value(file.path, { Self.last(file) })
            else { continue }
            last[run.id] = step
        }
        return last
    }

    private static func last(_ file: URL) -> Last? {
        guard let tail = Data(tail: 262_144, of: file), let step = SubagentTranscript.lastStep(tail: tail),
            let written = Artifacts.fileStat(file.path)?.mtime
        else { return nil }
        let touched = Date(timeIntervalSince1970: TimeInterval(written.tv_sec) + TimeInterval(written.tv_nsec) / 1e9)
        return Last(step: step, touched: touched)
    }
}

extension SessionSubagentJournal: Handled {
    static let agents = AgentAccess.reads
    func handle(_ sessions: Sessions) throws -> Result {
        let usage = sessions.agentUsage.conversations
        guard
            let parent = try sessions.existing(id).flatMap(usage.transcript(of:))
                ?? sessions.store.session(id).flatMap(usage.transcript(of:)),
            let file = SubagentTranscript.file(parent: parent, id: subagent),
            FileManager.default.fileExists(atPath: file.path)
        else { return nil }
        return try SubagentTranscript.journal(file)
    }
}

extension SessionConversation: Handled {
    static let agents = AgentAccess.none   // the user's view of a chat; an agent asks `session.read`
    func handle(_ reader: WorkReader) throws -> Result {
        let live = reader.live[id]
        guard let session = try reader.session(id) else { return nil }
        let chat = reader.usage.conversations.chat(of: session, live: live, limit: limit)
        guard chat?.turns.isEmpty != false, live?.asksSomething == true else { return chat }
        return .init(turns: [], more: false, known: chat?.known ?? false, asksFirst: true)
    }
}

extension Methods {
    static let transcriptMethods: [any Answered.Type] = [
        SessionContextWindow.self, SessionContextParts.self, SessionSubagentSteps.self, SessionSubagentJournal.self,
        SessionConversation.self
    ]
}
