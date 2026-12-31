import Core
import Foundation
import Testing

@testable import AgentData

// The lines of a chat that nobody said: what the agent's program says of the work.

private func chat(_ lines: [[String: Any]]) throws -> [SessionConversation.Turn] {
    let data = try lines.enumerated().map { index, line in
        let at = Date(timeIntervalSince1970: 1_798_000_000 + Double(index)).formatted(.iso8601)
        return try JSONSerialization.data(withJSONObject: line.merging(["timestamp": at]) { old, _ in old })
            + Data("\n".utf8)
    }
    return ConversationTurns.chat(inTail: Data(data.joined()), cut: false).turns
}
private func notes(_ lines: [[String: Any]]) throws -> [ChatNotice] { try chat(lines).compactMap(\.note) }

private func attached(_ type: String, _ fields: [String: Any]) -> [String: Any] {
    ["type": "attachment", "attachment": fields.merging(["type": type]) { old, _ in old }]
}
private func user(_ text: String, _ fields: [String: Any] = [:]) -> [String: Any] {
    ["type": "user", "message": ["role": "user", "content": text]].merging(fields) { old, _ in old }
}
private func says(_ text: String) -> [String: Any] {
    ["type": "assistant", "message": ["role": "assistant", "content": [["type": "text", "text": text]]]]
}
private func notice(_ summary: String, _ status: String?, _ rest: String = "") -> String {
    "<task-notification>\n<task-id>b1</task-id>\n<tool-use-id>call</tool-use-id>\n"
        + (status.map { "<status>\($0)</status>\n" } ?? "")
        + "<summary>\(summary)</summary>\(rest)\n</task-notification>"
}

@Test func aGoalsChecksAreNotes() throws {
    let set = attached("goal_status", ["condition": "Tests pass", "met": false, "sentinel": true])
    let checked = attached("goal_status", ["condition": "Tests pass", "met": false, "reason": "Two fail."])
    let met = attached(
        "goal_status", ["condition": "Tests pass", "met": true, "iterations": 3, "durationMs": 4_320_000])
    var end = ChatNotice(.goalMet)
    (end.checks, end.seconds) = (3, 4320)
    #expect(try notes([set, checked, met]) == [ChatNotice(.goalChecked, "Two fail."), end])
    // One the user cleared wasn't met.
    let cleared = attached("goal_status", ["condition": "Tests pass", "met": true, "sentinel": true])
    #expect(try notes([set, checked, cleared]) == [ChatNotice(.goalChecked, "Two fail.")])
}

private let ends: [(String, String?, ChatNotice?)] = [
    (
        #"Background command "Run the tests" completed (exit code 0)"#, "completed",
        ChatNotice(.finished, "Run the tests")
    ),
    (#"Background command "Run the tests" failed with exit code 1"#, "failed", ChatNotice(.failed, "Run the tests")),
    (#"Monitor event: "The log""#, nil, ChatNotice(.heard, "The log")),
    (#"Background command "Run" was stopped"#, "killed", ChatNotice(.heard, #"Background command "Run" was stopped"#)),
    (#"Agent "Review it" finished"#, "completed", nil)   // its row says so
]
@Test(arguments: ends)
func workInTheBackgroundIsANote(summary: String, status: String?, note: ChatNotice?) throws {
    let text = notice(summary, status), expected = note.map { [$0] } ?? []
    #expect(try notes([user(text)]) == expected)
    // The same, given to the agent while it works.
    #expect(try notes([attached("queued_command", ["commandMode": "task-notification", "prompt": text])]) == expected)
}

@Test func aNoteUnfoldsToTheCommandOrWhatWasHeard() throws {
    let ran: [String: Any] = [
        "type": "assistant",
        "message": [
            "role": "assistant",
            "content": [
                [
                    "type": "tool_use", "id": "call", "name": "Bash",
                    "input": ["command": "swift test", "description": "Run the tests"]
                ]
            ]
        ]
    ]
    let ended = user(notice(#"Background command "Run the tests" completed"#, "completed"))
    #expect(try notes([ran, ended]).first?.more == "swift test")
    let heard = user(notice(#"Monitor event: "The log""#, nil, "\n<event>Ready</event>"))
    #expect(try notes([heard]).first?.more == "Ready")
}

@Test func anotherAgentsMessageIsANote() throws {
    let peer: [String: Any] = ["kind": "peer", "name": "Reviewer", "body": "Wait longer.\nFour seconds."]
    let expected = ChatNotice(.message, "Wait longer.", from: "Reviewer", more: "Wait longer.\nFour seconds.")
    #expect(try notes([user("x", ["isMeta": true, "origin": peer])]) == [expected])
    // The report of an agent this one started is in that agent's row.
    #expect(try notes([user("x", ["isMeta": true, "origin": peer.merging(["handback": true]) { $1 }])]).isEmpty)
    // The id is for the agent.
    for from in ["Log in E5FE0FE1", "Log in"] {
        let kelp = user("<kelp from=\"\(from)\" status=\"done\">\nIt works.\n</kelp>")
        var note = ChatNotice(.message, "It works.", from: "Log in")
        note.fromId = from == "Log in" ? nil : "E5FE0FE1"
        #expect(try notes([kelp]) == [note])
    }
    // Pictures that go with it stand before it: as marks in Claude Code's file, as paths in others'.
    for pictures in ["[Image #1] ", "/tmp/sea.png ", #"@"/tmp/a b.png" /tmp/c\ d.png "#] {
        let kelp = user(pictures + "<kelp from=\"Task tree E5FE0FE1\" status=\"news\">\nThis one.\n</kelp>")
        var note = ChatNotice(.message, "This one.", from: "Task tree")
        note.fromId = "E5FE0FE1"
        #expect(try notes([kelp]) == [note], "\(pictures)")
    }
}

@Test func aCompactionSaysHowMuchIsLeft() throws {
    var expected = ChatNotice(.compacted, more: "What was done.")
    (expected.before, expected.after) = (412_000, 38_000)
    let claude: [[String: Any]] = [
        [
            "type": "system", "subtype": "compact_boundary",
            "compactMetadata": ["preTokens": 412_000, "postTokens": 38_000]
        ],
        user("What was done.", ["isCompactSummary": true])
    ]
    #expect(try notes(claude) == [expected])
    let pi: [String: Any] = [
        "type": "compaction", "tokensBefore": 412_000, "tokensAfter": 38_000, "summary": "What was done."
    ]
    #expect(try notes([pi]) == [expected])
}

/// Codex writes its own summary down as if it had said it. The one that OpenAI makes for it isn't in the file.
@Test(arguments: [("Here it is:\nWhat was done.\n", "What was done."), ("", nil)] as [(String, String?)])
func aCompactionOfCodexSaysSo(message: String, more: String?) throws {
    func says(_ text: String) -> [String: Any] {
        [
            "type": "response_item",
            "payload": ["type": "message", "role": "assistant", "content": [["type": "output_text", "text": text]]]
        ]
    }
    let turn = try chat(
        [says("A slot."), ["type": "event_msg", "payload": ["type": "task_complete"]]]
            + (more.map { [says($0 + "\n")] } ?? []) + [["type": "compacted", "payload": ["message": message]]])
    #expect(turn.map(\.role) == [.agent, .did] && turn.first?.text == "A slot.")
    #expect(turn.last?.note == ChatNotice(.compacted, more: more))
}

@Test func anotherModelIsANote() throws {
    let fields = ["type": "system", "originalModel": "claude-opus-5-6", "fallbackModel": "claude-sonnet-5-6"]
    var expected = ChatNotice(.model, "claude-sonnet-5-6", from: "claude-opus-5-6")
    #expect(try notes([fields.merging(["subtype": "model_refusal_fallback"]) { $1 }]) == [expected])
    expected.busy = true
    #expect(try notes([fields.merging(["subtype": "model_fallback", "trigger": "overloaded"]) { $1 }]) == [expected])
    // The model the user picks isn't one.
    #expect(try notes([["type": "model_change", "model": "a/b", "resolvedModelIsFallback": false]]).isEmpty)
    #expect(
        try notes([["type": "model_change", "model": "a/b", "resolvedModelIsFallback": true]]) == [.init(.model, "a/b")]
    )
}

@Test func ohMyPisCommandsInTheBackgroundAreNotes() throws {
    let jobs: [[String: Any]] = [
        ["type": "bash", "status": "failed", "label": "swift test", "intent": "Run the tests"],
        ["type": "bash", "status": "completed", "label": "make"],
        ["type": "task", "status": "completed", "label": "Review"]
    ]
    let line: [String: Any] = ["type": "custom_message", "customType": "async-result", "details": ["jobs": jobs]]
    #expect(
        try notes([line]) == [ChatNotice(.failed, "Run the tests", more: "swift test"), ChatNotice(.finished, "make")])
}

@Test func ohMyPisServersAreNotes() throws {
    let ended: [String: Any] = [
        "type": "custom_message", "customType": "launch-completion",
        "details": [
            "daemons": [
                ["state": "failed", "label": "site", "command": "bun run dev"], ["state": "exited", "name": "database"]
            ]
        ]
    ]
    #expect(try notes([ended]) == [ChatNotice(.failed, "site", more: "bun run dev"), ChatNotice(.finished, "database")])
    let heard: [String: Any] = [
        "type": "custom_message", "customType": "async-notify",
        "details": ["reports": [["id": "site", "pattern": "Local", "lines": ["Local: 3000", "Ready"]]]]
    ]
    #expect(try notes([heard]) == [ChatNotice(.heard, "site", more: "Local: 3000\nReady")])
}

/// What Claude Code's program prints. A suggestion isn't in its terminal either.
@Test(
    arguments: [
        ("informational", "notice", "Goal paused · send a message to continue", ChatNotice.Kind.said),
        ("informational", "warning", "A hook blocked the turn.", .warned),
        ("informational", "suggestion", "Try it", nil),
        ("informational", "notice", "", nil), ("scheduled_task_fire", nil, "Claude resuming /loop wakeup", .said),
        ("away_summary", nil, "You are fixing the queue. Next: the tests.", .recap)
    ] as [(String, String?, String, ChatNotice.Kind?)])
func whatTheProgramPrintsIsANote(subtype: String, level: String?, text: String, kind: ChatNotice.Kind?) throws {
    var line: [String: Any] = ["type": "system", "subtype": subtype, "content": text]
    line["level"] = level
    #expect(try notes([line]) == (kind.map { [ChatNotice($0, text)] } ?? []))
    guard let kind else { return }
    line["content"] = text + "\nMore of it."
    #expect(try notes([line]) == [ChatNotice(kind, text, more: text + "\nMore of it.")])
}

private func failed(_ text: String, more: String? = nil, times: Int? = nil) -> ChatNotice {
    var note = ChatNotice(.requestFailed, text, more: more)
    note.times = times
    return note
}
private func pi(_ role: String, _ text: String?, _ fields: [String: Any] = [:]) -> [String: Any] {
    let content = text.map { [["type": "text", "text": $0]] } ?? []
    return ["type": "message", "message": ["role": role, "content": content].merging(fields) { $1 }]
}

/// Pi writes down each request that failed, and oh-my-pi how many did, with the answer. Those of a turn are one line,
/// where the first of them was.
@Test func theRequestsOfATurnThatFailedAreOneLine() throws {
    let refused = pi(
        "assistant", nil, ["stopReason": "error", "errorMessage": #"429: {"message":"Too many requests"}"#])
    let turns = try chat([
        pi("user", "Go"), refused, refused, pi("assistant", "One.", ["stopReason": "stop"]), pi("user", "On"), refused
    ])
    #expect(turns.map(\.role) == [.user, .did, .agent, .user, .did])
    #expect(turns.compactMap(\.note) == [2, 1].map { failed("429: Too many requests", times: $0) })
    let again: [String: Any] = [
        "stopReason": "stop",
        "providerRetries": [["status": 503, "reason": "Unavailable"], ["status": 429, "reason": "Too Many Requests"]]
    ]
    let answered = try chat([pi("user", "Go"), pi("assistant", "One.", again), pi("assistant", "Two.", again)])
    #expect(answered.map(\.role) == [.user, .did, .agent, .agent], "they failed before the answer came")
    #expect(answered.compactMap(\.note) == [failed("429 Too Many Requests", times: 4)])
    let cut = try chat([pi("user", "Go"), pi("assistant", "Half", ["stopReason": "error", "errorMessage": "Lost"])])
    #expect(cut.map(\.role) == [.user, .agent, .did], "the error came after what was said")
}

/// Codex says why its turn failed only where it notes the turn's end.
@Test(arguments: [
    ("429 Provider error\nPlease retry shortly.", "429 Provider error Please retry shortly."),
    (#"{"error": {"message": "Not supported", "type": "server_error"}}"#, "Not supported"), (nil, nil)
])
func codexSaysWhyATurnFailed(error: String?, words: String?) throws {
    var end: [String: Any] = ["type": "task_complete"]
    end["error"] = error.map { ["message": $0] }
    #expect(try notes([["type": "event_msg", "payload": end]]) == (words.map { [failed($0)] } ?? []))
}

@Test func aNoteStandsBetweenWordsAndTheUsersOwnWordsArent() throws {
    let turns = try chat([
        user("Go"), says("One."), user(notice(#"Background command "Build" completed"#, "completed")), says("Two.")
    ])
    #expect(turns.map(\.role) == [.user, .agent, .did, .agent])
    #expect(turns[2].steps == nil && turns[2].text == "Finished in the background: Build")
    let pasted = try chat([user("What is this?\n" + notice(#"Background command "Build" completed"#, "completed"))])
    #expect(pasted.map(\.role) == [.user] && pasted[0].note == nil)
}
