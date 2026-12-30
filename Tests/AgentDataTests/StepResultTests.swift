import Core
import Foundation
import Testing

@testable import AgentData

private func data(_ lines: [[String: Any]]) throws -> Data {
    var out = Data()
    for line in lines { out += try JSONSerialization.data(withJSONObject: line) + Data("\n".utf8) }
    return out
}
private func claude(_ id: String, _ content: Any, _ detail: [String: Any] = [:]) -> [String: Any] {
    [
        "type": "user", "toolUseResult": detail,
        "message": ["content": [["type": "tool_result", "tool_use_id": id, "content": content]]]
    ]
}
private func codex(_ type: String, _ id: String, _ more: [String: Any]) -> [String: Any] {
    ["type": "response_item", "payload": ["type": type, "call_id": id].merging(more) { $1 }]
}
private let png = Data([0x89, 0x50, 0x4E, 0x47])
private let patch = "*** Begin Patch\n*** Update File: a.swift\n@@\n-old\n+new\n*** End Patch"

/// A step opens to what its tool gave back, whichever agent ran it, and not to another step's.
@Test func aStepOpensToWhatItCameTo() throws {
    let picture: [String: Any] = ["type": "image", "source": ["type": "base64", "data": png.base64EncodedString()]]
    let link = "data:image/png;base64," + png.base64EncodedString()
    let sent = String(
        decoding: try JSONEncoder().encode(["cmd": "apply_patch <<'EOF'\n\(patch)\nEOF"]), as: UTF8.self)
    let file = try data([
        claude("run", "3 tests passed\n"),
        claude("edit", "Updated.", ["structuredPatch": [["lines": [" a", "-b", "+c"]], ["lines": ["+d"]]]]),
        claude("look", [["type": "text", "text": "Here"], picture]),
        codex("function_call_output", "old", ["output": #"{"output":"Hi","metadata":{"exit_code":0}}"#]),
        codex("custom_tool_call", "patch", ["name": "apply_patch", "input": patch]),
        codex("custom_tool_call_output", "patch", ["output": "Done"]),
        codex("function_call", "sent", ["name": "exec_command", "arguments": sent]),
        codex("function_call_output", "sent", ["output": "Done"]),
        codex("function_call_output", "shot", ["output": [["type": "input_image", "image_url": link]]])
    ])
    func read(_ step: String, _ picture: Int? = nil) -> SessionStepResult.Output? {
        StepResult.read(step, picture: picture, inTail: file)
    }
    #expect(read("run") == .init(text: "3 tests passed"))
    #expect(read("edit") == .init(text: "Updated.", lines: [" a", "-b", "+c", "+d"]))
    #expect(read("look")?.text == "Here")
    #expect(read("look", 0)?.picture == png)
    #expect(read("look", 1) == nil)
    #expect(read("old") == .init(text: "Hi"))
    #expect(read("patch") == .init(text: "Done", lines: ["*** Update File: a.swift", "-old", "+new"]))
    #expect(read("sent") == read("patch"))   // through the shell
    #expect(read("shot", 0)?.picture == png)
    #expect(read("gone") == nil)
}

/// It tells its command whole, with all its lines, before anything came of it too.
@Test func aStepTellsItsWholeCommand() throws {
    let script = "cat > notes.txt <<'EOF'\n" + String(repeating: "a line of the notes\n", count: 300) + "EOF\nmake test"
    let call: [String: Any] = ["type": "tool_use", "id": "a", "name": "Bash", "input": ["command": script]]
    let file = try data([
        ["type": "assistant", "message": ["content": [call]]], claude("a", "ok"),
        codex("function_call", "b", ["name": "shell", "arguments": #"{"command":["bash","-lc","make a\nmake b"]}"#])
    ])
    let done = StepResult.read("a", picture: nil, inTail: file), runs = StepResult.read("b", picture: nil, inTail: file)
    #expect(done?.command == script && done?.text == "ok")
    #expect(runs?.command == "make a\nmake b" && runs?.text == nil)
}

/// A step from long ago is found past what one read takes, and a very long output keeps its start and end.
@Test func anOldStepsLongOutputIsFound() throws {
    let long = "first" + String(repeating: "x", count: SessionStepResult.longest) + "last"
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
    defer { try? FileManager.default.removeItem(at: url) }
    let filler = claude("other", String(repeating: "y", count: 1 << 20))
    try data([claude("run", long), filler, filler]).write(to: url)
    let text = try #require(StepResult.read("run", picture: nil, in: url)?.text)
    #expect(text.hasPrefix("first") && text.hasSuffix("last") && text.count < SessionStepResult.longest + 10)
}
