import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// `kelp <args>` left running against this daemon, from a terminal of the user's: what it printed so far. The test ends
/// it.
private func following(_ w: World, _ args: [String]) throws -> (p: Process, out: () -> String) {
    let file = w.root.appendingPathComponent("kelp-\(UUID().uuidString).out")
    FileManager.default.createFile(atPath: file.path, contents: nil)
    let out = try FileHandle(forWritingTo: file), p = Process()
    p.executableURL = URL(fileURLWithPath: try builtProduct("kelp"))
    p.arguments = args
    var env = ProcessInfo.processInfo.environment
    env["KELP_SESSION"] = nil
    env["KELP_HOME"] = w.root.path   // its socket: never Kelp's own daemon
    p.environment = env
    (p.standardOutput, p.standardError) = (out, out)
    try p.run()
    try out.close()
    return (p, { (try? String(contentsOf: file, encoding: .utf8)) ?? "" })
}

/// `kelp events` prints the daemon's events as they come, a line each (`--json`: an object of the event and its
/// fields), and with `--session` only those about that session. It only listens: a paused session stays paused.
@Test func kelpEventsFollowsWhatTheDaemonSays() async throws {
    let resumable = AgentManifest(
        id: "resumable", name: "Resumable", command: "/bin/cat", args: [], resumeArgs: ["--resume"])
    let w = try await world(agents: [resumable])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let a = try await w.c.call(SessionCreate(worktreeId: wt.id, agent: "resumable", title: "A"))
    let b = try await w.c.call(SessionCreate(worktreeId: wt.id, command: "cat", title: "B"))
    _ = try await w.c.call(SessionHook(id: a.id, event: "done"))
    #expect(try await pausedWhenIdle(w, a.id))
    let all = try following(w, ["events"]), mine = try following(w, ["events", "--session", a.id, "--json"])
    defer {
        all.p.terminate()
        mine.p.terminate()
    }
    // Renamed until both print it: each listens from when it asked, and events before that aren't theirs.
    #expect(
        try await waitFor(20) {
            let word = UUID().uuidString.prefix(6)
            _ = try await w.c.call(SessionRename(id: b.id, title: "B\(word)"))
            _ = try await w.c.call(SessionRename(id: a.id, title: "A\(word)"))
            return all.out().contains(#""title":"B"#) && mine.out().contains(#""title":"A"#)
        })
    #expect(all.out().split(separator: "\n").contains { $0.hasPrefix("event.session {") && $0.contains(b.id) })
    let lines: [JSONValue?] = mine.out().split(separator: "\n").map {
        try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8))
    }
    let named = lines.map { $0?["params"]?["id"]?.string }
    #expect(!lines.isEmpty && lines.allSatisfy { $0?["event"] != nil } && Set(named) == [a.id], "\(mine.out())")
    #expect(try await w.c.call(SessionList()).first { $0.id == a.id }?.status == .paused)
}
