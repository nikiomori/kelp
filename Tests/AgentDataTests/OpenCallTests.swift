import AgentData
import Foundation
import Testing

/// A command stays open until something came of it, and a call of something else beside it. Grok writes one down before
/// it asks.
@Test func aCommandIsOpenUntilItEnds() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func update(_ fields: String) -> String {
        #"{"timestamp":1,"method":"session/update","params":{"sessionId":"s","update":{\#(fields)}}}"#
    }
    func call(_ id: String, _ command: String) -> String {
        update(
            #""sessionUpdate":"tool_call","toolCallId":"\#(id)","title":"run_terminal_command","rawInput":{"command":"\#(command)"}"#
        )
    }
    let file = folder.appendingPathComponent("updates.jsonl")
    let lines = [
        call("a", "ls"), update(#""sessionUpdate":"tool_call_update","toolCallId":"a","status":"completed""#),
        call("b", "touch notes.txt"),
        update(#""sessionUpdate":"tool_call","toolCallId":"c","title":"write","rawInput":{"path":"a"}"#)
    ]
    try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: file)
    #expect(OpenCall.commands(in: file) == ["touch notes.txt", nil])
}
