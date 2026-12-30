import Core
import Foundation
import Testing

@testable import AgentData

// A long message that an agent keeps in a file beside its chat's is in the chat with its words.

private let long = (1...60).map { "\($0). the queue waits" }.joined(separator: "\n") + "\nWhat is wrong?"
private let time = "2026-12-30T08:11:45.942Z"

private func copilots(_ role: String, _ words: String) -> [String: Any] {
    ["type": role + ".message", "timestamp": time, "data": ["content": words]]
}
private func ohMyPis(_ role: String, _ words: String) -> [String: Any] {
    let message: [String: Any] = ["role": role, "content": [["type": "text", "text": words]]]
    return ["type": "message", "timestamp": time, "message": message]
}

/// `named` stands for what is in the file at `kept`, in the lines of the chat at `file`. The chat is looked at before
/// the message comes, and is read on then. An agent that names the file has said just that.
@Test(
    arguments: [
        (
            "id/events.jsonl", "files/paste-1.txt",
            #"<pasted_content file="/h/id/files/paste-1.txt" size="22.6 KB" lines="2101" /> "#, copilots
        ), ("id.jsonl", "id/local/paste-1.md", "local://paste-1.md ", ohMyPis)
    ] as [(String, String, String, @Sendable (String, String) -> [String: Any])])
func aLongMessageKeptInAFileIsInTheChat(
    file: String, kept: String, named: String, line: @Sendable (String, String) -> [String: Any]
) throws {
    let url = try chatScratch(file), paste = url.deletingLastPathComponent().appendingPathComponent(kept)
    try FileManager.default.createDirectory(at: paste.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(long.utf8).write(to: paste)
    let first = [line("user", "Look first"), line("assistant", "It is in local://paste-1.md")], chats = ChatReadings()
    try ChatLines.data(first).write(to: url)
    #expect(chats.chat(in: url, limit: 64 << 10)?.turns.count == 2)
    let gone = named.replacing("paste-1", with: "paste-2")
    try ChatLines.data(first + [named, named + "And this?", gone].map { line("user", $0) }).write(to: url)
    let said = [
        "Look first", "It is in local://paste-1.md", long, long + "\nAnd this?",
        "paste-2." + paste.pathExtension
    ]
    #expect(chats.chat(in: url, limit: 64 << 10)?.turns.map(\.text) == said)
    #expect(ConversationTurns.last(in: url).map(\.text) == said, "as the phone reads it")
}
