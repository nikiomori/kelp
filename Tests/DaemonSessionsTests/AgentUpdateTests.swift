import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A session whose /restart would land in `cat`, which prints it, still starting up.
private func started(_ w: World) async throws -> (Session, LiveSession) {
    let wt = try await firstWorkspace(w)
    let s = try await w.c.call(SessionCreate(worktreeId: wt.id, command: "stty -echo; echo ready; exec cat"))
    return (s, try #require(w.d.sessions.live[s.id]))
}

/// Once the program is there to read, the session counts as started up, without the quiet seconds that takes.
private func startUp(_ w: World, _ turn: (Session, LiveSession)) async throws {
    #expect(try await waitFor(30) { try await w.c.call(SessionRead(id: turn.0.id)).contains("ready") })
    turn.1.state.withLock { $0.startedUp = true }
}

/// A `started` session once it started up and its turn ended with this payload. Sessions a test needs are all started
/// before the first is waited for, so they start up side by side.
private func finished(
    _ w: World, _ turn: (Session, LiveSession), tasks: [JSONValue]? = nil, crons: [JSONValue]? = nil
) async throws -> (Session, LiveSession) {
    let (s, ls) = turn
    try await startUp(w, turn)
    _ = try await w.c.call(SessionSend(id: s.id, text: "a prompt"))
    // `cat` said it back: no output comes later to count as the session not being quiet.
    #expect(try await waitFor(10) { try await w.c.call(SessionRead(id: s.id)).contains("a prompt") })
    _ = try await w.c.call(SessionHook(id: s.id, event: "done", backgroundTasks: tasks, sessionCrons: crons))
    #expect(try await waitFor(10) { ls.snapshot.status == .done })
    return (s, ls)
}

/// Its turn over and nothing left to lose, the agent is restarted: once for a version, again for the next one.
@Test func anIdleAgentRestartsOncePerVersion() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let (s, ls) = try await finished(w, started(w))
    #expect(!ls.restartAgent(into: "v2", quiet: 3600))   // not quiet for long enough
    #expect(ls.restartAgent(into: "v2", quiet: 0))
    #expect(try await waitFor(10) { try await w.c.call(SessionRead(id: s.id)).contains("/restart") })
    #expect(!ls.restartAgent(into: "v2", quiet: 0))
    #expect(ls.restartAgent(into: "v3", quiet: 0))
}

/// On the ticker: with "update while idle" on, an outdated Claude Code is restarted, one session a round (15 s apart),
/// never another agent's; with it off, none.
@Test func theTickerRestartsOneOutdatedClaudeCodeARound() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let begun = [try await started(w), try await started(w), try await started(w)]
    var turns: [LiveSession] = []
    for turn in begun { turns.append(try await finished(w, turn).1) }
    for ls in turns.prefix(2) { _ = ls.update { $0.agent = Session.claudeAgent } }
    for ls in turns { ls.state.withLock { $0.lastOutputAt = .distantPast } }   // quiet long enough
    let start = Date().addingTimeInterval(3600)   // past whatever the daemon's own ticker took
    func round(_ at: TimeInterval) {
        w.d.sessions.updates.restartOutdated(
            now: start + at, installed: { "/u/claude/versions/2" }, running: { _ in "/u/claude/versions/1" })
    }
    func restarted() -> [Bool] { turns.map { ls in ls.state.withLock { $0.updatedTo != nil } } }
    _ = try await w.c.call(SettingsSet(key: SettingKeys.updateIdle.key, value: .bool(false)))
    round(0)
    #expect(restarted() == [false, false, false], "the setting is off")
    _ = try await w.c.call(SettingsSet(key: SettingKeys.updateIdle.key, value: .bool(true)))
    round(1)
    #expect(restarted() == [false, false, false], "the round 1 s ago counts: 15 s apart")
    round(20)
    #expect(restarted().filter { $0 }.count == 1 && !restarted()[2], "one Claude Code a round")
    round(40)
    round(60)
    #expect(restarted() == [true, true, false], "the other next, the plain program never")
}

/// Quiet isn't idle: what runs in the background and the timers of a /loop would be lost with the program.
@Test func anAgentWithSomethingToWakeItIsLeftAlone() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let server: JSONValue = .obj(["id": "b1", "type": "shell", "status": "running", "command": "tail -f app.log"])
    let cron: JSONValue = .obj(["id": "c1", "schedule": "*/5 * * * *", "recurring": true, "prompt": "go on"])
    let (tasks, crons) = (try await started(w), try await started(w))
    #expect(!(try await finished(w, tasks, tasks: [server]).1.restartAgent(into: "v2", quiet: 0)))
    #expect(!(try await finished(w, crons, crons: [cron]).1.restartAgent(into: "v2", quiet: 0)))
}

/// Any key since the last line sent: /restart would land behind what's in the box and its Return send both. ↑ puts an old
/// prompt there without a character for `typing` to see.
@Test func anAgentWithKeysInItsBoxIsLeftAlone() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let (s, ls) = try await finished(w, started(w))
    func keys(_ k: String) async throws {
        let before = ls.inputs
        _ = try await w.c.call(SessionWrite(id: s.id, base64: Data(k.utf8).base64EncodedString()))
        #expect(try await waitFor(5) { ls.inputs > before })
    }
    try await keys("\u{1B}[I")   // focus coming back to the tab is no key
    try await keys("\u{1B}[A")
    #expect(!ls.restartAgent(into: "v2", quiet: 0))
    try await keys("\r")
    #expect(ls.restartAgent(into: "v2", quiet: 0))
}

/// Before its first turn, while it works and while it asks, there's no moment to take.
@Test func onlyAFinishedTurnCounts() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let fresh = try await started(w), asks = try await started(w)
    try await startUp(w, fresh)
    #expect(!fresh.1.restartAgent(into: "v2", quiet: 0))
    let (s, done) = try await finished(w, asks)
    _ = try await w.c.call(SessionHook(id: s.id, event: "waiting"))
    #expect(try await waitFor(10) { done.snapshot.status == .waiting })
    #expect(!done.restartAgent(into: "v2", quiet: 0))
    _ = try await w.c.call(SessionHook(id: s.id, event: "working"))
    #expect(try await waitFor(10) { done.snapshot.status == .working })
    #expect(!done.restartAgent(into: "v2", quiet: 0))
}

@Test func onlyANativeInstallOnAnotherVersionIsOutdated() {
    let versions = "/Users/me/.local/share/claude/versions"
    #expect(AgentUpdates.outdated(running: "\(versions)/2.1.314", installed: "\(versions)/2.1.315"))
    #expect(!AgentUpdates.outdated(running: "\(versions)/2.1.314", installed: "\(versions)/2.1.314"))
    #expect(
        !AgentUpdates.outdated(
            running: "/opt/homebrew/Caskroom/claude-code/2.1.314/claude",
            installed: "/opt/homebrew/Caskroom/claude-code/2.1.315/claude"))
    #expect(!AgentUpdates.outdated(running: "/usr/bin/ssh", installed: "\(versions)/2.1.315"))
    #expect(!AgentUpdates.outdated(running: nil, installed: "\(versions)/2.1.315"))
}

/// The newest version of an agent on npm is read from the registry itself, so a Mac without npm hears of it too. The
/// release's own version counts, not the first number in its description.
@Test func theNewestVersionOfAnAgentOnNpmIsInTheRegistry() throws {
    let folder = tmp(), release = folder.appendingPathComponent("@maker/agent/latest")
    try FileManager.default.createDirectory(
        at: release.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let program = folder.appendingPathComponent("agent")
    try "#!/bin/sh\necho agent 1.9.0\n".write(to: program, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    try #"{"dependencies":{"other":"7.8.9"},"version":"1.10.0"}"#.write(to: release, atomically: true, encoding: .utf8)
    let agent = AgentManifest(id: "agent", name: "Agent", command: program.path, npm: "@maker/agent")
    #expect(
        AgentsVersions.read(agent, registry: folder.absoluteString)
            == .init(id: "agent", version: "1.9.0", latest: "1.10.0"))
}

/// An agent that isn't on npm has its newest version read from the page its manifest names, whose first version number
/// it is. Without a page nothing is known, so nothing is offered.
@Test func theNewestVersionOfAnAgentOffNpmIsOnItsPage() throws {
    let folder = tmp()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let program = folder.appendingPathComponent("agent"), page = folder.appendingPathComponent("install")
    try "#!/bin/sh\necho 2026.10.22-27dcf5f\n".write(to: program, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    try "echo Installing 2026.12.23-045d656\necho was 2026.10.22\n".write(to: page, atomically: true, encoding: .utf8)
    var agent = AgentManifest(id: "agent", name: "Agent", command: program.path, newestAt: page.absoluteString)
    #expect(
        AgentsVersions.read(agent) == .init(id: "agent", version: "2026.10.22", latest: "2026.12.23"))
    agent.newestAt = nil
    #expect(AgentsVersions.read(agent) == .init(id: "agent", version: "2026.10.22", latest: nil))
    agent.command = folder.appendingPathComponent("gone").path
    #expect(AgentsVersions.read(agent) == nil)
}
