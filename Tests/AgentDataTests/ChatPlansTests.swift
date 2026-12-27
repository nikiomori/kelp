import Core
import Foundation
import Testing

@testable import AgentData

// A plan is in the chat, where the agent asks to start with it.

private func chat(_ messages: [[String: Any]]) throws -> [SessionConversation.Turn] {
    let lines = try messages.enumerated().map { index, message in
        let at = Date(timeIntervalSince1970: 1_798_000_000 + Double(index)).formatted(.iso8601)
        let type = message["type"] as? String ?? "message"
        let line: [String: Any] = [
            "type": type, "timestamp": at, "message": message, "toolUseResult": message["result"] ?? ""
        ]
        return try JSONSerialization.data(withJSONObject: line) + Data("\n".utf8)
    }
    return ConversationTurns.chat(inTail: Data(lines.joined()), cut: false).turns
}
private func calls(_ id: String, _ name: String, _ args: [String: Any]) -> [String: Any] {
    ["role": "assistant", "content": [["type": "toolCall", "id": id, "name": name, "arguments": args]]]
}
private func returned(_ id: String, _ name: String, _ details: [String: Any]) -> [String: Any] {
    ["role": "toolResult", "toolCallId": id, "toolName": name, "content": [], "details": details]
}
private let address = "local://steady-plan.md", submit = ["command": "propose steady"]

@Test func ohMyPisPlanIsSaidWhereItIsSubmitted() throws {
    let turns = try chat([
        calls("w", "write", ["path": address, "content": "# Steady\n\n1. Free the slot"]),
        returned("w", "write", [:]), calls("p", "bash", submit), returned("p", "bash", [:])
    ])
    #expect(turns.map(\.text) == ["# Steady\n\n1. Free the slot"])   // the file it is in is no file of the user's
}

/// Edited since it was written, it is read from its file, or left out where that isn't here: never the old words.
@Test func aPlanThatWasEditedIsReadFromItsFile() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).md")
    try Data("New plan".utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    for (path, last) in [(file.path, "New plan"), ("/nowhere/plan.md", nil)] {
        let turns = try chat([
            calls("w", "write", ["path": address, "content": "Old plan"]),
            returned("w", "write", ["resolvedPath": path]),
            calls("e", "edit", ["input": "@@:open \(address)\n@@:find\nOld\n@@:rep\nNew"]),
            returned("e", "edit", [:]), calls("p", "bash", submit)
        ])
        #expect(turns.last { $0.role == .agent }?.text == last)
    }
}

@Test func claudeCodesPlanIsSaid() throws {
    let plan: [String: Any] = [
        "type": "tool_use", "id": "p", "name": "ExitPlanMode", "input": ["plan": "1. Free the slot"]
    ]
    let turns = try chat([["type": "assistant", "role": "assistant", "content": [plan]]])
    #expect(turns.map(\.text) == ["1. Free the slot"])
}

/// An answered question stays, with the answer, and the call that asked it isn't counted as a tool.
@Test func anAnsweredQuestionStays() throws {
    let asked: [String: Any] = [
        "question": "How long?", "options": [["label": "4 seconds", "description": "Slower"], ["label": "2 seconds"]]
    ]
    let call: [String: Any] = [
        "type": "tool_use", "id": "q", "name": "AskUserQuestion", "input": ["questions": [asked]]
    ]
    let turns = try chat([
        ["type": "assistant", "role": "assistant", "content": [call]],
        [
            "type": "user", "role": "user", "content": [["type": "tool_result", "tool_use_id": "q", "content": "ok"]],
            "result": ["questions": [asked], "answers": ["How long?": "4 seconds"]]
        ]
    ])
    var note = ChatNotice(.answered, "How long?", more: "4 seconds: Slower\n2 seconds")
    note.answer = "4 seconds"
    #expect(turns.map(\.note) == [note])
}
