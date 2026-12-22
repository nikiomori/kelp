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

/// A chat's steps lead on: to the artifact page one used, by its title, and to what one printed and showed.
@Test func aChatsStepsLeadToTheirPagesAndResults() async throws {
    let w = try await world(agents: [
        .init(id: "claude", name: "Claude", command: "/bin/sh", args: ["-c", "exec sleep 30"])
    ])
    defer { w.d.stop() }
    let workspace = try await firstWorkspace(w)
    let folder = Artifacts.dir(root: workspace.path).appendingPathComponent("notes")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var record = ArtifactRecord(type: "page", title: "Notes", created: Date(), url: "https://claude.ai/artifact/abc")
    record.serviceId = "0d3f-uuid"
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    try encoder.encode(record).write(to: folder.appendingPathComponent("artifact.json"))
    let s = try await w.c.call(SessionCreate(worktreeId: workspace.id, agent: "claude"))
    let file = tmp().appendingPathComponent(UUID().uuidString + ".jsonl")
    defer { try? FileManager.default.removeItem(at: file) }
    let picture = Data("PNG".utf8)
    let call: [String: Any] = [
        "type": "tool_use", "id": "p", "name": "mcp__claude-artifacts__read_artifact", "input": ["slug": "0d3f-uuid"]
    ]
    let shown: [[String: Any]] = [
        ["type": "text", "text": "Read it"],
        ["type": "image", "source": ["type": "base64", "data": picture.base64EncodedString()]]
    ]
    let result: [String: Any] = ["type": "tool_result", "tool_use_id": "p", "content": shown]
    try [("assistant", call), ("user", result)].map { role, block in
        try JSONSerialization.data(withJSONObject: ["type": role, "message": ["content": [block]]]) + Data("\n".utf8)
    }.reduce(Data(), +).write(to: file)
    _ = try await w.c.call(SessionHook(id: s.id, event: "working", transcript: file.path))
    let turn = try #require(try await w.c.call(SessionConversation(id: s.id))?.turns.first)
    let page = try #require(turn.pages?.first)
    #expect(
        page.item.target == "https://claude.ai/artifact/abc" && page.item.title == "Notes" && page.doing == .reading)
    #expect(turn.steps?.first?.pictures == 1)
    #expect(try await w.c.call(SessionStepResult(id: s.id, step: "p"))?.text == "Read it")
    #expect(try await w.c.call(SessionStepResult(id: s.id, step: "p", picture: 0))?.picture == picture)
    #expect(try await w.c.call(SessionStepResult(id: s.id, step: "gone")) == nil)
}
