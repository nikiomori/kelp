import AgentData
import Agents
import Core
import Foundation

// What an agent's transcript says: its context window and what fills it, its subagents' steps.

extension SessionContextWindow: Handled {
    static let agents = AgentAccess.reads
    func handle(_ sessions: Sessions) throws -> Usage? {
        sessions.existing(id).flatMap(sessions.agentUsage.context(of:))
    }
}

extension AgentUsage {
    /// For a remote session, reads the end of its conversation on the host, which holds its last turn's usage.
    func context(of session: LiveSession) -> SessionContextWindow.Usage? {
        guard
            let transcript = conversations.transcript(of: session)
                ?? conversations.hostTail(of: session.snapshot, bytes: Conversations.remoteTailBytes),
            let context = ClaudeContext.usage(transcript: transcript)
        else { return nil }
        return .init(
            used: context.used, window: contextWindow(model: context.model, peak: context.peak),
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
        guard let ls = sessions.existing(id) else { return [:] }
        var last: Result = [:]
        guard let parent = sessions.agentUsage.conversations.transcript(of: ls) else {
            return sessions.agentUsage.conversations.helpers(of: ls).compactMapValues { file in
                // A database's file changes with every chat in it.
                file.fragment == nil
                    ? sessions.agentUsage.subagentTails.value(file.path) { Self.last(file) } : Self.last(file)
            }
        }
        for run in ls.snapshot.runningSubagents {
            guard let file = SubagentTranscript.file(parent: parent, id: run.id),
                let step = sessions.agentUsage.subagentTails.value(file.path, { Self.last(file) })
            else { continue }
            last[run.id] = step
        }
        return last
    }

    private static func last(_ file: URL) -> Last? {
        guard let step = SubagentTranscript.lastStep(file) else { return nil }
        guard file.fragment == nil, let written = Artifacts.fileStat(file.path)?.mtime else {
            return Last(step: step, touched: step.at)
        }
        let touched = Date(timeIntervalSince1970: TimeInterval(written.tv_sec) + TimeInterval(written.tv_nsec) / 1e9)
        return Last(step: step, touched: touched, task: SubagentTranscript.task(file))
    }
}

extension SessionSubagentJournal: Handled {
    static let agents = AgentAccess.reads
    func handle(_ sessions: Sessions) throws -> Result {
        let usage = sessions.agentUsage.conversations
        let live = sessions.existing(id)
        guard
            let file = try usage.helper(subagent, of: live?.snapshot ?? sessions.store.session(id), live: live),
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
        var chat = reader.usage.conversations.chat(of: session, live: live, limit: limit)
        if let last = chat?.turns.last, last.role == .user, live?.tookBack(last.at) == true {
            chat?.turns.removeLast()
        }
        chat?.add(try reader.store.stoppedWords(of: id))
        if let answered = live?.state.withLock({ $0.kept.permissions }) { chat?.add(answered) }
        if session.agent == Session.claudeAgent {
            // A chat with nothing said has no file yet, and its screen says what it runs with.
            var setup = chat?.setup ?? ChatSetup()
            let shown = live?.setupOnScreen(start: setup.model == nil)
            setup.model = setup.model ?? shown?.model
            setup.effort = setup.effort ?? shown?.effort
            setup.mode = shown?.mode ?? setup.mode   // ⇧⇥ changes it with no line in the file
            setup.follow(session.chosen)
            setup.context = live.flatMap(reader.usage.context(of:))
            if chat != nil || live != nil {
                chat = chat ?? .init(turns: [], more: false, known: false)
                chat?.setup = setup
            }
        }
        if let files = reader.usage.conversations.tuning(of: session) {
            if let live, let setup = live.setup(files, chat?.setup, said: chat?.turns.last?.at ?? .distantPast) {
                chat = chat ?? .init(turns: [], more: false, known: false)
                chat?.setup = setup
            } else if live == nil, let read = chat?.setup, let offers = files.offers {
                chat?.setup = files.agent.setup(read, pick: files.pick, offers.listed, asleep: true)
            }
        }
        if chat?.turns.isEmpty != false, case let waiting = try reader.waiting(in: session), !waiting.isEmpty {
            chat = chat ?? .init(turns: [], more: false, known: false)
            chat?.waiting = waiting
        }
        var starting = chat?.turns.isEmpty != false   // nothing was said since it started
        if let tuning = AgentTuning(agent: session.agent), let live {
            let started = live.state.withLock(\.started), turns = chat?.turns ?? []
            if let last = turns.last?.at { starting = started > last }
            let setup = tuning.setup(
                chat?.setup, argv: session.argv, started: started,
                answered: turns.contains { $0.role != .user && $0.at.map { $0 > started } != false },
                shown: live.setupOnScreen(of: tuning))
            // One opened again has words, though its agent may not have their file open yet.
            if setup != nil, Conversations.named(session) == nil {
                chat = chat ?? .init(turns: [], more: false, known: false)
            }
            chat?.setup = setup
        }
        guard starting, live?.asksTheUser == true else { return chat }
        // With its answers known it is asked in the chat, under what was said before.
        if live?.snapshot.choices != nil, var chat {
            chat.asksFirst = true
            return chat
        }
        return .init(
            turns: [], more: false, known: chat?.known ?? false, asksFirst: true,
            signIn: live?.signsIn == true ? true : nil, setup: chat?.setup)
    }
}

extension SessionStepResult: Handled {
    static let agents = AgentAccess.none   // the user's view of a chat, as `session.conversation`
    func handle(_ reader: WorkReader) throws -> Result {
        guard let session = try reader.session(id) else { return nil }
        let conversations = reader.usage.conversations, live = reader.live[id]
        if let remote = conversations.host(of: session) {
            return conversations.remoteTail(of: session, on: remote, live: live).flatMap {
                StepResult.read(step, picture: picture, inTail: $0)
            }
        }
        return conversations.chatFile(of: session, live: live).flatMap {
            StepResult.read(step, picture: picture, in: $0, folder: session.currentDir)
        }
    }
}

extension Methods {
    static let transcriptMethods: [any Answered.Type] = [
        SessionContextWindow.self, SessionContextParts.self, SessionSubagentSteps.self, SessionSubagentJournal.self,
        SessionConversation.self, SessionStepResult.self
    ]
}
