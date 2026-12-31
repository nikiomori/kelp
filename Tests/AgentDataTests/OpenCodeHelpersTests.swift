import Core
import Foundation
import Testing

@testable import AgentData

// The agents that OpenCode's and Kilo's start: what each was asked, how it went, and its own chat in the database.

private func json(_ value: Any) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: value, options: .withoutEscapingSlashes)
    return "'" + String(decoding: data, as: UTF8.self).replacing("'", with: "''") + "'"
}
private func helpers(_ chat: SessionConversation.Conversation) -> [SessionConversation.Helper] {
    chat.turns.flatMap { $0.steps ?? [] }.flatMap { $0.helpers ?? [] }
}
private func at(_ second: Int) -> Int { 1_797_947_321_000 + second * 1000 }

private typealias Row = (type: String, data: [String: Any])

/// OpenCode 2 starts every agent in the background and wakes the one that asked with a row of its own.
private func openCode(_ rows: [Row], own: [Row] = []) throws -> URL {
    var sql = """
        CREATE TABLE session_v2 (id TEXT, parent_id TEXT, title TEXT, agent TEXT);
        CREATE TABLE session_message (id TEXT, session_id TEXT, type TEXT, seq INTEGER, data TEXT);
        INSERT INTO session_v2 VALUES ('ses_1', NULL, 'Queue', 'build'), ('ses_2', NULL, 'Other', 'build'),
          ('ses_a', 'ses_1', 'Look at the tests', 'general'), ('ses_b', 'ses_a', 'Deeper', 'explore');

        """
    for (session, rows) in [("ses_1", rows), ("ses_a", own)] {
        for (index, row) in rows.enumerated() {
            let data = try json(row.data.merging(["time": ["created": at(index)]]) { old, _ in old })
            sql += "INSERT INTO session_message VALUES ('\(index)', '\(session)', '\(row.type)', \(index), \(data));\n"
        }
    }
    return try chatDatabase("opencode/opencode.db", sql)
}
private func sends(_ id: String, _ task: String, to session: String) -> [String: Any] {
    let words = "The subagent is working in the background (sessionID: \(session)). You will receive a message."
    return [
        "type": "tool", "id": id, "name": "subagent",
        "state": [
            "status": "completed", "input": ["description": task, "prompt": "Look closely", "agent": "general"],
            "content": [["type": "text", "text": words]], "metadata": ["sessionID": session, "status": "running"]
        ]
    ]
}
private func woke(_ session: String, _ state: String, _ report: String) -> Row {
    let start =
        "<background-result kind=\"subagent\" sessionID=\"\(session)\" state=\"\(state)\" description=\"It > all\">"
    return ("synthetic", ["text": start + "\n\(report)\n</background-result>", "metadata": ["source": "subagent"]])
}

@Test func anOpenCodeChatNamesItsAgents() throws {
    let calls = [sends("a", "Look at the tests", to: "ses_a"), sends("b", "Look at the retries", to: "ses_c")]
    func says(_ text: String) -> Row {
        ("assistant", ["content": [["type": "text", "text": text]], "finish": "stop"])
    }
    let sent = [
        ("user", ["text": "Send two"]), ("assistant", ["content": calls, "finish": "tool-calls"]),
        says("Both are at work.")
    ]
    func read(_ more: [Row]) throws -> SessionConversation.Conversation {
        try readChat(#require(OpenCodeChat.url("ses_1", in: openCode(sent + more))))
    }
    let begun = try helpers(read([]))
    #expect(begun.map(\.id) == ["ses_a", "ses_c"] && begun.map(\.kind) == ["general", "general"])
    #expect(begun.map(\.task) == ["Look at the tests", "Look at the retries"])
    #expect(begun.allSatisfy { $0.ended == nil && $0.report == nil })

    let chat = try read([
        woke("ses_c", "completed", "# Retries\n\nThey are **fine**."), says("One is back."),
        woke("ses_a", "cancelled", "Subagent cancelled"), ("synthetic", ["text": "The date changed"])
    ])
    let over = helpers(chat)
    #expect(over.map(\.report) == ["Subagent cancelled", "They are **fine**."] && over.map(\.failed) == [true, nil])
    #expect(over.map(\.ended) == [5, 3].map { Date(timeIntervalSince1970: Double(at($0)) / 1000) })
    // What woke it is no message of the person's, and what it says to it no part of its answer.
    #expect(chat.turns.map(\.role) == [.user, .did, .agent, .agent])
    #expect(chat.turns.suffix(2).map(\.text) == ["Both are at work.", "One is back."])
}

/// Kilo waits for the agents it starts, unless they were started or put in the background.
@Test func aKiloChatNamesItsAgents() throws {
    func call(_ id: String, _ state: [String: Any]) -> [String: Any] {
        let asked = ["description": "Look at " + id, "prompt": "Look closely", "subagent_type": "general"]
        let time = ["start": at(1), "end": at(9)]
        return [
            "type": "tool", "callID": id, "tool": "task", "state": state.merging(["input": asked, "time": time]) { $1 }
        ]
    }
    func told(_ id: String, _ state: String, _ words: String, in tag: String = "task_result") -> String {
        "<task id=\"\(id)\" state=\"\(state)\">\n<summary>So</summary>\n<\(tag)>\n\(words)\n</\(tag)>\n</task>"
    }
    let done = "<task id=\"ses_a\" state=\"completed\">\n<task_result>\nFine.\n</task_result>\n</task>"
    let calls = [
        call("done", ["status": "completed", "output": done, "metadata": ["sessionId": "ses_a"]]),
        call("at work", ["status": "running", "metadata": ["sessionId": "ses_b"]]),
        call("begun", ["status": "running"]),
        call("stopped", ["status": "error", "error": "Tool execution aborted", "metadata": ["sessionId": "ses_c"]]),
        call("refused", ["status": "error", "error": "Unknown agent type"]),
        call("behind", ["status": "completed", "output": told("ses_d", "running", "It goes on")]),
        call("behind it", ["status": "completed", "output": told("ses_e", "running", "It goes on")])
    ]
    let wakes = [told("ses_d", "completed", "All good."), told("ses_e", "error", "No model", in: "task_error")]
    let parts: [(message: String, data: [String: Any])] =
        [("m1", ["type": "text", "text": "Send some"])] + calls.map { ("m2", $0) }
        + wakes.map { ("m3", ["type": "text", "synthetic": true, "text": $0]) }
        + [("m4", ["type": "text", "synthetic": true, "text": "Continue if you have next steps"])]
    var sql = """
        CREATE TABLE message (id TEXT, session_id TEXT, time_created INTEGER, data TEXT);
        CREATE TABLE part (id TEXT, message_id TEXT, data TEXT);
        INSERT INTO message VALUES
          ('m1', 'ses_1', 1, '{"role":"user","time":{"created":\(at(0))}}'),
          ('m2', 'ses_1', 2, '{"role":"assistant","time":{"created":\(at(1))}}'),
          ('m3', 'ses_1', 3, '{"role":"user","time":{"created":\(at(20))}}'),
          ('m4', 'ses_1', 4, '{"role":"user","time":{"created":\(at(21))}}');

        """
    for (index, part) in parts.enumerated() {
        sql += "INSERT INTO part VALUES ('p\(10 + index)', '\(part.message)', \(try json(part.data)));\n"
    }
    let chat = try readChat(#require(OpenCodeChat.url("ses_1", in: chatDatabase("kilo/kilo.db", sql))))
    let all = helpers(chat)
    #expect(all.map(\.id) == ["ses_a", "ses_b", "begun 0", "ses_c", "refused 0", "ses_d", "ses_e"])
    #expect(all.map(\.task).first == "Look at done" && all.allSatisfy { $0.kind == "general" })
    #expect(all.map { $0.ended != nil } == [true, false, false, true, true, true, true])
    #expect(all.map(\.failed) == [nil, nil, nil, true, true, nil, true])
    let words = ["Fine.", nil, nil, "Tool execution aborted", "Unknown agent type", "All good.", "No model"]
    #expect(all.map(\.report) == words)
    #expect(all[5].ended == Date(timeIntervalSince1970: Double(at(20)) / 1000))
    #expect(chat.turns.map(\.role) == [.user, .did])
}

/// An agent asked for more while it works goes on in the row of the second call.
@Test func anAgentGivenMoreToDoHasOneRowAtWork() throws {
    let rows: [Row] = [
        ("user", ["text": "Go"]), ("assistant", ["content": [sends("a", "Look", to: "ses_a")]]),
        ("assistant", ["content": [sends("b", "Look there too", to: "ses_a")]])
    ]
    let two = try helpers(readChat(#require(OpenCodeChat.url("ses_1", in: openCode(rows)))))
    #expect(two.map(\.id) == ["ses_a", "ses_a"] && two.map { $0.ended == nil } == [false, true])
    let over = try helpers(
        readChat(#require(OpenCodeChat.url("ses_1", in: openCode(rows + [woke("ses_a", "completed", "Both.")])))))
    #expect(over.map(\.report) == [nil, "Both."])
}

@Test func anOpenCodeAgentHasAJournal() throws {
    let own: [Row] = [
        ("user", ["text": "Look closely"]),
        (
            "assistant",
            [
                "content": [
                    ["type": "text", "text": "I look."],
                    ["type": "tool", "id": "r", "name": "read", "state": ["input": ["filePath": "/p/A.swift"]]],
                    ["type": "tool", "id": "s", "name": "shell", "state": ["input": ["command": "swift test\nls"]]],
                    ["type": "text", "text": "They pass."]
                ]
            ]
        )
    ]
    let chat = try #require(OpenCodeChat.url("ses_1", in: openCode([], own: own)))
    let url = try #require(OpenCodeChat.helper("ses_a", of: chat)), journal = try SubagentTranscript.journal(url)
    #expect(journal.kind == "general" && journal.task == "Look at the tests" && journal.told == "Look closely")
    #expect(
        journal.steps.map(\.tool) == ["Read", "Bash"] && journal.steps.map(\.detail) == ["/p/A.swift", "swift test"])
    #expect(journal.report == "They pass." && SubagentTranscript.lastStep(url)?.detail == "swift test")
    // One that another agent started is the chat's as well. A chat of its own isn't.
    #expect(OpenCodeChat.helper("ses_b", of: chat)?.fragment == "ses_b")
    for id in ["ses_2", "ses_9", "../ses_a", "a' OR 1=1"] { #expect(OpenCodeChat.helper(id, of: chat) == nil) }
}
