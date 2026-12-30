import AgentData
import Agents
import Core
import Foundation
import os

/// Where each session's agent keeps its conversation, and what reads it: the transcript of a Claude Code session, the
/// rollout a Codex has open, a pi's session file, the last reply of any of them, and the Codex thread a Claude Code
/// transcript becomes. AgentData reads what's in the files; this class knows which file belongs to which session. A
/// remote project's agent keeps its conversation on the host, so its last bytes are read there (`remoteTail`).
final class Conversations: Sendable {
    let history: URL
    let settings: SettingsStore
    let store: Store
    let remotes: Remotes   // which session folders stand for a folder on a host
    /// The usage probes running now (shared with `AgentUsage`). Codex's import runs as one, so it ends when the daemon
    /// ends.
    let openProbes: OpenProbes
    let chats = ChatReadings()
    /// What there is to pick for the chats of OpenCode and Kilo: a chat that is watched asks several times a second.
    let tunings = StatMemo<TuningFiles.Offers?>()
    /// The default folders where Claude Code and Codex keep their conversations, not counting account profiles (tests
    /// set it before the first call).
    let homes = OSAllocatedUnfairLock(
        initialState: (claude: ClaudeHistory.defaultRoot, codex: CodexHistory.defaultRoot))

    /// The chats of the other agents (`placesOfOthers`). Tests set their own: these are the user's.
    let otherPlaces = OSAllocatedUnfairLock<@Sendable () -> [ChatPlace]>(initialState: Conversations.placesOfOthers)

    /// Claude Code's folder on a host, quoted for sh. Tests set their own, because their host is this Mac, where
    /// `~/.claude` is the user's.
    let hostClaude = OSAllocatedUnfairLock(initialState: #""${CLAUDE_CONFIG_DIR:-$HOME/.claude}""#)

    /// OpenBot's folder, with the bots' chats and what they do now (`Bots`).
    let openBot = OSAllocatedUnfairLock(initialState: OpenBot.root)
    /// The bots' chats, and OpenBot's folder and files as they were when these were read (`botChats`).
    let botChatsRead = OSAllocatedUnfairLock(initialState: (version: "", chats: [String: URL]()))
    /// The jobs agents gave the bots, by which a job's chat shows only its own part.
    let botJobs = OSAllocatedUnfairLock<[OpenBot.Job]>(initialState: [])

    init(history: URL, settings: SettingsStore, store: Store, openProbes: OpenProbes, remotes: Remotes) {
        self.history = history
        self.settings = settings
        self.store = store
        self.remotes = remotes
        self.openProbes = openProbes
    }

    /// Default roots plus each account profile's config dir.
    func roots() -> (claude: [URL], codex: [URL]) {
        let homes = homes.withLock { $0 }
        var claude = [homes.claude], codex = [homes.codex]
        for profile in settings[SettingKeys.accounts] {
            guard let dir = profile["dir"]?.string else { continue }
            if profile["agent"]?.string == Session.claudeAgent {
                claude.append(URL(fileURLWithPath: dir).appendingPathComponent("projects"))
            }
            if profile["agent"]?.string == Session.codexAgent {
                codex.append(URL(fileURLWithPath: dir).appendingPathComponent("sessions"))
            }
        }
        return (claude, codex)
    }

    /// Where a Claude Code session writes its conversation: what its hooks said, else the id Kelp started or resumed it
    /// with (a woken or restarted session has sent no hook yet, but its conversation is already there). OpenCode and
    /// Kilo say a chat's id there, and no file. Claude Code names a copy's own file with the first message, and writes
    /// into it a moment later: until then the conversation it was made from has the words.
    func transcript(of ls: LiveSession) -> URL? {
        let told = ls.transcriptPath.flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
        let own = told ?? transcript(of: ls.snapshot)
        guard let first = ls.copiedFrom else { return own }
        guard let own, FileManager.default.fileExists(atPath: own.path), ClaudeHistory.info(own) != nil else {
            return first
        }
        ls.copiedFrom = nil
        return own
    }
    func transcript(of session: Session) -> URL? {
        let argv = session.argv
        guard session.agent == Session.claudeAgent,
            let flagIndex = argv.lastIndex(where: { $0 == "--session-id" || $0 == "--resume" }),
            flagIndex + 1 < argv.count
        else { return nil }
        return roots().claude.map {
            ClaudeHistory.folder(cwd: session.cwd, root: $0).appendingPathComponent(argv[flagIndex + 1] + ".jsonl")
        }
        .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// The host a session's project is on, or nil for this Mac: where its conversation is read.
    func host(of session: Session) -> RemoteHost? { remotes.of(session.cwd) }

    /// What the session's last turn ended with, if the agent keeps that somewhere Kelp can read.
    func lastReply(of ls: LiveSession) -> String? {
        let session = ls.snapshot
        if let remote = host(of: session) {
            return remoteTail(of: session, on: remote, live: ls).flatMap { Self.lastReply(in: $0, of: session) }
        }
        guard session.agent == Session.codexAgent else {
            return transcript(of: ls).flatMap(ClaudeHistory.lastReply(transcript:))
        }
        return chatFile(of: session, live: ls).flatMap(CodexHistory.lastReply(rollout:))
    }

    private static func lastReply(in tail: Data, of session: Session) -> String? {
        session.agent == Session.codexAgent ? CodexHistory.lastReply(tail: tail) : ClaudeHistory.lastReply(tail: tail)
    }

    /// A phone detail request reads both fields from one remote tail. Only live sessions supply a last reply. `steps`
    /// reads the calls of each run of tools as well.
    func phoneConversation(of session: Session, live: LiveSession?, steps: Bool = false)
        -> (turns: [ConversationTurns.Turn], reply: String?)
    {
        var read = lastTurns(of: session, live: live, steps: steps)
        if let last = read.turns.last, last.role == .user, live?.tookBack(last.at.flatMap(CIRuns.date)) == true {
            read.turns.removeLast()
        }
        return read
    }

    private func lastTurns(of session: Session, live: LiveSession?, steps: Bool)
        -> (turns: [ConversationTurns.Turn], reply: String?)
    {
        guard Session.readsTurns(of: session.agent) else { return ([], live.flatMap(lastReply(of:))) }
        // Its extension tells the file as a turn begins. Until then, and on a host, it is looked for.
        if ["omp", "pi"].contains(session.agent), live?.transcriptPath == nil || host(of: session) != nil {
            let remote = host(of: session)
            guard let script = Self.piTailScript(session, localPID: remote == nil ? live?.snapshot.pid : nil)
            else { return ([], nil) }
            let tail: Data?
            if let remote {
                tail = readConversation(script, on: remote)
            } else {
                tail = Log.session.attempt("reading \(session.agent ?? "pi")'s conversation") {
                    try Subprocess.output(["/bin/sh", "-c", script], cwd: session.cwd, timeLimit: 5)
                }
            }
            let turns = tail.map { ConversationTurns.last(inTail: $0, steps: steps) } ?? []
            return (turns, live == nil ? nil : Self.said(turns))
        }
        if let remote = host(of: session) {
            guard let tail = remoteTail(of: session, on: remote, live: live) else { return ([], nil) }
            let turns = ConversationTurns.last(inTail: tail, steps: steps)
            guard live != nil else { return (turns, nil) }
            return (turns, Self.rewritten(session) ? Self.said(turns) : Self.lastReply(in: tail, of: session))
        }
        func read(_ file: URL?) -> [ConversationTurns.Turn] {
            file.map { ConversationTurns.last(in: $0, steps: steps) } ?? []
        }
        var turns = read(chatFile(of: session, live: live))
        if turns.isEmpty, hasOneBefore(session, live) { turns = read(chatFile(of: session, live: nil)) }
        return (turns, live.flatMap { Self.rewritten(session) ? Self.said(turns) : lastReply(of: $0) })
    }

    private static func said(_ turns: [ConversationTurns.Turn]) -> String? { turns.last { $0.role == .agent }?.text }
    /// Whether the agent's lines are pi's, or are read as those (`ChatLines`).
    private static func rewritten(_ session: Session) -> Bool {
        [
            "pi", "omp", "grok", "antigravity", "copilot", "opencode", "kilo", "droid", "qwen", "crush", "cursor",
            "muse", "fx", "hermes"
        ]
        .contains(session.agent) || session.bot != nil
    }

    /// How much of a conversation's end is read from a host: enough for its last turns, quick over ssh.
    static let remoteTailBytes = 1 << 20

    /// Reads the tail over the host's existing connection. A Codex conversation needs a rollout tied to this session.
    /// `then` filters a Codex tail on the host (a shell pipeline), so only what it keeps crosses ssh.
    func remoteTail(
        of session: Session, on remote: RemoteHost, live: LiveSession? = nil, then: String? = nil
    ) -> Data? {
        if session.agent == Session.codexAgent {
            let thread = (live?.snapshot ?? session).codexThread ?? (live == nil ? lastCodexReport(of: session) : nil)
            guard
                let script = Self.codexTailScript(
                    session, thread: thread, transcript: live?.transcriptPath, then: then)
            else { return nil }
            return readConversation(script, on: remote)
        }
        if session.agent == "grok" {
            let tail = Self.grokTailScript(session, then: then).flatMap { readConversation($0, on: remote) }
            return then == nil ? tail.map(ChatLines.grok) : tail
        }
        if session.agent != Session.claudeAgent {
            return Self.piTailScript(session, localPID: nil, then: then).flatMap { readConversation($0, on: remote) }
        }
        return remoteConversation(of: session, on: remote, read: "tail -c \(Self.remoteTailBytes)")
    }

    /// Runs `read` on the host (sh, reading the conversation's file on its stdin) and returns what it prints.
    func remoteConversation(of session: Session, on remote: RemoteHost, read: String) -> Data? {
        guard session.agent == Session.claudeAgent else { return nil }
        let argv = session.argv
        let id = argv.lastIndex { $0 == "--session-id" || $0 == "--resume" }.flatMap { index in
            index + 1 < argv.count ? argv[index + 1] : nil
        }
        return readConversation(
            Self.remoteTailScript(path: remote.path, id: id, claude: hostClaude.withLock { $0 }, read: read),
            on: remote)
    }

    private func readConversation(_ script: String, on remote: RemoteHost) -> Data? {
        // %C includes ProxyJump. Resolve the real socket before disabling ssh's fallback transport.
        let options = remote.sshArgs(tty: false)
        guard let config = Subprocess.printed([remote.ssh, "-G"] + options, path: "/usr/bin:/bin", timeout: 3),
            let line = config.split(separator: "\n").first(where: { $0.hasPrefix("controlpath ") })
        else { return nil }
        let socket = String(line.dropFirst("controlpath ".count))
        guard FileManager.default.fileExists(atPath: socket) else { return nil }
        let argv = [remote.ssh, "-S", socket, "-o", "ControlMaster=no", "-o", "ProxyCommand=false"] + options
        let out = Log.session.attempt("reading \(remote.host)'s conversation") {
            try Subprocess.output(argv + ["sh -c " + ShellQuote.word(script)], cwd: NSHomeDirectory(), timeLimit: 10)
        }
        return out.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Copies the end of a remote Claude Code's conversation (its last `bytes`, over the open connection) into a file
    /// here that transcript readers can read, the newest for each session. Returns nil without a connection or a
    /// conversation there.
    func hostTail(of session: Session, bytes: Int) -> URL? {
        guard let remote = host(of: session),
            let tail = remoteConversation(of: session, on: remote, read: "tail -c \(bytes)")
        else { return nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kelp-host-transcripts")
        let file = dir.appendingPathComponent(session.id + ".jsonl")
        return Log.session.attempt("keeping \(session.id)'s conversation from its host") {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try tail.write(to: file, options: .atomic)
            return file
        }
    }

    /// Whether Claude Code's conversation `id` is surely not on `remote`'s host. It asks over ssh, which connects if it
    /// must (a wake or a restart does anyway). Returns false when that can't be told.
    func hostLacks(_ id: String, on remote: RemoteHost) -> Bool {
        let script = Self.remoteTailScript(
            path: remote.path, id: id, claude: hostClaude.withLock { $0 }, read: "head -c 1")
        do { return try remote.run(script, timeLimit: 15).isEmpty } catch { return false }
    }

    /// A script for sh on the host. It resolves the folder as the host does (a leading ~, a symlink), names it as
    /// Claude Code names it (each character that isn't a letter or a digit is "-"), then prints the file's end (or what
    /// `read` prints of it).
    static func remoteTailScript(
        path: String, id: String?, claude: String, read: String = "tail -c \(remoteTailBytes)"
    ) -> String {
        let print = #"[ -n "$f" ] && [ -f "$f" ] && <"$f" "# + read
        return [remoteFileScript(path: path, id: id, claude: claude), print, "exit 0"].joined(separator: "\n")
    }

    /// The start of a script for sh on the host that sets `f` to the conversation's file (which may not exist).
    static func remoteFileScript(path: String, id: String?, claude: String) -> String {
        let named = id.flatMap { $0.wholeMatch(of: /[A-Za-z0-9-]+/) == nil ? nil : $0 }
        let file =
            named.map { #"f="$d/"# + $0 + #".jsonl""# }
            ?? #"f=$(ls -t "$d"/*.jsonl 2>/dev/null | head -n 1)"#
        return [
            "cd \(RemoteHost.cdArg(path)) || exit 0",
            "d=\(claude)/projects/\"$(pwd -P | LC_ALL=C sed 's/[^A-Za-z0-9]/-/g')\"", file
        ].joined(separator: "\n")
    }

    /// The conversation a running Codex has open, which is the one thing that tells whose it is when two work in a
    /// folder. The program behind Codex's node wrapper holds the file open, so every process in its group is checked.
    /// It keeps the one before open after /new, /clear or a plan carried out "with a clear context", and may have some
    /// of its own open too: the user's is the one written to last.
    static func openRollout(pid: Int32) -> URL? {
        let open = openFiles(pid: pid) { $0.hasSuffix(".jsonl") && $0.contains("/rollout-") }
        guard open.count > 1 else { return open.first }
        return open.filter { !CodexHistory.isChild($0) }.max { written($0) < written($1) }
    }

    /// The .jsonl file a program of `pid`'s group has open whose path fits.
    static func openFile(pid: Int32, _ fits: (Substring) -> Bool) -> URL? {
        openFiles(pid: pid) { $0.hasSuffix(".jsonl") && fits($0) }.first
    }

    /// The files a program of `pid`'s group has open whose path fits.
    static func openFiles(pid: Int32, _ fits: (Substring) -> Bool) -> [URL] {
        func lines(_ argv: [String]) -> [Substring] {
            let out = Log.session.attempt("asking \(argv[0])") {
                try Subprocess.run(argv, cwd: "/", env: [:], timeLimit: 5)
            }
            return String(decoding: out?.stdout ?? Data(), as: UTF8.self).split(whereSeparator: \.isNewline)
        }
        let group = lines(["/usr/bin/pgrep", "-g", String(pid)]).joined(separator: ",")
        guard !group.isEmpty else { return [] }
        return lines(["/usr/sbin/lsof", "-nP", "-Fn", "-p", group])
            .filter { $0.hasPrefix("n") && fits($0) }.map { URL(fileURLWithPath: String($0.dropFirst())) }
    }

    /// `chatFile` for the agents whose files say what they did as they are (`WorkLog`): Claude Code, Codex, pi and
    /// oh-my-pi.
    func conversationFile(of session: Session, live: LiveSession?) -> URL? {
        Self.rewritten(session) ? nil : chatFile(of: session, live: live)
    }

    /// The Codex thread a Claude Code transcript becomes, imported by Codex itself (its app server's
    /// `externalAgentConfig/import`, what its /import does): the whole conversation, tool calls included. A transcript
    /// imported before and unchanged since isn't imported again; its thread is the one Codex's import ledger names.
    /// Returns nil when Codex can't import it (not installed, or a transcript outside ~/.claude/projects, which it
    /// doesn't look in).
    func codexThread(importing transcript: URL, cwd: String) -> String? {
        let item: [String: Any] = [
            "itemType": "SESSIONS", "description": "Kelp hand-off",
            "details": ["sessions": [["path": transcript.path, "cwd": cwd]]]
        ]
        guard let codex = Log.session.attempt("finding codex", { try LoginPath.resolve("codex") }),
            let params = Log.session.attempt(
                "writing the import", { try JSONSerialization.data(withJSONObject: ["migrationItems": [item]]) })
        else { return nil }
        let done = AgentUsage.askCodex(
            path: codex, method: "externalAgentConfig/import", params: String(bytes: params, encoding: .utf8),
            open: openProbes, within: 60, until: "externalAgentConfig/import/completed")
        let results = (done?["params"] as? [String: Any])?["itemTypeResults"] as? [[String: Any]] ?? []
        if let thread = results.lazy.flatMap({ $0["successes"] as? [[String: Any]] ?? [] }).first?["target"] as? String
        {
            return thread
        }
        guard done?["params"] != nil, results.allSatisfy({ ($0["failures"] as? [Any] ?? []).isEmpty }) else {
            Log.session.error("Codex didn't import \(transcript.path): \(done.map { "\($0)" } ?? "no answer in 60 s")")
            return nil
        }
        let home = homes.withLock { $0.codex }.deletingLastPathComponent()
        return Self.importedThread(
            of: transcript, ledger: home.appendingPathComponent("external_agent_session_imports.json"))
    }

    /// The thread Codex's import ledger says `transcript` became.
    static func importedThread(of transcript: URL, ledger: URL) -> String? {
        let object = Log.session.attempt("reading Codex's import ledger") {
            try JSONSerialization.jsonObject(with: Data(contentsOf: ledger)) as? [String: Any]
        }
        let real = transcript.resolvingSymlinksInPath().path
        return (object??["records"] as? [[String: Any]] ?? []).last {
            ($0["source_path"] as? String).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } == real
        }?["imported_thread_id"] as? String
    }
}
