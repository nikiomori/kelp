import Core
import Foundation
import Testing

@testable import AgentData

// OpenCode's conversations, read as the chat view reads them.

/// OpenCode's database with a chat of these messages, one that isn't it, and a subagent's of it. `parts` puts the
/// blocks in a table of their own, as newer versions do.
private func openCode(_ messages: [(type: String, data: [String: Any])], parts: Bool) throws -> URL {
    func json(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: .withoutEscapingSlashes)
        return "'" + String(decoding: data, as: UTF8.self).replacing("'", with: "''") + "'"
    }
    var sql = """
        CREATE TABLE session_v2 (id TEXT, parent_id TEXT, directory TEXT, time_updated INTEGER);
        CREATE TABLE session_message (id TEXT, session_id TEXT, type TEXT, seq INTEGER, data TEXT);
        INSERT INTO session_v2 VALUES ('ses_1', NULL, '/no such/p', 5000), ('ses_2', NULL, '/no such/q', 9000),
          ('ses_3', 'ses_1', '/no such/p', 9000);
        INSERT INTO session_message VALUES ('x', 'ses_2', 'user', 1, '{"text":"Another chat"}');

        """
    if parts { sql += "CREATE TABLE session_part (message_id TEXT, ordinal INTEGER, data TEXT);\n" }
    for (index, message) in messages.enumerated() {
        var data = message.data
        if parts, let blocks = data.removeValue(forKey: "content") as? [[String: Any]] {
            for (ordinal, block) in blocks.enumerated().reversed() {
                sql += "INSERT INTO session_part VALUES ('m\(index)', \(ordinal), \(try json(block)));\n"
            }
        }
        sql +=
            "INSERT INTO session_message VALUES ('m\(index)', 'ses_1', '\(message.type)', \(index), \(try json(data)));\n"
    }
    return try chatDatabase("opencode/opencode.db", sql)
}
private func ran(_ id: String, _ name: String, _ state: [String: Any], at: Int) -> [String: Any] {
    let time = ["created": 1_797_947_321_000 + at * 1000, "completed": 1_797_947_322_000 + at * 1000]
    return ["type": "tool", "id": id, "name": name, "state": state, "time": time]
}

@Test(arguments: [false, true])
func anOpenCodeChatHasItsSteps(parts: Bool) throws {
    let words = chatPNG.base64EncodedString(), start = 1_797_947_321_000
    let patch =
        "Index: a.swift\n====\n--- a.swift\n+++ a.swift\n@@ -1,2 +1,2 @@\n one\n-two\n+3 apples\n\\ No newline at end of file\n"
    let db = try openCode(
        [
            (
                "user",
                [
                    "text": "Fix it", "time": ["created": start],
                    "files": [["data": words, "mime": "image/png", "name": "s.png"]]
                ]
            ),
            ("system", ["text": "The date changed"]),
            (
                "assistant",
                [
                    "model": ["id": "gpt-6", "variant": "high"], "time": ["created": start],
                    "content": [
                        ["type": "reasoning", "text": "Look first.", "time": ["completed": start + 2000]],
                        ran(
                            "a", "shell",
                            [
                                "status": "completed", "input": ["command": "make"], "metadata": ["exit": 2],
                                "content": [["type": "text", "text": "no rule"]]
                            ], at: 3),
                        ran(
                            "b", "edit",
                            [
                                "status": "completed", "input": ["path": "/p/a.swift"],
                                "metadata": ["files": [["patch": patch]]]
                            ], at: 4),
                        ran(
                            "c", "read",
                            [
                                "status": "completed", "input": ["filePath": "/p/s.png"],
                                "content": [
                                    ["type": "file", "mime": "image/png", "uri": "data:image/png;base64," + words]
                                ]
                            ], at: 5),
                        ran("d", "read", ["status": "error", "error": ["message": "No such file"]], at: 6),
                        ran("e", "grep", ["status": "running", "input": ["pattern": "let"]], at: 7),
                        ["type": "text", "text": "Fixed."]
                    ]
                ]
            )
        ], parts: parts)
    let url = try #require(OpenCodeChat.url("ses_1", in: db)), chat = try readChat(url)
    #expect(chat.turns.map(\.role) == [.user, .did, .agent] && chat.turns.map(\.text)[2] == "Fixed.")
    #expect(chat.turns[0].text == "Fix it" && chat.turns[0].steps?.first?.pictures == 1)
    let run = chat.turns[1]
    #expect(run.thought?.text == "Look first." && run.steps?.map(\.tool) == ["Bash", "Edit", "Read", "Read", "Grep"])
    #expect(run.steps?.map(\.failed) == [true, nil, nil, true, nil] && run.steps?[2].pictures == 1)
    #expect(run.files == [.init(path: "/p/a.swift", added: 1, removed: 1)])
    #expect(chat.setup?.model == "gpt-6" && chat.setup?.effort == "high")
    #expect(StepResult.read("a", picture: nil, in: url) == .init(text: "no rule"))
    #expect(StepResult.read("b", picture: nil, in: url)?.lines == [" one", "-two", "+3 apples"])
    #expect(StepResult.read("c", picture: 0, in: url)?.picture == chatPNG)
    #expect(StepResult.read("d", picture: nil, in: url)?.text == "No such file")
    #expect(StepResult.read("e", picture: nil, in: url) == nil)   // at work
    #expect(try #require(ChatLines.read(url, count: 10)).whole == false)
}

/// A turn that failed says why, and one the person stopped doesn't.
@Test(arguments: [("provider.quota", ["Go", "No balance"]), ("aborted", ["Go"])])
func aFailedOpenCodeTurnSaysWhy(type: String, said: [String]) throws {
    let error = ["type": type, "message": "No balance"], blocks: [[String: Any]] = []
    let db = try openCode(
        [("user", ["text": "Go"]), ("assistant", ["error": error, "content": blocks])], parts: false)
    #expect(try readChat(#require(OpenCodeChat.url("ses_1", in: db))).turns.map(\.text) == said)
}

@Test func anOpenCodeChatIsNamedByItsId() throws {
    let db = try openCode([], parts: true)
    func newest(_ cwd: String, _ since: Double) -> String? {
        OpenCodeChat.newest(cwd: cwd, since: Date(timeIntervalSince1970: since), in: db)?.fragment
    }
    #expect(newest("/no such/p", 0) == "ses_1" && newest("/no such/p", 6) == nil && newest("/no such", 0) == nil)
    #expect(OpenCodeChat.url("ses_1' OR 1=1", in: db) == nil && OpenCodeChat.url("a", in: db) == nil)
}
