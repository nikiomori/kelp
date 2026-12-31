import Core
import Foundation
import Testing

@testable import AgentData

// The agents that Codex starts: what each was asked, how it went, and its own chat in a file beside its parent's.

private let parent = "01a2c366-c556-7a23-923a-978421947463"
private let first = "01a2c367-0d5a-7d60-8e32-e7f5820c7c91", second = "01a2c367-0e2b-7460-bd4b-f1537acc55d9"

private typealias Row = (type: String, payload: [String: Any])

private func item(_ type: String, _ more: [String: Any]) -> Row {
    ("response_item", more.merging(["type": type]) { _, new in new })
}
private func event(_ type: String, _ more: [String: Any] = [:]) -> Row {
    ("event_msg", more.merging(["type": type]) { _, new in new })
}
private func said(_ role: String, _ text: String) -> Row {
    item("message", ["role": role, "content": [["type": role == "user" ? "input_text" : "output_text", "text": text]]])
}
private func call(_ name: String, _ id: String, _ args: [String: Any]) throws -> Row {
    let data = try JSONSerialization.data(withJSONObject: args)
    return item("function_call", ["name": name, "call_id": id, "arguments": String(decoding: data, as: UTF8.self)])
}
private func answer(_ id: String, _ output: String) -> Row {
    item("function_call_output", ["call_id": id, "output": output])
}
/// What Codex writes beside the calls: "started", "interacted", "interrupted" or "completed".
private func activity(_ kind: String, _ agent: String, _ path: String, by id: String) -> Row {
    let item = ["type": "SubAgentActivity", "id": id, "kind": kind, "agent_thread_id": agent, "agent_path": path]
    return event("item_completed", ["item": item])
}
private func report(_ path: String, _ words: String, _ kind: String = "FINAL_ANSWER") -> Row {
    let text = "Message Type: \(kind)\nTask name: /root\nSender: \(path)\nPayload:\n\(words)"
    return item("agent_message", ["author": path, "content": [["type": "input_text", "text": text]]])
}

private func at(_ second: Int) throws -> Date {
    try #require(JSONL.date("2026-12-29T20:00:\(String(format: "%02d", second)).000Z"))
}
private func file(_ rows: [Row]) throws -> Data {
    try Data(
        rows.enumerated().map { index, row in
            let line: [String: Any] = [
                "timestamp": "2026-12-29T20:00:\(String(format: "%02d", index)).000Z", "type": row.type,
                "payload": row.payload
            ]
            return try JSONSerialization.data(withJSONObject: line, options: .withoutEscapingSlashes)
                + Data("\n".utf8)
        }.joined())
}
private func chat(_ rows: [Row]) throws -> SessionConversation.Conversation {
    ConversationTurns.chat(inTail: try file(rows), cut: false)
}
private func helpers(_ chat: SessionConversation.Conversation) -> [SessionConversation.Helper] {
    chat.turns.flatMap { $0.steps ?? [] }.flatMap { $0.helpers ?? [] }
}

/// Its files, in the folder of the day its ids were made on. Returns the parent's.
private func chats(_ rows: [Row], _ own: [String: [Row]]) throws -> URL {
    let made = Date(timeIntervalSince1970: Double(try #require(UInt64("01a2c366c556", radix: 16))) / 1000)
    let day = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: made)
    let path = String(
        format: "sessions/%04d/%02d/%02d/x", try #require(day.year), try #require(day.month), try #require(day.day))
    let folder = try chatScratch(path).deletingLastPathComponent()
    func url(_ id: String) -> URL { folder.appendingPathComponent("rollout-2026-12-29T23-00-00-\(id).jsonl") }
    for (id, rows) in own.merging([parent: rows], uniquingKeysWith: { $1 }) { try file(rows).write(to: url(id)) }
    return url(parent)
}

/// Most of its models name an agent by a path, and what it is to do is written for the server alone.
@Test func aCodexChatNamesItsAgents() throws {
    let sent: [Row] = [
        said("user", "Send three"),
        try call("spawn_agent", "c1", ["task_name": "look_at_retries", "message": "gAAAAAB"]),
        activity("started", first, "/root/look_at_retries", by: "c1"),
        answer("c1", #"{"task_name":"/root/look_at_retries"}"#),
        try call("spawn_agent", "c2", ["task_name": "check_tests", "message": "gAAAAAC", "agent_type": "explorer"]),
        activity("started", second, "/root/check_tests", by: "c2"),
        answer("c2", #"{"task_name":"/root/check_tests"}"#),
        try call("spawn_agent", "c3", ["task_name": "one_more", "message": "gAAAAAD"]),
        answer("c3", "Agent thread limit reached"), try call("wait_agent", "w", ["timeout_ms": 10000]),
        said("assistant", "Two are at work.")
    ]
    let begun = try chat(sent), all = helpers(begun)
    #expect(all.map(\.id) == [first, second, "c3"] && all.map(\.kind) == [nil, "explorer", nil])
    #expect(all.map(\.task) == ["Look at retries", "Check tests", "One more"])
    #expect(try all.map(\.ended) == [nil, nil, at(8)] && all.map(\.failed) == [nil, nil, true])
    #expect(all.map(\.report) == [nil, nil, "Agent thread limit reached"])
    #expect(begun.turns.flatMap { $0.deeds ?? [] } == [ChatDeed(.agents, 3)])
    #expect(begun.turns.flatMap { $0.steps ?? [] }.map(\.tool) == ["Agent", "Agent", "Agent", "wait_agent"])

    let over = helpers(
        try chat(
            sent + [
                activity("completed", second, "/root/check_tests", by: "subagent-completed-1"),
                activity("interrupted", first, "/root/look_at_retries", by: "c4"), said("user", "And?"),
                report("/root/check_tests", "# Tests\n\nThey **pass**."),
                report("/root/look_at_retries", "Hm", "MESSAGE")
            ]))
    #expect(try over.map(\.ended) == [at(12), at(11), at(8)] && over.map(\.failed) == [true, nil, true])
    #expect(over.map(\.report) == [nil, "They **pass**.", "Agent thread limit reached"])
}

/// One given more to do has a row for that, and what it said of the first thing may come only then. A message to one
/// starts nothing.
@Test func anAgentOfCodexGivenMoreToDoHasARowForIt() throws {
    let path = "/root/look_at_retries"
    var rows: [Row] = [
        said("user", "Send one"), try call("spawn_agent", "c1", ["task_name": "look_at_retries", "message": "gAAAAAB"]),
        activity("started", first, path, by: "c1"), answer("c1", #"{"task_name":"\#(path)"}"#),
        try call("send_message", "m1", ["target": path, "message": "gAAAAAC"]),
        activity("interacted", first, path, by: "m1"), answer("m1", "")
    ]
    #expect(helpers(try chat(rows)).map(\.ended) == [nil])
    let amid = [
        try call("followup_task", "c2", ["target": path, "message": "gAAAAAD"]),
        activity("interacted", first, path, by: "c2")
    ]
    #expect(try helpers(try chat(rows + amid)).map(\.ended) == [at(8), nil])   // amid its work, too
    rows += [
        activity("completed", first, path, by: "subagent-completed-1"), said("user", "Give it more"),
        try call("followup_task", "c2", ["target": path, "message": "gAAAAAD"]),
        activity("interacted", first, path, by: "c2"), report(path, "The retries are fine."), answer("c2", "")
    ]
    let more = helpers(try chat(rows))
    #expect(more.map(\.id) == [first, first] && more.map(\.task) == ["Look at retries", "Look at retries"])
    #expect(try more.map(\.report) == ["The retries are fine.", nil] && more.map(\.ended) == [at(7), nil])
    rows += [activity("completed", first, path, by: "subagent-completed-2"), report(path, "So are the tests.")]
    let over = helpers(try chat(rows))
    #expect(over.map(\.report) == ["The retries are fine.", "So are the tests."])
    #expect(try over.map(\.ended) == [at(7), at(13)])
}

/// The older tools say in the open what an agent is to do, and how it went in a message to the model.
@Test func theOlderToolsOfCodexNameTheirAgents() throws {
    func starts(_ id: String, _ agent: String, _ args: [String: Any]) throws -> [Row] {
        let item: [String: Any] = [
            "type": "CollabAgentToolCall", "id": id, "tool": "spawn_agent", "receiver_thread_ids": [agent]
        ]
        return [
            try call("spawn_agent", id, args), event("item_completed", ["item": item]),
            answer(id, #"{"agent_id":"\#(agent)","nickname":"Ada"}"#)
        ]
    }
    func told(_ agent: String, _ status: String) -> Row {
        said(
            "user",
            "<subagent_notification>\n{\"agent_path\":\"\(agent)\",\"status\":\(status)}\n</subagent_notification>")
    }
    let third = "01a2c367-0f00-7000-8000-000000000003"
    let rows =
        try [said("user", "Send three")]
        + starts("c1", first, ["message": "Look at the retries\nclosely", "agent_type": "explorer"])
        + starts("c2", second, ["items": [["type": "text", "text": "Look at the tests"]]])
        + starts("c3", third, ["message": "Look at the docs"])
    let begun = helpers(try chat(rows))
    #expect(begun.map(\.id) == [first, second, third] && begun.map(\.kind) == ["explorer", nil, nil])
    #expect(begun.map(\.task) == ["Look at the retries", "Look at the tests", "Look at the docs"])
    #expect(begun.allSatisfy { $0.ended == nil })
    let read = try chat(
        rows + [
            told(first, ##"{"completed":"# So\n\nAll good."}"##), told(second, #"{"errored":"No model"}"#),
            told(third, #""shutdown""#)
        ])
    let over = helpers(read)
    #expect(over.map(\.report) == ["All good.", "No model", nil] && over.map(\.failed) == [nil, true, true])
    #expect(try over.map(\.ended) == [at(10), at(11), at(12)])
    #expect(read.turns.filter { $0.role == .user }.map(\.text) == ["Send three"])
}

@Test func aReportOfCodexThatIsNoneIsLeft() throws {
    #expect(try helpers(chat([said("user", "<subagent_notification> } and {")])).isEmpty)
}

/// What the chat's own file doesn't say of an agent, or only with its next turn, is in the agent's.
@Test(
    arguments: [
        ("task_complete", #"{"last_agent_message":"They pass.\nAll of them."}"#, "They pass.", nil),
        (
            "task_complete", #"{"last_agent_message":null,"error":{"message":"401: {\"message\":\"No key\"}"}}"#,
            "401: No key", true
        ),
        ("turn_aborted", "{}", nil, true)
    ] as [(String, String, String?, Bool?)])
func howAnAgentOfCodexWentIsInItsOwnFile(_ end: String, _ more: String, _ report: String?, failed: Bool?) throws {
    let path = "/root/check_tests"
    let rows: [Row] = [
        said("user", "Send one"), try call("spawn_agent", "c1", ["task_name": "check_tests", "message": "gAAAAAB"]),
        activity("started", first, path, by: "c1"), activity("completed", first, path, by: "subagent-completed-1"),
        try call("followup_task", "c2", ["target": path, "message": "gAAAAAC"]),
        activity("interacted", first, path, by: "c2")
    ]
    let own: [Row] = [event("task_started"), event(end, JSONL.object(Data(more.utf8)) ?? [:])]
    for (own, over) in [(own, true), (own + [event("task_started")], false)] {
        let url = try chats(rows, [first: own])
        func read(atWork: Set<String> = []) throws -> [SessionConversation.Helper] {
            helpers(SubagentTranscript.codexEnds(try readChat(url), parent: url, atWork: atWork))
        }
        // It said that of the second thing it was asked.
        let ends = try read()
        #expect(ends.map(\.report) == [nil, over ? report : nil] && ends.map(\.failed) == [nil, over ? failed : nil])
        #expect(try ends.map(\.ended) == [at(3), over ? at(1) : nil])
        #expect(try read(atWork: [first]).last?.ended == nil)
        // The row's agents, by the same files: this one, and one whose file isn't there. A Codex that began after the
        // file was written has none.
        func atWork(known: Set<String>, since: Date = .distantPast) -> [String: String] {
            SubagentTranscript.codexAtWork(parent: url, known: known, since: since)
        }
        #expect(atWork(known: [first, second]) == (over ? [second: ""] : [first: "Check tests", second: ""]))
        #expect(atWork(known: []) == (over ? [:] : [first: "Check tests"]))
        #expect(atWork(known: [], since: Date(timeIntervalSinceNow: 60)).isEmpty)
    }
}

/// An agent's file may begin with a copy of the chat that started it.
@Test(arguments: [true, false]) func aCodexAgentHasAJournal(named: Bool) throws {
    let copy: [Row] = [said("user", "Send one"), try call("exec_command", "p", ["cmd": "ls"]), event("turn_aborted")]
    let script =
        "await tools.apply_patch(\"*** Begin Patch\\n*** Update File: A.swift\\n@@\\n-a\\n+b\\n*** End Patch\");"
    let own: [Row] = [
        event("task_started", ["turn_attribution": ["parent_turn_id": "t1"]]),
        ("turn_context", ["model": "gpt-6.3-astra"]), said("user", "Look at the tests\nclosely"),
        item("custom_tool_call", ["name": "exec", "call_id": "a", "input": script]),
        try call("exec_command", "b", ["cmd": "swift test\nls"]),
        event("token_count", ["info": ["last_token_usage": ["input_tokens": 1200]]]),
        said("assistant", "I look."), event("task_complete", ["last_agent_message": "They pass."])
    ]
    let head: Row = ("session_meta", ["id": first, "agent_path": named ? "/root/check_tests" : NSNull()])
    let url = try chats([], [first: [head] + copy + own])
    let mine = try #require(SubagentTranscript.codexFile(parent: url, id: first))
    let journal = try SubagentTranscript.journal(mine), task = named ? "Check tests" : "Look at the tests"
    #expect(journal.task == task && SubagentTranscript.task(mine) == (named ? task : nil))
    #expect(journal.told == "Look at the tests\nclosely" && journal.report == "They pass.")
    #expect(journal.model == "gpt-6.3-astra" && journal.context == 1200)
    #expect(journal.steps.map(\.tool) == ["Edit", "Bash"] && journal.steps.map(\.detail) == ["A.swift", "swift test"])
    #expect(SubagentTranscript.lastStep(mine)?.detail == "swift test")
    #expect(SubagentTranscript.codexFile(parent: url, id: "../" + first) == nil)
}
