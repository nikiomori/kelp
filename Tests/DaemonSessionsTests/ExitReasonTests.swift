import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// An agent that ends with an error says why on its row, in its own words. One that said nothing says its exit code,
/// as a command does, whose output is in sight.
@Test func anAgentThatFailsSaysWhy() async throws {
    let rows: [(prints: String, code: Int, agent: Bool, summary: String)] = [
        ("printf 'error: no such session\\nUsage: x\\n'", 1, true, "error: no such session"),
        ("true", 3, true, ExitReason.unsaid(3)), ("echo Bye", 0, true, ""),
        ("echo 'error: no such file'", 2, false, ExitReason.unsaid(2))
    ]
    let agents = rows.indices.map {
        AgentManifest(
            id: "a\($0)", name: "A", command: "/bin/sh", args: ["-c", "\(rows[$0].prints); exit \(rows[$0].code)"])
    }
    let w = try daemon(agents: agents)
    defer { w.d.stop() }
    for (row, agent) in zip(rows, agents) {
        let session = try await w.c.call(
            row.agent
                ? SessionCreate(cwd: w.root.path, agent: agent.id)
                : SessionCreate(cwd: w.root.path, command: "\(row.prints); exit \(row.code)"))
        func now() async throws -> Session? { try await w.c.call(SessionList()).first { $0.id == session.id } }
        #expect(try await waitFor(10) { try await now()?.status == .exited })
        let ended = try await now()
        #expect(ended?.summary == row.summary && ended?.exitCode == row.code, "\(row)")
    }
}

/// A message its agent ended before taking goes to the one a restart starts, once.
@Test func whatAnAgentDidNotTakeIsSentAfterARestart() async throws {
    let flags = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
    defer { for flag in ["go", "fine"] { try? FileManager.default.removeItem(atPath: flags + flag) } }
    let fails = "[ -e '\(flags)fine' ] && exec cat; while [ ! -e '\(flags)go' ]; do sleep 0.05; done; exit 1"
    let w = try daemon(agents: [AgentManifest(id: "fake", name: "Fake", command: "/bin/sh", args: ["-c", fails])])
    defer { w.d.stop() }
    let first = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "fake"))
    _ = try await w.c.call(SessionSend(id: first.id, text: "Look at the queue"))   // it hasn't drawn yet, so this waits
    FileManager.default.createFile(atPath: flags + "go", contents: nil)
    #expect(try await waitFor(10) { w.d.sessions.existing(first.id) == nil })
    FileManager.default.createFile(atPath: flags + "fine", contents: nil)
    let second = try await w.c.call(SessionRestart(id: first.id))
    let live = try #require(w.d.sessions.existing(second.id))
    #expect(live.state.withLock { $0.pendingPrompts.map(\.text) } == ["Look at the queue"])
    #expect(try await w.d.store.db.read { try OwedInput.fetchCount($0) } == 0)
}

/// A session that ends while the list is being read is listed as ended, with its reason.
@Test func aSessionThatEndsAsItIsListedHasEnded() async throws {
    let w = try daemon(agents: [])
    defer { w.d.stop() }
    try await w.d.store.db.write { db in   // enough to read that an end comes in the middle of it
        for i in 0..<1000 { try Session(id: "old\(i)", cwd: "/", command: "x", status: .exited).insert(db) }
    }
    let id = try await w.c.call(SessionCreate(cwd: w.root.path, command: "read line; exit 2")).id
    let live = try #require(w.d.sessions.existing(id)), saving = DispatchSemaphore(value: 0)
    live.inOrder { saving.wait() }   // its end isn't saved until the first list is here
    _ = try await w.c.call(SessionSend(id: id, text: "", enter: true))
    #expect(try await waitFor(10) { live.snapshot.status == .exited })
    try await withThrowingTaskGroup(of: Session?.self) { lists in
        for _ in 0..<8 { lists.addTask { try await w.c.call(SessionList()).first { $0.id == id } } }
        for try await row in lists {
            saving.signal()
            #expect(row?.status == .exited && row?.summary == ExitReason.unsaid(2) && row?.exitCode == 2)
        }
    }
}
