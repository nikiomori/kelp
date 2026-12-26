import Core
import Foundation
import Testing

@testable import AgentData

// A chat's file read on as its agent writes to it is the chat that a reading from the start gives.

private func line(_ object: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: object, options: .sortedKeys) + Data("\n".utf8)
}
private func at(_ second: Int) -> String { String(format: "2026-12-26T10:00:%02d.000Z", second) }
private func user(_ content: Any, _ second: Int) -> [String: Any] {
    ["type": "user", "timestamp": at(second), "message": ["content": content]]
}
private func agent(_ block: [String: Any], _ second: Int, stop: String = "tool_use") -> [String: Any] {
    ["type": "assistant", "timestamp": at(second), "message": ["stop_reason": stop, "content": [block]]]
}
private func edit(_ id: String, _ file: String, _ second: Int) -> [String: Any] {
    agent(["type": "tool_use", "id": id, "name": "Edit", "input": ["file_path": file]], second)
}
private func result(_ id: String, _ content: Any, _ second: Int) -> [String: Any] {
    user([["type": "tool_result", "tool_use_id": id, "content": content]], second)
}
private func temporary() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
}
private func append(_ data: Data, to file: URL) throws {
    let handle = try FileHandle(forWritingTo: file)
    try handle.seekToEnd()
    try handle.write(contentsOf: data)
    try handle.close()
}

@Test func aChatReadOnIsTheChatReadWhole() throws {
    let file = temporary(), chats = ChatReadings()
    defer { try? FileManager.default.removeItem(at: file) }
    let lines = try [
        user("Fix it", 1), agent(["type": "text", "text": "Looking."], 2),
        edit("a", "/p/One.swift", 3), edit("b", "/p/Two.swift", 4),   // two wait at once
        result("b", "ok", 5), result("a", "ok", 6),
        ["type": "permission-mode", "permissionMode": "plan"],
        [
            "type": "attachment", "timestamp": at(7),
            "attachment": ["type": "queued_command", "commandMode": "prompt", "prompt": "And that"]
        ],
        user("<command-name>/color</command-name><command-args>red</command-args>", 8),
        user("<local-command-stdout>Red now</local-command-stdout>", 8),
        agent(["type": "text", "text": "Fixed."], 9, stop: "end_turn")
    ].map(line)
    try Data().write(to: file)
    for count in lines.indices {
        // A line may be looked at while half of it is written.
        for part in [lines[count].prefix(20), lines[count].dropFirst(20)] {
            try append(part, to: file)
            let whole = ConversationTurns.chat(inTail: try Data(contentsOf: file), cut: false)
            #expect(chats.chat(in: file, limit: 64 << 10) == whole, "after line \(count)")
        }
    }
    let chat = try #require(chats.chat(in: file, limit: 64 << 10))
    #expect(
        chat.turns.map(\.text) == [
            "Fix it", "Looking.", "Edited One.swift, Two.swift", "And that", "/color red", "Red now", "Fixed."
        ])
    #expect(chat.turns.allSatisfy { $0.asking == nil } && chat.setup?.mode == .plan)
}

/// An agent that writes its file anew, shorter, longer, or the same but for its start, isn't read on from its middle.
@Test(arguments: ["Hi", "Hello there, and a lot more of it than there was", "Help"])
func aFileWrittenAnewIsReadAnew(words: String) throws {
    let file = temporary(), chats = ChatReadings()
    defer { try? FileManager.default.removeItem(at: file) }
    try (line(user("Hola", 1)) + line(user("Then", 2))).write(to: file)
    #expect(chats.chat(in: file, limit: 1 << 10)?.turns.map(\.text) == ["Hola", "Then"])
    try (line(user(words, 1)) + line(user("Now", 2))).write(to: file)
    #expect(chats.chat(in: file, limit: 1 << 10)?.turns.map(\.text) == [words, "Now"])
    try FileManager.default.removeItem(at: file)
    #expect(chats.chat(in: file, limit: 1 << 10) == nil)
}

/// What the tools printed and showed fills most of a long chat. It is read back past them, to what was said.
@Test func whatWasSaidIsReadBackPastWhatTheToolsPrinted() throws {
    let file = temporary(), chats = ChatReadings()
    defer { try? FileManager.default.removeItem(at: file) }
    var data = Data()
    for turn in 1...30 {
        data += try line(user("Question \(turn)", 1)) + line(edit("c\(turn)", "/p/a", 2))
        let bytes = ["type": "base64", "data": String(repeating: "A", count: 40_000)]
        let picture: [String: Any] = ["type": "image", "source": bytes]
        let text: [String: Any] = ["type": "text", "text": String(repeating: "out ", count: 5_000)]
        data += try line(result("c\(turn)", [picture, text], 3))
        data += try line(agent(["type": "text", "text": "Answer \(turn)"], 4, stop: "end_turn"))
    }
    try data.write(to: file)
    let some = try #require(chats.chat(in: file, limit: 1 << 10))   // more than its last 16 KB, which hold one answer
    #expect(some.turns.count { $0.role == .user } == 30 && !some.more)
    #expect(some.turns.count { $0.steps?.first?.pictures == 1 } == 30)
}
