import AgentData
import Agents
import Core
import Foundation

extension SessionForkPoints: Handled {
    static let agents = AgentAccess.reads
    func handle(_ turns: Turns) throws -> [Point] {
        guard let old = try turns.store.session(id) else { throw RPCError.noSession(id) }
        let manifest = try turns.setup.manifest(old.agent, command: nil, fallbackArgv: old.argv)
        return ForkCopy(old: old, live: turns.live[id], manifest: manifest, setup: turns.setup).points()
    }
}

extension AgentManifest {
    /// Returns `argv` naming no conversation, so it starts a new one with the same settings.
    func afresh(_ argv: [String]) -> [String] {
        if transcript == .codex { return Array(argv.prefix { $0 != "resume" && $0 != "fork" }) }
        var fresh = argv.filter { $0 != "--fork-session" && !resumeArgs.contains($0) }
        for flag in [sessionIdFlag, resumeIdFlag].compactMap({ $0 }) {
            guard let index = fresh.firstIndex(of: flag) else { continue }
            fresh.removeSubrange(index...min(index + 1, fresh.count - 1))
        }
        return fresh
    }
}

/// A copy of a chat's conversation that ends with an earlier turn, made by the agent's own program, for a fork to go
/// on from.
/// Limit: not for a chat on a server.
struct ForkCopy {
    let old: Session, live: LiveSession?, manifest: AgentManifest, setup: SessionSetup

    /// The chat's conversation file, or nil when the copy can't be made from it.
    private var file: URL? {
        let conversations = setup.agentUsage.conversations
        guard manifest.forks, conversations.host(of: old) == nil,
            let file = conversations.conversationFile(of: old, live: live)
        else { return nil }
        // Claude Code finds a conversation by the folder it began in, and the fork starts in `cwd`.
        if manifest.transcript == .claude,
            file.deletingLastPathComponent().lastPathComponent != ClaudeHistory.folder(cwd: old.cwd).lastPathComponent
        {
            return nil
        }
        return file
    }

    /// The agent's own id of the conversation. Codex's is the end of its rollout's name.
    var conversation: String? {
        file.map { String($0.deletingPathExtension().lastPathComponent.suffix(36)) }
            .flatMap { UUID(uuidString: $0) == nil ? nil : $0 }
    }

    func points() -> [SessionForkPoints.Point] { file.map(points(in:)) ?? [] }

    private func points(in file: URL) -> [SessionForkPoints.Point] {
        manifest.transcript == .codex ? ForkPoints.codex(file) : ForkPoints.claude(file)
    }

    /// Makes the copy that ends with turn `after`, named `title`, and returns the command that opens it. `forking` is
    /// the command that forks the whole chat.
    func argv(after: String, title: String, forking: () throws -> [String]) throws -> [String] {
        // The turn is looked up again: a /rewind or a compaction may have taken it since the menu listed it.
        guard let file, points(in: file).contains(where: { $0.id == after }) else {
            throw RPCError.invalidParams("That turn can't be forked from any more. Fork Chat copies the whole chat.")
        }
        let name = file.deletingPathExtension().lastPathComponent
        if manifest.transcript == .codex {
            let copy = try codexCopy(thread: String(name.suffix(36)), after: after)
            return manifest.afresh(old.argv) + ["resume", copy]
        }
        let copy = try claudeCopy(conversation: name, after: after, title: title)
        var argv = try forking()
        guard let flag = argv.lastIndex(where: { $0 == manifest.resumeIdFlag }), flag + 1 < argv.count else {
            throw RPCError.internalError("\(manifest.name)'s command names no conversation")
        }
        argv[flag + 1] = copy
        // It stays a fork (`--fork-session`) of the copy, because a conversation `-p` wrote isn't listed in history.
        return argv
    }

    /// Claude Code cuts a conversation (`--resume-session-at`) only under `-p`: its terminal ignores the flag and keeps
    /// every turn. /rename is a command it answers itself, so the copy costs no turn, and its title is the fork's.
    /// Limit: the copy stays in Claude Code's folder (Kelp doesn't write in ~/.claude), and the fork's terminal shows
    /// the /rename.
    static func claudeArguments(_ claude: String, conversation: String, after: String, title: String) -> [String] {
        let title = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return [
            claude, "-p", "/rename " + title + ForkPoints.unseen, "--resume", conversation, "--fork-session",
            "--resume-session-at", after, "--output-format", "json", "--strict-mcp-config", "--settings",
            #"{"disableAllHooks":true}"#
        ]
    }

    /// What a program that answers for the chat runs with: neither a child of its session (KELP_*) nor of a Claude Code
    /// that started kelpd (its marker turns the transcript off).
    var env: [String: String] {
        var env = ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("KELP_") && $0.key != "CLAUDE_CODE_CHILD_SESSION"
        }
        env.merge(old.env ?? [:]) { $1 }
        if let account { env[account.key] = account.dir }
        env["PATH"] = Sessions.childPath
        return env
    }

    private func claudeCopy(conversation: String, after: String, title: String) throws -> String {
        let out = try Subprocess.run(
            Self.claudeArguments(
                try LoginPath.resolve(manifest.command), conversation: conversation, after: after, title: title),
            cwd: old.cwd, env: env, stdin: Data(), timeLimit: 60)
        guard out.status == 0,
            let answer = Log.session.attempt(
                "reading which copy \(manifest.name) made",
                {
                    try JSONDecoder().decode(JSONValue.self, from: out.stdout)
                }), let id = answer["session_id"]?.string, UUID(uuidString: id) != nil,
            id != conversation
        else {
            let why = String(decoding: out.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw RPCError.internalError(
                "\(manifest.name) couldn't copy the chat up to that turn." + (why.isEmpty ? "" : " " + why.suffix(300)))
        }
        return id
    }

    private func codexCopy(thread: String, after: String) throws -> String {
        let params = try JSONSerialization.data(
            withJSONObject: ["threadId": thread, "lastTurnId": after, "excludeTurns": true])
        let home = account.map { ["/usr/bin/env", "\($0.key)=\($0.dir)"] } ?? []
        let answer = AgentUsage.askCodex(
            argv: home + [try LoginPath.resolve(manifest.command), "app-server"], method: "thread/fork",
            params: String(decoding: params, as: UTF8.self))
        guard let id = ((answer?["result"] as? [String: Any])?["thread"] as? [String: Any])?["id"] as? String,
            UUID(uuidString: id) != nil, id != thread
        else {
            let why = (answer?["error"] as? [String: Any])?["message"] as? String
            throw RPCError.internalError(
                "\(manifest.name) couldn't copy the chat up to that turn." + (why.map { " " + $0 } ?? ""))
        }
        return id
    }

    /// The account the chat runs on: its conversations are in that folder.
    private var account: (key: String, dir: String)? {
        old.profile.flatMap { setup.profile($0, agent: manifest.id) }
    }
}
