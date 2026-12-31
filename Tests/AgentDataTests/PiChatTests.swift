import Core
import Foundation
import Testing

@testable import AgentData

// Pi's and oh-my-pi's conversations as the chat view reads them.

private let png = Data([0x89, 0x50, 0x4E, 0x47])
private let blob = String(repeating: "ab", count: 32)

private func call(_ id: String, _ name: String, _ arguments: [String: Any]) -> [String: Any] {
    ["role": "assistant", "content": [["type": "toolCall", "id": id, "name": name, "arguments": arguments]]]
}
private func result(
    _ id: String, _ content: [[String: Any]], diff: String? = nil, failed: Bool = false
) -> [String: Any] {
    [
        "role": "toolResult", "toolCallId": id, "content": content, "isError": failed,
        "details": diff.map { ["diff": $0] } ?? [:]
    ]
}
private func text(_ words: String) -> [String: Any] { ["type": "text", "text": words] }
private func picture(_ data: String) -> [String: Any] { ["type": "image", "data": data, "mimeType": "image/png"] }

/// A file of messages, one second apart, after what the chat runs with.
private func file(_ messages: [[String: Any]]) throws -> Data {
    var lines: [[String: Any]] = [
        ["type": "session", "cwd": "/p"], ["type": "model_change", "modelId": "glm-5.2"],
        ["type": "thinking_level_change", "thinkingLevel": "high", "timestamp": "2026-12-22T09:59:00.000Z"]
    ]
    for (index, message) in messages.enumerated() {
        let at = "2026-12-22T10:00:\(String(format: "%02d", index)).000Z"
        lines.append(["type": "message", "timestamp": at, "message": message])
    }
    return try Data(lines.map { try JSONSerialization.data(withJSONObject: $0) + Data("\n".utf8) }.joined())
}

/// A run of pi's tools has its steps, what they changed and what failed, under Claude Code's names for them.
@Test func aPiChatHasItsSteps() throws {
    let page = "/p/.kelp/artifacts/plan/plan.md"
    let tail = try file([
        ["role": "user", "content": [text("Fix it"), picture(png.base64EncodedString())]],
        call("a", "bash", ["command": "make"]), result("a", [text("no rule")], failed: true),
        call("b", "edit", ["path": "/p/a.swift", "edits": []]),
        result("b", [text("Edited")], diff: "      ...\n  9 let a = 1\n- 10 let b = 2\n+ 10 let b = 3\n+ 11 "),
        call("c", "read", ["path": page]), result("c", [text("Here"), picture(png.base64EncodedString())]),
        ["role": "assistant", "content": [text("Fixed.")]]
    ])
    var touched: [SessionHook.PageTouch] = []
    let chat = ConversationTurns.chat(inTail: tail, cut: false) {
        touched.append($0)
        return nil
    }
    #expect(chat.turns.map(\.role) == [.user, .did, .agent] && chat.turns[0].steps?.first?.pictures == 1)
    let run = chat.turns[1]
    #expect(run.steps?.map(\.tool) == ["Bash", "Edit", "Read"] && run.steps?.map(\.id) == ["a", "b", "c"])
    #expect(run.steps?.map(\.failed) == [true, nil, nil] && run.steps?.last?.pictures == 1)
    #expect(run.files == [.init(path: "/p/a.swift", added: 2, removed: 1)])
    #expect(touched.map(\.file) == [page])
    #expect(chat.setup?.model == "glm-5.2" && chat.setup?.effort == "high")
    #expect(chat.setup?.asked == JSONL.date("2026-12-22T09:59:00.000Z"))   // when it was set
    #expect(StepResult.read("a", picture: nil, inTail: tail) == .init(text: "no rule", command: "make"))
    let edit = StepResult.read("b", picture: nil, inTail: tail)
    #expect(edit?.lines == ["      ...", " let a = 1", "-let b = 2", "+let b = 3", "+"])
    #expect(StepResult.read("c", picture: 0, inTail: tail)?.picture == png)
    let sent = try #require(chat.turns[0].steps?.first?.id)
    #expect(StepResult.read(sent, picture: 0, inTail: tail)?.picture == png)
}

/// A file written whole comes with no word on what changed. It has the lines it is written with if it looks new: the
/// chat did nothing with it before, and OpenCode doesn't say that it was there.
@Test(
    arguments: [
        ("a\nb\n", nil, "Successfully wrote to /p/new.md", 2), ("a\nb", nil, "Successfully wrote 3 bytes", 2),
        ("", nil, "Successfully wrote to /p/new.md", 0), ("a\n", "/p/other.md", "Successfully wrote to", 1),
        ("a\nb\n", "/p/new.md", "Successfully wrote to /p/new.md", 0), ("a\nb\n", "new.md", "Successfully wrote", 0),
        ("a\nb\n", nil, "Created file successfully: new.md", 2), ("a\nb\n", nil, "Wrote file successfully: new.md", 0)
    ] as [(String, String?, String, Int)])
func aNewFileHasTheLinesItIsWrittenWith(content: String, read: String?, said: String, added: Int) throws {
    let before = read.map { [call("r", "read", ["path": $0]), result("r", [text("old")])] } ?? []
    let tail = try file(
        before + [
            call("w", "write", ["path": "/p/new.md", "content": content]), result("w", [text(said)])
        ])
    let run = try #require(ConversationTurns.chat(inTail: tail, cut: false).turns.last)
    #expect(run.files == [.init(path: "/p/new.md", added: added, removed: 0)])
}

/// Its two ways to write an edit; a line of the file that looks like neither names nothing.
@Test(arguments: [
    ("[src/a b.swift#ABCD]\nPUT 1.=1:\n+ x\n[b.swift#0123]\nDEL 1", ["src/a b.swift", "b.swift"]),
    ("@@:open a.md\n@@:find\nold\n@@:rep\n[x#1]\n@@:open  b c.md \r\n@@:find\n1\n@@:open a.md", ["a.md", "b c.md"]),
    ("say @@:open a.md", [])
])
func anOhMyPiEditNamesItsFiles(patch: String, files: [String]) throws {
    #expect(ConversationTurns.files(ofPatch: patch) == files)
    guard !files.isEmpty else { return }
    let tail = try file([call("a", "edit", ["input": patch]), result("a", [text("ok")], diff: "-1|x\n+1|y")])
    let run = try #require(ConversationTurns.chat(inTail: tail, cut: false).turns.last)
    #expect(run.files?.map(\.path) == files && run.text.hasPrefix("Edited"))
}

/// oh-my-pi names an edit's files in its patch, and keeps a picture in a file of its own.
@Test func anOhMyPiChatHasItsFilesAndPictures() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let folder = home.appendingPathComponent("sessions/-p"), blobs = home.appendingPathComponent("blobs")
    for made in [folder, blobs] { try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true) }
    try png.write(to: blobs.appendingPathComponent(blob))
    let tail = try file([
        ["role": "user", "content": "Go"],
        call("a", "edit", ["input": "[src/a.swift#ABCD]\nPUT 1.=1:\n+ x"]),
        result("a", [text("ok")], diff: " 1|x\n+2|y"),
        call("b", "edit", ["input": "[b.swift#ABCD]\nDEL 1\n[c.swift#0123]\nDEL 1"]), result("b", [text("ok")]),
        call("c", "read", ["path": "s.png"]),
        result("c", [picture("blob:sha256:" + blob), picture("blob:sha256:../../secret")])
    ])
    let url = folder.appendingPathComponent("s.jsonl")
    try tail.write(to: url)
    let run = try #require(ConversationTurns.chat(inTail: tail, cut: false).turns.last)
    #expect(run.files?.map(\.path) == ["src/a.swift", "b.swift", "c.swift"] && run.files?.first?.added == 1)
    #expect(StepResult.read("a", picture: nil, in: url)?.lines == [" x", "+y"])
    #expect(StepResult.read("c", picture: 0, in: url)?.picture == png)
    #expect(StepResult.read("c", picture: 1, in: url)?.picture == nil)   // names no file of its own
}
