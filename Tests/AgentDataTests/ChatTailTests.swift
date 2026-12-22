import Core
import Foundation
import TestSupport
import Testing

@testable import AgentData

private func line(_ words: String) -> String {
    #"{"type":"user","timestamp":"2026-12-22T10:00:00.000Z","message":{"content":"\#(words)"}}"#
}
private func picture(_ bytes: Int, _ key: String = "data") -> String {
    let data = String(repeating: "A", count: bytes)
    return #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"r","content":"#
        + #"[{"type":"image","source":{"type":"base64","\#(key)":"\#(data)"}}]}]}}"#
}

/// A screenshot after the talk doesn't push the talk out of what is read.
@Test func picturesDontCrowdOutTheTalk() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
    defer { try? FileManager.default.removeItem(at: file) }
    let talk = (1...40).map { line("Message \($0) " + String(repeating: "x", count: 200)) }
    try Data((talk + [picture(300_000), picture(300_000, "base64")]).map { $0 + "\n" }.joined().utf8).write(to: file)
    let read = try #require(ChatTail.read(file, count: 8 << 10))
    let chat = ConversationTurns.chat(inTail: read.data, cut: read.cut)
    #expect(chat.turns.last?.text.hasPrefix("Message 40 ") == true)
    #expect(read.data.count < 20 << 10)
}

@Test(
    arguments: [
        (picture(5000), true),   // a picture
        (picture(5000, "base64"), true),
        (picture(10), false),   // too short to matter
        (line(#"say \"data\":\"\#(String(repeating: "A", count: 5000))\""#), false)   // someone's words about one
    ])
func onlyPicturesAreEmptied(line: String, emptied: Bool) throws {
    let slim = ChatTail.withoutPictures(Data(line.utf8))
    #expect((slim.count < line.utf8.count) == emptied)
    #expect(JSONL.object(slim) != nil)   // still the line it was
}

/// The start of a short file is the conversation's start; a missing file is no conversation.
@Test func aShortFileIsReadWhole() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
    #expect(ChatTail.read(file, count: 1 << 10) == nil)
    defer { try? FileManager.default.removeItem(at: file) }
    try Data((line("Hi") + "\n").utf8).write(to: file)
    let read = try #require(ChatTail.read(file, count: 1 << 10))
    #expect(!read.cut && read.data == Data((line("Hi") + "\n").utf8))
}
