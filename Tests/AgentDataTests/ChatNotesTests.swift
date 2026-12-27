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
    let kelp = user("<kelp from=\"Login\" status=\"done\">\nIt works.\n</kelp>")
    #expect(try notes([kelp]) == [ChatNotice(.message, "It works.", from: "Login")])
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

@Test func aNoteStandsBetweenWordsAndTheUsersOwnWordsArent() throws {
    let turns = try chat([
        user("Go"), says("One."), user(notice(#"Background command "Build" completed"#, "completed")), says("Two.")
    ])
    #expect(turns.map(\.role) == [.user, .agent, .did, .agent])
    #expect(turns[2].steps == nil && turns[2].text == "Finished in the background: Build")
    let pasted = try chat([user("What is this?\n" + notice(#"Background command "Build" completed"#, "completed"))])
    #expect(pasted.map(\.role) == [.user] && pasted[0].note == nil)
}
