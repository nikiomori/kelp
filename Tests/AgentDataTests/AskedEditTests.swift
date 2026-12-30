import Core
import Foundation
import Testing

@testable import AgentData

private func data(_ lines: [[String: Any]]) throws -> Data {
    var out = Data()
    for line in lines { out += try JSONSerialization.data(withJSONObject: line) + Data("\n".utf8) }
    return out
}
private func said(_ role: String, _ content: [[String: Any]]) -> [String: Any] {
    ["type": role, "timestamp": "2026-12-25T10:00:00.000Z", "message": ["role": role, "content": content]]
}
private func use(_ id: String, _ name: String, _ input: [String: Any]) -> [String: Any] {
    said("assistant", [["type": "tool_use", "id": id, "name": name, "input": input]])
}
private func codex(_ input: String, name: String = "apply_patch") -> [String: Any] {
    ["type": "response_item", "payload": ["type": "custom_tool_call", "call_id": "c", "name": name, "input": input]]
}
private let patch = "*** Begin Patch\n*** Update File: a.swift\n@@\n one\n-two\n+2\n*** End Patch"

/// The names the agents give an edit's texts: each says the same change.
@Test(arguments: [
    ["old_string": "one\ntwo", "new_string": "one\n2"], ["old_str": "one\ntwo", "new_str": "one\n2"],
    ["oldString": "one\ntwo", "newString": "one\n2"], ["oldText": "one\ntwo", "newText": "one\n2"],
    ["TargetContent": "one\ntwo", "ReplacementContent": "one\n2"], ["input": patch], ["content": "one\n2\n"]
])
func anEditSaysItsLinesBeforeItIsAllowed(args: [String: String]) {
    let args = args.merging(["path": "/p/a.swift"]) { $1 }
    #expect(AskedEdit.lines(args) { _ in "one\ntwo\n" } == [" one", "-two", "+2"])
}

/// oh-my-pi's own way of saying an edit: the lines it finds, then those in their place, or beside them.
@Test(arguments: [
    ("@@:find\none\ntwo\n@@:rep\none\n2", [" one", "-two", "+2"]),
    ("@@:find\ntwo\n@@:rep", ["-two"]),
    ("@@:find\ntwo\n@@:before\none", ["+one", " two"]), ("@@:find\none\n@@:after\ntwo", [" one", "+two"]),
    ("@@:find\na\n@@:rep\nb\n@@:find\nc\n@@:repn\nd", ["-a", "+b", "...", "-c", "+d"]),
    ("@@:find\n\\@@:rep\n@@:rep\nx", ["-@@:rep", "+x"]),
    ("@@:find\na\n@@:rep\nb\n@@:open b.swift\n@@:find\na\n@@:rep\nb", nil)
])
func ohMyPisEditSaysItsLines(script: String, lines: [String]?) {
    #expect(AskedEdit.lines(["input": "@@:open a.swift\n" + script]) { _ in nil } == lines)
}

/// A file that is written shows what changes in it, or all of it when it is new. Not told where the file can't be
/// read, and for a patch of two files.
@Test func aWrittenFileIsComparedWithWhatItHolds() {
    let write = ["file_path": "/p/a.swift", "content": "one\ntwo\n"]
    #expect(AskedEdit.lines(write) { $0 == "/p/a.swift" ? "" : nil } == ["+one", "+two"])
    #expect(AskedEdit.lines(write) { _ in "one\n" } == [" one", "+two"])
    #expect(AskedEdit.lines(write) { _ in nil } == nil)
    #expect(AskedEdit.lines(["command": "make"]) { _ in "" } == nil)
    let two = patch.replacing("*** End", with: "*** Add File: b.swift\n+b\n*** End")
    #expect(AskedEdit.lines(["input": two]) { _ in "" } == nil)
    let several = ["edits": [["oldText": "a", "newText": "b"], ["oldText": "c", "newText": "d"]]]
    #expect(AskedEdit.lines(several) { _ in nil } == ["-a", "+b", "...", "-c", "+d"])
}

/// A call nothing came of yet opens to the lines it would change, whichever agent made it, or to its command. Once it
/// is done, it opens to what it did.
@Test func aStepThatWaitsOpensToWhatItWouldChange() throws {
    let edit = ["file_path": "/p/a.swift", "old_string": "a", "new_string": "b"]
    let pi: [String: Any] = [
        "type": "message",
        "message": [
            "role": "assistant",
            "content": [["type": "toolCall", "id": "c", "name": "edit", "arguments": ["oldText": "a", "newText": "b"]]]
        ]
    ]
    let script = #"await tools.apply_patch("*** Begin Patch\n*** Update File: a.swift\n@@\n-a\n+b\n*** End Patch")"#
    let plain = "*** Begin Patch\n*** Update File: a.swift\n@@\n-a\n+b\n*** End Patch"
    for call in [use("c", "Edit", edit), pi, codex(plain), codex(script, name: "exec")] {
        #expect(StepResult.read("c", picture: nil, inTail: try data([call])) == .init(lines: ["-a", "+b"]))
    }
    let result: [String: Any] = said("user", [["type": "tool_result", "tool_use_id": "c", "content": "Updated."]])
    #expect(StepResult.read("c", picture: nil, inTail: try data([use("c", "Edit", edit), result]))?.text == "Updated.")
    let run = use("c", "Bash", ["command": "make"])
    #expect(StepResult.read("c", picture: nil, inTail: try data([run])) == .init(command: "make"))
}

/// A command that waits to be allowed hasn't run, and the line says so while the agent asks.
@Test func aCommandRanOnlyOnceItDid() throws {
    let make = use("m", "Bash", ["command": "make"]), list = use("l", "Bash", ["command": "ls"])
    let done = said("user", [["type": "tool_result", "tool_use_id": "l", "content": "a"]])
    func did(_ lines: [[String: Any]]) throws -> SessionConversation.Turn {
        try #require(ConversationTurns.chat(inTail: try data(lines), cut: false).turns.first)
    }
    #expect(try did([make]).asking == "Wants to run 1 command")
    #expect(try did([make]).askingDeeds == [ChatDeed(.wantsRun, 1)])
    #expect(try did([list, done, make]).asking == "Ran 1 command, wants to run 1 command")
    #expect(try did([list, done]).asking == nil)
}

/// On this Mac a file to be written is looked up in the agent's folder.
@Test func aFileToBeWrittenIsReadWhereTheAgentWorks() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try Data("one\n".utf8).write(to: folder.appendingPathComponent("a.txt"))
    let chat = folder.appendingPathComponent("chat.jsonl")
    func lines(_ file: String) throws -> [String]? {
        try data([use("w", "Write", ["file_path": file, "content": "one\ntwo\n"])]).write(to: chat)
        return StepResult.read("w", picture: nil, in: chat, folder: folder.path)?.lines
    }
    #expect(try lines("a.txt") == [" one", "+two"])
    #expect(try lines("new.txt") == ["+one", "+two"])
    try Data([0xFF, 0xFE, 0x00]).write(to: folder.appendingPathComponent("a.txt"))
    #expect(try lines("a.txt") == nil)   // not text
}

/// Until something comes of it an edit changed nothing: its file isn't listed, and the run has words for asking.
@Test func anEditIsDoneOnlyOnceItIs() throws {
    let edit = use("e", "Edit", ["file_path": "/p/a.swift", "old_string": "a", "new_string": "b"])
    let read = [
        use("r", "Read", ["file_path": "/p/b.swift"]), said("user", [["type": "tool_result", "tool_use_id": "r"]])
    ]
    let allowed = said("user", [["type": "tool_result", "tool_use_id": "e", "content": "Updated."]])
    func did(_ lines: [[String: Any]]) throws -> SessionConversation.Turn {
        try #require(ConversationTurns.chat(inTail: try data(lines), cut: false).turns.first)
    }
    let asks = try did([edit])
    #expect(asks.text == "Edited a.swift" && asks.asking == "Wants to edit a.swift")
    #expect(asks.files == [] && asks.steps?.map(\.waits) == [true])
    #expect(try did(read + [edit]).asking == "Read 1 file, wants to edit a.swift")
    let done = try did([edit, allowed])
    #expect(done.asking == nil && done.files?.map(\.path) == ["/p/a.swift"] && done.steps?.map(\.waits) == [nil])
    #expect(asks.steps?.first?.since != nil && done.steps?.first?.since == nil)
}
