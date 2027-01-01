import Agents
import Core
import CoreEvents
import Foundation
import TestSupport
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

private func listed(_ c: RPCClient, _ id: String) async throws -> Session? {
    try await c.call("session.list", as: [Session].self).first { $0.id == id }
}

/// A closed tab's session waits out of sight: no list has it and no window hears of it, while it runs on. Undo brings
/// back the same process, with what it did meanwhile.
@Test func aHeldSessionIsHiddenAndSilentAndComesBackTheSame() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s: Session = try await w.c.call(
        "session.create", .obj(["cwd": .string(w.root.path), "command": .string(staysUp)]), as: Session.self)
    let heard = OSAllocatedUnfairLock(initialState: 0)
    let ls = try #require(w.d.sessions.existing(s.id))
    await withCheckedContinuation { c in ls.inOrder { c.resume() } }   // its start is told before it's held
    _ = try await w.c.call("session.hold", .obj(["id": .string(s.id)]))
    w.c.onEvent = { e in if let e = e as? Session, e.id == s.id { heard.withLock { $0 += 1 } } }
    _ = try await w.c.call("session.hook", .obj(["id": .string(s.id), "event": "working"]))
    #expect(try await waitFor { w.d.sessions.existing(s.id)?.snapshot.status == .working })
    await withCheckedContinuation { c in ls.inOrder { c.resume() } }   // every change so far saved and sent
    #expect(try await listed(w.c, s.id) == nil)
    #expect(heard.withLock { $0 } == 0)
    #expect(kill(s.pid, 0) == 0)
    let back = try await w.c.call("session.unhold", .obj(["id": .string(s.id)]), as: Session?.self)
    #expect(back?.pid == s.pid && back?.status == .working)
    #expect(try await listed(w.c, s.id)?.status == .working)
    #expect(try await waitFor { heard.withLock { $0 } > 0 })
    #expect(try await w.c.call("session.unhold", .obj(["id": .string(s.id)])) == .null)   // held once, back once
}

/// Past the wait the session ends as a kill ends it, and every window hears that it ended. Undo then has nothing.
@Test func aHoldRunsOutAndTheSessionEnds() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    w.d.sessions.live.holds.wait.withLock { $0 = 0.3 }
    let s: Session = try await w.c.call(
        "session.create", .obj(["cwd": .string(w.root.path), "command": .string(staysUp)]), as: Session.self)
    let ended = OSAllocatedUnfairLock(initialState: false)
    w.c.onEvent = { e in if let e = e as? Session, e.id == s.id, e.status == .exited { ended.withLock { $0 = true } } }
    _ = try await w.c.call("session.hold", .obj(["id": .string(s.id)]))
    #expect(try await waitFor(20) { try await listed(w.c, s.id)?.status == .exited })   // a kill takes its grace
    #expect(kill(s.pid, 0) != 0)
    #expect(try await waitFor { ended.withLock { $0 } })
    #expect(try await w.c.call("session.unhold", .obj(["id": .string(s.id)])) == .null)
}

/// Closing a working agent stops its turn as Esc does; any other session gets no key. A key typed after the hold shows
/// where the Esc would be.
@Test func onlyAWorkingAgentGetsEscWhenHeld() async throws {
    let dir = tmp()
    func typed(_ agent: String) -> String { dir.appendingPathComponent(agent).path }
    let w = try daemon(
        agents: ["busy", "quiet"].map {
            AgentManifest(
                id: $0, name: $0, command: "/bin/bash", args: ["-c", "stty raw -echo; exec cat -u > '\(typed($0))'"])
        })
    defer { w.d.stop() }
    for (agent, keys) in [("busy", "\u{1B}x"), ("quiet", "x")] {
        let file = typed(agent)
        let s: Session = try await w.c.call(
            "session.create", .obj(["cwd": .string(w.root.path), "agent": .string(agent)]), as: Session.self)
        #expect(try await waitFor { FileManager.default.fileExists(atPath: file) })
        if agent == "busy" {
            _ = try await w.c.call("session.hook", .obj(["id": .string(s.id), "event": "working"]))
            #expect(try await waitFor { w.d.sessions.existing(s.id)?.snapshot.status == .working })
        }
        _ = try await w.c.call("session.hold", .obj(["id": .string(s.id)]))
        _ = try await w.c.call("session.write", .obj(["id": .string(s.id), "text": "x"]))
        #expect(try await waitFor { (try? String(contentsOfFile: file, encoding: .utf8))?.hasSuffix("x") == true })
        #expect(try String(contentsOfFile: file, encoding: .utf8) == keys, "\(agent)")
    }
}
