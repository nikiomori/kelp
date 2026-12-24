import Agents
import Core
import Foundation
import Testing

@testable import Daemon

/// Real tmux, on a server of the tests' own (TMUX_TMPDIR is the test folder): the user's sessions are never seen.
/// The tests share that server, so each ends only its own session, and one more stays while this process runs: tmux's
/// server quits with its last session, and one that another test starts just then fails ("server exited unexpectedly").
let tmux: String? = {
    guard let tmux = LoginPath.find("tmux") else { return nil }
    let stay = ["/bin/sh", "-c", "while kill -0 \(getpid()); do sleep 1; done"]
    _ = try? Subprocess.run(
        [tmux, "new-session", "-d", "-s", "stays"] + stay, cwd: "/", env: ProcessInfo.processInfo.environment,
        timeLimit: 10)
    return tmux
}()

private func tmuxSessions(_ c: RPCClient, _ wt: Worktree) async throws -> [String] {
    try await c.call(TmuxList(worktreeId: wt.id)).map(\.name)
}
private func end(_ session: String) {
    _ = try? Subprocess.run(
        [tmux ?? "", "kill-session", "-t", "=" + session], cwd: "/", env: ProcessInfo.processInfo.environment,
        timeLimit: 10)
}

/// A tmux tab outlives its daemon: it comes back paused, opening it attaches to the same tmux session (what ran there is
/// still on screen), and closing the tab leaves the session running in tmux.
@Test(.enabled(if: tmux != nil, "tmux isn't installed")) func tmuxTerminalComesBackToItsSession() async throws {
    let w = try await world()
    defer { w.d.stop() }   // stopped on the way too (a restart): this is for a check that ends the test early
    defer { end("kelp_test") }
    let wt = try await firstWorkspace(w)
    let s: Session = try await w.c.call(
        "session.create", .obj(["worktreeId": .string(wt.id), "tmux": "kelp.test"]), as: Session.self)
    #expect(s.agent == "shell" && Tmux.session(s.argv) == "kelp_test" && s.title == "tmux kelp_test")
    func screen(_ c: RPCClient) async throws -> String {
        try await c.call("session.read", .obj(["id": .string(s.id)])).string ?? ""
    }
    #expect(try await waitFor(10) { try await tmuxSessions(w.c, wt).contains("kelp_test") })
    _ = try await w.c.call("session.write", .obj(["id": .string(s.id), "text": "echo marker-$((6*7))\r"]))
    #expect(try await waitFor(10) { try await screen(w.c).contains("marker-42") })

    w.d.stop()
    let d = try await restarted(w.root)
    defer { d.stop() }
    let c = try client(w.root)
    #expect(try await c.call("session.list", as: [Session].self).first { $0.id == s.id }?.status == .paused)
    #expect(try await tmuxSessions(c, wt).contains("kelp_test"))   // detached, not ended
    _ = try await c.call("session.attach", .obj(["id": .string(s.id)]))
    #expect(try await waitFor(10) { try await screen(c).contains("marker-42") })   // tmux redraws its screen for the new client

    _ = try await c.call("session.kill", .obj(["id": .string(s.id)]))
    #expect(
        try await waitFor(10) {
            try await c.call("session.list", as: [Session].self).first { $0.id == s.id }?.status == .exited
        })
    #expect(try await tmuxSessions(c, wt).contains("kelp_test"))
}

/// A remote project's tmux is the host's: the tab runs tmux there (not a login shell) and the list is read there.
@Test(.enabled(if: tmux != nil, "tmux isn't installed")) func remoteTmuxRunsOnTheHost() async throws {
    _ = localSSH
    defer { end("far") }
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let repo: Repo = try await c.call(
        "repo.addRemote", .obj(["host": "box", "path": .string(try makeRepo())]), as: Repo.self)
    let wt = try #require(try await c.call("worktree.list", as: [Worktree].self).first { $0.repoId == repo.id })
    _ = try await c.call("session.create", .obj(["worktreeId": .string(wt.id), "tmux": "far"]))
    #expect(try await waitFor(15) { try await tmuxSessions(c, wt).contains("far") })
}

/// A remote agent whose connection dropped a week ago and was never reconnected goes with its tmux session on the host;
/// one whose tmux ended by itself (exit 0) costs no ssh.
@Test(.enabled(if: tmux != nil, "tmux isn't installed")) func aLostAgentsTmuxEndsWhenItsRecordGoes() async throws {
    _ = localSSH
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let repo: Repo = try await c.call(
        "repo.addRemote", .obj(["host": "box", "path": .string(try makeRepo())]), as: Repo.self)
    let wt = try #require(try await c.call("worktree.list", as: [Worktree].self).first { $0.repoId == repo.id })
    let lost = Tmux.own(), ended = Tmux.own()
    defer {
        end(lost)
        end(ended)
    }
    for (name, code) in [(lost, 255), (ended, 0)] {
        _ = try await Subprocess.run(
            [tmux ?? "", "new-session", "-d", "-s", name, "sleep 60"], cwd: "/",
            env: ProcessInfo.processInfo.environment, timeLimit: 10)
        var s = Session(
            worktreeId: wt.id, cwd: wt.path, command: "codex", agent: "codex", status: .exited,
            createdAt: Date() - Sessions.keepEnded - 3600)
        s.tmux = name
        s.exitCode = code
        try d.store.save(s)
    }
    d.sessions.pruneEnded()
    #expect(try d.store.sessions().isEmpty)
    #expect(try await waitFor(15) { try await !tmuxSessions(c, wt).contains(lost) })
    #expect(try await tmuxSessions(c, wt).contains(ended))
}

/// terminal.tmux: a plain terminal runs in a tmux session of its own; what runs in it counts as running (closing asks),
/// and closing the tab ends the session. A restart keeps it. Commands and agents aren't wrapped.
@Test(.enabled(if: tmux != nil, "tmux isn't installed")) func terminalsRunInTheirOwnTmuxSession() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    _ = try await w.c.call("settings.set", .obj(["key": "terminal.tmux", "value": true]))
    let s: Session = try await w.c.call(
        "session.create", .obj(["worktreeId": .string(wt.id), "agent": "shell"]), as: Session.self)
    let name = try #require(Tmux.session(s.argv))
    defer { end(name) }
    #expect(Tmux.isOwn(name) && s.title.isEmpty)
    #expect(try await waitFor(10) { try await tmuxSessions(w.c, wt).contains(name) })
    _ = try await w.c.call("session.write", .obj(["id": .string(s.id), "text": "sleep 30\r"]))
    #expect(try await waitFor(10) { try await w.c.call("session.busy", .obj(["id": .string(s.id)])).string == "sleep" })

    let r: Session = try await w.c.call("session.restart", .obj(["id": .string(s.id)]), as: Session.self)
    #expect(Tmux.session(r.argv) == name)
    // The old tab's end was heard, and the new one is in the session, its sleep still running.
    #expect(
        try await waitFor(10) {
            guard w.d.sessions.existing(s.id) == nil else { return false }
            return try await w.c.call("session.busy", .obj(["id": .string(r.id)])).string == "sleep"
        })
    #expect(try await tmuxSessions(w.c, wt).contains(name))   // kept for the new tab

    _ = try await w.c.call("session.kill", .obj(["id": .string(r.id)]))
    #expect(try await waitFor(10) { try await !tmuxSessions(w.c, wt).contains(name) })
    let cmd: Session = try await w.c.call(
        "session.create", .obj(["worktreeId": .string(wt.id), "command": "true"]), as: Session.self)
    #expect(Tmux.session(cmd.argv) == nil)
}

/// A remote project's agent runs in a tmux session of its own on the host. Its status comes from the screen (it has no
/// hooks there, though it has them here); it keeps working while the daemon restarts, and the woken tab attaches to it
/// without calling tmux's redraw a turn; a restart attaches to the same agent (still one copy); closing the tab ends it.
@Test(.enabled(if: tmux != nil, "tmux isn't installed")) func remoteAgentRunsInTmuxOnTheHost() async throws {
    _ = localSSH
    let worker = AgentManifest(
        id: "worker", name: "Worker", command: "/bin/sh", args: ["-c", "read x; echo did the work; sleep 60"],
        hooks: .settingsFlag("--settings"))
    let (d0, c0, root) = try daemon(agents: [worker])
    let repo: Repo = try await c0.call(
        "repo.addRemote", .obj(["host": "box", "path": .string(try makeRepo())]), as: Repo.self)
    let wt = try #require(try await c0.call("worktree.list", as: [Worktree].self).first { $0.repoId == repo.id })
    let s: Session = try await c0.call(
        "session.create", .obj(["worktreeId": .string(wt.id), "agent": "worker"]), as: Session.self)
    let name = try #require(s.tmux)
    defer { end(name) }
    #expect(Tmux.isOwn(name))
    func status(_ c: RPCClient, _ id: String) async throws -> AgentStatus? {
        try await c.call("session.list", as: [Session].self).first { $0.id == id }?.status
    }
    func screen(_ c: RPCClient, _ id: String) async throws -> String {
        try await c.call("session.read", .obj(["id": .string(id)])).string ?? ""
    }
    #expect(try await waitFor(15) { try await tmuxSessions(c0, wt).contains(name) })
    func option(_ o: String) throws -> String {   // no status line: its clock, redrawn every 15 s, would read as work
        let r = try Subprocess.run(
            [tmux ?? "", "show-options", "-v", "-t", "=" + name + ":", o], cwd: "/",
            env: ProcessInfo.processInfo.environment, timeLimit: 10)
        return String(decoding: r.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    #expect(try await waitFor(10) { try option("status") == "off" })
    #expect(try option("mouse") == "on")
    _ = try await c0.call(
        "session.write", .obj(["id": .string(s.id), "base64": .string(Data("go\r".utf8).base64EncodedString())]))
    #expect(try await waitFor(10) { try await screen(c0, s.id).contains("did the work") })
    #expect(try await waitFor(10) { try await status(c0, s.id) == .done })

    d0.stop()
    let d = try await restarted(root)
    defer { d.stop() }
    let c = try client(root)
    #expect(try await status(c, s.id) == .paused)
    #expect(try await tmuxSessions(c, wt).contains(name))   // still working on the host
    _ = try await c.call("session.attach", .obj(["id": .string(s.id)]))
    #expect(try await waitFor(15) { try await screen(c, s.id).contains("did the work") })
    // The redraw was no turn (however late it comes, and what follows its seconds is work again: on a moved clock in
    // `aLateRedrawAfterAttachingIsNoTurn`).
    #expect(try await status(c, s.id) == .idle)

    let r: Session = try await c.call("session.restart", .obj(["id": .string(s.id)]), as: Session.self)
    #expect(r.tmux == name)
    #expect(try await waitFor(15) { try await screen(c, r.id).contains("did the work") })   // the same agent, not a new one at `read`
    _ = try await c.call("session.kill", .obj(["id": .string(r.id)]))
    #expect(try await waitFor(15) { try await !tmuxSessions(c, wt).contains(name) })
    // Stopped, not lost: its tab says "Session ended", not "Connection lost", and goes as ended ones do on a relaunch.
    func stopped() async throws -> Bool {
        guard let k = try await c.call("session.list", as: [Session].self).first(where: { $0.id == r.id }) else {
            return false
        }
        return k.status == .exited && !k.connectionLost
    }
    #expect(try await waitFor(10) { try await stopped() })
}

/// A remote agent whose connection dropped (a sleep, a network change) is attached to again when its tab is shown, by
/// the app (`session.attach`) or by its terminal's `kelp attach` (`session.stream`, as on Reconnect): the same session,
/// its agent still at work in tmux on the host, nothing started over.
@Test(.enabled(if: tmux != nil, "tmux isn't installed"), arguments: ["session.attach", "session.stream"])
func aLostAgentIsAttachedToAgain(by method: String) async throws {
    _ = localSSH
    let worker = AgentManifest(id: "worker", name: "Worker", command: "/bin/sh", args: ["-c", "sleep 60"])
    let (d, c, root) = try daemon(agents: [worker])
    defer { d.stop() }
    let repo: Repo = try await c.call(
        "repo.addRemote", .obj(["host": "box", "path": .string(try makeRepo())]), as: Repo.self)
    let wt = try #require(try await c.call("worktree.list", as: [Worktree].self).first { $0.repoId == repo.id })
    let name = Tmux.own()
    defer { end(name) }
    _ = try await Subprocess.run(
        [tmux ?? "", "new-session", "-d", "-s", name, "echo still at work; sleep 60"], cwd: "/",
        env: ProcessInfo.processInfo.environment, timeLimit: 10)
    var s = Session(
        worktreeId: wt.id, cwd: wt.path, command: "/bin/sh", agent: "worker", status: .exited)
    s.argv = ["/bin/sh", "-c", "sleep 60"]
    s.tmux = name
    s.exitCode = 255   // ssh's: the connection dropped
    try d.store.save(s)
    #expect(s.connectionLost)
    let stream = method == "session.stream" ? try Unix.connect(root.appendingPathComponent("kelp.sock").path) : -1
    defer { if stream >= 0 { close(stream) } }
    if stream >= 0 {
        Unix.writeAll(stream, try Wire.line(RPCRequest(id: nil, method: method, params: .obj(["id": .string(s.id)]))))
    } else {
        _ = try await c.call(method, .obj(["id": .string(s.id)]))
    }
    #expect(
        try await waitFor(15) {   // woken: no longer the ended record, whose output this daemon never kept
            try await c.call("session.list", as: [Session].self).first { $0.id == s.id }?.status != .exited
        })
    #expect(
        try await waitFor(15) {
            try await c.call("session.read", .obj(["id": .string(s.id)])).string?.contains("still at work") == true
        })
    let now = try #require(try await c.call("session.list", as: [Session].self).first { $0.id == s.id })
    #expect(now.status != .exited && now.tmux == name)
    _ = try await c.call("session.kill", .obj(["id": .string(s.id)]))
}
