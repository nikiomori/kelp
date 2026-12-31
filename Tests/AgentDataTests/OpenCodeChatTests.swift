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
        CREATE TABLE session_v2 (id TEXT, parent_id TEXT, directory TEXT, time_created INTEGER, time_updated INTEGER);
        CREATE TABLE session_message (id TEXT, session_id TEXT, type TEXT, seq INTEGER, data TEXT);
        INSERT INTO session_v2 VALUES ('ses_1', NULL, '/no such/p', 2000, 5000),
          ('ses_2', NULL, '/no such/q', 1000, 9000), ('ses_3', 'ses_1', '/no such/p', 2500, 9000),
          ('ses_4', NULL, '/no such/p', 3000, 6000);
        INSERT INTO session_message VALUES ('x', 'ses_2', 'user', 1, '{"text":"Another chat"}');

        """
    if parts {
        sql += "CREATE TABLE session_part (message_id TEXT, ordinal INTEGER, time_created INTEGER, data TEXT);\n"
    }
    for (index, message) in messages.enumerated() {
        var data = message.data
        if parts, let blocks = data.removeValue(forKey: "content") as? [[String: Any]] {
            for (ordinal, var block) in blocks.enumerated().reversed() {
                let began = (block.removeValue(forKey: "began") as? Int).map(String.init) ?? "NULL"
                sql += "INSERT INTO session_part VALUES ('m\(index)', \(ordinal), \(began), \(try json(block)));\n"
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
                    "model": ["id": "gpt-6", "variant": "high"], "agent": "plan",
                    "time": ["created": start, "completed": start + 25_000],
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
    #expect(chat.turns[2].at == Date(timeIntervalSince1970: Double(start) / 1000 + 25))   // when it was all said
    let run = chat.turns[1]
    #expect(run.thought?.text == "Look first." && run.steps?.map(\.tool) == ["Bash", "Edit", "Read", "Read", "Grep"])
    #expect(run.steps?.map(\.failed) == [true, nil, nil, true, nil] && run.steps?[2].pictures == 1)
    #expect(run.files == [.init(path: "/p/a.swift", added: 1, removed: 1)])
    #expect(chat.setup == ChatSetup(model: "gpt-6", effort: "high", mode: .plan))
    #expect(StepResult.read("a", picture: nil, in: url) == .init(text: "no rule", command: "make"))
    #expect(StepResult.read("b", picture: nil, in: url)?.lines == [" one", "-two", "+3 apples"])
    #expect(StepResult.read("c", picture: 0, in: url)?.picture == chatPNG)
    #expect(StepResult.read("d", picture: nil, in: url)?.text == "No such file")
    #expect(StepResult.read("e", picture: nil, in: url) == nil)   // at work
    #expect(try #require(ChatLines.read(url, count: 10)).whole == false)
}

/// It says a thought is over only as its turn ends: what came after it had begun by then.
@Test func anOpenCodeThoughtEndsAsTheNextPartBegins() throws {
    let start = 1_797_947_321_000
    let content: [[String: Any]] = [
        ["type": "reasoning", "text": "Look first.", "began": start, "time": ["completed": start + 25_000]],
        ["type": "text", "text": "Fixed.", "began": start + 17_000]
    ]
    let asked: [String: Any] = ["text": "Fix it", "time": ["created": start]]
    let said: [String: Any] = ["time": ["created": start, "completed": start + 25_000], "content": content]
    let db = try openCode([("user", asked), ("assistant", said)], parts: true)
    let chat = try readChat(#require(OpenCodeChat.url("ses_1", in: db)))
    #expect(chat.turns.compactMap(\.thought?.seconds) == [17])
    #expect(chat.turns.last?.at == Date(timeIntervalSince1970: Double(start) / 1000 + 25))
}

/// What it asked stays with what the user answered to each question, in their order.
@Test func anOpenCodeQuestionStaysWithItsAnswer() throws {
    let questions: [[String: Any]] = [
        ["question": "Which limit?", "options": [["label": "Five", "description": "Faster"]]],
        ["question": "What goes in?", "multiple": true, "options": [["label": "The cause"], ["label": "The fix"]]]
    ]
    let state: [String: Any] = [
        "status": "completed", "input": ["questions": questions],
        "metadata": ["answers": [["Five"], ["The cause", "The fix"]]]
    ]
    let content = [ran("a", "question", state, at: 1)]
    let db = try openCode([("assistant", ["content": content])], parts: false)
    #expect(
        try readChat(#require(OpenCodeChat.url("ses_1", in: db))).turns.map(\.note) == [
            asked("Which limit?", "Five", "Five: Faster"),
            asked("What goes in?", "The cause, The fix", "The cause\nThe fix")
        ])
}

/// Only its own words tell a call that never ran, and only of one that didn't end by itself. A page that is stopped as
/// it loads has the words of one that was left out.
@Test func whatOpenCodeWasntAllowedIsToldFromWhatFailed() throws {
    func cut(_ words: String, _ detail: [String: Any]? = nil) -> [String: Any] {
        ["status": "error", "input": ["path": "/p/a"], "error": ["message": words], "metadata": detail]
            .compactMapValues { $0 }
    }
    let no = "The user declined this tool call", left = "Tool execution interrupted"
    let closed = "Permission request cancelled because the location shut down."
    let calls: [(name: String, state: [String: Any], why: WorkLog.NotRun?)] = [
        ("write", cut(no), .denied), ("shell", cut(left), .skipped), ("edit", cut(closed), .skipped),
        ("shell", cut(left, ["shellID": "sh_1"]), nil), ("webfetch", cut(left), nil),
        ("edit", cut("Permission denied: edit"), nil),
        ("shell", ["status": "completed", "metadata": ["exit": 1], "content": [["type": "text", "text": no]]], nil)
    ]
    let content = calls.enumerated().map { ran("c\($0)", $1.name, $1.state, at: $0) }
    let db = try openCode([("assistant", ["content": content])], parts: true)
    try expectNotRun(#require(OpenCodeChat.url("ses_1", in: db)), calls.map(\.why))
}

@Test func whatKiloWasntAllowedIsToldFromWhatFailed() throws {
    let no = "The user rejected permission to use this specific tool call"
    let calls: [(name: String, state: [String: Any], why: WorkLog.NotRun?)] = [
        ("edit", ["status": "error", "error": no + "."], .denied),
        ("bash", ["status": "error", "error": no + " with the following feedback: Later"], .denied),
        ("bash", ["status": "error", "error": "Tool execution aborted"], nil),
        ("bash", ["status": "completed", "metadata": ["exit": 1], "output": no + "."], nil)
    ]
    let parts = calls.enumerated().map { index, call -> String in
        let part: [String: Any] = ["type": "tool", "callID": "c\(index)", "tool": call.name, "state": call.state]
        return
            "INSERT INTO part VALUES ('p\(index)', 'm1', '\(String(decoding: ChatLines.data([part]), as: UTF8.self))');"
    }
    let db = try chatDatabase(
        "kilo/kilo.db",
        """
        CREATE TABLE session (id TEXT, parent_id TEXT, directory TEXT, time_created INTEGER, time_updated INTEGER);
        CREATE TABLE message (id TEXT, session_id TEXT, time_created INTEGER, data TEXT);
        CREATE TABLE part (id TEXT, message_id TEXT, data TEXT);
        INSERT INTO session VALUES ('ses_1', NULL, '/no such/p', 1, 5000);
        INSERT INTO message VALUES ('m1', 'ses_1', 1, '{"role":"assistant"}');
        \(parts.joined())
        """)
    try expectNotRun(#require(OpenCodeChat.url("ses_1", in: db)), calls.map(\.why))
}

/// A turn that failed says why, and one the person stopped only that.
@Test(arguments: [("provider.quota", ["Go", "Request failed: No balance"]), ("aborted", ["Go"])])
func aFailedOpenCodeTurnSaysWhy(type: String, said: [String]) throws {
    let error = ["type": type, "message": "No balance"], blocks: [[String: Any]] = []
    let db = try openCode(
        [("user", ["text": "Go"]), ("assistant", ["error": error, "content": blocks])], parts: false)
    let turns = try readChat(#require(OpenCodeChat.url("ses_1", in: db))).turns
    #expect(turns.map(\.text) == said && (turns.last?.over == false) == (type == "aborted"))
}

/// A copy ends before a message by the message's id, in either form OpenCode keeps them.
@Test(arguments: [false, true])
func anOpenCodeChatForksBeforeItsNextMessage(old: Bool) throws {
    let database =
        old
        ? try chatDatabase(
            "kilo/kilo.db",
            """
            CREATE TABLE session (id TEXT, parent_id TEXT, directory TEXT, time_created INTEGER, time_updated INTEGER);
            CREATE TABLE message (id TEXT, session_id TEXT, time_created INTEGER, data TEXT);
            CREATE TABLE part (id TEXT, message_id TEXT, data TEXT);
            INSERT INTO session VALUES ('ses_1', NULL, '/no such/p', 1, 5000);
            INSERT INTO message VALUES ('m1', 'ses_1', 1, '{"role":"user"}'), ('m2', 'ses_1', 2, '{"role":"user"}');
            INSERT INTO part VALUES ('p1', 'm1', '{"type":"text","text":"One"}'),
              ('p2', 'm2', '{"type":"text","text":"Two"}');
            """)
        : try openCode(
            [("user", ["text": "One"]), ("synthetic", ["text": "A fork"]), ("user", ["text": "Two"])], parts: false)
    let points = ForkPoints.others(try #require(OpenCodeChat.url("ses_1", in: database)))
    #expect(points.map { $0.id + " " + $0.prompt } == ["m2 One"])
}

@Test func anOpenCodeChatIsNamedByItsId() throws {
    let db = try openCode([], parts: true)
    func first(_ cwd: String, _ since: Double, but others: Set<String> = []) -> String? {
        OpenCodeChat.first(cwd: cwd, since: Date(timeIntervalSince1970: since), but: others, in: db)?.fragment
    }
    #expect(first("/no such/p", 0) == "ses_1" && first("/no such/p", 6) == nil && first("/no such", 0) == nil)
    #expect(first("/no such/p", 2.2) == "ses_4" && first("/no such/p", 0, but: ["ses_1"]) == "ses_4")
    #expect(OpenCodeChat.newest(cwd: "/no such/p", in: db)?.fragment == "ses_4")
    #expect(OpenCodeChat.newest(cwd: "/no such/p", but: ["ses_4"], in: db)?.fragment == "ses_1")
    #expect(OpenCodeChat.url("ses_1' OR 1=1", in: db) == nil && OpenCodeChat.url("a", in: db) == nil)
}

/// OpenCode 1 and Kilo keep a message's parts in a table of their own. Kilo has an empty `session_message` too.
@Test(arguments: [false, true])
func anOlderOpenCodeChatHasItsSteps(both: Bool) throws {
    let patch = "Index: a\n@@ -1,1 +1,1 @@\n-two\n+2\n",
        picture = "data:image/png;base64," + chatPNG.base64EncodedString()
    func tool(_ id: String, _ name: String, _ state: [String: Any]) -> [String: Any] {
        let time = ["start": 1_797_947_321_000, "end": 1_797_947_322_000]
        return ["type": "tool", "callID": id, "tool": name, "state": state.merging(["time": time]) { $1 }]
    }
    let parts: [(message: String, data: [String: Any])] = [
        ("m1", ["type": "text", "text": "Fix it"]), ("m1", ["type": "text", "text": "Added", "synthetic": true]),
        ("m1", ["type": "file", "mime": "image/png", "url": picture]), ("m2", ["type": "step-start"]),
        ("m2", ["type": "reasoning", "text": "Look first.", "time": ["start": 1, "end": 2]]),
        (
            "m2",
            tool(
                "a", "bash",
                ["status": "completed", "input": ["command": "make"], "output": "no rule", "metadata": ["exit": 2]])
        ),
        (
            "m2",
            tool(
                "b", "edit",
                [
                    "status": "completed", "input": ["filePath": "/p/a.swift"], "output": "Done",
                    "metadata": ["filediff": ["patch": patch]]
                ])
        ), ("m2", tool("c", "read", ["status": "error", "input": ["filePath": "/p/x"], "error": "No such file"])),
        (
            "m2",
            tool(
                "d", "question",
                [
                    "status": "completed", "input": ["questions": [["question": "Which limit?"]]],
                    "metadata": ["answers": [["Five"]]]
                ])
        ),
        ("m2", ["type": "text", "text": "Fixed.", "time": ["start": 1_797_947_323_000, "end": 1_797_947_348_000]])
    ]
    var sql = """
        CREATE TABLE session (id TEXT, parent_id TEXT, directory TEXT, time_created INTEGER, time_updated INTEGER);
        CREATE TABLE message (id TEXT, session_id TEXT, time_created INTEGER, data TEXT);
        CREATE TABLE part (id TEXT, message_id TEXT, data TEXT);
        INSERT INTO session VALUES ('ses_1', NULL, '/no such/p', 1, 5000), ('ses_3', 'ses_1', '/no such/p', 2, 9000);
        INSERT INTO message VALUES
          ('m1', 'ses_1', 1, '{"role":"user","model":{"modelID":"glm-5","variant":"high"},"time":{"created":1}}'),
          ('m2', 'ses_1', 2, '{"role":"assistant","modelID":"glm-5","time":{"created":2}}'),
          ('m3', 'ses_1', 3, '{"role":"user","model":{"modelID":"glm-5","variant":"high"},"agent":"code","time":{"created":3}}'),
          ('m4', 'ses_3', 4, '{"role":"user","time":{"created":4}}');

        """
    if both { sql += "CREATE TABLE session_message (id TEXT, session_id TEXT, type TEXT, seq INTEGER, data TEXT);\n" }
    for (index, part) in parts.enumerated() {
        let data = String(decoding: ChatLines.data([part.data]), as: UTF8.self)
        sql += "INSERT INTO part VALUES ('p\(index)', '\(part.message)', '\(data)');\n"
    }
    let db = try chatDatabase("kilo/kilo.db", sql)
    #expect(OpenCodeChat.newest(cwd: "/no such/p", in: db)?.fragment == "ses_1")
    let url = try #require(OpenCodeChat.url("ses_1", in: db)), chat = try readChat(url)
    #expect(chat.turns.map(\.role) == [.user, .did, .did, .agent] && chat.turns.map(\.text)[0] == "Fix it")
    #expect(chat.turns[0].steps?.first?.pictures == 1 && chat.turns[3].text == "Fixed.")
    #expect(chat.turns[2].note == asked("Which limit?", "Five"))
    #expect(chat.turns[3].at == Date(timeIntervalSince1970: 1_797_947_348))   // when it was all said
    let run = chat.turns[1]
    #expect(run.thought?.text == "Look first." && run.steps?.map(\.tool) == ["Bash", "Edit", "Read"])
    #expect(run.steps?.map(\.failed) == [true, nil, true])
    #expect(run.files == [.init(path: "/p/a.swift", added: 1, removed: 1)])
    #expect(chat.setup == ChatSetup(model: "glm-5", effort: "high", mode: .manual))
    #expect(StepResult.read("b", picture: nil, in: url)?.lines == ["-two", "+2"])
    #expect(StepResult.read("c", picture: nil, in: url)?.text == "No such file")
}

/// How full Kilo's context is: what its last whole answer took, of what its list says the model takes. A model that
/// isn't in the list has no figure.
@Test(arguments: [("glm-5", 200_000), ("mine", nil)] as [(String, Int?)])
func aKiloChatSaysHowFullItIs(model: String, window: Int?) throws {
    let db = try chatDatabase(
        "kilo/kilo.db",
        """
        CREATE TABLE message (id TEXT, session_id TEXT, time_created INTEGER, data TEXT);
        CREATE TABLE part (id TEXT, message_id TEXT, data TEXT);
        INSERT INTO message VALUES
          ('m1', 'ses_1', 1, '{"role":"assistant","modelID":"\(model)","providerID":"zai",
            "tokens":{"input":1,"output":1}}'),
          ('m2', 'ses_1', 2, '{"role":"assistant","modelID":"\(model)","providerID":"zai",
            "tokens":{"total":9,"input":100,"output":20,"reasoning":5,"cache":{"read":3000,"write":7}}}'),
          ('m3', 'ses_1', 3, '{"role":"assistant","modelID":"\(model)","providerID":"zai",
            "tokens":{"input":0,"output":0,"cache":{"read":0,"write":0}}}');
        """)
    let list = try chatScratch("kilo/models.json")
    try Data(#"{"zai":{"models":{"glm-5":{"limit":{"context":200000}},"old":{}}}}"#.utf8).write(to: list)
    let url = try #require(OpenCodeChat.url("ses_1", in: db))
    let caches = list.deletingLastPathComponent().deletingLastPathComponent()
    let read = try #require(OpenCodeChat.read(url, count: 1 << 20, slim: true, caches: caches))
    let setup = ConversationTurns.chat(inTail: read.data, cut: false).setup
    #expect(setup?.model == model && setup?.context == window.map { .init(used: 3132, window: $0) })
}

/// A turn an older one failed says why, and one the person stopped only that.
@Test(arguments: [("APIError", ["Go", "Request failed: No balance"]), ("MessageAbortedError", ["Go"])])
func aFailedOlderOpenCodeTurnSaysWhy(name: String, said: [String]) throws {
    let db = try chatDatabase(
        "kilo/kilo.db",
        """
        CREATE TABLE message (id TEXT, session_id TEXT, time_created INTEGER, data TEXT);
        CREATE TABLE part (id TEXT, message_id TEXT, data TEXT);
        INSERT INTO part VALUES ('p', 'm1', '{"type":"text","text":"Go"}');
        INSERT INTO message VALUES ('m1', 'ses_1', 1, '{"role":"user"}'),
          ('m2', 'ses_1', 2, '{"role":"assistant","error":{"name":"\(name)","data":{"message":"No balance"}}}');
        """)
    let turns = try readChat(#require(OpenCodeChat.url("ses_1", in: db))).turns
    #expect(turns.map(\.text) == said && (turns.last?.over == false) == (name == "MessageAbortedError"))
}
