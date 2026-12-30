import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon

// A turn whose subagents go on isn't over, for the agents whose Stop doesn't say so (`SubagentWatch`).

extension LiveSession {
    var isHeld: Bool { state.withLock(\.kept.holding) }
}

private struct Chat {
    let w: (d: Daemon, c: RPCClient, root: URL), id: String, live: LiveSession
    var row: Session { live.snapshot }

    init(_ agent: String = "fake") async throws {
        w = try daemon(agents: [
            AgentManifest(id: agent, name: "Fake", command: "/bin/bash", args: ["-c", staysUp])
        ])
        id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: agent)).id
        live = try #require(w.d.sessions.existing(id))
        try await hook("working", "UserPromptSubmit")
    }
    func hook(
        _ event: String, _ name: String, by agent: String? = nil, task: String? = nil, file: URL? = nil,
        asks: JSONValue? = nil, at: TimeInterval? = nil
    ) async throws {
        var hook = SessionHook(
            id: id, event: event, transcript: file?.path, notification: asks, hookName: name, agentId: agent, at: at)
        (hook.agentType, hook.agentTask) = (agent == nil ? nil : "default", task)
        _ = try await w.c.call(hook)
    }
    func ends(_ status: AgentStatus = .done) async throws -> Bool { try await waitFor(20) { row.status == status } }
}

/// Its end comes with the last subagent's, unless that wakes the agent. A turn the user cut short isn't done then.
@Test(arguments: [(false, false), (true, false), (false, true)])
func aTurnGoesOnWhileItsSubagentsWork(woken: Bool, isCut: Bool) async throws {
    let chat = try await Chat()
    defer { chat.w.d.stop() }
    try await chat.hook("subagent", "SubagentStart", by: "a", task: "Look at the tests")
    try await chat.hook("subagent", "SubagentStart", by: "b")
    try await chat.hook("done", "Stop", asks: isCut ? .obj(["notification_type": "interrupted"]) : nil)
    #expect(chat.row.status == .working && chat.row.answered == true && chat.row.unread != isCut)
    #expect(chat.row.runningSubagents.map(\.task) == ["Look at the tests", nil])
    #expect(chat.row.runningSubagents.map(\.kind) == ["", ""])   // "default" is Codex's word for no kind
    try await chat.hook("subagent", "SubagentStop", by: "a")
    #expect(chat.live.subagentsDone == nil)
    try await chat.hook("subagent", "SubagentStop", by: "b")
    #expect(chat.row.status == .working && chat.live.subagentsDone != nil)
    if woken { try await chat.hook("working", "UserPromptSubmit") }
    #expect(chat.live.isHeld != woken && chat.row.answered == (woken ? nil : true))
    if !woken { #expect(try await chat.ends(isCut ? .idle : .done)) }
    #expect((chat.row.summary == "Stopped by you") == isCut)
}

/// Claude Code says that it works as long as an agent it started does, also after a stop. Its conversation tells that
/// one, and has the older ones too. What waited stays then, and still does as the end of its agent wakes it.
@Test(arguments: [("stop", 1.0, true), ("stop", -1, false), ("working", 1, false)])
func aStopBesideItsAgentIsReadInItsConversation(first: String, noted: TimeInterval, isCut: Bool) async throws {
    let chat = try await Chat("claude"), file = chat.w.root.appendingPathComponent("chat.jsonl")
    defer { chat.w.d.stop() }
    try await chat.hook("working", "UserPromptSubmit", file: file)
    try await chat.hook("subagent", "SubagentStart", by: "a")
    let tests = AgentCommand(id: "t", command: "make test", started: Date())
    _ = try await chat.w.c.call(SessionHook(id: chat.id, event: "command", command: tests))
    for words in ["one", "two"] { _ = try await chat.w.c.call(SessionNext(id: chat.id, add: words)) }
    _ = try await chat.w.c.call(SessionStop(id: chat.id))
    // What is sent at once after a stop begins a turn of its own.
    if first == "working" {
        try await chat.hook("working", "UserPromptSubmit", at: ProcessInfo.processInfo.systemUptime)
    }
    let at = Date(timeIntervalSinceNow: noted).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    let note = #"{"type":"text","text":"[Request interrupted by user for tool use]"}"#
    let lines = [
        #"{"type":"user","timestamp":"\#(at)","message":{"role":"user","content":[\#(note)]}}"#,
        #"{"type":"last-prompt","lastPrompt":"Look at the tests"}"#
    ]
    try Data(lines.joined(separator: "\n").utf8).write(to: file)
    chat.live.tick()
    #expect(chat.row.status == .working && chat.row.answeredAtWork == isCut && !chat.row.unread)
    #expect(chat.row.nextHeld == (isCut ? 2 : nil) && chat.live.commands.last?.outcome == (isCut ? .stopped : nil))
    guard isCut else { return }
    try await chat.hook("subagent", "SubagentStop", by: "a")
    try await chat.hook("working", "UserPromptSubmit")
    try await chat.hook("done", "Stop")
    #expect(chat.row.status == .done && chat.row.next == ["one", "two"] && chat.row.nextHeld == 2)
}

private let make = JSONValue.obj([
    "notification_type": "permission_request", "tool_name": "Bash", "tool_input": .obj(["command": "make"])
])

/// What a subagent asks stays on the row over its parent's Stop, whichever of the two came first, and the turn is as it
/// was once that is answered.
@Test(arguments: [("before", 1), ("after", 3), ("after, sent before", 1)] as [(String, TimeInterval)])
func aSubagentsQuestionOutlivesTheTurn(_ when: String, at: TimeInterval) async throws {
    let chat = try await Chat()
    defer { chat.w.d.stop() }
    func asks() async throws { try await chat.hook("waiting", "PermissionRequest", by: "a", asks: make, at: at) }
    try await chat.hook("subagent", "SubagentStart", by: "a")
    if when == "before" { try await asks() }
    try await chat.hook("done", "Stop", at: 2)
    if when != "before" { try await asks() }
    #expect(chat.row.status == .waiting && chat.row.subagentRuns?.map(\.asks) == [true])
    try await chat.hook("command", "PostToolBatch", by: "a", at: 4)
    #expect(chat.row.status == .working && chat.row.answered == true && chat.live.isHeld)
    try await chat.hook("subagent", "SubagentStop", by: "a")
    #expect(try await chat.ends())
}

/// So it does while the end of another subagent wakes the agent, whose hook says that it works.
@Test func aSubagentsQuestionOutlivesTheNextTurn() async throws {
    let chat = try await Chat()
    defer { chat.w.d.stop() }
    for id in ["a", "b"] { try await chat.hook("subagent", "SubagentStart", by: id) }
    try await chat.hook("done", "Stop")
    try await chat.hook("waiting", "PermissionRequest", by: "a", asks: make)
    try await chat.hook("subagent", "SubagentStop", by: "b")
    try await chat.hook("working", "UserPromptSubmit")
    #expect(chat.row.status == .waiting && chat.row.summary == "Allow make?" && !chat.live.isHeld)
    try await chat.hook("command", "PostToolBatch", by: "a")
    #expect(chat.row.status == .working && chat.row.answered == nil)
}

/// A subagent of Codex's starts with a prompt, which is no turn of the chat's, and names a file of its own.
@Test func aSubagentsPromptSaysWhatItIsThereFor() async throws {
    let chat = try await Chat()
    defer { chat.w.d.stop() }
    let file = chat.w.root.appendingPathComponent("chat.jsonl")
    try await chat.hook("done", "Stop", file: file)
    #expect(try await chat.ends())
    try await chat.hook("subagent", "SubagentStart", by: "a", file: chat.w.root.appendingPathComponent("a.jsonl"))
    try await chat.hook(
        "working", "UserPromptSubmit", by: "a", task: "Look at the tests",
        file: chat.w.root.appendingPathComponent("a.jsonl"))
    #expect(chat.row.status == .done && chat.row.subagentTasks == ["a": "Look at the tests"])
    #expect(chat.live.transcriptPath == file.path)
}

private let parent = "01a2c366-c556-7a23-923a-978421947463"
private let first = "01a2c367-0d5a-7d60-8e32-e7f5820c7c91", second = "01a2c367-0e2b-7460-bd4b-f1537acc55d9"
private let gone = "01a2c367-0c11-7b20-9c44-5d0f1c2a7e63"

/// A Codex chat's files in the folder of their day: its own, and one for each of its subagents.
private struct Files {
    let folder: URL
    init(in root: URL) throws {
        let made = Date(timeIntervalSince1970: Double(try #require(UInt64("01a2c366c556", radix: 16))) / 1000)
        let day = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: made)
        folder = root.appendingPathComponent(
            String(
                format: "sessions/%04d/%02d/%02d", try #require(day.year), try #require(day.month),
                try #require(day.day)))
        try Paths.ensure(folder)
    }
    func url(_ id: String) -> URL { folder.appendingPathComponent("rollout-2026-12-29T23-00-00-\(id).jsonl") }
    func write(_ id: String, _ lines: [String]) throws {
        let head = #"{"type":"session_meta","payload":{"id":"\#(id)","agent_path":"/root/check_tests"}}"#
        try ([head] + lines).map { $0 + "\n" }.joined().write(to: url(id), atomically: true, encoding: .utf8)
    }
}
private func event(_ payload: String) -> String {
    #"{"timestamp":"2026-12-29T20:00:00.000Z","type":"event_msg","payload":{\#(payload)}}"#
}
private let begins = event(#""type":"task_started""#)
private let fails = event(#""type":"task_complete","error":{"message":"401: No key"}"#)

/// Codex's hooks don't say that a subagent's request failed, nor that one was given more to do. Its files do, but not
/// that one ended with the Codex before this one.
@Test func aCodexTurnGoesByTheFilesOfItsSubagents() async throws {
    let chat = try await Chat("codex"), files = try Files(in: chat.w.root)
    defer { chat.w.d.stop() }
    let gives = [("c", second), ("d", gone)].flatMap { call, id in
        [
            #"{"type":"response_item","payload":{"type":"function_call","name":"followup_task","call_id":"\#(call)","arguments":"{\"target\":\"/root/read_docs\"}"}}"#,
            event(
                #""type":"item_completed","item":{"type":"SubAgentActivity","id":"\#(call)","kind":"interacted","agent_thread_id":"\#(id)"}"#
            )
        ]
    }
    try files.write(parent, gives)
    for id in [first, second, gone] { try files.write(id, [begins]) }
    let before = Date(timeIntervalSinceNow: -3600)
    try FileManager.default.setAttributes([.modificationDate: before], ofItemAtPath: files.url(gone).path)
    try await chat.hook("subagent", "SubagentStart", by: first, file: files.url(first))
    #expect(chat.row.subagentTasks == [first: "Check tests"])
    try await chat.hook("done", "Stop", file: files.url(parent))
    #expect(chat.row.status == .working && chat.row.subagentTasks == [first: "Check tests", second: "Read docs"])
    let steps = try await chat.w.c.call(SessionSubagentJournal(id: chat.id, subagent: first))
    #expect(steps?.task == "Check tests")
    try files.write(first, [begins, fails])
    #expect(try await waitFor(20) { chat.row.subagentTasks == [second: "Read docs"] })
    #expect(chat.row.status == .working)
    try files.write(second, [begins, fails])
    #expect(try await chat.ends())
}

/// How one went, which its parent's file doesn't say, stands in the chat.
@Test func aCodexChatSaysHowItsSubagentsWent() async throws {
    let w = try daemon(), files = try Files(in: w.root), all = w.d.agentUsage.conversations
    defer { w.d.stop() }
    all.homes.withLock { $0.codex = w.root.appendingPathComponent("sessions") }
    let started =
        #""type":"item_completed","item":{"type":"SubAgentActivity","id":"c","kind":"started","agent_thread_id":"\#(first)"}"#
    try files.write(
        parent,
        [
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"Send one"}]}}"#,
            #"{"type":"response_item","payload":{"type":"function_call","name":"spawn_agent","call_id":"c","arguments":"{\"task_name\":\"check_tests\"}"}}"#,
            event(started)
        ])
    try files.write(first, [begins, fails])
    var chat = Session(cwd: "/p", command: "codex", agent: "codex", argv: ["codex", "resume", parent])
    chat.title = "Send one"
    func helper() -> SessionConversation.Helper? {
        all.chat(of: chat, live: nil, limit: nil)?.turns.flatMap { $0.steps ?? [] }.last?.helpers?.first
    }
    #expect(helper()?.failed == true && helper()?.report == "401: No key")
    chat.status = .working
    chat.subagents = [first: ""]
    #expect(helper()?.id == first && helper()?.ended == nil)
}

/// OpenCode and Kilo name their chat in the hooks by its id: no file to look for its subagents beside.
@Test(arguments: [("ses_1", nil), ("/p/chat.jsonl", "/p/chat.jsonl")] as [(String, String?)])
func aChatsIdIsNoFile(told: String, file: String?) async throws {
    let chat = try await Chat()
    defer { chat.w.d.stop() }
    _ = try await chat.w.c.call(SessionHook(id: chat.id, event: "working", transcript: told))
    #expect(chat.w.d.agentUsage.conversations.transcript(of: chat.live)?.path == file)
}
