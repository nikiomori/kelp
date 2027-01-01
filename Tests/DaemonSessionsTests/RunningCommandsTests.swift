import Core
import Foundation
import TestSupport
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

/// A command an agent left in the background is known by its shell, whatever the agent: since when it runs, the port it
/// listens on and the last lines it printed. Stop ends it with what it started, and nothing else.
@Test func aCommandLeftRunningIsKnownAndStopped() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let server = "python3 serve.py --as 'a page'", waits = "tail -f /dev/null; true", part = "tail -f"
    let files = [
        "serve.py": """
        import socket
        s = socket.socket(); s.bind(("127.0.0.1", 0)); s.listen()
        print("one\\n\\x1b[32mready\\x1b[0m\\nPort", s.getsockname()[1], flush=True); s.accept()
        """,
        // As an agent does: a shell for each command, its output in a file.
        "agent.sh": """
        /bin/zsh -c "\(server); true" > out.txt 2>&1 &
        /bin/zsh -c "\(waits)" > other.txt 2>&1 &
        cat
        """
    ]
    for (name, text) in files {
        try text.write(to: w.root.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    let id = try await w.c.call(SessionCreate(cwd: w.root.path, command: "/bin/bash agent.sh")).id
    let live = try #require(w.d.sessions.existing(id))
    #expect(live.running().isEmpty)   // the agent named none of them
    // The first is in the words of the third.
    live.state.withLock { $0.record.background = [part, server, waits, "one that ended"] }
    let last = OSAllocatedUnfairLock<[RunningEvent.Command]>(initialState: [])
    w.c.onNotification = { method, params in
        guard method == RunningEvent.name, let event = try? params.decode(RunningEvent.self) else { return }
        last.withLock { $0 = event.commands }
    }
    w.c.notify(WatchStart(.running, id))
    func told() -> [RunningEvent.Command] { last.withLock { $0 } }
    #expect(try await waitFor(20) { told().first { $0.command == server }?.ports.isEmpty == false })
    let all = told(), page = try #require(all.first { $0.command == server })
    #expect(Set(all.map(\.command)) == [server, waits])
    #expect(page.ports.map { "one\nready\nPort \($0.port)" } == [page.printed])
    #expect(abs(page.since.timeIntervalSinceNow) < 60)
    _ = try await w.c.call(SessionRunningStop(id: id, pid: page.pid))
    #expect(try await waitFor(20) { told().map(\.command) == [waits] })
    #expect(try await waitFor(20) { !page.ports.contains { kill($0.pid, 0) == 0 } })
    await #expect(throws: RPCError.self) { _ = try await w.c.call(SessionRunningStop(id: id, pid: page.pid)) }
    let own = live.pty.pid   // the agent itself is none of its commands
    await #expect(throws: RPCError.self) { _ = try await w.c.call(SessionRunningStop(id: id, pid: own)) }
}
