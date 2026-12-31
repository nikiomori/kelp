import Core
import Foundation
import Testing

@testable import AgentData

// What a turn is made of: messages sent while it goes on, and where the agent says it is over.

private func data(_ lines: [[String: Any]]) throws -> Data {
    try lines.map { try JSONSerialization.data(withJSONObject: $0) + Data("\n".utf8) }.reduce(Data(), +)
}
private func at(_ second: Int) -> String { String(format: "2026-12-26T10:00:%02d.000Z", second) }
private func asked(_ words: String, _ second: Int) -> [String: Any] {
    ["type": "user", "timestamp": at(second), "message": ["content": words]]
}
private func said(_ words: String, _ second: Int, stop: String) -> [String: Any] {
    [
        "type": "assistant", "timestamp": at(second),
        "message": ["stop_reason": stop, "content": [["type": "text", "text": words]]]
    ]
}
private func ran(_ id: String, _ second: Int) -> [[String: Any]] {
    let call: [String: Any] = ["type": "tool_use", "id": id, "name": "Bash", "input": ["command": "make"]]
    let result: [String: Any] = ["type": "tool_result", "tool_use_id": id, "content": "ok"]
    return [
        [
            "type": "assistant", "timestamp": at(second),
            "message": ["stop_reason": "tool_use", "content": [call]]
        ],
        ["type": "user", "timestamp": at(second), "message": ["content": [result]]]
    ]
}
/// A message Claude Code hands its agent in the middle of a turn, as its file has it.
private func queued(_ prompt: Any, _ second: Int, _ more: [String: Any] = ["origin": ["kind": "human"]]) -> [String:
    Any]
{
    [
        "type": "attachment", "timestamp": at(second),
        "attachment": ["type": "queued_command", "commandMode": "prompt", "prompt": prompt].merging(more) { $1 }
    ]
}

/// What the user sends while the agent works stands where the agent heard it, with its pictures; what others sent the
/// agent isn't the user's.
@Test func aMessageSentAmidTheWorkIsInItsPlace() throws {
    let picture: [[String: Any]] = [
        ["type": "image", "source": ["type": "base64", "data": "QQ=="]], ["type": "text", "text": "Like this"]
    ]
    let lines =
        [asked("Build it", 1)] + ran("a", 2) + [queued("Only the debug one", 3)] + ran("b", 4) + [queued(picture, 5)]
        + ran("c", 6) + [
            queued("<agent-message from=\"x\">Done</agent-message>", 7, ["isMeta": true, "origin": ["kind": "peer"]]),
            queued("<task-notification>1</task-notification>", 7, ["commandMode": "task-notification"]),
            said("Built.", 8, stop: "end_turn")
        ]
    let turns = ConversationTurns.chat(inTail: try data(lines), cut: false).turns
    #expect(
        turns.map(\.text) == [
            "Build it", "Ran 1 command", "Only the debug one", "Ran 1 command", "Like this", "Ran 1 command", "Built."
        ])
    #expect(turns.map(\.amid) == [nil, nil, true, nil, true, nil, nil])
    let last = ConversationTurns.last(inTail: try data(lines))
    #expect(last.filter(\.amid).map(\.text) == ["Only the debug one", "Like this"])
    let sent = try #require(turns.first { $0.text == "Like this" }?.steps?.first)
    #expect(sent.pictures == 1)
    #expect(try StepResult.read(#require(sent.id), picture: 0, inTail: data(lines))?.picture == Data("A".utf8))
    // The phone and another agent the work goes to have them too.
    #expect(ConversationTurns.last(inTail: try data(lines)).filter { $0.role == .user }.count == 3)
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
    defer { try? FileManager.default.removeItem(at: file) }
    try data(lines).write(to: file)
    let given = try #require(Conversation(file: file)).turns.first
    #expect(given == .init(user: true, text: "Build it\n\nOnly the debug one\n\nLike this"))
}

private func command(_ name: String, _ args: String) -> String {
    "<command-name>/\(name)</command-name>\n<command-args>\(args)</command-args>"
}

/// On the phone too no turn begins with a command that Claude Code answers itself, but one does with a command of the
/// user's. The /rename that Kelp copies a chat with is nobody's message.
@Test(
    arguments: [
        (command("compact", "Keep the tests"), "/compact Keep the tests", true),
        (command("rename", "Retries"), "/rename Retries", true),
        ("<command-message>review</command-message>\n" + command("review", "it"), "/review it", false),
        ("What is a (fork)", "What is a (fork)", false),
        (command("rename", "Retries" + ForkPoints.unseen), nil, false),
        (command("rename", "Retries (fork)"), nil, false)
    ] as [(String, String?, Bool)])
func aCommandWithWordsOnThePhone(line: String, shown: String?, amid: Bool) throws {
    let lines = [asked("Why?", 1), said("Because.", 2, stop: "end_turn"), asked(line, 3)]
    let after = ConversationTurns.last(inTail: try data(lines)).dropFirst(2)
    #expect(after.map(\.text) == [shown].compactMap { $0 } && after.allSatisfy { $0.amid == amid })
}

/// What the user said with a no is a message of theirs. Claude Code has it beside the call it refused; a helper's is in
/// the helper's own chat.
@Test func whatIsSaidWithANoIsInTheChat() throws {
    func refused(_ words: String, _ more: [String: Any] = [:]) -> [String: Any] {
        let told = "The user doesn't want to proceed with this tool use. To tell you how to proceed, the user said:\n"
        let result: [String: Any] = [
            "type": "tool_result", "tool_use_id": "a", "is_error": true, "content": told + words
        ]
        let picture: [String: Any] = ["type": "image", "source": ["type": "base64", "data": "QQ=="]]
        return ["type": "user", "timestamp": at(3), "userFeedback": words, "message": ["content": [result, picture]]]
            .merging(more) { $1 }
    }
    let lines =
        [asked("Plan it", 1), ran("a", 2)[0], refused("The third step first")]
        + [refused("Not that one", ["isSidechain": true]), said("Here it is again.", 4, stop: "end_turn")]
    let turns = ConversationTurns.chat(inTail: try data(lines), cut: false).turns
    #expect(turns.map(\.text) == ["Plan it", "Ran 1 command", "The third step first", "Here it is again."])
    #expect(turns.map(\.role) == [.user, .did, .user, .agent] && turns[2].amid == true)
    #expect(turns[2].steps?.first?.pictures == 1)
}

/// A command typed after ! in the agent's terminal is in the chat with what it printed, as it is in the terminal.
@Test func aCommandTypedInTheTerminalIsInTheChat() throws {
    func user(_ words: String) -> [String: Any] { ["type": "user", "message": ["content": words]] }
    func pi(_ role: String, _ more: [String: Any]) -> [String: Any] {
        ["type": "message", "message": ["role": role].merging(more) { $1 }]
    }
    let printed = "<bash-stdout>\n\u{1B}[1m a &lt;b&gt; &amp;amp;\u{1B}[0m\n</bash-stdout>"
    let claude = [
        user("<bash-input> ls && make</bash-input>"), user(printed + "<bash-stderr>No rule</bash-stderr>"),
        user("<bash-input>touch a</bash-input>"), user("<bash-stdout></bash-stdout><bash-stderr></bash-stderr>")
    ]
    let others = [
        pi("bashExecution", ["command": "ls && make", "output": " a <b> &amp;\nNo rule\n", "exitCode": 2]),
        pi("bashExecution", ["command": "touch a", "output": "", "excludeFromContext": true])
    ]
    for lines in [claude, others] {
        let turns = ConversationTurns.chat(inTail: try data(lines), cut: false).turns
        #expect(turns.map(\.text) == ["! ls && make", " a <b> &amp;\nNo rule", "! touch a"])
        #expect(turns.map(\.role) == [.user, .agent, .user] && turns.map(\.printed) == [nil, .plain, nil])
        // The phone's page has only what was said.
        #expect(ConversationTurns.last(inTail: try data(lines)).isEmpty)
    }
}

/// The agent says itself when its turn is over, whatever it waits for in the background, and what it says once woken
/// is an answer of its own.
@Test func anAnswerIsOverWhenTheAgentSaysSo() throws {
    let claude =
        [asked("Build it", 1), said("I’ll run it.", 2, stop: "tool_use")] + ran("a", 3) + [
            said("It builds in the background.", 4, stop: "end_turn"), said("It’s built.", 9, stop: "end_turn")
        ]
    let turns = ConversationTurns.chat(inTail: try data(claude), cut: false).turns
    #expect(turns.map(\.over) == [nil, nil, nil, true, true])
    #expect(turns.suffix(2).map(\.text) == ["It builds in the background.", "It’s built."])

    func pi(_ words: String, _ stop: String) -> [String: Any] {
        [
            "type": "message", "timestamp": at(5),
            "message": ["role": "assistant", "stopReason": stop, "content": [["type": "text", "text": words]]]
        ]
    }
    for (stop, over) in [("stop", true), ("toolUse", nil), ("aborted", false), ("error", nil)] as [(String, Bool?)] {
        #expect(ConversationTurns.chat(inTail: try data([pi("Hi", stop)]), cut: false).turns.first?.over == over)
    }
    let codex: [[String: Any]] = [
        [
            "type": "response_item", "timestamp": at(1),
            "payload": [
                "type": "message", "role": "assistant", "content": [["type": "output_text", "text": "Done."]]
            ]
        ],
        ["type": "event_msg", "timestamp": at(2), "payload": ["type": "task_complete", "turn_id": "t"]]
    ]
    #expect(ConversationTurns.chat(inTail: try data(codex), cut: false).turns.map(\.over) == [true])
}

/// Where the agent was stopped: amid its words, at work, or before anything came of the message. What it says once
/// woken is an answer of its own.
@Test func whereTheAgentWasStoppedIsNoted() throws {
    let stop = "[Request interrupted by user]"
    let claude =
        [
            asked("Look", 1), said("The first", 2, stop: ""), asked(stop, 3), said("It ended.", 4, stop: "end_turn"),
            asked("Go on", 5)
        ] + ran("a", 6) + [
            asked("[Request interrupted by user for tool use]", 7), asked("Again", 8), asked(stop, 9), asked("Now", 10)
        ]
    let turns = ConversationTurns.chat(inTail: try data(claude), cut: false).turns
    #expect(turns.map(\.text) == ["Look", "The first", "It ended.", "Go on", "Ran 1 command", "Again", "Now"])
    #expect(turns.map(\.over) == [nil, false, true, nil, false, false, nil])
    let codex: [[String: Any]] = [
        [
            "type": "response_item", "timestamp": at(1),
            "payload": ["type": "message", "role": "user", "content": [["type": "input_text", "text": "Look"]]]
        ],
        ["type": "event_msg", "timestamp": at(2), "payload": ["type": "turn_aborted", "turn_id": "t"]]
    ]
    #expect(ConversationTurns.chat(inTail: try data(codex), cut: false).turns.map(\.over) == [false])
}
