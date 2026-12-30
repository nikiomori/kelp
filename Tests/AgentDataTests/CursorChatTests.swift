import Core
import Foundation
import Testing

@testable import AgentData

// Cursor Agent's conversation, read as the chat view reads it.

/// The fields of a protobuf message: a number, or bytes.
private func proto(_ fields: [(Int, Any)]) -> Data {
    func varint(_ value: Int) -> [UInt8] {
        value < 0x80 ? [UInt8(value)] : [UInt8(value & 0x7F | 0x80)] + varint(value >> 7)
    }
    return fields.reduce(into: Data()) { out, field in
        if let number = field.1 as? Int {
            out += varint(field.0 << 3) + varint(number)
        } else {
            let bytes = field.1 as? Data ?? Data((field.1 as? String ?? "").utf8)
            out += varint(field.0 << 3 | 2) + varint(bytes.count) + bytes
        }
    }
}

/// A chat's folder with its database, whose blobs are named by a count here.
private struct Store {
    var blobs: [(id: Data, data: Data)] = []
    mutating func add(_ data: Data) -> Data {
        let id = Data(repeating: 0, count: 31) + [UInt8(blobs.count + 1)]
        blobs.append((id, data))
        return id
    }
    mutating func add(json: [String: Any]) throws -> Data {
        add(try JSONSerialization.data(withJSONObject: json, options: .withoutEscapingSlashes))
    }
    func write(root: Data) throws -> URL {
        func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
        let about = #"{"latestRootBlobId":"\#(hex(root))","lastUsedModel":"default","mode":"default"}"#
        let rows = blobs.map { "INSERT INTO blobs VALUES ('\(hex($0.id))', X'\(hex($0.data))');" }.joined()
        return try chatDatabase(
            "chats/h/\(UUID().uuidString)/store.db",
            """
            CREATE TABLE blobs (id TEXT PRIMARY KEY, data BLOB); CREATE TABLE meta (key TEXT, value TEXT);
            INSERT INTO meta VALUES ('0', '\(hex(Data(about.utf8)))'); \(rows)
            """)
    }
}

private func sent(_ calls: [(id: String, name: String, args: [String: Any])]) -> [String: Any] {
    [
        "role": "assistant",
        "content": calls.map {
            ["type": "tool-call", "toolCallId": $0.id + "\nfc_1", "toolName": $0.name, "args": $0.args]
        }
    ]
}
private func came(
    _ id: String, _ words: String, _ output: [String: Any], failed: Bool = false, blocks: [[String: Any]] = []
) -> [String: Any] {
    let result: [String: Any] = ["output": output, "isError": failed]
    return [
        "role": "tool",
        "content": [
            ["type": "tool-result", "toolCallId": id + "\nfc_1", "result": words, "experimental_content": blocks]
        ],
        "providerOptions": ["cursor": ["highLevelToolCallResult": result]]
    ]
}

private let began = 1_797_947_321_000

/// A chat of these turns, each a prompt and steps, over these messages, with one still being written.
private func cursor(
    _ turns: [(prompt: String, steps: [Data])], _ messages: [[String: Any]], writing: [String: Any]? = nil
) throws -> URL {
    var store = Store(), root: [(Int, Any)] = []
    for message in messages { root.append((1, try store.add(json: message))) }
    if let writing { root.append((4, try JSONSerialization.data(withJSONObject: writing))) }
    root.append((5, proto([(1, 1000), (2, 4000)])))
    for turn in turns {
        let prompt = store.add(proto([(1, turn.prompt), (25, began)]))
        let steps = turn.steps.map { (2, store.add($0) as Any) }
        root.append((8, store.add(proto([(1, proto([(1, prompt)] + steps))]))))
    }
    let id = store.add(proto(root))
    return try store.write(root: id)
}
private func said(_ words: String) -> Data { proto([(1, proto([(1, words), (2, began), (3, began + 9000)]))]) }
private func thought(_ words: String) -> Data { proto([(3, proto([(1, words), (3, began), (4, began + 1000)]))]) }
private func called(_ id: String) -> Data {
    proto([(2, proto([(57, id + "\nfc_1"), (59, began + 2000), (60, began + 3000)]))])
}

@Test func aCursorChatHasItsSteps() throws {
    let todo: [String: Any] = [
        "namespace": "cursor", "toolName": "TodoWrite",
        "arguments": ["merge": true, "todos": [["id": "2", "status": "in_progress"]]]
    ]
    let picture: [String: Any] = ["type": "image", "data": chatPNG.base64EncodedString(), "mimeType": "image/png"]
    let messages = [
        sent([
            ("a", "Shell", ["command": "make", "description": "Build"]), ("b", "StrReplace", ["path": "/p/a.swift"]),
            ("c", "Read", ["path": "/p/s.png"]), ("d", "GetDynamicTools", ["toolName": "TodoWrite"]),
            ("e", "CallDynamicTool", todo),
            ("f", "CallDynamicTool", ["toolName": "Delete", "arguments": ["path": "/p/b.swift"]])
        ]),
        came("a", "Exit code: 2, and notes for the model", ["failure": ["interleavedOutput": "no rule\n"]]),
        came("b", "Updated.", ["success": ["diffString": "--- a\n+++ b\n@@ -1,2 +1,2 @@\n one\n-two\n+2"]]),
        came("c", "Read image file", ["success": ["path": "/p/s.png"]], blocks: [picture]),
        came("d", "{}", ["success": [:]]),
        came(
            "e", "Updated.",
            [
                "success": [
                    "todos": [
                        ["content": "Look", "status": "TODO_STATUS_COMPLETED"],
                        ["content": "Fix", "status": "TODO_STATUS_IN_PROGRESS"]
                    ]
                ]
            ]),
        came("f", "File deletion rejected", ["rejected": [:]], failed: true)
    ]
    let steps = [thought("Look first.")] + ["a", "b", "c", "d", "e", "f"].map(called) + [said("Fixed.")]
    let url = try cursor([("Fix it", steps)], messages)
    let chat = try readChat(url)
    #expect(chat.turns.map(\.role) == [.user, .did, .agent] && chat.turns.map(\.text)[0] == "Fix it")
    #expect(chat.turns[2].text == "Fixed." && chat.turns[1].thought?.text == "Look first.")
    let did = try #require(chat.turns[1].steps)
    #expect(did.map(\.tool) == ["Bash", "Edit", "Read", "todo", "Delete"])
    #expect(did.map(\.detail).prefix(3) == ["make", "/p/a.swift", "/p/s.png"])
    #expect(did.map(\.failed) == [true, nil, nil, nil, true] && did[2].pictures == 1)
    #expect(chat.turns[1].files == [.init(path: "/p/a.swift", added: 1, removed: 1)])
    #expect(chat.setup == ChatSetup(model: "auto", context: .init(used: 1000, window: 4000)))
    let ids = did.compactMap(\.id)
    // A step opened shows what the tool printed, not the notes for the model.
    #expect(StepResult.read(ids[0], picture: nil, in: url)?.text == "no rule")
    #expect(StepResult.read(ids[1], picture: nil, in: url)?.lines == [" one", "-two", "+2"])
    #expect(StepResult.read(ids[2], picture: 0, in: url)?.picture == chatPNG)
    #expect(chat.aims?.steps.items == [.init("Look", .done), .init("Fix", .now)])   // the whole list
}

/// Cursor has a result of its own for what the user said no to, and another for a rule's no.
@Test func whatCursorWasntAllowedIsToldFromWhatFailed() throws {
    let results = [["rejected": [:]], ["permissionDenied": [:]], ["failure": ["interleavedOutput": "rejected"]]]
    let ids = ["a", "b", "c"]
    let messages =
        [sent(ids.map { ($0, "Shell", ["command": "touch b"]) })]
        + zip(ids, results).map { came($0, "", $1, failed: true) }
    try expectNotRun(cursor([("Go", ids.map(called))], messages), [.denied, nil, nil])
}

/// What it asked stays with the answers, which its file has by the ids of the options, and its plan is said.
@Test func aCursorsQuestionStaysWithItsAnswer() throws {
    let questions: [[String: Any]] = [
        [
            "id": "l", "prompt": "Which limit?",
            "options": [["id": "a", "label": "Three"], ["id": "b", "label": "Five"]]
        ],
        ["id": "n", "prompt": "What goes in?", "options": [["id": "a", "label": "The cause"]], "allowMultiple": true]
    ]
    let answers: [[String: Any]] = [
        ["questionId": "n", "selectedOptionIds": ["a"], "freeformText": "And the fix"],
        ["questionId": "l", "selectedOptionIds": ["b"]]
    ]
    let messages = [
        sent([("a", "AskQuestion", ["title": "Limits", "questions": questions]), ("b", "CreatePlan", ["plan": "1. Go"])]
        ),
        came("a", "ok", ["success": ["answers": answers]]), came("b", "ok", ["success": [:]])
    ]
    let turns = try readChat(cursor([("Go", [called("a"), called("b")])], messages)).turns
    #expect(
        turns.map(\.note) == [
            nil, asked("Which limit?", "Five", "Three\nFive"),
            asked("What goes in?", "The cause, And the fix", "The cause"), nil
        ])
    #expect(turns.last?.text == "1. Go")
}

/// A call at work is only in the message being written, and one taken out by /summarize in no message.
@Test func aCursorsCallsAreShownBeforeTheyEndAndAfterTheyAreForgotten() throws {
    let writing = sent([("a", "Read", ["path": "/p/a"]), ("b", "Shell", ["command": "sleep 9"])])
    let done = came("a", "text", ["success": ["content": "text"]])
    let chat = try readChat(
        cursor([("Old", [called("gone")]), ("Go on", [said("Now."), called("a")])], [done], writing: writing))
    #expect(chat.turns.map(\.role) == [.user, .did, .user, .agent, .did])
    #expect(chat.turns[1].steps?.map(\.tool) == ["tool"])
    #expect(chat.turns[4].steps?.map(\.tool) == ["Read", "Bash"])
}

/// A long chat is read by its last turns.
@Test func onlyTheEndOfALongCursorChatIsRead() throws {
    let long = String(repeating: "word ", count: 1000)
    let url = try cursor([("One", [said(long)]), ("Two", [said(long)]), ("Three", [said(long)])], [])
    let end = try #require(ChatLines.read(url, count: 6000)), all = try #require(ChatLines.read(url, count: 1 << 20))
    #expect(!end.whole && ConversationTurns.last(inTail: end.data).compactMap(\.at).count == 2)
    #expect(all.whole && ConversationTurns.last(inTail: all.data).compactMap(\.at).count == 3)
}

/// An empty chat, as one is before its first message.
@Test func aNewCursorChatIsEmpty() throws {
    #expect(try readChat(chatDatabase("chats/h/new/store.db", "CREATE TABLE meta (key, value)")).turns.isEmpty)
}
