import Core
import Foundation
import SQLite3
import Testing

@testable import AgentData

// Grok's and Antigravity's conversations, read as the chat view reads them.

private let png = Data([0x89, 0x50, 0x4E, 0x47, 0xFF, 0xFF, 0xFF])

private func scratch(_ path: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "/" + path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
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
    let url = try scratch("sessions/%2Fp/id/updates.jsonl")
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

private func chat(_ url: URL) throws -> SessionConversation.Conversation {
    let tail = try #require(ChatTail.read(url, count: 1 << 20))
    return ConversationTurns.chat(inTail: tail.data, cut: tail.cut)
}

@Test func aGrokChatHasItsSteps() throws {
    let picture: [String: Any] = ["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"]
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
    let chat = try chat(url)
    #expect(chat.turns.map(\.role) == [.user, .did, .agent] && chat.turns.map(\.text)[0] == "Fix it")
    #expect(chat.turns[0].steps?.first?.pictures == 1 && chat.turns[1].thought?.text == "Look first.")
    let steps = try #require(chat.turns[1].steps)
    #expect(steps.map(\.tool) == ["Bash", "Edit", "Read", "WebSearch", "blender__look"])
    #expect(steps.map(\.detail) == ["make", "/p/a.swift", "/p/s.png", "swift 7", "x"])
    #expect(steps.map(\.failed) == [true, nil, nil, nil, true] && steps[2].pictures == 1)
    #expect(chat.turns[1].files == [.init(path: "/p/a.swift", added: 2, removed: 1)])
    #expect(chat.setup?.model == "grok-4.7" && chat.setup?.effort == "high")
    #expect(StepResult.read("a", picture: nil, in: url) == .init(text: "no rule"))
    #expect(StepResult.read("b", picture: nil, in: url)?.lines == ["-two", "+2", "+3"])
    #expect(StepResult.read("c", picture: 0, in: url)?.picture == png)
    let sent = try #require(chat.turns[0].steps?.first?.id)
    #expect(StepResult.read(sent, picture: 0, in: url)?.picture == png)
    #expect(ConversationTurns.last(in: url).map(\.text).last == "Fixed.")
}

/// The conversation is found by its id, and without one by its folder, the newest since the chat began.
@Test func aGrokChatIsFoundByIdOrFolder() throws {
    let root = try scratch("sessions/x").deletingLastPathComponent(), started = Date() - 60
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
    let id = UUID().uuidString.lowercased(), url = try scratch("conversations/\(id).db")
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
    var handle: OpaquePointer?
    defer { sqlite3_close(handle) }
    try #require(sqlite3_open(url.path, &handle) == SQLITE_OK)
    try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(handle)))")
    return url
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
    let chat = try chat(url)
    #expect(chat.turns.map(\.role) == [.user, .did, .agent] && chat.turns.map(\.text)[2] == "Fixed.")
    #expect(chat.turns[0].at == Date(timeIntervalSince1970: 1_797_947_321.5) && !chat.more)
    let run = chat.turns[1]
    #expect(run.thought?.text == "Look first." && run.steps?.map(\.tool) == ["Bash", "Edit", "Read", "Grep"])
    #expect(run.steps?.map(\.detail) == ["make", "/p/a.swift", "/p/b", "let"])
    #expect(run.steps?.map(\.failed) == [true, nil, true, nil])
    #expect(run.files == [.init(path: "/p/a.swift", added: 1, removed: 1)])
    #expect(chat.setup?.model == "gemini-4-hydrogen")
    #expect(StepResult.read("a", picture: nil, in: url) == .init(text: "no rule"))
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
