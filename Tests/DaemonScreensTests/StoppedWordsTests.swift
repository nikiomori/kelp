import Agents
import Core
import Foundation
import TestSupport
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

/// A Codex that shows and writes down what the test says.
private struct Codex {
    let agent: DrawingAgent, file: URL
    var live: LiveSession { agent.live }

    init() async throws {
        let id = UUID().uuidString.lowercased(), homes = tmp(), folder = homes.appending(path: "2026/12/01")
        agent = try await DrawingAgent(Session.codexAgent, args: ["resume", id])
        agent.w.d.agentUsage.conversations.homes.withLock { $0 = (tmp(), homes) }
        try Paths.ensure(folder)
        file = folder.appending(path: "rollout-2026-12-01T10-00-00-\(id).jsonl")
        try Data().write(to: file)
    }

    /// Draws `rows` of a message, over its field.
    func draw(_ rows: [String]) async throws {
        let message = "\u{1B}[2m• \u{1B}[0m" + rows.joined(separator: "\r\n  ")
        try await agent.print(DrawingAgent.begin + message + "\r\n\r\n› Ask Codex to do anything\u{1B}[?2026l")
    }

    func write(_ text: String, by role: String) throws {
        let line = JSONValue.obj([
            "timestamp": .string(Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))),
            "type": "response_item",
            "payload": .obj([
                "type": "message", "role": .string(role),
                "content": .array([
                    .obj(["type": role == "user" ? "input_text" : "output_text", "text": .string(text)])
                ])
            ])
        ])
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: JSONEncoder().encode(line) + Data("\n".utf8))
    }

    /// Its turn is over with this, right after the user pressed the key for it.
    func stop() async throws {
        live.state.withLock { $0.stopKeyAt = Date() }
        _ = live.report(.init(state: "idle"))
        try await waitFor(10) { live.turnStarted == nil }
    }

    func shown() async throws -> [String]? {
        try await agent.w.c.call(SessionConversation(id: agent.id))?.turns.map(\.text)
    }
    func kept() throws -> [String] { try agent.w.d.store.stoppedWords(of: agent.id).map(\.text) }
}

/// Codex writes a message down only once it is finished. One it was stopped in is in the chat at once, and stays where
/// it was written after the next prompt and once the agent was started again.
@Test func whatAStoppedAgentWroteStaysInItsChat() async throws {
    let codex = try await Codex(), agent = codex.agent, version = OSAllocatedUnfairLock<String?>(initialState: nil)
    defer { agent.w.d.stop() }
    agent.w.c.onNotification = { method, params in
        guard method == ConversationEvent.name, let event = try? params.decode(ConversationEvent.self) else { return }
        version.withLock { $0 = event.version }
    }
    agent.w.c.notify(WatchStart(.conversation, agent.id))
    try await agent.turn("working")
    try codex.write("Fix the queue", by: "user")
    try await codex.draw(["I read the queue and its"])
    #expect(try await waitFor(10) { version.withLock { $0 }?.hasPrefix(codex.file.lastPathComponent) == true })
    let before = version.withLock { $0 }
    try await codex.stop()
    #expect(try await codex.shown() == ["Fix the queue", "I read the queue and its"])
    #expect(try await waitFor(10) { version.withLock { $0 } != before })   // who watches it reads it again

    try await agent.turn("working")
    try codex.write("Go on", by: "user")
    try await codex.draw(["Now the tests."])
    try codex.write("Now the tests.", by: "assistant")
    try await agent.turn("done")
    #expect(try await codex.shown() == ["Fix the queue", "I read the queue and its", "Go on", "Now the tests."])

    let again = try await agent.w.c.call(SessionRestart(id: agent.id))
    #expect(try agent.w.d.store.stoppedWords(of: again.id).map(\.text) == ["I read the queue and its"])
}

/// One that dies has what was seen of the message it was in. A turn nobody saw has no words of the turn before.
@Test(arguments: [true, false]) func whatADyingAgentWroteIsKept(seen: Bool) async throws {
    let codex = try await Codex(), live = codex.live
    defer { codex.agent.w.d.stop() }
    try await codex.agent.turn("working")
    try await codex.draw(["Fixed."])
    #expect(try live.said.texts(of: live) == ["Fixed."])
    try await codex.agent.turn("done")
    #expect(try codex.kept().isEmpty)
    try await codex.agent.turn("working")
    try await codex.draw(["Now the"])
    if seen { #expect(try live.said.texts(of: live) == ["Now the"]) }
    kill(try #require(live.snapshot.pid), SIGKILL)
    #expect(try await waitFor(10) { codex.agent.w.d.sessions.existing(codex.agent.id) == nil })
    #expect(try codex.kept() == (seen ? ["Now the"] : []))
}

/// So has one whose hooks bring its words, seen or not. What it said before the prompt is in its file.
@Test(arguments: [true, false]) func whatADyingAgentSaidIsKept(said: Bool) async throws {
    let agent = try await DrawingAgent("qwen")
    defer { agent.w.d.stop() }
    func say(_ text: String) async throws {
        var hook = SessionHook(id: agent.id, event: "saying", hookName: "MessageDisplay")
        hook.words = .init(message: text, index: 0, text: text)
        _ = try await agent.w.c.call(hook)
    }
    try await agent.turn("working")
    try await say("Fixed.")
    try await agent.turn("done")
    try await agent.turn("working")
    if said { try await say("Now the") }
    kill(try #require(agent.live.snapshot.pid), SIGKILL)
    #expect(try await waitFor(10) { agent.w.d.sessions.existing(agent.id) == nil })
    #expect(try agent.w.d.store.stoppedWords(of: agent.id).map(\.text) == (said ? ["Now the"] : []))
}

/// So is why a turn failed: not every agent's file says it.
@Test func whyATurnFailedIsKept() async throws {
    let agent = try await DrawingAgent("qwen")
    defer { agent.w.d.stop() }
    try await agent.turn("working")
    var hook = SessionHook(id: agent.id, event: "done", hookName: "StopFailure")
    hook.notification = .obj(["notification_type": "stop_failure", "message": "[API Error: 401 No balance]"])
    _ = try await agent.w.c.call(hook)
    let store = agent.w.d.store
    #expect(try await waitFor(10) { try store.stoppedWords(of: agent.id).map(\.failed) == ["401 No balance"] })
}

private let user = SessionConversation.Role.user, wrote = SessionConversation.Role.agent
private let failed = SessionConversation.Role.did

/// Where the words go, by what the agent's file has. They were written in a turn from 100 to 110.
@Test(
    arguments: [
        (
            [(user, 100, "Fix it"), (wrote, 105, "I look."), (user, 120, "Go on")],
            ["Fix it", "I look.", "Now the *queue*", "Go on"]
        ),
        // The request failed amid them.
        ([(user, 100, "Fix it"), (failed, 110, "Cut off")], ["Fix it", "Now the *queue*", "Cut off"]),
        // Said meanwhile.
        ([(user, 100, "Fix it"), (user, 104, "And this")], ["Fix it", "And this", "Now the *queue*"]),
        // The file has them.
        ([(user, 100, "Fix it"), (wrote, 111, "Now the _queue_ and more")], ["Fix it", "Now the _queue_ and more"]),
        (
            [(user, 100, "Fix it"), (wrote, 109, "Now the _queue_"), (wrote, 110, "API Error: Overloaded")],
            ["Fix it", "Now the _queue_", "API Error: Overloaded"]
        ),
        // The chat went back to before their prompt, or that isn't read.
        ([(user, 60, "Before"), (wrote, 65, "Done."), (user, 120, "Fix that")], ["Before", "Done.", "Fix that"]),
        ([(user, 96, "Before"), (wrote, 98, "Done."), (user, 120, "Fix that")], ["Before", "Done.", "Fix that"]),
        ([(wrote, 118, "Done."), (user, 120, "Go on")], ["Done.", "Go on"])
    ] as [([(SessionConversation.Role, Double, String)], [String])])
func stoppedWordsGoUnderTheirPrompt(_ file: [(SessionConversation.Role, Double, String)], _ shown: [String]) {
    let at = { Date(timeIntervalSince1970: $0) }
    var turns = file.map { SessionConversation.Turn(id: $2, role: $0, text: $2, at: at($1)) }
    for index in turns.indices where turns[index].role == failed {
        turns[index].note = ChatNotice(.requestFailed, turns[index].text)
    }
    for index in turns.indices where turns[index].text == "Done." { turns[index].over = true }
    var chat = SessionConversation.Conversation(turns: turns, more: false, known: true)
    chat.add([.init(began: at(100), at: at(110), text: "Now the *queue*")])
    #expect(chat.turns.map(\.text) == shown)
    #expect(chat.turns.allSatisfy { ($0.over == false) == ($0.text == "Now the *queue*") })
}

/// Two turns stopped within seconds of each other, and the chat went back to before the second.
@Test func whatWasWrittenAfterAPromptThatLeftStaysAway() {
    let at = { Date(timeIntervalSince1970: $0) }
    var chat = SessionConversation.Conversation(
        turns: [.init(id: "a", role: .user, text: "Fix it", at: at(96))], more: false, known: true)
    chat.add([.init(began: at(96), at: at(98), text: "I look"), .init(began: at(100), at: at(110), text: "Now the")])
    #expect(chat.turns.map(\.text) == ["Fix it", "I look"])
}

/// Why a turn failed stands under its prompt too, once: most agents' files have it, as a line or in their own words.
@Test func whyATurnFailedGoesUnderItsPrompt() {
    let at = { Date(timeIntervalSince1970: $0) }
    func shown(_ answer: String?, _ then: Double = 109, note: ChatNotice? = nil, text: String = "") -> [String] {
        var turns = [SessionConversation.Turn(id: "a", role: .user, text: "Fix it", at: at(100))]
        if let answer { turns.append(.init(id: "b", role: note == nil ? .agent : .did, text: answer, at: at(then))) }
        if let note { turns[1].note = note }
        turns.append(.init(id: "c", role: .user, text: "Go on", at: at(120)))
        var chat = SessionConversation.Conversation(turns: turns, more: false, known: true)
        chat.add([.init(began: at(100), at: at(110), text: text, failed: "401 No balance")])
        return chat.turns.dropFirst().dropLast().map(\.text)
    }
    #expect(shown(nil) == ["Request failed: 401 No balance"])
    #expect(shown(nil, text: "Now the") == ["Now the", "Request failed: 401 No balance"])
    #expect(shown("API Error: 401 No balance") == ["API Error: 401 No balance"])
    #expect(shown("Request failed: No money", note: .init(.requestFailed, "No money")) == ["Request failed: No money"])
    // It went on by itself.
    #expect(shown("It works now.", 112) == ["Request failed: 401 No balance", "It works now."])
}
