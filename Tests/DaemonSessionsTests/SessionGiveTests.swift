import AgentData
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// An agent reads the chat the user gave it, and does nothing else there; no other agent does, nor once it's closed.
@Test func whoMayReadAGivenChat() async throws {
    let r = try RuleRecords()
    defer { r.d.stop() }
    let given = try r.session {
        $0.origin = r.term.id
        $0.agent = "claude"
    }
    let closed = try r.session {
        $0.origin = r.term.id
        $0.status = .exited
    }
    let reader = try r.session { $0.agent = "claude" }, other = try r.session { $0.agent = "claude" }
    for id in [given.id, closed.id, given.id] { _ = try SessionGive(id: id, to: reader.id).handle(ChatReading.of(r.d)) }
    #expect(try r.d.store.session(reader.id)?.given == [closed.id, given.id])
    try expectRows(
        r.d,
        [
            (.session(reader.id), SessionText(id: given.id), true, "it reads the chat it was given"),
            (.session(reader.id), SessionText(id: closed.id), false, "not once that chat is closed"),
            (.session(reader.id), SessionContext(id: given.id), false, "nor its terminal"),
            (.session(reader.id), SessionSend(id: given.id, text: "x"), false, "nor types there"),
            (.session(reader.id), SessionKill(id: given.id), false, "nor stops it"),
            (.session(given.id), SessionText(id: reader.id), false, "it goes one way"),
            (.session(other.id), SessionText(id: given.id), false, "another agent wasn't given it"),
            (.session(other.id), SessionGive(id: given.id, to: other.id), false, "nor gives it to itself"),
            (.kelpd, SessionText(id: given.id), false, "nor does an extension's program"),
            (.user, SessionGive(id: given.id, to: other.id), true, "the user gives it")
        ])
}

@Test func aChatIsGivenOnlyToAnAgentOnThisMac() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let remote = try await remoteProject(c, host: "give-" + UUID().uuidString)
    let chat = Session(cwd: tmp().path, command: "cat"), far = Session(cwd: remote.repo.path, command: "claude")
    for session in [chat, far] { try d.store.save(session) }
    await #expect(throws: RPCError.self) { try await c.call(SessionGive(id: chat.id, to: far.id)) }
    await #expect(throws: RPCError.self) { try await c.call(SessionGive(id: "gone", to: chat.id)) }
    #expect(try d.store.session(far.id)?.given == nil)
}

/// The conversation of an agent whose file Kelp reads comes as prompts and answers; of any other, its terminal's end.
@Test func aChatReadsAsItsPromptsAndAnswers() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let file = tmp().appendingPathComponent("chat.jsonl")
    let lines = [
        #"{"type":"message","timestamp":"2026-12-22T09:41:00Z","message":{"role":"user","content":"Add a retry"}}"#,
        #"{"type":"message","message":{"role":"assistant","content":[{"type":"text","text":"Waits 1, 2, 4 s."}]}}"#
    ]
    try Data(lines.joined(separator: "\n").utf8).write(to: file)
    let chat = Session(cwd: tmp().path, command: "pi", agent: "pi", title: "Sync", argv: ["pi", "--session", file.path])
    try d.store.save(chat)
    #expect(
        try await c.call(SessionText(id: chat.id)) == """
            “Sync”, another chat in Kelp.

            ## User · 2026-12-22T09:41:00Z
            Add a retry

            ## Agent
            Waits 1, 2, 4 s.
            """)
    let other = Session(cwd: tmp().path, command: "x", agent: "other", title: "Other")
    try d.store.save(other)
    let log = d.sessions.root.appendingPathComponent("history/\(other.id).log")
    try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("printed".utf8).write(to: log)
    let printed = try await c.call(SessionText(id: other.id))
    #expect(printed.contains("the end of its terminal") && printed.hasSuffix("printed"))
}

/// A long chat gives its end and says how to get more; `all` gives everything read.
@Test func aLongChatGivesItsEndUnlessAskedForAll() {
    let turns = (0..<20).map {
        ConversationTurns.Turn(role: .user, text: "turn \($0) " + String(repeating: "x", count: 3000))
    }
    let end = SessionText.text(turns, title: "Long", id: "3F2A91C4-1", all: false)
    #expect(end.contains("kelp session read 3F2A91C4 --all") && end.contains("turn 19 ") && !end.contains("turn 0 "))
    let all = SessionText.text(turns, title: "Long", id: "3F2A91C4-1", all: true)
    #expect(all.contains("turn 0 ") && !all.contains("--all"))
}

/// A restarted agent goes on with its conversation, links included, so it keeps what it was given.
@Test func aRestartedChatKeepsWhatItWasGiven() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let chat = Session(cwd: tmp().path, command: "cat")
    try d.store.save(chat)
    let reader = try await c.call(SessionCreate(cwd: tmp().path, command: "cat"))
    // Its saves are slow: what it was given is still on its way to the store when it's restarted.
    let live = try #require(d.sessions.existing(reader.id))
    live.inOrder { _ = DispatchSemaphore(value: 0).wait(timeout: .now() + 1) }
    _ = try await c.call(SessionGive(id: chat.id, to: reader.id))
    let again = try await c.call(SessionRestart(id: reader.id))
    #expect(again.id != reader.id && again.given == [chat.id])
}

/// A chat has a new id after a restart. Links copied before it still find the chat, and who was given it still reads it.
@Test func aRestartedChatIsStillFoundByItsOldLink() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let reader = try await c.call(SessionCreate(cwd: tmp().path, command: "cat"))
    let first = try await c.call(SessionCreate(cwd: tmp().path, command: "cat"))
    _ = try await c.call(SessionGive(id: first.id, to: reader.id))
    let second = try await c.call(SessionRestart(id: first.id)), third = try await c.call(SessionRestart(id: second.id))
    #expect(third.was == [first.id, second.id])
    let link = try #require(ChatLink.target(ChatLink.text(title: "x", id: first.id)))
    #expect(try await c.call(SessionList()).filter { $0.goes(by: link) }.map(\.id) == [third.id])
    #expect(try d.store.gave(third.id, to: reader.id))
    #expect(try !d.store.gave(reader.id, to: reader.id))
    let afresh = try await c.call(SessionRestart(id: third.id, resume: false))
    #expect(try !d.store.gave(afresh.id, to: reader.id), "a new conversation isn't the one that was given")
}
