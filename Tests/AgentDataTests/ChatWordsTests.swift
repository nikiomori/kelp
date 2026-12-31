import Core
import Foundation
import Testing

@testable import AgentData

// What was said in a file of any length, read a piece at a time and then on from there.

private func said(_ who: String, _ text: String) throws -> Data {
    let content: Any = who == "user" ? text : [["type": "text", "text": text]]
    let entry: [String: Any] = [
        "type": who, "timestamp": "2026-12-26T10:00:00.000Z", "message": ["role": who, "content": content]
    ]
    return try JSONSerialization.data(withJSONObject: entry) + Data("\n".utf8)
}
private func printed(_ bytes: Int) throws -> Data {
    let result: [String: Any] = [
        "type": "tool_result", "tool_use_id": "t", "content": String(repeating: "x ", count: bytes / 2)
    ]
    let entry: [String: Any] = ["type": "user", "message": ["content": [result]]]
    return try JSONSerialization.data(withJSONObject: entry) + Data("\n".utf8)
}

/// However small the pieces are, every word comes once, in order. A line too long to hold is left out, and what comes
/// after it isn't.
@Test(arguments: [(1 << 20, 1 << 20, true), (600, 1 << 20, true), (600, 5000, true), (40, 300, true)])
func aLongChatIsReadInPieces(piece: Int, longest: Int, all: Bool) throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
    defer { try? FileManager.default.removeItem(at: file) }
    var data = Data()
    for number in 0..<20 {
        data +=
            try said("user", "Ask \(number)") + printed(number == 7 ? 20_000 : 400) + said("assistant", "Say \(number)")
    }
    try data.write(to: file)
    var words: [String] = [], news: [Bool] = [], place: ChatWords.Place?
    #expect(
        try ChatWords.read(file, after: nil, piece: piece, longest: longest) {
            words += $0.map(\.text)
            place = $1
            news.append($2)
        })
    #expect(words == (0..<20).flatMap { ["Ask \($0)", "Say \($0)"] })
    #expect(place?.end == data.count && news.first == true && !news.dropFirst().contains(true))
    #expect(piece > 1000 || news.count > 3)
}

/// Read again it gives what is new, a half-written line once it is whole, and all of a file that was written anew.
@Test func aChatsWordsAreReadOn() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
    defer { try? FileManager.default.removeItem(at: file) }
    var place: ChatWords.Place?
    func read(_ data: Data) throws -> (words: [String], isNew: Bool) {
        try data.write(to: file)
        var found: (words: [String], isNew: Bool) = ([], false)
        _ = try ChatWords.read(file, after: place) {
            found = (found.words + $0.map(\.text), found.isNew || $2)
            place = $1
        }
        return found
    }
    let first = try said("user", "One"), next = try said("assistant", "Two")
    #expect(try read(first + next.prefix(20)) == (["One"], true))
    #expect(try read(first + next) == (["Two"], false))
    #expect(try read(first + next) == ([], false))
    #expect(
        try read(said("user", "Another chat, written over it and longer than it was") + next) == (
            ["Another chat, written over it and longer than it was", "Two"], true
        ))
    #expect(try read(first) == (["One"], true))
}
