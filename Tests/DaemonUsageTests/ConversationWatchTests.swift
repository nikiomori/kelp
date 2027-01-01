import Core
import Foundation
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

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
    var saying: String? { all.withLock { $0.last?.saying } }
    var earlier: [String]? { all.withLock { $0.last?.earlier } }
    var running: ConversationEvent.Running? { all.withLock { $0.last?.running } }
    var failing: ConversationEvent.Failing? { all.withLock { $0.last?.failing } }
    var thinking: ConversationEvent.Thinking? { all.withLock { $0.last?.thinking } }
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

/// What a new chat runs with is on its agent's screen. Some draw it late, and Grok's file has a name before it's there.
@Test func aNewChatIsReadAgainAsItsAgentSaysWhatItRunsWith() async throws {
    let drawn = tmp().appendingPathComponent(UUID().uuidString).path
    let script = """
        echo Loading; while [ ! -e '\(drawn)' ]; do sleep 0.05; done
        echo '| qwen4-coder-plus (/model to change) |'; exec sleep 30
        """
    let w = try await world(agents: [.init(id: "qwen", name: "Qwen", command: "/bin/sh", args: ["-c", script])])
    defer { w.d.stop() }
    let id = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, agent: "qwen")).id
    _ = try await w.c.call(SessionHook(id: id, event: "done", transcript: "/chats/none.jsonl"))
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.conversation, id))
    #expect(try await waitFor(10) { heard.version?.contains("started") == true })
    let first = heard.version
    #expect(FileManager.default.createFile(atPath: drawn, contents: nil))
    #expect(try await waitFor(10) { heard.version != first })
    #expect(try await w.c.call(SessionConversation(id: id))?.setup?.model == "qwen4-coder-plus")
}

/// A chat with words is read again once its agent is up: its screen says then what its file may not, as Grok's mode.
@Test func aChatIsReadAgainOnceItsAgentIsUp() async throws {
    let drawn = tmp().appendingPathComponent(UUID().uuidString).path
    let script = "while [ ! -e '\(drawn)' ]; do sleep 0.05; done; echo ready; exec sleep 30"
    let w = try await world(agents: [.init(id: "qwen", name: "Qwen", command: "/bin/sh", args: ["-c", script])])
    defer { w.d.stop() }
    let id = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, agent: "qwen")).id
    let file = tmp().appendingPathComponent(UUID().uuidString + ".jsonl")
    let line = #"{"type":"user","timestamp":"2026-12-24T15:42:16.711Z","message":{"parts":[{"text":"Fix it"}]}}"#
    try Data(line.utf8).write(to: file)
    _ = try await w.c.call(SessionHook(id: id, event: "done", transcript: file.path))
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.conversation, id))
    #expect(try await waitFor(10) { heard.version?.isEmpty == false })
    let first = heard.version
    #expect(FileManager.default.createFile(atPath: drawn, contents: nil))
    #expect(try await waitFor(10) { heard.version != first })
}

/// The words of a message are pushed as the agent shows them, before its file has them: in order however their hooks
/// arrive, with the messages before it, and none after the next prompt.
@Test func aChatHearsWhatItsAgentIsSaying() async throws {
    let w = try await world(agents: [
        .init(id: "claude", name: "Claude", command: "/bin/sh", args: ["-c", "exec sleep 30"])
    ])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, agent: "claude"))
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.conversation, s.id))
    func say(_ message: String, _ index: Int, _ text: String) async throws {
        var hook = SessionHook(id: s.id, event: "saying", hookName: "MessageDisplay")
        hook.words = .init(message: message, index: index, text: text)
        _ = try await w.c.call(hook)
    }
    try await say("a", 0, "One.\n")
    #expect(try await waitFor(5) { heard.saying == "One.\n" })
    try await say("a", 2, "Three.")
    try await say("a", 1, "Two.\n")
    #expect(try await waitFor(5) { heard.saying == "One.\nTwo.\nThree." })
    try await say("b", 0, "Next.")
    #expect(try await waitFor(5) { heard.saying == "Next." && heard.earlier == ["One.\nTwo.\nThree."] })
    #expect(w.d.sessions.existing(s.id)?.snapshot.status != .working)   // the words say nothing of the turn
    _ = try await w.c.call(SessionHook(id: s.id, event: "working", hookName: "UserPromptSubmit"))
    #expect(try await waitFor(5) { heard.saying == nil && heard.earlier == nil })
    try await say("c", 0, "Again.")
    #expect(try await waitFor(5) { heard.saying == "Again." })
    _ = try await w.c.call(SessionHook(id: s.id, event: "working"))   // as OpenCode's plugin says it
    #expect(try await waitFor(5) { heard.saying == nil })
}

/// What the agent thinks is pushed as it comes, and stays once it is over, under the messages from before it, until a
/// step or the next prompt. A piece that comes late doesn't open it again.
@Test func aChatHearsWhatItsAgentThinks() async throws {
    let w = try await world(agents: [.init(id: "omp", name: "omp", command: "/bin/sh", args: ["-c", "exec sleep 30"])])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, agent: "omp"))
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.conversation, s.id))
    func say(_ message: String, _ index: Int, _ text: String, _ thought: SessionHook.Words.Thought? = nil) async throws
    {
        var hook = SessionHook(
            id: s.id, event: "saying", hookName: thought == nil ? "MessageDisplay" : "ThoughtDisplay")
        hook.words = .init(message: message, index: index, text: text, thought: thought)
        _ = try await w.c.call(hook)
    }
    func thinks(_ text: String?, over: Bool = false, before: Int = 0) async throws -> Bool {
        try await waitFor(5) {
            heard.thinking?.text == text && (heard.thinking?.seconds != nil) == over
                && (heard.thinking?.before ?? 0) == before
        }
    }
    try await say("a", 0, "I look.")
    try await say("t", 0, "The slot ", .goesOn)
    #expect(try await thinks("The slot"))
    try await say("b", 0, "Next.")
    try await say("t", 1, "is freed", .goesOn)
    #expect(try await thinks("The slot is freed", over: true, before: 1))
    #expect(heard.saying == "Next.")
    try await say("u", 0, "Then", .goesOn)
    #expect(try await thinks("Then"))
    try await say("u", 1, "", .over)
    #expect(try await thinks("Then", over: true))
    _ = try await w.c.call(SessionHook(id: s.id, event: "command", hookName: "PreToolUse"))
    try await say("c", 0, "Done.")
    #expect(try await waitFor(5) { heard.saying == "Done." && heard.thinking == nil })
}

/// What a request to the model fails with is pushed while its agent tries it again.
@Test func aChatHearsThatARequestFails() async throws {
    let agent = try await DrawingAgent("kilo"), heard = Heard()
    defer { agent.w.d.stop() }
    heard.listen(agent.w.c)
    agent.w.c.notify(WatchStart(.conversation, agent.id))
    try await agent.turn("working")
    try await agent.fails(2)
    #expect(try await waitFor(10) { heard.failing == .init(why: "Rate limited", times: 2) })
    try await agent.turn("done")
    #expect(try await waitFor(10) { heard.failing == nil })
}

/// A chat's first turn may be over before its file, which wasn't there, is looked for again: its end says to look.
@Test func aShortFirstTurnShowsAsItEnds() async throws {
    let w = try await world(agents: [
        .init(id: "qwen", name: "Qwen Code", command: "/bin/sh", args: ["-c", "exec sleep 30"])
    ])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, agent: "qwen"))
    let live = try #require(w.d.sessions.existing(s.id)), chat = ChatFile(.of(w.d))
    _ = try await w.c.call(SessionHook(id: s.id, event: "working"))
    #expect(chat.file(of: live.snapshot, live) == nil)
    let file = tmp().appendingPathComponent(UUID().uuidString + ".jsonl")
    defer { try? FileManager.default.removeItem(at: file) }
    try Data("{}\n".utf8).write(to: file)
    _ = try await w.c.call(SessionHook(id: s.id, event: "done", transcript: file.path))
    #expect(chat.file(of: live.snapshot, live)?.path == file.path)
    // So does what it says of the conversation that /clear began.
    let next = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".jsonl")
    _ = try await w.c.call(SessionHook(id: s.id, event: "idle", transcript: next.path))
    #expect(chat.file(of: live.snapshot, live)?.path == next.path)
}

/// A piece whose hook was stopped never comes: what came after it waits a second for it, and no longer.
@Test func aLostPieceDoesntHoldBackTheRest() {
    var saying = LiveSession.Saying(message: "m")
    let start = Date(timeIntervalSince1970: 100)
    for (index, second) in [(0, 0.0), (2, 0.5), (3, 4)] {
        saying.add(.init(message: "m", index: index, text: "\(index) "), at: start + second)
    }
    #expect(saying.text(start + 1) == "0 ")
    #expect(saying.text(start + 2) == "0 2 3 ")
    saying.add(.init(message: "m", index: 1, text: "1 "), at: start + 5)
    #expect(saying.text(start + 5) == "0 1 2 3 ")
}

/// It is put together at every look, several times a second, so a long one takes no longer than its length.
@Test func aLongMessageIsPutTogetherInOneGo() {
    var saying = LiveSession.Saying(message: "m")
    for index in 0..<20_000 { saying.add(.init(message: "m", index: index, text: "a")) }
    let took = ContinuousClock().measure { #expect(saying.text().count == 20_000) }
    #expect(took < .seconds(5))
}

@Test(arguments: [
    (#"{"hook_event_name":"MessageDisplay","message_id":"m","index":3,"final":false,"delta":"Hi\n"}"#, true),
    (#"{"hook_event_name":"MessageDisplay","message_id":"m","index":3,"delta":"Hi\n","agent_id":"sub"}"#, false),
    (#"{"hook_event_name":"Stop","message_id":"m","index":3,"delta":"Hi\n"}"#, false)
])
func onlyTheMainAgentsWordsAreTheChats(payload: String, heard: Bool) throws {
    let words = SessionHook.Words(hook: try JSONDecoder().decode(JSONValue.self, from: Data(payload.utf8)))
    #expect(words == (heard ? .init(message: "m", index: 3, text: "Hi\n") : nil))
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
    #expect(try await waitFor(10) { heard.version?.contains("asks") == true })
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

/// While the agent's own command runs, what it printed last is pushed as it prints; nothing of a subagent's command, and
/// nothing once it ended.
@Test func aRunningCommandIsHeardAsItPrints() async throws {
    let w = try await world(agents: [
        .init(id: "claude", name: "Claude", command: "/bin/sh", args: ["-c", "exec sleep 30"])
    ])
    defer { w.d.stop() }
    let temporary = tmp().appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let s = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, agent: "claude"))
    try #require(w.d.sessions.existing(s.id)).state.withLock {
        $0.record.env = ["CLAUDE_CODE_TMPDIR": temporary.path]
    }
    let transcript = "/nowhere/-p/0F.jsonl"
    let tasks = CommandOutputFile.folder(transcript: URL(fileURLWithPath: transcript), temporary: temporary.path)
    #expect(tasks.path == temporary.path + "/claude-\(getuid())/-p/0F/tasks")
    try FileManager.default.createDirectory(at: tasks, withIntermediateDirectories: true)
    let heard = Heard()
    heard.listen(w.c)
    w.c.notify(WatchStart(.conversation, s.id))
    _ = try await w.c.call(SessionHook(id: s.id, event: "working", transcript: transcript))
    func command(_ id: String, _ outcome: AgentCommand.Outcome?, by agent: String? = nil) async throws {
        var hook = SessionHook(
            id: s.id, event: "command", hookName: outcome == nil ? "PreToolUse" : "PostToolUse", agentId: agent)
        hook.command = AgentCommand(id: id, command: "make", outcome: outcome)
        _ = try await w.c.call(hook)
    }
    try await command("theirs", nil, by: "sub")
    try await command("own", nil)
    #expect(try await waitFor(5) { heard.running != nil })
    #expect(heard.running?.lines == nil)
    let file = tasks.appendingPathComponent("b1.output")
    try Data("one\ntwo\n".utf8).write(to: file)
    #expect(try await waitFor(5) { heard.running?.lines == ["one", "two"] })
    let handle = try FileHandle(forWritingTo: file)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("three\nfour\n".utf8))
    try handle.close()
    #expect(try await waitFor(5) { heard.running?.lines == ["two", "three", "four"] })
    try await command("own", .ok)
    #expect(try await waitFor(5) { heard.running == nil })
}

@Test(arguments: [
    ("", []), ("a\n\n  \nb\nc\nd", ["b", "c", "d"]), ("10 %\r50 %\r90 %", ["90 %"]), ("a\r\nb\r\n", ["a", "b"]),
    ("\u{1B}[32mok\u{1B}[0m\n", ["ok"]), (String(repeating: "x", count: 300), [String(repeating: "x", count: 200)])
])
func aCommandsLastLinesReadAsInATerminal(printed: String, lines: [String]) {
    #expect(CommandOutputFile.lines(Data(printed.utf8)) == lines)
}

/// Only a file begun since the command was can be its own, and of two neither is taken.
@Test func aCommandsOutputIsFoundOnlyWhenItIsTheOnlyOne() throws {
    let folder = tmp().appendingPathComponent(UUID().uuidString), files = FileManager.default
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: folder) }
    let start = Date(timeIntervalSince1970: 1_000)
    func add(_ name: String, _ second: Double) throws {
        let path = folder.appendingPathComponent(name).path
        #expect(files.createFile(atPath: path, contents: Data()))
        try files.setAttributes([.creationDate: Date(timeIntervalSince1970: second)], ofItemAtPath: path)
    }
    try add("before.output", 900)
    try add("other.txt", 1_001)
    try files.createSymbolicLink(
        at: folder.appendingPathComponent("agent.output"),
        withDestinationURL: folder.appendingPathComponent("other.txt"))
    #expect(CommandOutputFile.find(in: folder, since: start) == nil)
    try add("own.output", 1_001)
    #expect(CommandOutputFile.find(in: folder, since: start)?.lastPathComponent == "own.output")
    try add("beside.output", 1_002)
    #expect(CommandOutputFile.find(in: folder, since: start) == nil)
}

/// Of a turn that is over, the words shown last are what it ended with, and a try that broke off is gone.
@Test(
    arguments: [
        (["The cause"], ["It is freed too early."]),   // said anew in one piece
        (["The cause", "It is", "It is"], ["The cause", "It is freed too early."]),   // two tries began the same
        (["It is", "It is freed too early.\n"], ["It is freed too early."]),
        // Two texts of one message of Claude Code's, and a try of Qwen Code's with the next one on it.
        (["The cause.It is freed too early."], ["The cause.", "It is freed too early."]),
        (["I look.", "It is freed too early.\n"], ["I look.", "It is freed too early."]),   // the usual end
        (["I look.", "It is freed"], ["I look.", "It is freed too early."]),   // a piece is on its way
        ([], [])
    ] as [([String], [String])])
func aTurnsLastWordsAreWhatItEndedWith(said: [String], shown: [String]) {
    var saying = said.enumerated().map { index, text in
        var one = LiveSession.Saying(message: "\(index)")
        one.add(.init(message: "\(index)", index: 0, text: text))
        return one
    }
    saying.end(with: "It is freed too early.")
    #expect(saying.map(\.words) == shown)
}

/// The words come by hooks the agent doesn't wait for, so the turn's end may be heard before the answer's own.
@Test(arguments: [true, false]) func anAnswerHeardAfterTheTurnsEndStandsOnce(called: Bool) async throws {
    let w = try await world(agents: [
        .init(id: "claude", name: "Claude", command: "/bin/sh", args: ["-c", "exec sleep 30"])
    ])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, agent: "claude"))
    let live = try #require(w.d.sessions.existing(s.id))
    func after(_ event: String, _ name: String, _ words: String? = nil) async throws -> [String] {
        var hook = SessionHook(id: s.id, event: event, hookName: name)
        if name == "Stop" {
            hook.reply = words
        } else {
            hook.words = words.map { .init(message: $0, index: 0, text: $0) }
        }
        _ = try await w.c.call(hook)
        return live.saying
    }
    #expect(try await after("saying", "MessageDisplay", "I look.") == ["I look."])
    if called { #expect(try await after("command", "PreToolUse") == ["I look."]) }
    #expect(try await after("done", "Stop", "Both are done.") == [called ? "I look." : "Both are done."])
    #expect(try await after("saying", "MessageDisplay", "Both are done.") == ["I look.", "Both are done."])
    #expect(try await after("working", "UserPromptSubmit") == [])   // the end of a helper wakes it
    #expect(try await after("saying", "MessageDisplay", "The cause") == ["The cause"])
    #expect(try await after("done", "Stop", "It was the disk.") == ["It was the disk."])
}
