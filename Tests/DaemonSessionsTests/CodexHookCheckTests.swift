import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// What `hooks/list` answers, with Kelp's hooks trusted or not, and one of the user's own among them.
private func listed(trusted: Bool, leaving: String? = nil) -> [String: Any] {
    let ours: [[String: Any]] = CodexHooks.events.filter { $0.label != leaving }.map {
        ["key": CodexHooks.key($0.label), "trustStatus": trusted ? "trusted" : "untrusted"]
    }
    let theirs: [String: Any] = ["key": "/Users/me/.codex/hooks.json:stop:0:0", "trustStatus": "trusted"]
    return ["id": 2, "result": ["data": [["cwd": "/tmp", "hooks": ours + [theirs], "warnings": [], "errors": []]]]]
}

/// Codex's hooks go on only when Codex lists every one of Kelp's as trusted; it's asked once per binary.
@Test func codexGetsKelpsHooksOnlyWhenItTrustsThemAll() {
    #expect(CodexHookCheck.agrees(listed(trusted: true)))
    #expect(!CodexHookCheck.agrees(listed(trusted: false)))
    #expect(!CodexHookCheck.agrees(listed(trusted: true, leaving: "stop")), "an older Codex without one of the events")
    #expect(!CodexHookCheck.agrees(nil) && !CodexHookCheck.agrees(["id": 2, "error": ["message": "unknown method"]]))

    let asked = OSAllocatedUnfairLockBox()
    let check = CodexHookCheck { _ in
        asked.bump()
        return listed(trusted: true)
    }
    #expect(check.agrees("/bin/sh") && check.agrees("/bin/sh") && asked.count == 1)
}

/// On a Mac with Codex: the Codex installed takes Kelp's hooks as they're passed (the hash is still Codex's).
@Test(.enabled(if: (try? LoginPath.resolve("codex")) != nil))
func theInstalledCodexTrustsKelpsHooks() throws {
    let codex = try LoginPath.resolve("codex")
    // The tests' own CODEX_HOME (TestIsolation), empty: Codex won't start in a home that isn't there.
    if let home = ProcessInfo.processInfo.environment["CODEX_HOME"] {
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
    }
    // Asked again when it doesn't: Codex sets up a new home as it first starts, and one starting there meanwhile (for
    // another test, which reads its limits) quits without an answer.
    var answer: [String: Any]?
    let agrees = waitBlocking(15) {
        answer = CodexHookCheck.hooksList(codex)
        return CodexHookCheck.agrees(answer)
    }
    #expect(agrees, "\(String(describing: answer).prefix(600))")
    // The hooks a host's Codex gets, asked of this one: the same hash for their commands.
    let host = AgentUsage.askCodex(
        path: codex, args: CodexHooks.hostArgs, method: "hooks/list",
        params: #"{"cwds":["# + ShellQuote.doubleQuoted(tmp().path) + "]}", within: 5)
    #expect(
        CodexHookCheck.agrees(host, events: CodexHooks.hostEvents), "\(String(describing: host).prefix(600))")
}

/// A host is asked once, with its own hooks, apart from the Codex on this Mac.
@Test func aHostsCodexIsAskedOnceWithItsOwnHooks() {
    let asked = OSAllocatedUnfairLockBox()
    @Sendable func trusted() -> [String: Any] {
        let hooks = CodexHooks.hostEvents.map { ["key": CodexHooks.key($0.label), "trustStatus": "trusted"] }
        return ["result": ["data": [["hooks": hooks]]]]
    }
    let check = CodexHookCheck(
        ask: { _ in nil },
        askHost: { _ in
            asked.bump()
            return trusted()
        })
    let host = RemoteHost(host: "box", path: "/srv/app")
    #expect(check.agrees(on: host) && check.agrees(on: host))
    #expect(asked.count == 1)
    #expect(!check.agrees("/usr/bin/true"))   // this Mac's Codex is its own question
    #expect(!CodexHookCheck.agrees(trusted()))   // the local hooks aren't the host's
}

private final class OSAllocatedUnfairLockBox: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func bump() { lock.withLock { n += 1 } }
    var count: Int { lock.withLock { n } }
}

/// A Codex that said no isn't asked again at each start (up to 5 s each, 10 on a host), only once that no is old: it may
/// have given no answer because its Mac was busy. Its yes then stands.
@Test(arguments: [nil, RemoteHost(host: "box", path: "/srv/app")])
func aNoStandsAWhileThenCodexIsAskedAgain(host: RemoteHost?) {
    func starts(_ n: Int, noStands: TimeInterval) -> (agreed: [Bool], asked: Int) {
        let asked = OSAllocatedUnfairLockBox()
        @Sendable func noAnswerAtFirst() -> [String: Any]? {
            asked.bump()
            return asked.count == 1 ? nil : listed(trusted: true)
        }
        let check = CodexHookCheck(
            ask: { _ in noAnswerAtFirst() }, askHost: { _ in noAnswerAtFirst() }, noStands: noStands)
        return ((0..<n).map { _ in host.map(check.agrees(on:)) ?? check.agrees("/bin/sh") }, asked.count)
    }
    #expect(starts(3, noStands: 600) == ([false, false, false], 1))
    #expect(starts(3, noStands: 0) == ([false, true, true], 2))
}

/// A chat's status comes from Codex's hooks only when its command line has them. A Codex that doesn't trust them gets
/// none, nor does one in a dev container, though the Codex on this Mac trusts them: their screens are read.
@Test(arguments: [(true, false, true), (false, false, false), (true, true, false)])
func codexsHooksCountOnlyWhereTheyWerePassed(trusts: Bool, inContainer: Bool, hooked: Bool) async throws {
    let w = try await world()
    defer { w.d.stop() }
    let codex = w.root.appendingPathComponent("codex").path, answer = w.root.appendingPathComponent("answer").path
    try JSONSerialization.data(withJSONObject: listed(trusted: trusts)).write(to: URL(fileURLWithPath: answer))
    try "#!/bin/sh\nwhile read -r l; do case $l in *hooks/list*) cat '\(answer)'; echo;; esac; done\n"
        .write(toFile: codex, atomically: true, encoding: .utf8)
    chmod(codex, 0o755)
    if inContainer {
        try w.d.store.setDaemonState(Repo.devContainerKey, [w.repo.id])
        try "{}".write(toFile: w.repo.path + "/.devcontainer.json", atomically: true, encoding: .utf8)
    }
    let setup = w.d.sessions.setup,
        manifest = AgentManifest(id: "codex", name: "Codex", command: codex, hooks: .codexConfig)
    var env: [String: String] = [:]
    let run = try setup.launch([codex], cwd: w.repo.path, manifest: manifest, tmux: nil, env: &env)
    let live = setup.liveManifest(manifest, cwd: w.repo.path, worktreeId: nil, env: env, argv: [codex] + run)
    #expect((live.hooks == .codexConfig) == hooked)
    #expect(run.contains { $0.contains("trusted_hash") } == hooked)
}
