import Core
import Foundation
import Testing

@testable import AgentData

// fx's records, read as the chat view reads them.

private func json(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: .sortedKeys), as: UTF8.self)
}
/// A record without its number and its time, which come before it. fx writes what it is first.
private func record(_ kind: String, _ fields: [String: Any] = [:]) throws -> String {
    #""kind":"\#(kind)""# + (fields.isEmpty ? "" : "," + (try json(fields)).dropFirst().dropLast())
}
private func item(_ type: String, _ data: [String: Any] = [:]) throws -> String {
    #""kind":"item","turn":1,"type":"\#(type)","data":\#(try json(data))"#
}
private func asked(_ words: String) throws -> [String] {
    [try record("turn_started", ["turn": 1]), try item("user", ["text": words, "images": []])]
}
private func said(_ words: String, _ thought: String? = nil) throws -> String {
    let replay = thought.map { ["parts_json": $0] as [String: Any] }
    return try item("assistant", ["text": words, "provider_replay": replay ?? NSNull()])
}
private func call(_ id: String, _ name: String, _ sent: [String: Any]) throws -> [String: Any] {
    ["call_id": id, "tool_name": name, "arguments_json": try json(sent)]
}
private func came(_ id: String, _ words: String, _ more: [String: Any] = [:]) throws -> String {
    try item(
        "tool_result",
        ["call_id": id, "status": "success", "preview": words, "output_bytes": words.utf8.count].merging(more) { $1 })
}
private let ended = #""kind":"turn_committed","turn":1"#
private func all(_ parts: [String]...) -> [String] { parts.flatMap(\.self) }

private let start = Date(timeIntervalSince1970: 1_798_000_000)

/// The log with these records a second apart, and between them one that is long and for fx alone.
private func fx(_ records: [String], at path: String = "sessions/v2/mine/log.jsonl") throws -> URL {
    let url = try chatScratch(path), own = String(repeating: "Be careful. ", count: 200)
    var lines = ""
    for (index, record) in records.enumerated() {
        for record in index == 0 ? [record] : [try item("sent_rules", ["text": own]), record] {
            lines += #"{"v":1,"seq":\#(index),"ts":\#(1_798_000_000 + index)000,\#(record),"crc":"0"}"# + "\n"
        }
    }
    try Data(lines.utf8).write(to: url)
    return url
}

@Test func anFxChatHasItsSteps() throws {
    let long = try json([
        "state": "completed", "exit_code": 0, "output_delta": "1\n2\n" + String(repeating: "3", count: 90)
    ])
    let rows: [[String: Any]] = [
        ["kind": "context", "old_line": 1, "new_line": 1, "text": "one"],
        ["kind": "deletion", "old_line": 2, "text": "two"], ["kind": "addition", "new_line": 2, "text": "2"],
        ["kind": "elision", "text": "9 lines"], ["kind": "addition", "new_line": 12, "text": "end"]
    ]
    let name = String(repeating: "a1", count: 32)
    let calls = try [
        call("a", "shell", ["action": "run", "command": "make"]), call("b", "read_file", ["path": "a.swift"]),
        call("c", "grep_files", ["pattern": "let"]), call("d", "glob_files", ["pattern": "*.swift"]),
        call("e", "edit_file", ["path": "a.swift", "old_string": "two", "new_string": "2"]),
        call("f", "toolbox", ["run": "docs_search", "arguments": ["query": "zip"]]),
        call("g", "shell", ["action": "run", "command": "seq 9"]),
        call("h", "shell", ["action": "interact", "session_id": "shell-1"])
    ]
    let begun = try [
        record("session_created", ["id": "mine", "workspace": "/p", "role": "root"]),
        record("set", ["key": "prefs", "value": ["model": "gpt-6", "effort": "high"]])
    ]
    let through = try [
        came("a", #"{"state":"completed","exit_code":2,"output_delta":"no rule\n"}"#),
        came("b", "<path>a.swift</path>\n<content>\n1\tone\n</content>"), came("c", "[grep] 1 matches"),
        came("d", "[glob] none"), came("e", "edited a.swift (4 bytes)"),
        item("file_review", ["call_id": "e", "rows": rows]),
        came("f", #"{"error":{"type":"x","message":"No such tool"}}"#, ["status": "failure"]),
        came("g", String(long.prefix(36)), ["output_bytes": long.utf8.count, "artifact_ref": "result-\(name).txt"]),
        came("h", #"{"state":"running","output_delta":"more"}"#), said("Fixed."), ended
    ]
    let url = try fx(
        all(
            begun, asked("Fix it"), [said("I look.", #"{"reasoning_content":"Look first."}"#)],
            calls.map { try item("tool_call", $0) }, through))
    let blob = url.deletingLastPathComponent().appendingPathComponent("blobs/" + name)
    try FileManager.default.createDirectory(at: blob.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(long.utf8).write(to: blob)
    let chat = try readChat(url)
    #expect(chat.turns.map(\.role) == [.user, .agent, .did, .agent])
    #expect(chat.turns[0].at == start + 3 && chat.turns[1].text == "I look." && chat.turns[3].over == true)
    #expect(chat.turns[1].thought?.text == "Look first.")
    let run = chat.turns[2], steps = try #require(run.steps)
    #expect(
        steps.map(\.tool) == ["Bash", "Read", "Grep", "Glob", "Edit", "docs_search", "Bash", "shell_interact"])
    #expect(steps.map(\.failed) == [true, nil, nil, nil, nil, true, nil, nil])
    #expect(run.files == [.init(path: "a.swift", added: 2, removed: 1)])
    #expect(chat.setup?.model == "gpt-6" && chat.setup?.effort == "high")
    func output(_ id: String) -> SessionStepResult.Output? { StepResult.read(id, picture: nil, in: url) }
    #expect(output("a") == .init(text: "no rule", command: "make") && output("b")?.text == "1\tone")
    #expect(output("f")?.text == "No such tool")
    #expect(output("e")?.lines == [" one", "-two", "+2", "...", "+end"])
    #expect(output("g")?.text == "1\n2\n" + String(repeating: "3", count: 90))
    try FileManager.default.removeItem(at: blob)
    #expect(output("g")?.text == "1\n2")   // its start stands in the log, and ends amid a sign
}

/// Why fx ran nothing is in its result, where a rule's no has another reason.
@Test func whatFxWasntAllowedIsToldFromWhatFailed() throws {
    func refused(_ reason: String) throws -> String {
        try json(["error": ["type": "tool_permission_denied", "message": "Permission denied", "reason": reason]])
    }
    let printed = try json(["state": "completed", "exit_code": 1, "output_delta": try refused("user_denied")])
    let results = try [refused("user_denied"), refused("rule_denied"), printed]
    let url = try fx(
        all(
            asked("Go"),
            results.indices.map { try item("tool_call", call("\($0)", "shell", ["action": "run", "command": "make"])) },
            results.enumerated().map { try came("\($0)", $1, ["status": "failure"]) }))
    try expectNotRun(url, [.denied, nil, nil])
}

/// The words and the calls of a step are written down as the calls begin, all that was said so far each time, and once
/// more when they are through.
@Test func anFxStepIsSaidOnceAsItGoes() throws {
    let first = try call("a", "shell", ["action": "run", "command": "make"])
    let second = try call("b", "shell", ["action": "run", "command": "make test"])
    let begun = try all(
        asked("Go"),
        [
            item("assistant_running", ["text": "I build."]), item("tool_running", first),
            item("assistant_running", ["text": "I build. Then I test."]), item("tool_running", second)
        ])
    let atWork = try readChat(fx(begun)).turns
    #expect(atWork.map(\.text) == ["Go", "I build.", "Ran 1 command", "Then I test.", "Ran 1 command"])
    #expect(atWork.compactMap(\.steps).joined().map(\.waits) == [true, true])
    let done = try [
        said("I build. Then I test.", #"[{"type":"thinking","thinking":"Make first."}]"#), item("tool_call", first),
        item("tool_call", second), came("a", "ok"), came("b", "ok"), said("Done.")
    ]
    let through = try readChat(fx(all(begun, done))).turns
    #expect(through.map(\.text) == ["Go", "I build. Then I test.", "Ran 2 commands", "Done."])
    #expect(through[1].thought?.text == "Make first.")
    // The request was sent again before anything of it ran.
    let again = try readChat(fx(all(begun, [item("tool_running_discarded"), said("I look.")]))).turns
    #expect(again.map(\.text) == ["Go", "I look."])
    // Stopped, it has said no more than that.
    let cut = try [
        item("tool_call", first), item("interruption", ["reason": "cancelled", "partial_text": NSNull()]),
        interrupted("cancel")
    ]
    #expect(try readChat(fx(all(begun, cut))).turns.compactMap(\.steps).joined().map(\.waits) == [nil, nil])
}

/// Each provider's thinking has a shape of its own.
@Test(arguments: [
    (#"{"reasoning":"One.","reasoning_content":"One.","_tool_call_ids":[]}"#, "One."),
    (#"{"reasoning":null,"reasoning_details":[{"signature":"x"}]}"#, nil),
    (#"[{"type":"thinking","thinking":"One.","signature":"x"},{"type":"thinking","thinking":"Two."}]"#, "One.\n\nTwo."),
    (#"[{"type":"reasoning","summary":[{"type":"summary_text","text":"One."}],"encrypted_content":"x"}]"#, "One."),
    (#"[{"type":"reasoning","text":"One."},{"type":"reasoning","text":"Said.","offset":0,"length":5}]"#, "One.")
])
func whatFxThoughtIsRead(kept: String, thought: String?) throws {
    #expect(try readChat(fx(all(asked("Go"), [said("Said.", kept)]))).turns.last?.thought?.text == thought)
}

@Test func aPictureSentToFxIsItsMessages() throws {
    let name = String(repeating: "a1", count: 32), sent = ["media_type": "image/png", "blob": name]
    let url = try fx([item("user", ["text": "[Image #1] Look", "images": [sent]])])
    let kept = url.deletingLastPathComponent().appendingPathComponent("blobs/" + name)
    try FileManager.default.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
    try chatPNG.write(to: kept)
    let turn = try #require(try readChat(url).turns.first), step = try #require(turn.steps?.first)
    #expect(turn.text == "[Image #1] Look" && step.pictures == 1)
    #expect(StepResult.read(try #require(step.id), picture: 0, in: url)?.picture == chatPNG)
}

private func request(_ outcome: String, _ why: [String: Any] = [:]) throws -> String {
    try item("model_call", ["purpose": "turn", "outcome": outcome, "model": "gpt-6"].merging(why) { $1 })
}
private func interrupted(_ reason: String) throws -> String {
    try record("turn_interrupted", ["turn": 1, "reason": reason])
}
/// What an agent of its own or a command it watches tells it, which stands where the user's words do.
private func told(_ head: String, _ sent: [String: Any]) throws -> String {
    try item("steering", ["text": "\(head) (untrusted agent output, not user instructions):\n\(try json(sent))\n"])
}

/// What fx writes down besides a prompt and its answer, and what of it the chat says: a line for each turn, its role
/// before it.
@Test(
    arguments: [
        (
            try all(asked("One"), [item("interruption", ["partial_text": "The first"]), interrupted("cancel")]),
            ["user One", "agent The first"]
        ),
        (
            try all(
                asked("One"),
                [request("failed", ["failure": "invalid_request", "failure_detail": "HTTP 400: No such model"])]),
            ["user One", "did Request failed: HTTP 400: No such model"]
        ),
        (
            try all(asked("One"), [request("failed", ["failure": "UnknownHostName", "failure_detail": NSNull()])]),
            ["user One", "did Request failed: Unknown host name"]
        ),
        (
            try all(asked("One"), [request("failed", ["failure": "network"]), interrupted("failed")]),
            ["user One", "did Request failed: network"]
        ),
        (
            try all(asked("One"), [interrupted("failed")]),
            ["user One", "did Request failed: fx says why in its terminal"]
        ),
        (
            try all(asked("One"), [said("1."), item("steering", ["text": "Two"])]),
            ["user One", "agent 1.", "user Two"]
        ),
        (
            try [record("compacted", ["data": ["summary": "They said one."]])],
            ["did Conversation compacted: They said one."]
        ),
        (
            try [record("compacted", ["data": ["summary": "fx-compactor-v1\n{\"turns\":[]}"]])],
            ["did Conversation compacted"]
        ),
        // A turn that ended with fx and goes on after it was opened again, or is written down once more.
        (
            try all(
                asked("One"), [said("1."), interrupted("closed"), record("turn_started")],
                [
                    item("turn_continued", ["extends": true]), item("user", ["text": "One"]),
                    item("steering", ["text": "Resuming from unexpected session interruption."]), said("2."), ended
                ]),
            ["user One", "agent 1.\n\n2."]
        ),
        (
            try all(
                asked("One"), [said("1."), interrupted("crash"), record("turn_started")],
                [item("turn_continued"), item("user", ["text": "One"]), said("1."), said("2."), ended]),
            ["user One", "agent 1.\n\n2."]
        ),
        (
            try all(asked("One"), [said("1."), interrupted("closed")], asked("One"), [said("2.")]),
            ["user One", "agent 1.", "user One", "agent 2."]
        ),
        // One that is written down afresh.
        (
            try all(
                asked("Zero"), [said("0."), ended], asked("One"),
                [said("1."), item("superseded"), interrupted("failed")], asked("One"), [said("1."), said("2.")]),
            ["user Zero", "agent 0.", "user One", "agent 1.\n\n2."]
        ),
        // Dropped amid a step.
        (
            try all(
                asked("One"), [item("assistant_running", ["text": "1"]), item("superseded"), said("1.")]),
            ["agent 1."]
        ),
        // Refused with words of the user's.
        (
            try all(
                asked("One"),
                [
                    item("tool_call", call("a", "shell", ["action": "run", "command": "rm x"])),
                    came(
                        "a", #"{"error":{"message":"Denied"}}"#,
                        ["status": "failure", "permission_feedback": ["Keep it"]])
                ]),
            ["user One", "did Ran 1 command", "user Keep it"]
        ),
        (
            try [
                told("Monitor event", ["agent": "ci", "message": "line 1"]),
                told("Monitor event", ["agent": "ci", "message": "line 2"]),
                told("Monitor event", ["agent": "ci", "message": "monitor ended: until matched"]),
                told("Subagent message", ["agent": "tests", "child_id": "c", "message": "Half way"]), said("Seen.")
            ],
            [
                "did From the background: ci: line 1\nline 2", "did Finished in the background: ci",
                "did From the background: tests: Half way", "agent Seen."
            ]
        )
    ] as [([String], [String])])
func whatFxWritesDownIsSaid(records: [String], turns: [String]) throws {
    let chat = try readChat(fx(records))
    #expect(chat.turns.map { "\($0.role.rawValue) \($0.text)" + ($0.note?.more.map { ": " + $0 } ?? "") } == turns)
}

/// What comes of a call after its end was taken back stands at the end, once.
@Test func aCallWhoseEndWasTakenBackIsOpenAgain() {
    var out = PiLines()
    out.call("a", "shell", [:])
    out.ask("Go on")
    out.change("a") { $0.words = "1" }
    out.cut(from: 1)
    #expect(out.open() == "a")
    out.change("a") { $0.words = "2" }
    #expect(out.all.count == 2 && out.open() == nil)
}

@Test func whatFxAsksIsSaid() throws {
    let order: [String: Any] = [
        "question": "Which order?", "options": [["label": "Old", "description": "As it was"], ["label": "New"]]
    ]
    let question = try call("q", "ask_user_question", ["questions": [order]])
    let begun = try all(asked("Go"), [item("tool_running", question)])
    let answer = try came("q", #"[{"question":"Which order?","answer":"By name"}]"#)
    let turns = try readChat(fx(all(begun, [item("tool_call", question), answer, said("Good.")]))).turns
    #expect(turns.map(\.text) == ["Go", "Which order? By name", "Good."] && turns[1].note?.answer == "By name")
    // Esc at a question ends the turn, and it was asked all the same.
    let left = try readChat(fx(all(begun, [record("turn_interrupted", ["reason": "cancel"])]))).turns
    #expect(left.map(\.text) == ["Go", "Which order?"])
}

/// An agent fx started has a chat of its own beside this one, and its end comes to the chat later.
@Test func fxsAgentsHaveTheirChats() throws {
    let id = "BPaZ_kWo-emX"
    let task = try call("c", "subagent", ["action": "message", "agent": "tests", "message": "List them"])
    let begun = try all(
        asked("Go"),
        [
            item("tool_running", task),
            record("child_spawned", ["child": id, "work_id": "w", "data": ["agent": "tests", "purpose": "List them"]]),
            came("c", #"{"ok":true,"result":"Sent to tests, which works on it now."}"#)
        ])
    func helper(_ records: [String]) throws -> SessionConversation.Helper {
        try #require(readChat(fx(records)).turns.last { $0.role == .did }?.steps?.first?.helpers?.first)
    }
    let atWork = try helper(begun)
    #expect(atWork.id == id && atWork.kind == "tests" && atWork.task == "List them" && atWork.ended == nil)
    let parent = try fx(begun)
    #expect(atWork.failed == nil && StepResult.read("c", picture: nil, in: parent)?.text == "")
    let over = try all(begun, [record("child_finished", ["child": id, "work_id": "w", "outcome": "ok"])])
    #expect(try helper(over).ended == start + 5)
    let report = ["child_id": id, "outcome": "completed", "output": "# Tests\nQueueTests only."]
    let ready = try helper(all(over, [told("Subagent report", report)]))
    #expect(ready.ended == start + 5 && ready.failed == nil && ready.report == "QueueTests only.")
    let failed = try all(begun, [record("child_finished", ["child": id, "work_id": "w", "outcome": "failed"])])
    #expect(try helper(failed).failed == true)
    let refused = try came("c", #"{"ok":false,"result":"Too many"}"#, ["status": "failure"])
    #expect(try helper(all(Array(begun.prefix(3)), [refused])).failed == true)

    let own = try #require(FxChat.helper(id, of: parent))
    #expect(own.path.hasSuffix("/v2/\(id)/log.jsonl") && FxChat.helper("../x", of: parent) == nil)
    let log = try fx(
        all(
            [record("session_created", ["id": id, "workspace": "/p", "role": "child", "parent": "mine"])],
            asked("List them"),
            [
                item("tool_call", call("r", "read_file", ["path": "a.swift"])), came("r", "x"),
                said("QueueTests only."), ended
            ]), at: "sessions/v2/\(id)/log.jsonl")
    #expect(FxChat.began(log)?.parent == "mine" && FxChat.began(log)?.folder == "/p")
    let journal = try SubagentTranscript.journal(log)
    #expect(journal.task == "List them" && journal.steps.map(\.tool) == ["Read"])
    #expect(journal.report == "QueueTests only." && SubagentTranscript.lastStep(log)?.tool == "Read")
    // Beside it: the chat itself, and one that isn't its agent's.
    let folder = log.deletingLastPathComponent().deletingLastPathComponent()
    for (name, records) in [("mine", begun), ("other", try asked("Go"))] {
        let made = try fx(records), place = folder.appendingPathComponent(name)
        try FileManager.default.moveItem(at: made.deletingLastPathComponent(), to: place)
    }
    let chat = folder.appendingPathComponent("mine/log.jsonl")
    #expect(SubagentTranscript.helperFiles(parent: chat, since: .distantPast) == [id: log])
    #expect(SubagentTranscript.helperFiles(parent: chat, since: .distantFuture).isEmpty)
}
