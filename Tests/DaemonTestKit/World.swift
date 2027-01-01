import Agents
import Core
import CoreDatabases
import Foundation
import GitKit
@_exported import TestSupport   // tmp() and the rest, for every file of these tests
import Testing

@testable import Daemon

/// Every test that starts a daemon goes through `tmp()` (TestSupport), which isolates the whole test process first.
let testRoot = TestIsolation.root

/// What the app does: show the .kelp.yaml (scripts.list), then trust the digest of what was shown.
func trustAsShown(_ c: RPCClient, _ worktreeId: JSONValue) async throws -> JSONValue {
    _ = TestIsolation.root   // which names this process Kelp's window (KELP_APP_EXECUTABLE): only it may trust
    let shown = try await c.call("scripts.list", .obj(["worktreeId": worktreeId]))
    return try await c.call("scripts.trust", .obj(["worktreeId": worktreeId, "digest": shown["digest"] ?? .null]))
}

/// What `makeRepo` copies, made once: three git programs for each test that wants a project add up.
private let repoTemplate: Result<String, Error> = Result {
    let d = tmp().path
    try Git.run(["init", "-q", "-b", "main"], cwd: d, remotes: .none)
    try "hello\n".write(toFile: d + "/a.txt", atomically: true, encoding: .utf8)
    try "setup: touch SETUP_RAN\n".write(toFile: d + "/.kelp.yaml", atomically: true, encoding: .utf8)
    try "SETUP_RAN\n".write(toFile: d + "/.gitignore", atomically: true, encoding: .utf8)
    try Git.run(["add", "."], cwd: d, remotes: .none)
    // No upkeep left running behind the commit: its lock file, gone as a copy reads the folder, would fail that copy.
    try Git.run(["-c", "maintenance.auto=false", "commit", "-qm", "init"], cwd: d, remotes: .none)
    return d
}

/// A repository of the test's own with one commit on `main`: `a.txt`, a `.kelp.yaml` with a setup, a `.gitignore`.
func makeRepo() throws -> String { try copiedRepo(repoTemplate.get()) }

/// Another client of the daemon whose home is `root` (a "restarted UI").
func client(_ root: URL) throws -> RPCClient { try RPCClient(socket: root.appendingPathComponent("kelp.sock").path) }

/// zsh for a test's script that talks to the socket as a program would: `ask <request> [socket]` sends the line on a
/// connection of its own and leaves its answer in `$line`. The answer is the line with the request's id (`"ask"`), not
/// the first that comes: once a connection has asked, the daemon's events go to it as to every client
/// (`Clients.targets`), and one can be ahead of the answer (a session's record written late under Thread Sanitizer
/// was, and read as a refusal that never came). No single quote in it: a script runs as `zsh -c '…'`.
let zshAsk =
    #"zmodload zsh/net/socket; ask() { zsocket ${2:-$KELP_SOCKET}; print -r -u $REPLY -- "$1"; "#
    + #"while read -r -u $REPLY line && [[ $line != *\"id\":\"ask\"* ]]; do :; done; exec {REPLY}>&-; }"#
/// `zshAsk` and `r <label> <method> <params>`: the call, then `<label> ` and its answer on a line.
let zshCall =
    zshAsk + #"; r() { ask "{\"jsonrpc\":\"2.0\",\"id\":\"ask\",\"method\":\"$2\",\"params\":$3}"; "#
    + #"print -r -- "<$1> $line"; }"#

/// A daemon on a fresh home with `agents` in its agents folder, started, and a client of it.
func daemon(agents: [AgentManifest] = [], lspDelays: (retry: TimeInterval, idle: TimeInterval)? = nil) throws -> (
    d: Daemon, c: RPCClient, root: URL
) {
    let root = tmp(), d = try lspDelays.map { try Daemon(root: root, store: nil, lspDelays: $0) } ?? Daemon(root: root)
    if !agents.isEmpty {
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("agents"), withIntermediateDirectories: true)
        for a in agents { try JSONEncoder().encode(a).write(to: root.appendingPathComponent("agents/\(a.id).json")) }
    }
    d.watches.reads.withLock { $0 = [:] }   // counted for the tests that look
    try d.start()
    return (d, try client(root), root)
}

/// A daemon started on `root` as soon as the one stopped there has let go of the home: in a loaded run the lock was
/// still held a moment after stop() returned (cause not found; stop() closes it last, and it's O_CLOEXEC).
func restarted(_ root: URL) async throws -> Daemon {
    var started: Daemon?
    try await waitFor(10) {
        let d = try Daemon(root: root)
        do {
            try d.start()
            started = d
        } catch {}
        return started != nil
    }
    return try #require(started)
}

/// The command of a session that is only there to be running: it outlives every wait of a test, stretched
/// (`testSlowness`) as they are. After `sleep 30` a slow test looked at an ended session. Closing its terminal ends it.
let staysUp = "sleep 3600"

typealias World = (d: Daemon, c: RPCClient, root: URL, repo: Repo)

/// Every status change `id` made so far has been saved and sent: what a check that nothing changed reads after.
func saved(_ w: World, _ id: String) async {
    guard let ls = w.d.sessions.existing(id) else { return }
    await withCheckedContinuation { c in ls.inOrder { c.resume() } }
}
/// The agent begins a turn, which is listed with its snapshot kept once the turn's own work has run. That is git runs on
/// a queue of low priority, so on a busy Mac they take seconds: awaited, not given a time.
@discardableResult
func beginTurn(_ w: World, _ live: LiveSession) async throws -> SessionTurns.Mark {
    live.noteTurn(.working)
    await live.turnWorkDone()
    return try #require(try await w.c.call(SessionTurns(id: live.snapshot.id)).first)
}
/// `daemon(agents:)` with one project (`makeRepo`) added.
func world(agents: [AgentManifest] = []) async throws -> World {
    let (d, c, root) = try daemon(agents: agents)
    return (d, c, root, try await c.call("repo.add", .obj(["path": .string(try makeRepo())]), as: Repo.self))
}

/// The project's first workspace: its own folder.
func firstWorkspace(_ w: World) async throws -> Worktree {
    try #require(try await w.c.call("worktree.list", as: [Worktree].self).first { $0.repoId == w.repo.id })
}

extension PermissionWaits {
    /// Answers the hook that waits longest, whatever it asked. Returns whether one waited.
    @discardableResult
    func answerPermission(_ id: String, _ answer: String?) -> Bool {
        waits.withLock { $0[id]?.first }.map { answerPermission(id, answer, to: $0.question) } ?? false
    }
}

/// The change the user is asked about in `worktree`, once it's listed: the agent's row shows the question a moment
/// before (`Databases.answered`).
func askedRun(_ w: World, _ worktree: String) async throws -> DatabaseRun {
    var run: DatabaseRun?
    _ = try await waitFor {
        run = try await w.c.call(DatabaseActivity(worktreeId: worktree)).runs.first { $0.state == .asks }
        return run != nil
    }
    return try #require(run)
}

/// Sessions left alone this long pause (0: never).
func hibernate(after minutes: Double, _ c: RPCClient) async throws {
    _ = try await c.call("settings.set", .obj(["key": "sessions.hibernateMinutes", "value": .double(minutes)]))
}

/// Whether `id` is paused for being idle once the ticker's clock is an hour on (sessions pausing after a minute): the
/// pause the ticker makes, without waiting for it on the real clock.
func pausedWhenIdle(_ w: World, _ id: String) async throws -> Bool {
    _ = try w.d.sessions.settings.set(SettingKeys.hibernateMinutes.key, .double(1))
    defer { _ = try? w.d.sessions.settings.set(SettingKeys.hibernateMinutes.key, .double(0)) }
    return try await waitFor(15) {
        w.d.sessions.pausingIdle.withLock { $0.lookedAt = .distantPast }   // each try a round that looks
        w.d.sessions.tick(now: Date() + 3600)
        return try w.d.store.session(id)?.status == .paused
    }
}

/// A new workspace on `branch`, its setup not run.
func workspace(_ w: World, _ branch: String) async throws -> Worktree {
    try await w.c.call(
        "worktree.create", .obj(["repoId": .string(w.repo.id), "branch": .string(branch), "setup": false]),
        as: Worktree.self)
}

final class NoteBox: @unchecked Sendable {
    private let l = NSLock()
    private var out: [String: String] = [:]
    func add(_ m: String, _ p: JSONValue) {
        guard m == "event.output", let id = p["session"]?.string, let b = p["data"]?.string,
            let d = Data(base64Encoded: b)
        else { return }
        l.lock()
        out[id, default: ""] += String(decoding: d, as: UTF8.self)
        l.unlock()
    }
    /// Attaches `c` and hears the session from its first byte on: what it printed before the attach isn't an event, it's
    /// the history the attach answers with.
    func attach(_ c: RPCClient, _ id: String) async throws {
        let history = try await c.call(SessionAttach(id: id)).history
        let before = String(decoding: Data(base64Encoded: history) ?? Data(), as: UTF8.self)
        l.withLock { out[id] = before + (out[id] ?? "") }
    }
    func output(_ id: String) -> String {
        l.lock()
        defer { l.unlock() }
        return out[id] ?? ""
    }
}
