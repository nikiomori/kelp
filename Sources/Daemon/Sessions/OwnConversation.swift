import Agents
import Core
import Foundation

// Which conversation a chat is in, kept in its argv, so that it wakes in that one. "The latest here", which every agent
// can open, may be another chat's.

extension SessionSetup {
    /// Makes the conversation the hooks name the one the session continues, and `transcript` the file it is read from.
    /// After /resume or /clear in Claude Code, a wake must bring back that conversation, not the id Kelp started with
    /// (an old conversation under the new title). Returns whether that is another one.
    func follow(_ ls: LiveSession, transcript: String) -> Bool {
        defer { ls.transcriptPath = transcript }
        let conversation = URL(fileURLWithPath: transcript).deletingPathExtension().lastPathComponent
        // Only a conversation's own file counts (a subagent's is agent-….jsonl); the manifest is read when changed.
        guard UUID(uuidString: conversation) != nil,
            !ls.snapshot.argv.contains(where: { $0.lowercased() == conversation.lowercased() })
        else { return false }
        let isCopy = ls.snapshot.argv.contains("--fork-session")
        ls.copiedFrom = isCopy ? agentUsage.conversations.transcript(of: ls.snapshot) : nil
        return keep(ls) { $0.following($1, conversation: conversation) }
    }

    /// Notes the conversation an agent is in, other than Claude Code, when a turn of it ended: which one it began, or
    /// goes on with since /new. Returns whether that is another one. `others` are the chats that run.
    func noteConversation(of ls: LiveSession, among others: [LiveSession]) -> Bool {
        let session = ls.snapshot, conversations = agentUsage.conversations
        guard session.tmux == nil, conversations.host(of: session) == nil,
            // Crush's is the last one written to, which another's at work in the folder may be.
            session.agent != "crush" || !others.contains { $0 !== ls && $0.isAtWork(beside: session) },
            let conversation = conversations.conversation(of: session, live: ls)
        else { return false }
        if Conversations.found.contains(session.agent ?? "") { return keep(ls) { $0.opening(conversation, $1) } }
        // pi and Grok are told one as they start (`sessionIdFlag`). pi names its file after that.
        let name = URL(fileURLWithPath: conversation).deletingPathExtension().lastPathComponent
        let id = name.suffix(36).lowercased()
        guard UUID(uuidString: id) != nil, !session.argv.contains(where: { $0.lowercased().contains(id) }) else {
            return false
        }
        return keep(ls) { $0.following($1, conversation: id) }
    }

    /// Keeps what `argv` makes of the session's. Returns whether that changed it.
    private func keep(_ ls: LiveSession, _ argv: (AgentManifest, [String]) -> [String]?) -> Bool {
        let session = ls.snapshot
        guard let manifest = try? manifest(session.agent, command: nil, fallbackArgv: session.argv),
            let argv = argv(manifest, session.argv), argv != session.argv
        else { return false }
        return ls.update { if $0.argv == session.argv { $0.argv = argv } }.argv == argv
    }

    /// The argv that wakes a chat whose agent wasn't told which conversation is its own: in the one it was in. One that
    /// has none, as nothing was said in it or it was cut short before that was written, starts over: "the latest here"
    /// is another chat's then, and some agents end when there is nothing to go on with.
    /// Limit: one cut short in its first turn takes the first begun in its folder since that no other chat names.
    func ownConversation(_ rec: Session, _ manifest: AgentManifest) -> [String] {
        let conversations = agentUsage.conversations
        guard Conversations.found.contains(rec.agent ?? ""), conversations.host(of: rec) == nil,
            Conversations.named(rec) == nil
        else { return manifest.resuming(rec.argv) }
        guard let left = conversations.conversation(leftBy: rec) else {
            return manifest.goesOn(rec.argv) ? manifest.afresh(rec.argv) : rec.argv
        }
        return manifest.opening(left, rec.argv) ?? manifest.resuming(rec.argv)
    }
}

extension LiveSession {
    var copiedFrom: URL? {
        get { state.withLock { $0.kept.copiedFrom } }
        set { state.withLock { $0.kept.copiedFrom = newValue } }
    }

    fileprivate func isAtWork(beside session: Session) -> Bool {
        let own = snapshot
        return own.agent == session.agent && own.cwd == session.cwd && turnStarted != nil
    }
}

extension AgentManifest {
    /// Returns `argv` opening `conversation`. nil for an agent with no option that names one.
    func opening(_ conversation: String, _ argv: [String]) -> [String]? {
        guard let flag = resumeIdFlag, !conversation.hasPrefix("-") else { return nil }
        // Hermes goes on with the model a conversation has, and refuses to start with any but its first.
        let argv = id == "hermes" ? AgentTuning.without(AgentTuning.modelFlags, argv) : argv
        return AgentTuning(agent: id)?.argv(argv, conversation: conversation, .init())
            ?? afresh(argv) + [flag, conversation]
    }

    /// Whether `argv` opens the latest conversation of its folder, whichever chat's that is.
    func goesOn(_ argv: [String]) -> Bool {
        let words = argv.prefix { $0 != "--" }
        return !resumeArgs.isEmpty && resumeArgs.allSatisfy(words.contains) || short.map(words.contains) == true
    }

    /// The short form of `resumeArgs`, which a person may have typed.
    private var short: String? {
        [
            "opencode": "-c", "kilo": "-c", "omp": "-c", "pi": "-c", "qwen": "-c", "antigravity": "-c", "crush": "-C",
            "fx": "-c", "hermes": "-c"
        ][id]
    }

    /// Returns `argv` naming no conversation, so it starts a new one with the same settings.
    func afresh(_ argv: [String]) -> [String] {
        if transcript == .codex { return Array(argv.prefix { $0 != "resume" && $0 != "fork" }) }
        var fresh = argv.filter { $0 != "--fork-session" }
        // Hermes' may name the conversation, too.
        for flag in [sessionIdFlag, resumeIdFlag].compactMap({ $0 }) + (id == "hermes" ? ["--continue", "-c"] : []) {
            guard let index = fresh.firstIndex(of: flag) else { continue }
            let named = index + 1 < fresh.count && !fresh[index + 1].hasPrefix("-")
            fresh.removeSubrange(index...(named ? index + 1 : index))
        }
        return fresh.filter { !resumeArgs.contains($0) && $0 != short }
    }
}
