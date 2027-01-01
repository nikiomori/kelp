import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A terminal of its own home folder, whose shell finds a stand-in `claude` and `pi` that note what they were started
/// with and wait for ⌃D. `theirPi` gives the user a `pi` function of their own.
private struct TypedTerminal {
    let d: Daemon, c: RPCClient, home: URL, ls: LiveSession
    var id: String { ls.snapshot.id }

    init(_ shell: String, theirPi: Bool = true) throws {
        home = tmp()
        let bin = home.appendingPathComponent("bin"), claude = bin.appendingPathComponent("claude")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let script =
            "#!/bin/sh\nprintf '%s\\n' \"$@\" > \"$HOME/args\"\necho $$ > \"$HOME/pid\"\nwhile read -r line; do :; done\n"
        try script.write(to: claude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        try FileManager.default.copyItem(at: claude, to: bin.appendingPathComponent("pi"))
        let agents = try [Session.claudeAgent, "pi"].map { id in
            var manifest = try #require(AgentManifest.presets.first { $0.id == id })
            manifest.command = bin.appendingPathComponent(id).path
            return manifest
        }
        (d, c, _) = try daemon(agents: agents)
        // Their files, read before Kelp's functions are made: an alias goes on into Kelp's, a function stays.
        let rc = """
            PATH=\(bin.path):/usr/bin:/bin
            PS1='$ '
            alias claude='claude --verbose'
            \(theirPi ? "pi() { echo mine > ~/pi; }" : "")

            """
        for file in [".zshrc", ".bash_profile"] {
            try rc.write(to: home.appendingPathComponent(file), atomically: true, encoding: .utf8)
        }
        let sessions = d.sessions, id = UUID().uuidString
        var env = [
            "HOME": home.path, "ZDOTDIR": home.path, "PATH": "/usr/bin:/bin", "SHELL": shell,
            "BASH_SILENCE_DEPRECATION_WARNING": "1", "KELP_SESSION": id, "KELP_SOCKET": sessions.setup.socketPath
        ]
        let terminal = AgentManifest(
            id: Session.shellAgent, name: "Shell", command: shell, args: ["-l"], tracksStatus: false)
        let argv = try sessions.setup.launch([shell, "-l"], cwd: home.path, manifest: terminal, tmux: nil, env: &env)
        let record = Session(
            id: id, cwd: home.path, command: shell, agent: Session.shellAgent, argv: [shell, "-l"])
        ls = try LiveSession(
            record: try sessions.store.save(record), manifest: terminal, argv: argv, env: env,
            historyDir: sessions.root.appendingPathComponent("history"), cols: 100, rows: 30,
            callbacks: sessions.callbacks(for: record))
        try sessions.live.add(ls)
        ls.start()
    }

    func type(_ keys: String) { ls.write(Data(keys.utf8)) }
    func noted(_ file: String) -> [String] {
        (String(contentsIfAny: home.appendingPathComponent(file)) ?? "").split(separator: "\n").map(String.init)
    }
    var screen: String { StatusDetector.stripANSI(String(decoding: ls.tail(4096), as: UTF8.self)) }
    /// Types a line once the shell's prompt is there: it throws away keys typed before it.
    func enter(_ line: String) async throws {
        #expect(
            try await waitFor(10) { screen.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("$") }, "\(screen)"
        )
        type(line + "\r")
    }
    func runs(_ agent: String) async throws -> Bool { try await waitFor(20) { ls.snapshot.agent == agent } }
}

/// `claude` typed at a terminal's prompt makes the terminal that agent's chat, with Kelp's hooks and a conversation to
/// come back to, in the same tab. ⌃Z leaves it one. Once it ends, the session is the terminal again, and nothing meant
/// for the agent reaches the shell.
@Test(.timeLimit(minutes: 1), arguments: ["/bin/zsh", "/bin/bash"])
func anAgentTypedIntoATerminalIsItsChatUntilItEnds(shell: String) async throws {
    let t = try TypedTerminal(shell)
    defer { t.d.stop() }
    try await t.enter("claude --model opus 'fix the bug'")
    #expect(try await t.runs(Session.claudeAgent))
    #expect(try await waitFor(10) { !t.noted("pid").isEmpty })
    let chat = t.ls.snapshot, args = t.noted("args")
    #expect(chat.id == t.id && chat.isChat && chat.typed?.argv == [shell, "-l"])
    #expect(chat.typed.map { "\($0.pid)" } == t.noted("pid").first)   // the agent itself, not a program around it
    #expect(args.suffix(4) == ["--verbose", "--model", "opus", "fix the bug"])
    let pin = try #require(args.firstIndex(of: "--session-id")), conversation = args[pin + 1]
    #expect(args.contains("--settings") && chat.argv.contains("--settings"))
    #expect(chat.argv.suffix(2) == ["--session-id", conversation] && !chat.argv.contains("fix the bug"))
    #expect(try await waitFor(10) { try t.d.sessions.store.session(t.id)?.agent == Session.claudeAgent })
    _ = try await t.c.call(SessionHook(id: t.id, event: "working"))
    #expect(t.ls.snapshot.status == .working)
    let agent = try #require(chat.typed?.pid)
    #expect(t.d.callers.session(running: agent) == .typedAgent(t.id))   // the user's terminal, so the stricter rules

    t.type("\u{1A}")   // stopped, not ended: the prompt is back and the chat stays
    try await t.enter("echo prompt > \"$HOME/prompt\"")
    #expect(try await waitFor(10) { t.noted("prompt") == ["prompt"] })
    #expect(t.ls.snapshot.agent == Session.claudeAgent)
    try await t.enter("fg")
    #expect(try await waitFor(10) { t.ls.pty.foregroundGroup == getpgid(agent) })   // ⌃D is for it, not the shell
    t.ls.state.withLock { $0.pendingPrompts = [("touch \"$HOME/typed\"", false, false)] }
    let hookAt = ProcessInfo.processInfo.systemUptime
    t.type("\r\u{04}")
    #expect(try await t.runs(Session.shellAgent))
    let after = t.ls.snapshot
    #expect(after.typed == nil && after.argv == [shell, "-l"] && after.status == .idle && after.isTerminal)
    _ = try await t.c.call(SessionHook(id: t.id, event: "working", at: hookAt))   // late: that agent is gone
    #expect(t.ls.snapshot.status == .idle)
    #expect(!t.ls.report("a child's report"))
    #expect(t.ls.state.withLock { $0.pendingPrompts.isEmpty })

    try await t.enter("claude mcp list")   // opens no chat: run as typed, with nothing of Kelp's
    #expect(try await waitFor(10) { t.noted("args") == ["--verbose", "mcp", "list"] }, "\(t.screen.suffix(600))")
    t.type("\u{04}")
    try await t.enter("command claude -c")
    #expect(try await waitFor(10) { t.noted("args") == ["-c"] }, "\(t.screen.suffix(600))")
    t.type("\u{04}")
    try await t.enter("KELP_SOCKET=/none claude Go")   // no daemon answers: the agent starts all the same
    #expect(try await waitFor(10) { t.noted("args") == ["--verbose", "Go"] }, "\(t.screen.suffix(600))")
    #expect(t.ls.snapshot.isTerminal)
    t.type("\u{04}")
    try await t.enter("pi")   // a function of the user's own stays theirs
    #expect(try await waitFor(10) { t.noted("pi") == ["mine"] }, "\(t.screen.suffix(600))")
    #expect(t.ls.snapshot.isTerminal)
}

/// The chat goes over an update with its agent running, and ends as it would have. Paused, it comes back as a chat of
/// its own, as the shell it was typed into is gone.
@Test(.timeLimit(minutes: 1)) func aTypedAgentGoesOverAnUpdateAndComesBackFromAPause() async throws {
    let t = try TypedTerminal("/bin/zsh")
    try await t.enter("claude")
    #expect(try await t.runs(Session.claudeAgent))
    #expect(try await waitFor(10) { !t.noted("pid").isEmpty })
    let next = try Daemon(root: t.d.sessions.root)
    try next.start(adopting: try #require(t.d.handOver()) as Handover)
    defer { next.stop() }
    let ls = try #require(next.sessions.existing(t.id))
    #expect(ls.snapshot.agent == Session.claudeAgent && !ls.losesNothing(ls.snapshot, parents: []))
    ls.write(Data("\u{04}".utf8))
    #expect(try await waitFor(10) { ls.snapshot.isTerminal })

    ls.write(Data("claude --model opus\r".utf8))
    #expect(try await waitFor(20) { ls.snapshot.typed != nil })
    next.sessions.pauseOne(t.id)
    let paused = try #require(try next.sessions.store.session(t.id))
    #expect(paused.status == .paused && paused.agent == Session.claudeAgent)
    let woken = try next.sessions.wake(t.id).snapshot
    #expect(woken.typed == nil && woken.agent == Session.claudeAgent && woken.argv.contains("opus"))
}

/// Pi typed where another agent left copies of Kelp's skills in `.agents/skills` is handed those copies, as a chat Kelp
/// starts is, so it doesn't warn about each skill being there twice. Its record keeps Kelp's own folders. Only the
/// terminal's own shell says an agent was typed there: not another program of the user's.
@Test(.timeLimit(minutes: 1)) func piTypedIntoATerminalIsHandedTheProjectsCopies() async throws {
    let t = try TypedTerminal("/bin/zsh", theirPi: false)
    defer { t.d.stop() }
    await expectRefusal { try await t.c.call(SessionTyped(id: t.id, command: "claude", args: [])) }
    #expect(t.ls.snapshot.isTerminal)
    let skills = Paths.agentSkills(in: t.d.sessions.root), fm = FileManager.default
    for file in [
        skills.appendingPathComponent("kelp-settings/skills/kelp-settings/SKILL.md"),
        t.home.appendingPathComponent(".agents/skills/kelp-settings/SKILL.md")
    ] {
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "---\nname: kelp-settings\n---\n".write(to: file, atomically: true, encoding: .utf8)
    }
    try await t.enter("pi")
    #expect(try await t.runs("pi"))
    #expect(try await waitFor(10) { !t.noted("pid").isEmpty })
    let args = t.noted("args"), skill = try #require(args.firstIndex(of: "--skill"))
    #expect(args[skill + 1].hasSuffix("/.agents/skills/kelp-settings") && !args.contains { $0.contains(skills.path) })
    #expect(t.ls.snapshot.argv.contains(skills.appendingPathComponent("kelp-settings").path))
    #expect(args.first == "-e" && args[1].hasSuffix("/hooks-pi.js") && !t.ls.snapshot.argv.contains("-e"))
}
