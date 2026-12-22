import Core
import Foundation
import Testing
import os

@testable import Daemon

/// The conversation events a client heard, in order.
private final class Heard: Sendable {
    private let all = OSAllocatedUnfairLock<[ConversationEvent]>(initialState: [])
    func listen(_ c: RPCClient) {
        c.onNotification = { [self] method, params in
            guard method == ConversationEvent.name, let event = try? params.decode(ConversationEvent.self) else {
                return
            }
            all.withLock { $0.append(event) }
        }
    }
    var version: String? { all.withLock { $0.last?.version } }
}

/// Whoever shows a chat hears of each line its agent writes, and reads the conversation with it.
@Test func aChatsConversationIsPushedAsItGrows() async throws {
    let w = try await world(agents: [
        .init(id: "claude", name: "Claude", command: "/bin/sh", args: ["-c", "exec sleep 30"])
    ])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, agent: "claude"))
    let file = tmp().appendingPathComponent(UUID().uuidString + ".jsonl")
    defer { try? FileManager.default.removeItem(at: file) }
    func line(_ role: String, _ text: String) -> Data {
        Data(#"{"type":"\#(role)","timestamp":"2026-12-22T10:00:00.000Z","message":{"content":"\#(text)"}}"#.utf8)
            + Data("\n".utf8)
    }
    try line("user", "Hi").write(to: file)
    _ = try await w.c.call(SessionHook(id: s.id, event: "working", transcript: file.path))
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.conversation, s.id))
    #expect(try await waitFor(10) { heard.version?.isEmpty == false })
    let first = heard.version
    #expect(try await w.c.call(SessionConversation(id: s.id))?.turns.map(\.text) == ["Hi"])
    let handle = try FileHandle(forWritingTo: file)
    try handle.seekToEnd()
    try handle.write(contentsOf: line("assistant", "Hello."))
    try handle.close()
    #expect(try await waitFor(10) { heard.version != first })
    #expect(try await w.c.call(SessionConversation(id: s.id))?.turns.map(\.text) == ["Hi", "Hello."])
}

/// An agent that asks something before it starts has no conversation yet, and whoever shows its chat hears that it asks.
@Test func aChatSaysItsAgentAsksBeforeItStarts() async throws {
    let w = try await world(agents: [
        .init(
            id: "claude", name: "Claude", command: "/bin/sh",
            args: ["-c", "printf 'Do you trust this folder?\\n'; exec sleep 30"])
    ])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, agent: "claude"))
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.conversation, s.id))
    #expect(try await waitFor(10) { heard.version == "asks" })
    #expect(try await w.c.call(SessionConversation(id: s.id))?.asksFirst == true)
}
