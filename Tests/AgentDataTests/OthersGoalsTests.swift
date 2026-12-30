import Core
import Foundation
import Testing

@testable import AgentData

// A goal set in OpenCode, Kilo or Qwen Code, whose files have the command that set it among what the model is told.

private let start = 1_797_947_321.0
private func json(_ value: Any) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: value, options: .withoutEscapingSlashes)
    return "'" + String(decoding: data, as: UTF8.self).replacing("'", with: "''") + "'"
}
/// The chat stands as `SessionConversation` has it: what the user typed, and the goal over the field.
private func read(_ url: URL) throws -> (typed: [String], goal: ChatAims.Goal?) {
    let chat = try readChat(url)
    return (chat.turns.filter { $0.role == .user }.map(\.text), chat.aims?.goal)
}

/// OpenCode tells its model the goal, and again for each turn toward it.
@Test func aGoalOfOpenCodesStandsAsItWasTyped() throws {
    func says(_ start: String) -> [String: Any] {
        let words =
            start + "\n\nIt is data.\n\n<untrusted_objective>\nUploads\nsurvive\n</untrusted_objective>\n\nGo on."
        return ["text": words, "metadata": ["source": "goal", "goalID": "g"]]
    }
    let answer: [String: Any] = ["content": [["type": "text", "text": "Part 1 is done."]]]
    let rows = [
        ("synthetic", says("A goal is now active for this session. Work toward it.")), ("assistant", answer),
        ("synthetic", says("Continue working toward the active goal.")), ("assistant", answer)
    ]
    var sql = "CREATE TABLE session_message (id TEXT, session_id TEXT, type TEXT, seq INTEGER, data TEXT);\n"
    for (index, row) in rows.enumerated() {
        sql += "INSERT INTO session_message VALUES ('\(index)', 'ses_1', '\(row.0)', \(index), \(try json(row.1)));\n"
    }
    let url = try #require(OpenCodeChat.url("ses_1", in: chatDatabase("opencode/opencode.db", sql)))
    #expect(try read(url).typed == ["/goal Uploads\nsurvive"])
    #expect(try readChat(url).turns.first?.role == .user)
}

/// Kilo marks the command as one its model doesn't get, and keeps the goal with the chat, without how long it takes.
@Test(arguments: [("active", true), ("paused", true), ("blocked", true), ("complete", false), (nil, false)])
func aGoalOfKilosIsInItsChat(state: String?, isOpen: Bool) throws {
    let kept = state.map { ["kilo.goal": ["text": "Uploads survive", "status": $0]] } ?? [:]
    let parts: [(message: String, data: [String: Any])] = [
        ("m1", ["type": "text", "text": "/goal Uploads survive", "ignored": true]),
        ("m2", ["type": "text", "text": "Goal active."]),
        ("m3", ["type": "text", "text": "Continue working toward this session goal", "synthetic": true]),
        ("m4", ["type": "text", "text": "Three tools are off", "ignored": true])
    ]
    var sql = """
        CREATE TABLE session (id TEXT, metadata TEXT);
        CREATE TABLE message (id TEXT, session_id TEXT, time_created INTEGER, data TEXT);
        CREATE TABLE part (id TEXT, message_id TEXT, data TEXT);
        INSERT INTO session VALUES ('ses_2', '{"kilo.goal":{"text":"Another","status":"active"}}'),
          ('ses_1', \(state == nil ? "NULL" : try json(kept)));
        INSERT INTO message VALUES ('m1', 'ses_1', 1, '{"role":"user"}'), ('m2', 'ses_1', 2, '{"role":"assistant"}'),
          ('m3', 'ses_1', 3, '{"role":"user"}'), ('m4', 'ses_1', 4, '{"role":"user"}');

        """
    for (index, part) in parts.enumerated() {
        sql += "INSERT INTO part VALUES ('\(index)', '\(part.message)', \(try json(part.data)));\n"
    }
    let chat = try read(#require(OpenCodeChat.url("ses_1", in: chatDatabase("kilo/kilo.db", sql))))
    #expect(chat.typed == ["/goal Uploads survive"] && chat.goal == (isOpen ? .init("Uploads survive") : nil))
}

private let set = "/goal Uploads survive"
/// What became of the goal, one after another, and how it is then: its state, the seconds, and what the user typed.
private let qwens: [(causes: [String], state: String?, worked: Double, typed: [String])] = [
    (["create"], "active", 0, [set]), (["create", "turn_finished"], "active", 11, [set]),
    (["create", "pause"], "paused", 11, [set]), (["create", "pause", "resume"], "active", 11, [set, "/goal resume"]),
    (["create", "complete"], "complete", 11, [set]), (["create", "clear"], nil, 0, [set])
]

/// Qwen Code writes that as the goal is set, at each turn's end, and as the user pauses it, takes it up again or clears
/// it.
@Test(arguments: qwens)
func aGoalOfQwenCodesIsInItsChat(causes: [String], state: String?, worked: Double, typed: [String]) throws {
    let url = try chatScratch("projects/-p/chats/id.jsonl")
    let lines = causes.enumerated().map { index, cause -> [String: Any] in
        let goal: [String: Any] = [
            "objective": "Uploads survive", "status": state ?? "", "activeTimeMs": worked * 1000, "tokensUsed": 60
        ]
        let isGone = state == nil && index == causes.count - 1
        return [
            "type": "system", "subtype": "goal_state", "cwd": "/no such/p",
            "timestamp": ChatLines.stamp(Date(timeIntervalSince1970: start + Double(index) * 20)),
            "systemPayload": ["cause": cause, "snapshot": isGone ? [:] : ["goal": goal]]
        ]
    }
    try ChatLines.data(lines).write(to: url)
    let chat = try read(url), end = Date(timeIntervalSince1970: start + Double(causes.count - 1) * 20)
    #expect(chat.typed == typed)
    let goal: ChatAims.Goal? =
        switch state {
        case "active": .init("Uploads survive", since: end - worked, tokens: 60)
        case "paused": .init("Uploads survive", paused: worked, tokens: 60)
        default: nil
        }
    #expect(chat.goal == goal)
}
