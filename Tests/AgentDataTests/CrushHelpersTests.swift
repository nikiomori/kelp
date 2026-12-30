import Core
import Foundation
import Testing

@testable import AgentData

// The agents that Crush's start: what each was asked, how it went, and its own chat in the database.

private let chatID = "887bfd46-8478-4f13-aa69-27e0334a13e7", message = "0aadd9b6-6bf8-43b5-9f79-f3a91b3da0d6"
private func at(_ second: Int) -> Date { Date(timeIntervalSince1970: 1_798_538_386 + TimeInterval(second)) }

private typealias Block = (type: String, data: [String: Any])
private typealias Row = (role: String, blocks: [Block])

private func crush(_ rows: [Row], own: [Row] = []) throws -> URL {
    var sql = """
        CREATE TABLE sessions (id TEXT, parent_session_id TEXT, title TEXT);
        CREATE TABLE messages (session_id TEXT, role TEXT, parts TEXT, model TEXT, created_at INTEGER,
          is_summary_message INTEGER DEFAULT 0);
        INSERT INTO sessions VALUES ('\(chatID)', NULL, 'Queue'),
          ('\(message)$$a', '\(chatID)', 'Subagent: amy-Look at the re-tries'), ('\(message)$$ba', '\(chatID)', 'x'),
          ('\(message)$$far', '\(message)', 'Of another chat');

        """
    for (session, rows) in [(chatID, rows), (message + "$$a", own)] {
        for (index, row) in rows.enumerated() {
            let parts = try JSONSerialization.data(
                withJSONObject: row.blocks.map { ["type": $0.type, "data": $0.data] }, options: .withoutEscapingSlashes)
            let time = Int(at(index).timeIntervalSince1970)
            sql += "INSERT INTO messages VALUES ('\(session)', '\(row.role)', '"
            sql += String(decoding: parts, as: UTF8.self) + "', 'glm-5', \(time), 0);\n"
        }
    }
    return try chatDatabase("p/.crush/crush.db", sql)
}
private func words(_ text: String) -> Block { ("text", ["text": text]) }
private func call(_ id: String, _ name: String, _ sent: [String: String]) throws -> Block {
    let input = String(decoding: try JSONSerialization.data(withJSONObject: sent), as: UTF8.self)
    return ("tool_call", ["id": id, "name": name, "input": input])
}
private func gave(_ id: String, _ name: String, _ words: String, _ detail: String = "", failed: Bool = false) -> Block {
    let data: [String: Any] = [
        "tool_call_id": id, "name": name, "content": words, "metadata": detail, "is_error": failed
    ]
    return ("tool_result", data)
}
private func report(_ name: String, _ words: String, failed: Bool = false) -> Row {
    ("user", [("sub_agent_report", ["label": name, "output": words, "failed": failed])])
}

/// It works on after its call, whose turn is over by then, until it reports, unless the call waited. A call that takes
/// over a minute goes on as one too, and one that is told to stop reports that.
@Test func aCrushChatNamesItsAgents() throws {
    let sent = try ["done", "failed", "stopped", "at work", "refused"].map {
        try call($0, "agent_dispatch", ["label": "Look at " + $0, "prompt": "Look closely"])
    }
    let search = try ["waited", "left", "begun"].map { try call($0, "agent", ["prompt": "Look at " + $0]) }
    let started = zip(["amy", "bo", "cy", "dee"], sent).map { name, call -> Row in
        let id = call.data["id"] as? String ?? ""
        return ("tool", [gave(id, "agent_dispatch", "Started", #"{"label":"\#(name)-Look at \#(id)"}"#)])
    }
    let chat = try #require(
        CrushChat.url(
            chatID,
            in: crush(
                [("user", [words("Send some")]), ("assistant", [words("I send them.")] + sent + search)] + started + [
                    ("tool", [gave("refused", "agent_dispatch", "No such model", failed: true)]),
                    ("tool", [gave("waited", "agent", "Nothing found.")]),
                    ("tool", [gave("left", "agent", "It goes on", #"{"label":"eve-agent-1","backgrounded":true}"#)]),
                    ("assistant", [words("They are at work.")]), report("amy-Look at done", "Fine.\nAll of it."),
                    report("bo-Look at failed", "No model", failed: true), report("npm test", "A command ended"),
                    report("eve-agent-1", "Found it."),
                    ("assistant", [try call("s", "agent_stop", ["label": "cy-Look at stopped"])]),
                    report("cy-Look at stopped", "Stopped: Not needed.", failed: true),
                    ("tool", [gave("s", "agent_stop", #"Stopped subagent "cy-Look at stopped"."#)])
                ])))
    let read = try readChat(chat), all = read.turns.flatMap { $0.steps ?? [] }.flatMap { $0.helpers ?? [] }
    let ids = ["done", "failed", "stopped", "at work", "refused", "waited", "left", "begun"]
    #expect(all.map(\.id) == ids && all.map(\.task) == ids.map { "Look at " + $0 })
    #expect(all.map(\.kind) == ["amy", "bo", "cy", "dee", nil, nil, "eve", nil])
    #expect(all.map(\.ended) == [10, 11, 15, nil, 6, 7, 13, nil].map { $0.map(at) })
    #expect(all.map(\.failed) == [nil, true, true, nil, true, nil, nil, nil])
    let reports = [
        "Fine.", "No model", "Stopped: Not needed.", nil, "No such model", "Nothing found.", "Found it.", nil
    ]
    #expect(all.map(\.report) == reports)
    // What woke it is no message of the person's.
    #expect(read.turns.map(\.role) == [.user, .agent, .did, .agent, .did])
}

@Test func aCrushAgentHasAJournal() throws {
    let db = try crush(
        [("user", [words("Send one")])],
        own: [
            ("user", [words("Look closely")]),
            ("assistant", [words("I look."), try call("r", "view", ["file_path": "/p/A.swift"])]),
            ("assistant", [try call("t", "bash", ["command": "swift test\nls"])]), ("assistant", [words("They pass.")])
        ])
    let chat = try #require(CrushChat.url(chatID, in: db)), own = try #require(CrushChat.helper("a", of: chat))
    #expect(own.fragment == message + "$$a" && own.path == db.path)
    #expect(["", "none", "far", "' OR '1'='1"].allSatisfy { CrushChat.helper($0, of: chat) == nil })
    #expect(CrushChat.url(message + "$$a'; --", in: db) == nil)
    let journal = try SubagentTranscript.journal(own)
    #expect(journal.kind == "amy" && journal.task == "Look at the re-tries" && journal.told == "Look closely")
    #expect(
        journal.steps.map(\.tool) == ["Read", "Bash"] && journal.steps.map(\.detail) == ["/p/A.swift", "swift test"])
    #expect(journal.report == "They pass." && SubagentTranscript.lastStep(own)?.detail == "swift test")
}
