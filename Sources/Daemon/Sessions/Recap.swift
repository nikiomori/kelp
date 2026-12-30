import Core
import Foundation
import os

/// Asks a fork of a Claude Code agent's conversation (`--fork-session`) for one line on what it did and what's left. It
/// is asked while the cache is warm, and the conversation itself is left as it was. The fork runs without Kelp's hooks
/// or KELP_SESSION, so nothing of it reaches this session's status.
/// Limit: the fork's own transcript stays in Claude Code's history (Kelp doesn't write in ~/.claude).
extension SessionRecap: AsyncHandled {
    static let agents = AgentAccess.acts
    static let prompt =
        "In one line of at most 20 words: what did you just do, and what is left for me? No preamble, no markdown."

    /// The fork may use no tool, because it only says what happened. Nobody watches it, so a conversation steered by a
    /// page it read mustn't get a turn that acts. The tools are refused, not taken away (`--tools ""`): they come first
    /// in the request, so without them the whole conversation would miss the cache and be written to it again. An ask
    /// rule outranks the person's and the project's allow rules, and `dontAsk` refuses what would have to ask.
    /// A Claude Code from before `--permission-prompts` (2.1.90, say) can let the rule on `*` pass and run the tools.
    /// It stops at that flag before it asks the model anything, and is asked again with its tools taken away (`older`).
    static func arguments(_ claude: String, conversation: String, older: Bool = false) -> [String] {
        // The fork leaves no conversation of its own in ~/.claude.
        [claude, "-p", prompt, "--resume", conversation, "--fork-session", "--no-session-persistence"]
            + withoutTools(older: older)
    }
    static func withoutTools(older: Bool) -> [String] {
        // No MCP tools either.
        // Nor hooks: a project's settings may have changed since its session began, and nobody is there to see them run.
        ["--strict-mcp-config"]
            + (older
                ? ["--tools", "", "--settings", #"{"disableAllHooks":true}"#]
                : [
                    "--permission-prompts", "none", "--permission-mode", "dontAsk",
                    "--settings", #"{"disableAllHooks":true,"permissions":{"ask":["*"]}}"#
                ])
    }

    /// Runs the fork with `run`, and once more the older way when this Claude Code doesn't know the newer flag.
    static func ask(_ run: (_ older: Bool) throws -> Subprocess.Output) rethrows -> Subprocess.Output {
        let out = try run(false)
        let unknown = String(decoding: out.stderr, as: UTF8.self).contains("unknown option '--permission-prompts'")
        return out.status != 0 && unknown ? try run(true) : out
    }

    /// Which of `folders` the transcript at `path` belongs to. Claude Code names a project's folder after its path,
    /// with every character but letters and digits turned into "-".
    static func folder(of path: String, among folders: [String]) -> String? {
        let project = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
        return folders.first {
            $0.replacingOccurrences(of: "[^A-Za-z0-9]", with: "-", options: .regularExpression) == project
        }
    }

    func handle(_ sessions: Sessions) async throws -> String? {
        // Only a Claude Code conversation can be forked to go on from (`AgentManifest.Transcript.claude`). On a host
        // the fork runs there, in the project's folder, on the conversation the session's id names (its hooks there
        // give no path).
        guard let ls = sessions.existing(id), let manifest = sessions.setup.agent(ls.snapshot.agent),
            manifest.transcript == .claude
        else { return nil }
        let rec = ls.snapshot, remote = sessions.remotes.of(rec.cwd)
        let pinned = rec.argv.lastIndex { $0 == "--session-id" || $0 == "--resume" }.flatMap {
            $0 + 1 < rec.argv.count ? rec.argv[$0 + 1] : nil
        }
        guard let transcript = remote == nil ? ls.transcriptPath : pinned.map({ $0 + ".jsonl" }) else { return nil }
        guard sessions.recaps.withLock({ $0.insert(id).inserted }) else { return nil }
        defer { _ = sessions.recaps.withLock { $0.remove(id) } }
        // Claude Code finds a conversation by the folder it began in, which its transcript's folder names.
        let cwd = Self.folder(of: transcript, among: [rec.cwd, ls.turnDir].compactMap { $0 }) ?? rec.cwd
        guard remote != nil || sessions.remotes.of(cwd) == nil else { return nil }
        let conversation = ((transcript as NSString).lastPathComponent as NSString).deletingPathExtension
        // The fork runs neither as a child of this session (KELP_*) nor of a Claude Code that started kelpd (its marker
        // turns the transcript off).
        var env = ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("KELP_") && $0.key != "CLAUDE_CODE_CHILD_SESSION"
        }
        if let name = rec.profile, let profile = sessions.setup.profile(name, agent: manifest.id) {
            env[profile.key] = profile.dir
        }   // its own account
        let command = manifest.command
        let out = try await sessions.offloads.run { [env] in
            // PATH and the agent's path are read here, in the slot, because the login PATH's first read runs the login
            // shell.
            var env = env
            env["PATH"] = Sessions.childPath
            return try Self.ask { older in
                let argv: [String]
                if let remote {
                    let run = remote.command(Self.arguments(command, conversation: conversation, older: older))
                    argv = [remote.ssh] + remote.sshArgs(tty: false) + ["sh -c " + ShellQuote.word(run)]
                } else {
                    argv = Self.arguments(
                        try LoginPath.resolve(command), conversation: conversation, older: older)
                }
                // stdin is given, because otherwise -p waits 3 s for it
                return try Subprocess.run(
                    argv, cwd: remote == nil ? cwd : NSHomeDirectory(), env: env, stdin: Data(), timeLimit: 90)
            }
        }
        let line =
            String(decoding: out.stdout, as: UTF8.self).split(whereSeparator: \.isNewline).first
            .map { $0.trimmingCharacters(in: .whitespaces).withoutMarkdown } ?? ""
        guard out.status == 0, !out.timedOut, !line.isEmpty else { return nil }
        let short = line.count > 160 ? String(line.prefix(159)) + "…" : line
        // The line isn't saved over a turn begun in the meantime (this line is about the turn before it), nor over a
        // later turn that ended meanwhile (its own line is newer).
        guard
            ls.update({ if $0.status == .done && $0.statusAt == rec.statusAt { $0.summary = short } }).summary == short
        else { return nil }
        sessions.publish(ls)
        return short
    }
}

extension Methods {
    static let recapMethods: [any Answered.Type] = [SessionRecap.self]
}
