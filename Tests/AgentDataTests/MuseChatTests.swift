import Core
import Foundation
import Testing

@testable import AgentData

// Muse's records, read as the chat view reads them.

private func json(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: .sortedKeys), as: UTF8.self)
}
/// An event of a run. Muse writes what it is first.
private func event(_ kind: String, _ fields: [String: Any] = [:], of run: String = "r") throws -> String {
    let rest = fields.isEmpty ? "}" : "," + (try json(fields)).dropFirst()
    let event = #"{"kind":"\#(kind)"\#(rest)"#
    return #""payload_type":"runtime.session","payload":{"kind":"run","run_id":"\#(run)","event":\#(event)}"#
}
private func record(_ type: String, _ fields: [String: Any]) throws -> String {
    #""payload_type":"\#(type)","payload":{"kind":"x","record":\#(try json(fields))}"#
}
private func asked(_ words: String, of run: String = "r") throws -> String {
    try event("started", ["prompt": words], of: run)
}
private func said(_ words: String) throws -> String { try event("assistant_message_committed", ["text": words]) }
private func ended(_ how: String, _ why: String? = nil) throws -> String {
    try event("terminal", ["terminal": how, "reason": why ?? NSNull()])
}
private func called(_ calls: (id: String, name: String, sent: [String: Any])...) throws -> String {
    try event(
        "assistant_tool_calls_committed",
        ["tool_calls": calls.map { ["call_id": $0.id, "name": $0.name, "args": try json($0.sent)] }])
}
private func over(_ id: String, failed: Bool = false) throws -> String {
    try record("tool_batch.effect.terminal", ["call_id": id, "outcome": ["kind": failed ? "failed" : "completed"]])
}
private func came(_ results: (id: String, words: String)...) throws -> String {
    try event(
        "tool_result_batch_committed", ["results": results.map { ["tool_call_id": $0.id, "text": $0.words] }])
}
/// An event of a task of the run, which has names of the run's own.
private func task(_ event: String) -> String {
    event.replacing(#""payload":{"kind":"run""#, with: #""payload":{"kind":"task""#)
}
/// How a request fares.
private func tried(_ phase: String, _ facts: [String: Any], _ words: String = "") throws -> String {
    try task(event("status", ["message": words, "details": ["phase": phase, "facets": [facts]]]))
}
private func given(_ source: [String: Any], _ rest: [String: Any]) throws -> String {
    try event("inbox_item_drained", ["delivery_snapshot": rest.merging(["source": source]) { $1 }])
}

private let start = Date(timeIntervalSince1970: 1_798_000_000)

/// The log with these records a second apart, and one that is long and for Muse alone between them.
private func muse(_ records: [String], at path: String = "id/session.jsonl") throws -> URL {
    let url = try chatScratch(path), own = String(repeating: "Be careful. ", count: 200)
    var lines = ""
    for (index, record) in records.enumerated() {
        for record in [try event("model_request_configured", ["base_instructions": own]), record] {
            lines += #"{"schema_version":1,"recorded_at":\#(1_798_000_000 + index)000000,\#(record)}"# + "\n"
        }
    }
    try Data(lines.utf8).write(to: url)
    return url
}

@Test func aMuseChatHasItsSteps() throws {
    let far =
        "<persisted-output>\nOutput too large (28KB). Full output saved to: /x\n\nPreview (first 2KB):\n1\n2\n...\n"
        + "</persisted-output>"
    let url = try muse([
        record("run.model.configured", ["model_id": "muse-spark-1.1"]), asked("Fix it"),
        event("reasoning_summary_committed", ["text": "Look first."]),
        called(
            ("a", "bash", ["command": "make", "description": "Build"]), ("b", "read_file", ["path": "/p/a.swift"]),
            ("c", "search", ["pattern": "let", "paths": ["/p"]]), ("d", "bash", ["command": "seq 9"])),
        over("b"), over("a"), over("c"), over("d"),
        came(
            ("a", try json(["output": "no rule\n", "exit_code": 2])), ("b", "Read text file `/p/a.swift`.\n1|one"),
            ("c", "/p/a.swift:1:let"), ("d", try json(["output": far, "exit_code": 0]))),
        called(
            (
                "e", "edit_file",
                [
                    "path": "/p/a.swift",
                    "edits": [["find": "one\ntwo\n", "replace": "one\n2\n3\n"], ["find": "end", "replace": ""]]
                ]
            ), ("f", "web_fetch", ["url": "http://x"]),
            ("g", "edit_file", ["path": "/p/b", "find": "x", "replace": "y"])
        ),
        over("e"), over("f", failed: true), over("g", failed: true),
        came(("e", "edited 2 blocks"), ("f", "tool failed: refused"), ("g", "tool failed: no such text")),
        said("Fixed."), ended("completed")
    ])
    let chat = try readChat(url)
    #expect(chat.turns.map(\.role) == [.user, .did, .agent] && chat.turns.map(\.text)[0] == "Fix it")
    #expect(chat.turns[0].at == start + 1 && chat.turns[2].text == "Fixed." && chat.turns[2].over == true)
    let run = chat.turns[1], steps = try #require(run.steps)
    #expect(run.thought?.text == "Look first.")
    #expect(steps.map(\.tool) == ["Bash", "Read", "Grep", "Bash", "Edit", "WebFetch", "Edit"])
    #expect(steps.map(\.detail) == ["make", "/p/a.swift", "let", "seq 9", "/p/a.swift", "http://x", "/p/b"])
    #expect(steps.map(\.failed) == [true, nil, nil, nil, nil, true, true])
    #expect(run.files == [.init(path: "/p/a.swift", added: 2, removed: 2)])
    #expect(chat.setup?.model == "muse-spark-1.1")
    #expect(StepResult.read("a", picture: nil, in: url) == .init(text: "no rule", command: "make"))
    #expect(StepResult.read("d", picture: nil, in: url)?.text == "1\n2\n...")
    #expect(StepResult.read("e", picture: nil, in: url)?.lines == [" one", "-two", "+2", "+3", "...", "-end"])
    #expect(StepResult.read("f", picture: nil, in: url)?.text == "tool failed: refused")
    #expect(ConversationTurns.last(in: url).map(\.text).last == "Fixed.")
}

/// Calls made at once are over one by one, though what came of them is written down only after the last.
@Test func aMuseCallIsOverBeforeItsResultIsThere() throws {
    let both = try called(("a", "bash", ["command": "make"]), ("b", "bash", ["command": "make test"]))
    let steps = try readChat(muse([asked("Go"), both, over("b")])).turns.last?.steps
    #expect(steps?.map(\.waits) == [true, nil])
}

/// Muse has only words for what the user said no to. What a command printed stands in an object.
@Test func whatMuseWasntAllowedIsToldFromWhatFailed() throws {
    let no = "tool denied: approval aborted\nThe user rejected this action.",
        edit = ["path": "/p", "find": "a", "replace": "b"]
    let url = try muse([
        called(("a", "edit_file", edit), ("b", "bash", ["command": "make"]), ("c", "edit_file", edit)),
        came(("a", no), ("b", try json(["output": no, "exit_code": 1])), ("c", "tool failed: no such text")),
        over("c", failed: true)
    ])
    try expectNotRun(url, [.denied, nil, nil])
}

@Test func aPictureSentToMuseIsItsMessages() throws {
    let digest = String(repeating: "a1", count: 32)
    let sent: [String: Any] = [
        "kind": "asset", "asset": ["digest": digest, "media_type": "image/png", "source_path": "/x/s.png"]
    ]
    let intent = try json(["intent_id": "r", "refill_blocks": [["kind": "text", "text": "[Image #1] Look"], sent]])
    let url = try muse([
        #""payload_type":"runtime.user_intent.accepted","payload":\#(intent)"#, asked("[Image #1] Look")
    ])
    let kept = url.deletingLastPathComponent().appendingPathComponent("input-assets/v1/sha256/a1/" + digest)
    try FileManager.default.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
    try chatPNG.write(to: kept)
    let turn = try #require(try readChat(url).turns.first), step = try #require(turn.steps?.first)
    #expect(turn.text == "[Image #1] Look" && step.pictures == 1)
    #expect(StepResult.read(try #require(step.id), picture: 0, in: url)?.picture == chatPNG)
}

/// What Muse writes down besides a prompt and its answer, and what of it the chat says: a line for each turn, its
/// role before it.
@Test(
    arguments: [
        // Stopped before a word, its prompt goes back in Muse's field.
        (
            try [asked("One"), said("1."), ended("completed"), asked("Two", of: "s"), event("run_retracted", of: "s")],
            ["user One", "agent 1."]
        ),
        (try [asked("One"), said("The first"), ended("cancelled")], ["user One", "agent The first"]),
        (
            try [asked("One"), ended("failed", "API error 400: No such model")],
            ["user One", "did Request failed: API error 400: No such model"]
        ),
        // A request that is sent again, and is taken at last. Those of a turn are one line.
        (
            try [
                asked("One"), tried("opening_stream", ["attempt": 1]),
                tried("retry_scheduled", ["next_attempt": 2, "error_kind": "server", "http_status": 500]),
                tried("retry_scheduled", ["next_attempt": 3, "error_kind": "rate_limited", "http_status": 429]),
                tried("stream_succeeded", ["attempt": 3]), task(ended("failed", "Not the turn's")), said("1."),
                ended("completed")
            ], ["user One", "did Request failed: rate limited (HTTP 429) 2×", "agent 1."]
        ),
        (
            try [
                asked("One"), tried("retry_scheduled", ["next_attempt": 2, "error_kind": "transport"]),
                tried(
                    "retrying", ["next_attempt": 2, "error_kind": "transport_connect_unreachable"],
                    "error sending request (after 4 provider attempts)"),
                asked("Two", of: "s"),
                tried("stream_failed", ["attempt": 1, "error_kind": "transport_eof"]),
                tried("retrying", ["next_attempt": 2, "error_kind": "transport_eof"], "stream ended too early")
            ],
            [
                "user One", "did Request failed: connection failed 2×", "user Two",
                "did Request failed: stream ended too early"
            ]
        ),
        // The "@" that Kelp puts before a picture's path isn't the user's. One before anything else is.
        (
            try [
                asked("@/logo.png is dark"), asked(#"[Image #1] [Image #2] @"/tmp/A shot.png" is dark"#, of: "s"),
                asked("@README.md is long, see @/logo.png", of: "t")
            ],
            [
                "user /logo.png is dark", #"user [Image #1] [Image #2] "/tmp/A shot.png" is dark"#,
                "user @README.md is long, see @/logo.png"
            ]
        ),
        // What it tells itself to go on with a goal.
        (
            try [
                event("goal_run_binding", ["record": ["authority_kind": "goal_control"]]), asked("One"),
                event("goal_run_binding", ["record": ["authority_kind": "continuation"]], of: "s"),
                asked("Continue working", of: "s"), said("Going on.")
            ], ["user One", "agent Going on."]
        ),
        // The goal that was typed.
        (
            try [
                asked(""),
                given(
                    ["source": "goal_control", "action": "set"],
                    ["body": "Set.\n<objective>Keep the &lt;order&gt; &amp; &quot;all&quot;</objective>\nGo on."]),
                said("Kept."),
                given(["source": "goal_control", "action": "pause"], ["body": "<objective>x</objective>"])
            ], ["user /goal Keep the <order> & \"all\"", "agent Kept."]
        ),
        (
            try [
                asked("One"), said("1."), given(["source": "user_steer"], ["payload": ["prompt": "Two"], "body": "Two"])
            ],
            ["user One", "agent 1.", "user Two"]
        ),
        (
            try [
                given(["source": "user_steer"], ["payload": ["prompt": "", "user_shell": ["command_text": "ls"]]]),
                record("user_shell.command", ["command_id": "c", "command_text": "ls"]),
                record("user_shell.result", ["command_id": "c", "visible_output": "a.swift\n"])
            ], ["user ! ls", "agent a.swift"]
        ),
        (
            try [
                event(
                    "context_compaction_installed",
                    ["replacement": ["text": "<analysis>Hm</analysis>\n<summary>They said one.</summary>\n\n## More\n"]]
                )
            ], ["did Conversation compacted: They said one."]
        ),
        // What it watches wakes it with a line each.
        (
            try [("line 1", "stdout_line"), ("line 2", "stdout_line"), ("", "stream_ended")].map { line, kind in
                try given(
                    ["source": "monitor_event", "event_kind": kind], ["summary": "Monitor event: Queue", "body": line])
            } + [said("Seen.")],
            [
                "did From the background: Queue: line 1\nline 2", "did Finished in the background: Queue", "agent Seen."
            ]
        ),
        // The turns from before a chat was forked or gone back in.
        (
            try [
                #""payload_type":"session.fork.turn","payload":\#(json(["turn": ["prompt": "One", "answer": "1."]]))"#,
                asked("Two")
            ], ["user One", "agent 1.", "user Two"]
        )
    ] as [([String], [String])])
func whatMuseWritesDownIsSaid(records: [String], turns: [String]) throws {
    let chat = try readChat(muse(records))
    let said = chat.turns.map { turn in
        let times = turn.note?.times.flatMap { $0 > 1 ? " \($0)×" : nil } ?? ""
        return "\(turn.role.rawValue) \(turn.text)" + (turn.note?.more.map { ": " + $0 } ?? "") + times
    }
    #expect(said == turns)
}

/// A command left at work in the background says no word yet, and ends with a line of its own.
@Test func aCommandInMusesBackgroundEndsWithANote() throws {
    let begun = try [
        asked("Go"), called(("a", "bash", ["command": "make", "description": "Build", "yield_time_ms": 500])),
        came(("a", json(["execution_state": "background_running", "model_guidance": "Do not wait"])))
    ]
    let url = try muse(begun)
    #expect(StepResult.read("a", picture: nil, in: url) == .init(text: "", command: "make"))
    #expect(try readChat(url).turns.last?.steps?.first?.waits == nil)
    for (kind, note) in [("completed", ChatNotice.Kind.finished), ("failed", .failed)] {
        let end = try given(
            ["source": "background_task_terminal", "terminal_kind": kind],
            ["body": "Background terminal\nbash_description: Build\nbash_command_json: \"make -j\"\n\noutput:\nok"])
        let last = try readChat(muse(begun + [end])).turns.last?.note
        #expect(last?.kind == note && last?.text == "Build" && last?.more == "make -j")
    }
}

private var order: [String: Any] {
    [
        "id": "o", "question": "Which order?",
        "options": [["label": "Old", "description": "As it was"], ["label": "New", "description": "By size"]]
    ]
}

/// A question is said with its answer, and one that got none as Muse's words.
@Test(
    arguments: [
        (try json(["status": "answered", "answers": [["id": "o", "selected_label": "Old"]]]), "Old", []),
        (
            try json(["status": "answered", "answers": [["id": "o", "selected_labels": ["Old", "New"], "note": "Both"]]]
            ),
            "Old, New, Both", []
        ),
        // Words beside "None of the above" are the answer.
        (
            try json(["status": "answered", "answers": [["id": "o", "free_text": "None of the above", "note": "None"]]]
            ),
            "None", []
        ),
        (
            try json(["status": "answered", "answers": [["id": "o", "free_text": "None of the above"]]]),
            "None of the above", []
        ), (try json(["status": "aborted", "answers": []]), nil, []),
        (
            try json(["status": "clarified", "clarification": ["format": "text", "content": "Say more"]]), nil,
            ["Say more"]
        )
    ] as [(String, String?, [String])])
func whatMuseAsksIsSaid(result: String, answer: String?, typed: [String]) throws {
    let turns = try readChat(
        muse([asked("Go"), called(("q", "request_user_input", ["questions": [order]])), over("q"), came(("q", result))])
    ).turns.dropFirst()
    #expect(turns.first?.note?.answer == answer && turns.first?.note?.kind == (answer == nil ? nil : .answered))
    #expect(turns.first?.text == (answer.map { "Which order? \($0)" } ?? "Which order?"))
    #expect(turns.dropFirst().map(\.text) == typed)
}

@Test func musesTodosAreAPlan() throws {
    let items = [("Read it", "completed"), ("Fix it", "in_progress"), ("Ship it", "pending"), ("Sing", "cancelled")]
    let url = try muse([
        asked("Go"), called(("t", "write_todos", ["todos": []])),
        event("todo_snapshot_updated", ["items": items.map { ["text": $0.0, "status": $0.1] }]), over("t")
    ])
    let chat = try readChat(url)
    #expect(chat.aims?.steps.items.map(\.text) == ["Read it", "Fix it", "Ship it"])
    #expect(chat.aims?.steps.items.map(\.state) == [.done, .now, .todo] && chat.turns.count == 1)
}

/// An agent Muse started has a log of its own beside the chat's, and its end comes to the chat later.
@Test func musesAgentsHaveTheirChats() throws {
    let id = UUID().uuidString.lowercased()
    let begun = try [
        asked("Go"),
        called(
            ("c", "subagent_spawn", ["role": "explorer", "objective": "List the tests\nin here", "command_id": "1"])),
        record(
            "subagent.control.start_attested",
            ["subagent_id": "s", "subagent_session_id": id, "dispatched_via_tool_call_id": "c"]),
        over("c"), came(("c", #"{"status":"accepted"}"#))
    ]
    func helper(_ records: [String]) throws -> SessionConversation.Helper {
        try #require(readChat(muse(records)).turns.last { $0.role == .did }?.steps?.first?.helpers?.first)
    }
    let atWork = try helper(begun)
    #expect(atWork.id == id && atWork.kind == "explorer" && atWork.task == "List the tests" && atWork.ended == nil)
    let done = ["subagent_id": "s", "text": "# Tests\nQueueTests only."] as [String: Any]
    let ready = try helper(begun + [record("subagent.control.result_ready", done)])
    #expect(ready.ended == start + 5 && ready.failed == nil && ready.report == "QueueTests only.")
    let failed = done.merging(["error_kind": "provider"]) { $1 }
    #expect(try helper(begun + [record("subagent.control.result_ready", failed)]).failed == true)
    let refused = try begun.prefix(2) + [over("c", failed: true)]
    #expect(try helper(Array(refused)).failed == true)

    let parent = try muse(begun)
    let own = try #require(MuseChat.helper(id, of: parent))
    #expect(own.path.hasSuffix("/id/subagent/\(id)/session.jsonl") && MuseChat.helper("../x", of: parent) == nil)
    let log = try muse(
        [
            asked("Role: explorer\nObjective: List the tests"), called(("r", "read_file", ["path": "a.swift"])),
            over("r"), said("QueueTests only."), ended("completed")
        ], at: "id/subagent/\(id)/session.jsonl")
    let journal = try SubagentTranscript.journal(log)
    #expect(journal.kind == "explorer" && journal.task == "List the tests" && journal.told == "List the tests")
    #expect(journal.steps.map(\.tool) == ["Read"] && journal.report == "QueueTests only.")
    #expect(SubagentTranscript.lastStep(log)?.tool == "Read")
    let folder = log.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let chat = folder.appendingPathComponent(MuseChat.file)
    #expect(SubagentTranscript.helperFiles(parent: chat, since: .distantPast) == [id: log])
    #expect(SubagentTranscript.helperFiles(parent: chat, since: .distantFuture).isEmpty)
}
