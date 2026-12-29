import Core
import Foundation
import SQLite3
import Testing

@testable import AgentData

// Grok's, Antigravity's, Copilot's, Droid's, Qwen Code's and Crush's conversations, read as the chat view reads them.

let chatPNG = Data([0x89, 0x50, 0x4E, 0x47, 0xFF, 0xFF, 0xFF])

func chatScratch(_ path: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "/" + path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    return url
}

/// A database made with `sql`.
func chatDatabase(_ path: String, _ sql: String) throws -> URL {
    let url = try chatScratch(path)
    var handle: OpaquePointer?
    defer { sqlite3_close(handle) }
    try #require(sqlite3_open(url.path, &handle) == SQLITE_OK)
    try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(handle)))")
    return url
}

// MARK: Grok

private func words(_ text: String) -> [String: Any] { ["type": "text", "text": text] }
private func began(_ id: String, _ name: String, _ sent: [String: Any]) -> [String: Any] {
    ["sessionUpdate": "tool_call", "toolCallId": id, "rawInput": sent, "_meta": ["x.ai/tool": ["name": name]]]
}
private func ended(
    _ id: String, _ content: [[String: Any]], _ output: [String: Any] = [:], status: String = "completed"
) -> [String: Any] {
    ["sessionUpdate": "tool_call_update", "toolCallId": id, "status": status, "content": content, "rawOutput": output]
}
private func inside(_ block: [String: Any]) -> [String: Any] { ["type": "content", "content": block] }

/// `updates.jsonl` with these updates a second apart, and hooks between them.
private func grok(_ updates: [[String: Any]]) throws -> URL {
    let url = try chatScratch("sessions/%2Fp/id/updates.jsonl")
    var data = Data()
    for (index, update) in updates.enumerated() {
        for update in [["sessionUpdate": "hook_execution", "event_name": "x"], update] {
            let params: [String: Any] = [
                "update": update, "_meta": ["agentTimestampMs": 1_797_947_321_000 + index * 1000]
            ]
            data += try JSONSerialization.data(withJSONObject: ["method": "session/update", "params": params])
            data.append(10)
        }
    }
    try data.write(to: url)
    try Data(#"{"current_model_id":"grok-4.7","reasoning_effort":"high"}"#.utf8).write(
        to: url.deletingLastPathComponent().appendingPathComponent("summary.json"))
    return url
}

func readChat(_ url: URL) throws -> SessionConversation.Conversation {
    let tail = try #require(ChatTail.read(url, count: 1 << 20))
    return ConversationTurns.chat(inTail: tail.data, cut: tail.cut)
}

@Test func aGrokChatHasItsSteps() throws {
    let picture: [String: Any] = ["type": "image", "data": chatPNG.base64EncodedString(), "mimeType": "image/png"]
    let url = try grok([
        ["sessionUpdate": "user_message_chunk", "content": words("Fix it")],
        ["sessionUpdate": "user_message_chunk", "content": picture],
        ["sessionUpdate": "agent_thought_chunk", "content": words("Look first.")],
        began("a", "run_terminal_command", ["command": "make", "description": "Build"]),
        ["sessionUpdate": "tool_call_update", "toolCallId": "a", "content": [inside(words("Build"))]],   // begun
        ended("a", [inside(words("no rule"))], ["type": "Bash", "exit_code": 2]),
        began("b", "search_replace", ["file_path": "/p/a.swift"]),
        ended(
            "b", [["type": "diff", "path": "/p/a.swift", "oldText": "one\ntwo\nend", "newText": "one\n2\n3\nend"]]),
        began("c", "read_file", ["target_file": "/p/s.png"]), ended("c", [inside(picture)]),
        ["sessionUpdate": "tool_call", "toolCallId": "d", "rawInput": ["variant": "WebSearch"]],
        ended("d", [], ["action": ["type": "search", "query": "swift 7"]]),
        began("e", "use_tool", ["tool_name": "blender__look", "tool_input": ["path": "x"]]),
        ended("e", [], status: "failed"),
        ["sessionUpdate": "agent_message_chunk", "content": words("Fixed.")],
        [
            "sessionUpdate": "user_message_chunk", "content": words("Go on with the goal"),
            "_meta": ["syntheticPrompt": true, "hideFromScrollback": true]
        ]
    ])
    let chat = try readChat(url)
    #expect(chat.turns.map(\.role) == [.user, .did, .agent] && chat.turns.map(\.text)[0] == "Fix it")
    #expect(chat.turns[0].steps?.first?.pictures == 1 && chat.turns[1].thought?.text == "Look first.")
    let steps = try #require(chat.turns[1].steps)
    #expect(steps.map(\.tool) == ["Bash", "Edit", "Read", "WebSearch", "blender__look"])
    #expect(steps.map(\.detail) == ["make", "/p/a.swift", "/p/s.png", "swift 7", "x"])
    #expect(steps.map(\.failed) == [true, nil, nil, nil, true] && steps[2].pictures == 1)
    #expect(chat.turns[1].files == [.init(path: "/p/a.swift", added: 2, removed: 1)])
    #expect(chat.setup?.model == "grok-4.7" && chat.setup?.effort == "high")
    #expect(StepResult.read("a", picture: nil, in: url) == .init(text: "no rule", command: "make"))
    #expect(StepResult.read("b", picture: nil, in: url)?.lines == ["-two", "+2", "+3"])
    #expect(StepResult.read("c", picture: 0, in: url)?.picture == chatPNG)
    let sent = try #require(chat.turns[0].steps?.first?.id)
    #expect(StepResult.read(sent, picture: 0, in: url)?.picture == chatPNG)
    #expect(ConversationTurns.last(in: url).map(\.text).last == "Fixed.")
}

/// Why a request failed stands under its prompt. A turn the person stopped needs no words.
@Test func aGrokTurnThatFailedSaysWhy() throws {
    func asked(_ text: String) -> [String: Any] { ["sessionUpdate": "user_message_chunk", "content": words(text)] }
    func over(_ message: String, _ data: Any) -> [String: Any] {
        ["sessionUpdate": "turn_completed", "stop_reason": "error", "error": ["message": message, "data": data]]
    }
    let url = try grok([
        asked("Fix it"), over("Internal error", ["message": "Unauthorized (401): a wrong key.\n\n  Model:  grok-4.7"]),
        asked("Again"), over("Rate limited", "API error (status 429): it resets at 5 PM."),
        asked("Go on"), ["sessionUpdate": "turn_completed", "stop_reason": "cancelled"]
    ])
    #expect(
        try readChat(url).turns.map(\.text) == [
            "Fix it", "Request failed: Unauthorized (401): a wrong key.",
            "Again", "Request failed: API error (status 429): it resets at 5 PM.", "Go on"
        ])
}

/// The conversation is found by its id, and without one by its folder, the newest since the chat began.
@Test func aGrokChatIsFoundByIdOrFolder() throws {
    let root = try chatScratch("sessions/x").deletingLastPathComponent(), started = Date() - 60
    for (id, age) in [("old", 3600.0), ("a", 20), ("b", 10)] {
        let folder = root.appendingPathComponent("%2Fno%20such%2Fp.1_2/" + id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("updates.jsonl")
        try Data("{}".utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date() - age], ofItemAtPath: file.path)
    }
    func name(_ url: URL?) -> String? { url?.deletingLastPathComponent().lastPathComponent }
    #expect(name(PiHistory.grokFile(id: "A", root: root)) == "a" && PiHistory.grokFile(id: "c", root: root) == nil)
    #expect(name(PiHistory.newestGrok(cwd: "/no such/p.1_2", since: started, root: root)) == "b")
    #expect(PiHistory.newestGrok(cwd: "/no such", since: started, root: root) == nil)
}

// MARK: Antigravity

private func varint(_ number: UInt64) -> Data {
    var number = number, out = Data()
    repeat {
        out.append(UInt8(number & 0x7F) | (number > 0x7F ? 0x80 : 0))
        number >>= 7
    } while number > 0
    return out
}
private func num(_ field: UInt64, _ number: UInt64) -> Data { varint(field << 3) + varint(number) }
private func msg(_ field: UInt64, _ parts: Data...) -> Data {
    let all = parts.reduce(Data(), +)
    return varint(field << 3 | 2) + varint(UInt64(all.count)) + all
}
private func str(_ field: UInt64, _ text: String) -> Data { msg(field, Data(text.utf8)) }
private func hex(_ data: Data) -> String { "X'" + data.map { String(format: "%02x", $0) }.joined() + "'" }

/// A conversation's database with these steps a second apart. `root` is the chat it belongs to, itself when nil.
private func antigravity(_ steps: [(kind: Int, status: Int, payload: Data)], root: String? = nil) throws -> URL {
    let id = UUID().uuidString.lowercased()
    var sql = """
        CREATE TABLE steps (idx INTEGER PRIMARY KEY, step_type INTEGER, status INTEGER, step_payload BLOB);
        CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB);
        CREATE TABLE trajectory_metadata_blob (id TEXT PRIMARY KEY, data BLOB);
        INSERT INTO gen_metadata VALUES (1, \(hex(msg(1, str(19, "gemini-4-hydrogen"))))), (2, \(hex(msg(1, num(3, 1)))));
        INSERT INTO trajectory_metadata_blob VALUES ('main', \(hex(str(6, root ?? id) + str(7, "file:///no%20such/p"))));

        """
    for (index, step) in steps.enumerated() {
        let made = msg(1, num(1, 1_797_947_321 + UInt64(index)), num(2, 500_000_000))
        let payload = step.payload + (step.kind == 132 ? Data() : msg(5, made))
        sql += "INSERT INTO steps VALUES (\(index), \(step.kind), \(step.status), \(hex(payload)));\n"
    }
    return try chatDatabase("conversations/\(id).db", sql)
}
private func asks(_ id: String, _ name: String, _ json: String) -> Data {
    msg(7, str(1, id), str(2, name), str(3, json))
}
/// What became of the call `id`.
private func came(_ id: String, status: Int = 3, _ parts: Data...) -> (kind: Int, status: Int, payload: Data) {
    (132, status, msg(5, msg(1, num(1, 1_797_947_325)), msg(4, str(1, id))) + parts.reduce(Data(), +))
}

@Test func anAntigravityChatHasItsSteps() throws {
    let lines = [("one", 3), ("2", 2), ("two", 1), ("a", 3), ("b", 3), ("c", 3), ("far", 3)].map { text, kind in
        msg(3, str(1, text), num(2, UInt64(kind)))
    }.reduce(Data(), +)
    let edit = str(1, "type.googleapis.com/exa.cortex.core.tools.FileEdit") + msg(2, msg(3, msg(3, lines)))
    let url = try antigravity([
        (14, 3, msg(19, str(2, "Fix it"))),
        (17, 3, msg(24, str(3, "no room"))),   // a request that failed
        (
            15, 3,
            msg(
                20, str(3, "Look first."), asks("a", "run_command", #"{"CommandLine":"make","toolSummary":"Build"}"#),
                asks("b", "edit_file", #"{"Path":"/p/a.swift"}"#), asks("c", "view_file", #"{"AbsolutePath":"/p/b"}"#),
                asks("d", "grep_search", #"{"Query":"let"}"#))
        ),
        came("a", msg(140, msg(2, str(1, "no rule"), msg(3, msg(10, msg(3, num(3, 2))))))),
        came("b", msg(140, msg(2, str(1, "Made 1 replacement"), msg(6, edit)))),
        came("c", status: 7, msg(31, str(2, "No such file"))),
        came("d", status: 2, Data()),   // at work
        (15, 3, msg(20, str(1, "Fixed."), str(8, "Fixed.")))
    ])
    let chat = try readChat(url)
    #expect(chat.turns.map(\.role) == [.user, .did, .agent] && chat.turns.map(\.text)[2] == "Fixed.")
    #expect(chat.turns[0].at == Date(timeIntervalSince1970: 1_797_947_321.5) && !chat.more)
    let run = chat.turns[1]
    #expect(run.thought?.text == "Look first." && run.steps?.map(\.tool) == ["Bash", "Edit", "Read", "Grep"])
    #expect(run.steps?.map(\.detail) == ["make", "/p/a.swift", "/p/b", "let"])
    #expect(run.steps?.map(\.failed) == [true, nil, true, nil])
    #expect(run.files == [.init(path: "/p/a.swift", added: 1, removed: 1)])
    #expect(chat.setup?.model == "gemini-4-hydrogen")
    #expect(StepResult.read("a", picture: nil, in: url) == .init(text: "no rule", command: "make"))
    #expect(StepResult.read("b", picture: nil, in: url)?.lines == [" one", "-2", "+two", " a", " b", " c"])
    #expect(StepResult.read("c", picture: nil, in: url)?.text == "No such file")
    #expect(StepResult.read("d", picture: nil, in: url) == nil)
    #expect(ConversationTurns.last(in: url).map(\.text).first == "Fix it")
    // Only its end: the steps before it are left for "Show earlier".
    #expect(try #require(ChatLines.read(url, count: 10)).whole == false)
}

@Test func anAntigravitySubagentIsNoChat() throws {
    let main = try antigravity([]), helper = try antigravity([], root: UUID().uuidString.lowercased())
    #expect(AntigravityChat.isMain(main) && !AntigravityChat.isMain(helper))
    #expect(AntigravityChat.isMain(main, cwd: "/no such/p") && !AntigravityChat.isMain(main, cwd: "/no such"))
    #expect(!AntigravityChat.isMain(URL(fileURLWithPath: "/no such.db")))
}

// MARK: Copilot

private let day = "2026-12-22T16:28:"
private func copilot(_ events: [(type: String, data: [String: Any])]) throws -> URL {
    let url = try chatScratch("session-state/id/events.jsonl")
    var data = Data()
    for (index, event) in events.enumerated() {
        for (type, sent) in [("hook.start", ["hookType": "x"]), (event.type, event.data)] {
            let time = day + String(format: "%02d.000Z", index)
            // Its own lines begin with their type.
            data += Data("{\"type\":\"\(type)\",\"data\":".utf8) + (try JSONSerialization.data(withJSONObject: sent))
            data += Data(",\"id\":\"\(type)\(index)\",\"timestamp\":\"\(time)\"}\n".utf8)
        }
    }
    try data.write(to: url)
    return url
}
private func calls(_ id: String, _ name: String, _ sent: Any) -> [String: Any] {
    ["toolCallId": id, "name": name, "arguments": sent]
}

private func counted(_ what: String, _ sent: Int) -> [String: Any] {
    ["interactionType": what, "inputTokens": sent, "outputTokens": 100, "maxPromptTokens": 922_000]
}

@Test func aCopilotChatHasItsSteps() throws {
    let patch = "*** Begin Patch\n*** Update File: /p/a.swift\n@@\n-two\n+2\n*** End Patch\n"
    let changed =
        "\ndiff --git a/p/a.swift b/p/a.swift\n--- a/p/a.swift\n+++ b/p/a.swift\n@@ -1,2 +1,2 @@\n one\n-two\n+2\n"
    let looked = "\ndiff --git a/p/s.png b/p/s.png\n@@ -1 +1 @@\n one\n"
    let url = try copilot([
        ("user.message", ["content": "Fix it", "responsesReasoning": ["effort": "medium"]]),
        ("user.message", ["content": "Read the skill", "source": "skill-x"]),
        (
            "assistant.message",
            [
                "model": "gpt-6-luna", "content": "", "reasoningText": "Look first.",
                "toolRequests": [
                    calls("a", "bash", ["command": "make", "description": "Build"]), calls("b", "apply_patch", patch),
                    calls("c", "view", ["path": "/p/s.png"]), calls("d", "rg", ["pattern": "let", "paths": ["/p"]])
                ]
            ]
        ),
        (
            "tool.execution_complete",
            [
                "toolCallId": "a", "success": true, "shellExecution": ["exitCode": 2],
                "result": ["content": "no rule\n<shellId: 0 completed with exit code 2>"]
            ]
        ),
        (
            "tool.execution_complete",
            ["toolCallId": "b", "success": true, "result": ["content": "Modified", "detailedContent": changed]]
        ),
        ("session.binary_asset", ["assetId": "sha", "mimeType": "image/png", "data": chatPNG.base64EncodedString()]),
        (
            "tool.execution_complete",
            [
                "toolCallId": "c", "success": true,
                "result": [
                    "content": "Viewed", "detailedContent": looked,
                    "binaryResultsForLlm": [["type": "image", "assetId": "sha", "mimeType": "image/png"]]
                ]
            ]
        ),
        ("tool.execution_complete", ["toolCallId": "d", "success": false, "error": ["message": "No such folder"]]),
        ("assistant.message", ["model": "gpt-6-luna", "content": "A helper's words", "parentToolCallId": "a"]),
        ("assistant.message", ["model": "gpt-6-luna", "content": "Fixed."]),
        ("session.usage_record", ["usage": counted("conversation-agent", 900)]),
        ("session.usage_record", ["usage": counted("title", 5)])
    ])
    let chat = try readChat(url)
    #expect(chat.turns.map(\.role) == [.user, .did, .agent] && chat.turns.map(\.text)[2] == "Fixed.")
    let run = chat.turns[1]
    #expect(run.thought?.text == "Look first." && run.steps?.map(\.tool) == ["Bash", "Edit", "Read", "Grep"])
    #expect(run.steps?.map(\.detail) == ["make", "/p/a.swift", "/p/s.png", "let"])
    #expect(run.steps?.map(\.failed) == [true, nil, nil, true] && run.steps?[2].pictures == 1)
    #expect(run.files == [.init(path: "/p/a.swift", added: 1, removed: 1)])
    #expect(chat.setup?.model == "gpt-6-luna" && chat.setup?.effort == "medium")
    #expect(chat.setup?.context == .init(used: 1000, window: 922_000))
    #expect(StepResult.read("a", picture: nil, in: url) == .init(text: "no rule", command: "make"))
    #expect(StepResult.read("b", picture: nil, in: url)?.lines == [" one", "-two", "+2"])
    #expect(StepResult.read("c", picture: 0, in: url)?.picture == chatPNG)
    #expect(StepResult.read("c", picture: nil, in: url)?.lines == nil)   // it only looked
    #expect(StepResult.read("d", picture: nil, in: url)?.text == "No such folder")
}

/// A copy ends before a message by what its agent calls that one: an event of Copilot's, the number Grok gives a
/// prompt, or Qwen Code's own id of it, but not of one in the turns it went back from, nor of one it took no snapshot
/// for, which it can't go back to.
@Test func eachAgentsChatForksByItsOwnNameOfAMessage() throws {
    let copilot = try copilot([
        ("user.message", ["content": "One"]), ("assistant.message", ["model": "m", "content": "Done"]),
        ("user.message", ["content": "Read the skill", "source": "skill-x"]), ("user.message", ["content": "Two"])
    ])
    #expect(ForkPoints.others(copilot).map(\.id) == ["user.message3"])
    func asked(_ text: String, _ index: Int) -> [String: Any] {
        ["sessionUpdate": "user_message_chunk", "content": words(text), "_meta": ["promptIndex": index]]
    }
    let said: [String: Any] = ["sessionUpdate": "agent_message_chunk", "content": words("Done")]
    #expect(ForkPoints.others(try grok([asked("One", 0), said, asked("Two", 1)])).map(\.id) == ["1"])
    func line(_ id: String, _ parent: String?, _ words: String?, prompt: Int? = nil) -> [String: Any] {
        var line: [String: Any] = [
            "uuid": id, "type": words == "Done" ? "assistant" : "user", "timestamp": day + "01.000Z"
        ]
        line["parentUuid"] = parent
        line["promptId"] = prompt.map { "id########\($0)" }
        if let words {
            line["message"] = ["parts": [["text": words]]]
        } else {
            (line["type"], line["subtype"]) = ("system", "rewind")
        }
        return line
    }
    let qwen = try chatScratch("projects/-p/chats/id.jsonl")
    let snapshots: [String: Any] = [
        "uuid": "s", "type": "system", "subtype": "file_history_snapshot", "timestamp": day + "01.000Z",
        "systemPayload": ["snapshots": (0..<3).map { ["promptId": "id########\($0)"] }]
    ]
    try ChatLines.data([
        line("a", nil, "One", prompt: 0), line("b", "a", "Done"), line("c", "b", "Wrong way", prompt: 1),
        line("d", "c", "Done"), line("e", "b", nil), line("f", "e", "Two", prompt: 1),
        line("g", "f", "Three", prompt: 2), snapshots, line("h", "g", "Asked without its terminal", prompt: 3)
    ]).write(to: qwen)
    #expect(ForkPoints.others(qwen).map { $0.id + " " + $0.prompt } == ["id########2 Two", "id########1 One"])
}

/// Where the agent was stopped, at work and at once. Qwen Code doesn't write that down.
@Test(arguments: ["Copilot", "Grok", "Qwen Code"]) func whereAnotherAgentWasStoppedIsNoted(agent: String) throws {
    let url: URL
    switch agent {
    case "Copilot":
        let stop = (type: "abort", data: ["reason": "user_initiated"] as [String: Any])
        url = try copilot([
            ("user.message", ["content": "One"]),
            (
                "assistant.message",
                ["model": "m", "content": "I look.", "toolRequests": [calls("a", "bash", ["command": "make"])]]
            ), stop, ("user.message", ["content": "Two"]), stop, ("user.message", ["content": "Three"]),
            ("assistant.message", ["model": "m", "content": "Done."])
        ])
    case "Grok":
        func said(_ kind: String, _ text: String) -> [String: Any] { ["sessionUpdate": kind, "content": words(text)] }
        func over(_ why: String) -> [String: Any] { ["sessionUpdate": "turn_completed", "stop_reason": why] }
        url = try grok([
            said("user_message_chunk", "One"), said("agent_message_chunk", "I look."),
            began("a", "run_terminal_command", ["command": "make"]), ended("a", [], status: "failed"),
            over("cancelled"), said("user_message_chunk", "Two"), over("cancelled"),
            said("user_message_chunk", "Three"), said("agent_message_chunk", "Done."), over("end_turn")
        ])
    default:
        let call: [String: Any] = ["id": "a", "name": "run_shell_command", "args": ["command": "make"]]
        let came: [String: Any] = ["id": "a", "response": ["error": "[Operation Cancelled]"]]
        let lines: [(type: String, parts: [[String: Any]])] = [
            ("user", [["text": "One"]]), ("assistant", [["text": "I look."], ["functionCall": call]]),
            ("tool_result", [["functionResponse": came]]), ("user", [["text": "Two"]]), ("user", [["text": "Three"]]),
            ("assistant", [["text": "Done."]])
        ]
        url = try chatScratch("projects/-p/chats/id.jsonl")
        try ChatLines.data(
            lines.enumerated().map { index, line in
                [
                    "type": line.type, "promptId": "id########\(index)", "timestamp": day + "0\(index).000Z",
                    "message": ["parts": line.parts]
                ]
            }
        ).write(to: url)
    }
    let turns = try readChat(url).turns.map { ($0.role == .did ? "…" : $0.text) + ($0.over == false ? " ×" : "") }
    #expect(turns == ["One", "I look.", "… ×", "Two ×", "Three", "Done."])
}

/// A picture sent with a message is the message's. A file of another kind is only named in it.
@Test func aPictureSentToCopilotIsItsMessages() throws {
    func file(_ name: String, _ type: String) -> [String: Any] {
        ["type": "file", "path": "/p/" + name, "displayName": name, "assetId": name, "mimeType": type]
    }
    let url = try copilot([
        ("session.binary_asset", ["assetId": "s.png", "mimeType": "image/png", "data": chatPNG.base64EncodedString()]),
        (
            "user.message",
            ["content": "[image: s.png] Look", "attachments": [file("s.png", "image/png"), file("a.txt", "text/plain")]]
        )
    ])
    let turn = try #require(try readChat(url).turns.first), sent = try #require(turn.steps?.first)
    #expect(turn.text == "[image: s.png] Look" && sent.pictures == 1)
    #expect(StepResult.read(try #require(sent.id), picture: 0, in: url)?.picture == chatPNG)
}

@Test func aCopilotsFailedRequestSaysWhy() throws {
    let url = try copilot([
        ("user.message", ["content": "Fix it"]),
        ("session.error", ["errorType": "query", "message": "400 The model can't do this.", "statusCode": 400])
    ])
    let turns = try readChat(url).turns
    #expect(turns.map(\.role) == [.user, .did])
    #expect(turns.last?.note?.kind == .requestFailed && turns.last?.note?.text == "400 The model can't do this.")
}

@Test(arguments: [("interactive", ChatSetup.Mode.manual), ("plan", .plan), ("autopilot", .auto), ("new", nil)])
func aCopilotsModeIsRead(says: String, mode: ChatSetup.Mode?) throws {
    let url = try copilot([
        ("user.message", ["content": "Fix it"]), ("assistant.turn_start", ["agentMode": says]),
        ("assistant.message", ["model": "gpt-6-luna", "content": "Fixed."])
    ])
    #expect(try readChat(url).setup == ChatSetup(model: "gpt-6-luna", mode: mode))
}

// MARK: Droid

/// Droid's lines a second apart, each a message's blocks with what else the line's message says, or a line of its own.
private func droid(_ lines: [(role: String, blocks: [[String: Any]], more: [String: Any])], end: String) throws -> URL {
    let url = try chatScratch("sessions/-p/id.jsonl")
    var all: [[String: Any]] = [["type": "session_start", "cwd": "/no such/p", "version": 2]]
    for (index, line) in lines.enumerated() {
        let message = ["role": line.role, "content": line.blocks].merging(line.more) { $1 }
        all.append(["type": "message", "timestamp": "2026-12-24T15:42:\(10 + index).000Z", "message": message])
    }
    all.append(["type": "agent_turn_outcome", "reason": end])
    try ChatLines.data(all).write(to: url)
    try Data(#"{"model":"claude-opus-5-6","reasoningEffort":"high"}"#.utf8).write(to: DroidChat.settings(url))
    return url
}
private func use(_ id: String, _ name: String, _ input: [String: Any]) -> [String: Any] {
    ["type": "tool_use", "id": id, "name": name, "input": input]
}
private func gave(_ id: String, _ content: Any, failed: Bool = false, told: String? = nil) -> [String: Any] {
    ["type": "tool_result", "tool_use_id": id, "content": content, "is_error": failed, "model_content": told ?? ""]
}

@Test func aDroidChatHasItsSteps() throws {
    let edit =
        #"{"success":true,"diffLines":[{"type":"unchanged","content":"one","lineNumber":{"old":1,"new":1}},"#
        + #"{"type":"removed","content":"two","lineNumber":{"old":2}},"#
        + #"{"type":"added","content":"2","lineNumber":{"new":2}}]}"#
    let picture: [String: Any] = [
        "type": "image", "source": ["type": "base64", "media_type": "image/png", "data": chatPNG.base64EncodedString()]
    ]
    let url = try droid(
        [
            ("user", [words("A notice")], ["visibility": "user_only"]),
            ("user", [words("For the model")], ["visibility": "llm_only"]), ("user", [words("Fix it")], [:]),
            ("user", [], ["hookEventName": "UserPromptSubmit", "visibility": "user_only"]),
            (
                "assistant",
                [
                    ["type": "thinking", "thinking": "Look first."], use("a", "Execute", ["command": "make"]),
                    use("b", "Edit", ["file_path": "/p/a.swift"]),
                    use("c", "Create", ["file_path": "/p/b.swift", "content": "x\ny\n"]),
                    use("d", "Read", ["file_path": "/p/s.png"])
                ], [:]
            ),
            ("user", [gave("a", "Error: no rule\n\n\n[Process exited with code 2]", failed: true)], [:]),
            ("user", [gave("b", edit, told: "Updated.")], [:]),
            ("user", [gave("c", #"{"success":true}"#, told: "Created.")], [:]), ("user", [gave("d", [picture])], [:]),
            ("assistant", [words("Fixed.")], [:])
        ], end: "completed")
    let chat = try readChat(url)
    #expect(chat.turns.map(\.role) == [.user, .did, .agent] && chat.turns[0].text == "Fix it")
    let run = chat.turns[1]
    #expect(run.thought?.text == "Look first." && run.steps?.map(\.tool) == ["Bash", "Edit", "Write", "Read"])
    #expect(run.steps?.map(\.failed) == [true, nil, nil, nil] && run.steps?[3].pictures == 1)
    #expect(
        run.files == [
            .init(path: "/p/a.swift", added: 1, removed: 1), .init(path: "/p/b.swift", added: 2, removed: 0)
        ])
    #expect(chat.turns[2].text == "Fixed." && chat.setup?.model == "claude-opus-5-6" && chat.setup?.effort == "high")
    #expect(StepResult.read("a", picture: nil, in: url)?.text == "Error: no rule")
    #expect(StepResult.read("b", picture: nil, in: url) == .init(text: "Updated.", lines: [" one", "-two", "+2"]))
    #expect(StepResult.read("d", picture: 0, in: url)?.picture == chatPNG)
}

/// Why a turn failed is said, and nothing is of one that went well or that the person stopped.
@Test func aDroidsPlanIsSaidWhereItIsSubmitted() throws {
    let url = try droid([("assistant", [use("a", "ExitSpecMode", ["plan": "1. Free the slot"])], [:])], end: "")
    #expect(try readChat(url).turns.map(\.text) == ["1. Free the slot"])
}

@Test(arguments: [("model_usage_exhausted", ["Go", "No credit"]), ("completed", ["Go"])])
func aFailedDroidTurnSaysWhy(end: String, said: [String]) throws {
    let url = try droid(
        [("user", [words("Go")], [:]), ("user", [words("No credit")], ["visibility": "user_only"])], end: end)
    #expect(try readChat(url).turns.map(\.text) == said)
}

// MARK: Qwen Code

@Test func aQwenChatHasItsSteps() throws {
    func line(_ type: String, _ parts: [[String: Any]], _ more: [String: Any] = [:]) -> [String: Any] {
        let own: [String: Any] = [
            "type": type, "timestamp": "2026-12-24T15:42:16.711Z", "cwd": "/no such/p", "message": ["parts": parts]
        ]
        return own.merging(more) { $1 }
    }
    func call(_ id: String, _ name: String, _ args: [String: Any]) -> [String: Any] {
        ["functionCall": ["id": id, "name": name, "args": args]]
    }
    func ended(_ id: String, _ display: Any?, output: String = "", status: String = "success") -> [String: Any] {
        line(
            "tool_result", [["functionResponse": ["id": id, "response": ["output": output]]]],
            ["toolCallResult": ["callId": id, "status": status, "resultDisplay": display].compactMapValues { $0 }])
    }
    let patch = "Index: a\n====\n--- a\tCurrent\n+++ a\tProposed\n@@ -1,2 +1,3 @@\n one\n-two\n+2\n+three\n"
    let failed = "Command: make\nDirectory: (root)\nOutput: no rule\nError: (none)\nExit Code: 2\nSignal: (none)"
    let picture = ["inlineData": ["mimeType": "image/png", "data": chatPNG.base64EncodedString()]]
    let url = try chatScratch("projects/-p/chats/id.jsonl")
    try ChatLines.data([
        line("user", [["text": "Fix it"], picture]), line("system", [], ["subtype": "ui_telemetry"]),
        line(
            "assistant",
            [
                ["text": "Look first.", "thought": true], call("a", "run_shell_command", ["command": "make"]),
                // Its arguments hold what marks a line of the program's own.
                call("b", "edit", ["file_path": "/p/a.swift", "with": ["type": "system"]]),
                call("c", "read_file", ["file_path": "/p/x"])
            ], ["model": "qwen4-coder"]),
        ended("a", failed, status: "error"), ended("b", ["fileDiff": patch]), ended("c", nil, output: "let x"),
        line(
            "assistant", [["text": "Fixed."]],
            [
                "model": "qwen4-coder", "contextWindowSize": 262_144,
                "usageMetadata": ["promptTokenCount": 900, "totalTokenCount": 1000]
            ]),
        line(
            "system", [],
            [
                "subtype": "chat_compression",
                "systemPayload": ["info": ["originalTokenCount": 1000, "newTokenCount": 400]]
            ])
    ]).write(to: url)
    let chat = try readChat(url)
    #expect(chat.turns.map(\.role) == [.user, .did, .agent] && chat.turns[0].steps?.first?.pictures == 1)
    let run = chat.turns[1]
    #expect(run.thought?.text == "Look first." && run.steps?.map(\.tool) == ["Bash", "Edit", "Read"])
    #expect(run.steps?.map(\.failed) == [true, nil, nil])
    #expect(run.files == [.init(path: "/p/a.swift", added: 2, removed: 1)] && chat.setup?.model == "qwen4-coder")
    #expect(chat.setup?.context == .init(used: 400, window: 262_144))   // after /compress
    #expect(StepResult.read("a", picture: nil, in: url)?.text == "no rule")
    #expect(StepResult.read("b", picture: nil, in: url)?.lines == [" one", "-two", "+2", "+three"])
    #expect(StepResult.read("c", picture: nil, in: url)?.text == "let x")
}

/// A message Qwen Code took in amid a turn is the user's too. What it says to itself then isn't.
@Test func aMessageSentAmidQwensTurnShows() throws {
    let entries: [(type: String, subtype: String?, text: String)] = [
        ("user", nil, "Count the files"), ("assistant", nil, "Five."),
        ("user", "mid_turn_user_message", "Also the links"), ("user", "notification", "A command ended"),
        ("assistant", nil, "None.")
    ]
    let url = try chatScratch("projects/-p/chats/id.jsonl")
    try ChatLines.data(
        entries.map { entry in
            var line: [String: Any] = ["type": entry.type, "timestamp": "2026-12-24T15:42:16.711Z", "cwd": "/no such/p"]
            line["subtype"] = entry.subtype
            line["message"] = ["parts": [["text": entry.text]]]
            return line
        }
    ).write(to: url)
    #expect(try readChat(url).turns.map(\.text) == ["Count the files", "Five.", "Also the links", "None."])
}

/// Qwen Code names a picture pasted at its prompt by the copy it made, and puts the files a message names after its
/// words. Neither is what the user wrote.
@Test(arguments: [
    (["@../.qwen/tmp/clipboard/clipboard-179-0.png\n\nLook"], "Look"),
    ([#"@/a\ b/.qwen/tmp/clipboard/clipboard-179-0.png @/c/.qwen/tmp/clipboard/clipboard-179-1.jpg "#, "Look"], "Look"),
    (["@shots/a.png Look"], "@shots/a.png Look")
])
func aPictureSentToQwenCodeIsItsMessages(typed: [String], words: String) throws {
    let picture = ["inlineData": ["mimeType": "image/png", "data": chatPNG.base64EncodedString()]]
    let file = ["\n--- Content from referenced files ---", "\nContent from ../a.png:\n"].map { ["text": $0] }
    let parts: [[String: Any]] = typed.map { ["text": $0] } + file + [picture, ["text": "\n--- End of content ---"]]
    let url = try chatScratch("projects/-p/chats/id.jsonl")
    try ChatLines.data([
        ["type": "user", "timestamp": "2026-12-24T15:42:16.711Z", "cwd": "/no such/p", "message": ["parts": parts]]
    ]).write(to: url)
    let turn = try #require(try readChat(url).turns.first), sent = try #require(turn.steps?.first)
    #expect(turn.text.trimmingCharacters(in: .whitespacesAndNewlines) == words && sent.pictures == 1)
    #expect(StepResult.read(try #require(sent.id), picture: 0, in: url)?.picture == chatPNG)
}

// MARK: Crush

private func crush(_ messages: [(role: String, parts: [(type: String, data: [String: Any])])]) throws -> URL {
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
    for (index, message) in messages.enumerated() {
        let parts = try json(message.parts.map { ["type": $0.type, "data": $0.data] })
        let model = message.role == "assistant" ? "'glm-5'" : "NULL"
        sql +=
            "INSERT INTO messages VALUES ('\(crushID)', '\(message.role)', \(parts), \(model), \(1000 + index), 0);\n"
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
        ("user", [("text", ["text": "Fix it"]), ("finish", ["reason": "stop"])]),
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
        ("assistant", [("text", ["text": "Done."]), ("finish", ["reason": "end_turn"])])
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
    #expect(run.steps?.map(\.failed) == [true, nil, nil])
    #expect(
        run.files == [.init(path: "/p/a.swift", added: 1, removed: 1), .init(path: "/p/b.swift", added: 2, removed: 0)])
    #expect(StepResult.read("a", picture: nil, in: chat)?.text == "no rule")
    let lines = [" line 2", " line 3", " line 4", "-line 5", "+line five", " line 6", " line 7", " line 8"]
    #expect(StepResult.read("b", picture: nil, in: chat)?.lines == lines)
    #expect(ChatLines.read(chat, count: 10)?.whole == false)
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
    typealias Message = (role: String, parts: [(type: String, data: [String: Any])])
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

@Test func editsFarApartAreShownApart() {
    let old = (1...20).map { "\($0)\n" }.joined()
    let new = old.replacing("2\n3\n", with: "2\n", maxReplacements: 1) + "end"
    #expect(
        ChatLines.numbered(from: old, to: new) == [
            " 1 1", " 2 2", "-3 3", " 3 4", " 4 5", " 5 6", "...", " 17 18", " 18 19", " 19 20", "+20 end"
        ])
    #expect(ChatLines.numbered(from: old, to: old).isEmpty)
}
