import Core
import Foundation
import Testing

@testable import AgentData

// Crush's conversations, read as the chat view reads them.

private typealias Message = (role: String, parts: [(type: String, data: [String: Any])])
/// A database with a chat's messages, and with those of an agent it sent.
private func crush(_ messages: [Message], ofItsAgent: [Message] = []) throws -> URL {
    func json(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: .withoutEscapingSlashes)
        return "'" + String(decoding: data, as: UTF8.self).replacing("'", with: "''") + "'"
    }
    var sql = """
        CREATE TABLE sessions (id TEXT, parent_session_id TEXT, created_at INTEGER, updated_at INTEGER);
        CREATE TABLE messages (session_id TEXT, role TEXT, parts TEXT, model TEXT, created_at INTEGER,
          is_summary_message INTEGER DEFAULT 0);
        INSERT INTO sessions VALUES ('\(crushID)', NULL, 3000, 5000), ('m$$call', '\(crushID)', 8000, 9000);
        INSERT INTO messages VALUES ('\(crushID)', 'assistant', '[]', 'glm-5', 1, 1);

        """
    let all = messages.map { (crushID, $0) } + ofItsAgent.map { ("m$$call", $0) }
    for (index, (chat, message)) in all.enumerated() {
        let parts = try json(message.parts.map { ["type": $0.type, "data": $0.data] })
        let model = message.role == "assistant" ? "'glm-5'" : "NULL"
        sql += "INSERT INTO messages VALUES ('\(chat)', '\(message.role)', \(parts), \(model), \(1000 + index), 0);\n"
    }
    return try chatDatabase("p/.crush/crush.db", sql)
}
private let crushID = "bf5182b0-49dd-4771-8390-bda060cd8126"
private func called(_ id: String, _ name: String, _ input: String) -> (type: String, data: [String: Any]) {
    ("tool_call", ["id": id, "name": name, "input": input, "finished": true])
}
private func gave(
    _ id: String, _ name: String, _ content: String, _ metadata: String = ""
) -> (type: String, data: [String: Any]) {
    ("tool_result", ["tool_call_id": id, "name": name, "content": content, "metadata": metadata, "is_error": false])
}

private func crushTurns(_ chat: URL) throws -> SessionConversation.Conversation {
    ConversationTurns.chat(inTail: try #require(ChatLines.read(chat, count: 1 << 20)).data, cut: false)
}

@Test func aCrushChatHasItsSteps() throws {
    let old = (1...9).map { "line \($0)\n" }.joined(), new = old.replacing("line 5", with: "line five")
    let edit = try JSONSerialization.data(withJSONObject: ["old_content": old, "new_content": new])
    let db = try crush([
        ("user", [("text", ["text": "Fix it"]), ("finish", ["reason": "stop", "time": 0])]),
        (
            "assistant",
            [
                ("reasoning", ["thinking": "Look first."]), ("text", ["text": "I run it."]),
                called("a", "bash", #"{"command":"make","description":"Build"}"#),
                called("b", "edit", #"{"file_path":"/p/a.swift"}"#),
                called("c", "write", #"{"file_path":"/p/b.swift"}"#), ("finish", ["reason": "tool_use"])
            ]
        ),
        (
            "tool",
            [
                gave(
                    "a", "bash", "no rule\n\nexit status 2\nExit code 2\n\n<cwd>/p</cwd>",
                    #"{"output":"no rule\n\nexit status 2\nExit code 2"}"#),
                gave("b", "edit", "<result>\nContent replaced\n</result>", String(decoding: edit, as: UTF8.self)),
                gave("c", "write", "", #"{"diff":"--- a/b.swift\n+++ b/b.swift\n@@ -0,0 +1,2 @@\n+one\n+two\n"}"#)
            ]
        ),
        ("assistant", [("text", ["text": "Done."]), ("finish", ["reason": "end_turn", "time": 1060])])
    ])
    let chat = try #require(CrushChat.newest(since: Date(timeIntervalSince1970: 4000), in: db))
    #expect(chat.fragment == crushID)
    #expect(CrushChat.newest(since: Date(timeIntervalSince1970: 6000), in: db) == nil, "a subagent's isn't the chat")
    #expect(CrushChat.first(since: Date(timeIntervalSince1970: 3000), in: db) == chat)
    #expect(CrushChat.first(since: Date(timeIntervalSince1970: 4000), in: db) == nil, "it was begun before")
    #expect(CrushChat.first(since: .distantPast, but: [crushID], in: db) == nil, "it is another chat's")
    let read = try crushTurns(chat), run = read.turns[2]
    #expect(read.turns.map(\.role) == [.user, .agent, .did, .agent] && read.setup?.model == "glm-5")
    #expect(read.turns[1].thought?.text == "Look first." && run.steps?.map(\.tool) == ["Bash", "Edit", "Write"])
    #expect([0, 3].map { read.turns[$0].at?.timeIntervalSince1970 } == [1000, 1060])   // the answer's as it ended
    #expect(run.steps?.map(\.failed) == [true, nil, nil])
    #expect(
        run.files == [.init(path: "/p/a.swift", added: 1, removed: 1), .init(path: "/p/b.swift", added: 2, removed: 0)])
    #expect(StepResult.read("a", picture: nil, in: chat)?.text == "no rule")
    let lines = [" line 2", " line 3", " line 4", "-line 5", "+line five", " line 6", " line 7", " line 8"]
    #expect(StepResult.read("b", picture: nil, in: chat)?.lines == lines)
    #expect(ChatLines.read(chat, count: 10)?.whole == false)
}

/// Crush sums up when its context is full, and then goes on with a message of its own, which nobody sent.
@Test func aCrushChatThatGotTooLongGoesOn() throws {
    let own = "The previous session was interrupted because it got too long, the initial user request was: `Fix it`"
    let said = [("user", "Fix it"), ("user", own), ("assistant", "Done."), ("user", "Why \"\(own)\"?")]
    let db = try crush(said.map { ($0.0, [("text", ["text": $0.1])]) })
    let read = try crushTurns(try #require(CrushChat.newest(since: .distantPast, in: db)))
    #expect(read.turns.map(\.text) == ["Fix it", "Done.", said[3].1])
}

/// Crush marks what the user said no to. What was cut off may have run, and a command's own words are no mark.
@Test func whatCrushWasntAllowedIsToldFromWhatFailed() throws {
    func ended(_ id: String, _ outcome: String?) -> (type: String, data: [String: Any]) {
        let result = gave(id, "write", "User denied permission")
        return (result.type, result.data.merging(["is_error": true, "outcome": outcome].compactMapValues { $0 }) { $1 })
    }
    let calls = ["a", "b", "c"].map { called($0, "write", #"{"file_path":"/p/a.swift"}"#) }
    let db = try crush([
        ("assistant", calls), ("tool", [ended("a", "denied"), ended("b", "cancelled"), ended("c", nil)])
    ])
    try expectNotRun(#require(CrushChat.newest(since: .distantPast, in: db)), [.denied, nil, nil])
}

/// What Crush asks is in its file before it is on the screen, and nothing is asked once an answer is there.
@Test func whatCrushAsksIsReadUntilItIsAnswered() throws {
    let sent = #"""
        {"questions":[
          {"type":"single_choice","question":"Which limit?","description":"The server takes three.",
           "choices":[{"id":"a","label":"Three","description":"What the server allows"},{"id":"b","label":"Five"}]},
          {"type":"Yes_No","question":"Delete the old files?"},
          {"type":"multi_choice","question":"Which parts?","choices":[{"label":"The cause"},{"label":"The fix"}]},
          {"type":"free_text","question":"What is it called?"}]}
        """#
    let asks: [Message] = [("user", [("text", ["text": "Go"])]), ("assistant", [called("q", "question", sent)])]
    let answer: Message = ("tool", [gave("q", "question", "Q1: Which limit?\nUser provided: Seven")])
    func open(_ messages: [Message]) throws -> [(question: SessionQuestion, about: String)] {
        OpenCall.questions(in: try #require(CrushChat.newest(since: .distantPast, in: try crush(messages))))
    }
    let read = try open(asks)
    #expect(
        read.map(\.question) == [
            .init(
                question: "Which limit?",
                options: [.init(label: "Three", about: "What the server allows"), .init(label: "Five")]),
            .init(question: "Delete the old files?", options: [.init(label: "Yes"), .init(label: "No")]),
            .init(
                question: "Which parts?", options: [.init(label: "The cause"), .init(label: "The fix")], several: true),
            .init(question: "What is it called?", options: [])
        ])
    #expect(read.map(\.about) == ["The server takes three.", "", "", ""])
    #expect(try open(asks + [answer]).isEmpty)
}

/// An agent of Crush's asks in the chat's own terminal, so what it calls is open there too. Its steps aren't the chat's.
@Test func whatCrushsAgentCallsIsOpenInTheChat() throws {
    let own = [called("a", "agent", #"{"prompt":"Go"}"#), called("b", "bash", #"{"command":"touch a.txt"}"#)]
    let ran: [Message] = [
        ("assistant", [called("r", "bash", #"{"command":"ls"}"#)]), ("tool", [gave("r", "bash", "a.txt")]),
        ("assistant", [called("s", "bash", #"{"command":"touch s.txt"}"#)])
    ]
    let db = try crush([("user", [("text", ["text": "Go"])]), ("assistant", own)], ofItsAgent: ran)
    let chat = try #require(CrushChat.newest(since: .distantPast, in: db))
    #expect(OpenCall.commands(in: chat) == [nil, "touch a.txt", "touch s.txt"])
    let steps = try crushTurns(chat).turns.flatMap { $0.steps ?? [] }
    #expect(steps.filter { $0.tool == "Bash" }.map(\.detail) == ["touch a.txt"])
}

/// What was answered in Crush's form is under its questions, as its last page has it. Those of a form given up were
/// still said.
@Test func whatCrushWasToldIsUnderItsQuestions() throws {
    let questions = #"""
        [{"id":"1","type":"single_choice","question":"Which limit?",
          "choices":[{"id":"a","label":"Three","description":"As the server allows"},{"id":"b","label":"Five"}]},
         {"id":"2","type":"single_choice","question":"How often?",
          "choices":[{"id":"a","label":"Once"},{"id":"b","label":"For ever"}]},
         {"id":"3","type":"multi_choice","question":"What goes in?",
          "choices":[{"id":"a","label":"The cause"},{"id":"b","label":"The fix"},{"id":"c","label":"The tests"}]},
         {"id":"4","type":"yes_no","question":"Delete the old files?"},
         {"id":"5","type":"free_text","question":"What is it called?"}]
        """#
    let told = #"""
        [{"question_id":"1","selected_ids":["b"]},{"question_id":"2","fill_in_text":"Seven times"},
         {"question_id":"3","selected_ids":["a","c"]},{"question_id":"4","yes":false},
         {"question_id":"5","fill_in_text":"Slots"}]
        """#
    func turns(_ metadata: String) throws -> [SessionConversation.Turn] {
        let db = try crush([
            ("assistant", [called("q", "question", #"{"questions":\#(questions)}"#)]),
            ("tool", [gave("q", "question", "Q1: Which limit?", metadata)])
        ])
        return try crushTurns(try #require(CrushChat.newest(since: .distantPast, in: db))).turns
    }
    let answered = try turns(#"{"questions":\#(questions),"answers":\#(told)}"#)
    #expect(
        answered.map(\.note) == [
            asked("Which limit?", "Five", "Three: As the server allows\nFive"),
            asked("How often?", "Seven times", "Once\nFor ever"),
            asked("What goes in?", "The cause, The tests", "The cause\nThe fix\nThe tests"),
            asked("Delete the old files?", "No", "Yes\nNo"), asked("What is it called?", "Slots")
        ])
    #expect(answered.allSatisfy { $0.steps == nil })
    let all = "Which limit?\n\nHow often?\n\nWhat goes in?\n\nDelete the old files?\n\nWhat is it called?"
    #expect(try turns(#"{"outcome":"cancelled"}"#).map(\.text) == [all])
}

/// A picture sent with a message to Crush stands with it, and its bytes don't count as the chat's words.
@Test func aPictureInACrushPromptIsRead() throws {
    let bytes = Data(repeating: 7, count: 3000)
    let picture = ["Path": "/t/kelp-0A1B2C3D.png", "MIMEType": "image/png", "Data": bytes.base64EncodedString()]
    let notes = ["Path": "/p/notes.txt", "MIMEType": "text/plain", "Data": "QQ=="]
    let db = try crush([("user", [("text", ["text": "Look"]), ("binary", picture), ("binary", notes)])])
    let chat = try #require(CrushChat.newest(since: .distantPast, in: db))
    let sent = try #require(try crushTurns(chat).turns.first)
    #expect(sent.text == "Look" && sent.steps?.map(\.pictures) == [1])
    #expect(StepResult.read(try #require(sent.steps?.first?.id), picture: 0, in: chat)?.picture == bytes)
    #expect(try #require(ChatLines.read(chat, count: 1 << 20, slim: true)).data.count < 1000)
}

/// What is pasted in more than ten lines Crush attaches as a file, but it is what the person said. The chat view leaves
/// out the pictures' bytes, and not these.
@Test(arguments: [false, true]) func aLongMessageToCrushIsInTheChat(slim: Bool) throws {
    let words = (1...80).map { "\($0). the queue waits" }.joined(separator: "\n") + "\nЧто не так?"
    func file(_ path: String) -> (type: String, data: [String: Any]) {
        let bytes = Data(words.utf8).base64EncodedString()
        return ("binary", ["Path": path, "MIMEType": "text/plain; charset=utf-8", "Data": bytes])
    }
    let db = try crush([
        ("user", [("text", ["text": ""]), file("paste_1.txt")]),
        ("user", [("text", ["text": "And these"]), file("paste_12.txt"), file("/p/paste_1.txt")])
    ])
    let chat = try #require(CrushChat.newest(since: .distantPast, in: db))
    let read = try #require(ChatLines.read(chat, count: 1 << 20, slim: slim)).data
    let turns = ConversationTurns.chat(inTail: read, cut: false).turns
    #expect(turns.map(\.text) == [words, "And these\n\n" + words])
}

@Test(arguments: [
    (
        ["reason": "error", "message": "Provider Error", "details": "refused"],
        ["Request failed: Provider Error: refused"]
    ),
    (["reason": "canceled", "message": "User canceled request", "details": ""], [])
])
func aCrushTurnThatFailedSaysWhy(finish: [String: String], said: [String]) throws {
    let words = ("text", ["text": "I look."])
    let db = try crush([("user", [("text", ["text": "Hello"])]), ("assistant", [words, ("finish", finish)])])
    let chat = try #require(CrushChat.newest(since: .distantPast, in: db))
    #expect(try crushTurns(chat).turns.map(\.text) == ["Hello", "I look."] + said)
}

/// The lines that Crush has its model write around a plan aren't shown, as in Crush. A message is, as it was sent.
@Test func aPlanOfCrushsIsShownWithoutItsMarks() throws {
    let start = "<!-- CRUSH_PLAN_START -->", ready = "<!-- CRUSH_PLAN_READY -->"
    let db = try crush([
        ("user", [("text", ["text": "What is this?\n\(ready)"])]),
        ("assistant", [("text", ["text": "\(start)\n# Slots\n\nKeep five.\n`\(ready)`"])])
    ])
    let chat = try #require(CrushChat.newest(since: .distantPast, in: db))
    #expect(try crushTurns(chat).turns.map(\.text) == ["What is this?\n\(ready)", "# Slots\n\nKeep five."])
}

@Test func crushSaysWhereAProjectsChatsAre() throws {
    let root = try chatScratch("crush/projects.json")
    try Data(#"{"projects":[{"path":"/no such/p","data_dir":"/elsewhere"}]}"#.utf8).write(to: root)
    let folder = root.deletingLastPathComponent()
    #expect(CrushChat.database(cwd: "/no such/p", root: folder).path == "/elsewhere/crush.db")
    #expect(CrushChat.database(cwd: "/no such/q", root: folder).path == "/no such/q/.crush/crush.db")
}

/// An agent that Crush sent is at work until its report, as is one that a call left behind after a minute, and one that
/// was given more to do. What it sent before it last started isn't. A look reads on from the one before, also where
/// Crush took back an answer it had begun.
@Test func whatACrushSentIsAtWorkUntilItReports() throws {
    let name = "amy-Look at the tests"
    func report(_ name: String) -> (type: String, data: [String: Any]) {
        ("sub_agent_report", ["label": name, "output": "Fine."])
    }
    let rows: [(rows: [(role: String, parts: [(type: String, data: [String: Any])])], atWork: [String: String])] = [
        (
            [
                (
                    "assistant",
                    [
                        called("a", "agent_dispatch", #"{"label":"Look at the tests","prompt":"Read them."}"#),
                        called("b", "agent_dispatch", #"{"label":"Refused","prompt":"Read it."}"#)
                    ]
                ),
                (
                    "tool",
                    [
                        gave("a", "agent_dispatch", "Started", #"{"label":"\#(name)"}"#),
                        gave("b", "agent_dispatch", "No such model")
                    ]
                )
            ], ["a": "Look at the tests"]
        ),
        (
            [
                ("assistant", [called("c", "agent", #"{"prompt":"Search it all"}"#)]),
                (
                    "tool",
                    [gave("c", "agent", "Still", #"{"label":"bo-agent-c","backgrounded":true,"task":"Search it all"}"#)]
                )
            ], ["a": "Look at the tests", "c": "Search it all"]
        ),
        ([("user", [report(name)])], ["c": "Search it all"]),
        (
            [
                ("assistant", [called("d", "agent_send", #"{"label":"\#(name)","message":"Once more"}"#)]),
                ("tool", [gave("d", "agent_send", "Sent", #"{"label":"\#(name)","reopened":true}"#)])
            ], ["a": "Look at the tests", "c": "Search it all"]
        ),
        ([("user", [report("bo-agent-c")])], ["a": "Look at the tests"]),
        (
            [
                ("assistant", [called("e", "agent", #"{"prompt":"Search"}"#)]),
                ("tool", [gave("e", "agent", "Stopped early", #"{"label":"cy-agent-e","backgrounded":false}"#)])
            ], ["a": "Look at the tests"]
        )
    ]
    func chat(_ rows: [(role: String, parts: [(type: String, data: [String: Any])])]) throws -> URL {
        try #require(CrushChat.url(crushID, in: try crush(rows)))
    }
    var sent = CrushChat.Sent()
    for count in 1...rows.count {
        let chat = try chat(rows[..<count].flatMap(\.rows) + [("assistant", [])])
        #expect(sent.atWork(chat, since: .distantPast) == rows[count - 1].atWork, "after \(count)")
    }
    let all = rows.flatMap(\.rows)
    #expect(sent.atWork(try chat(all.map { ($0.role, []) }), since: .distantPast) == ["a": "Look at the tests"])
    var since = CrushChat.Sent()
    #expect(since.atWork(try chat(all), since: Date(timeIntervalSince1970: 1005)) == ["d": "Look at the tests"])
}
