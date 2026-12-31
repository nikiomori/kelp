import Core
import Foundation
import Testing

@testable import AgentData

// The agents a chat's agent starts: what each was asked, and how the conversation says it went.

private func file(_ lines: [[String: Any]]) throws -> Data {
    try Data(
        lines.enumerated().map { index, line in
            let at = "2026-12-22T10:00:\(String(format: "%02d", index)).000Z"
            return try JSONSerialization.data(withJSONObject: line.merging(["timestamp": at]) { old, _ in old })
                + Data("\n".utf8)
        }.joined())
}
private func helpers(_ lines: [[String: Any]]) throws -> [SessionConversation.Helper] {
    ConversationTurns.chat(inTail: try file(lines), cut: false).turns.flatMap { $0.steps ?? [] }
        .flatMap { $0.helpers ?? [] }
}

private func says(_ content: Any) -> [String: Any] { ["type": "user", "message": ["role": "user", "content": content]] }
private var asked: [[String: Any]] {
    [
        says("Go"),
        [
            "type": "assistant",
            "message": [
                "role": "assistant", "id": "m",
                "content": [
                    [
                        "type": "tool_use", "id": "t1", "name": "Agent",
                        "input": ["description": "Review it", "prompt": "Look", "subagent_type": "reviewer"]
                    ]
                ]
            ]
        ]
    ]
}
private func result(_ detail: [String: Any]?, failed: Bool = false) -> [String: Any] {
    var line = says([["type": "tool_result", "tool_use_id": "t1", "content": "x", "is_error": failed]])
    line["toolUseResult"] = detail
    return line
}
private func notice(_ status: String, id: String = "a1") -> String {
    "<task-notification>\n<task-id>\(id)</task-id>\n<status>\(status)</status>\n"
        + "<result># Report\n\nAll **good**.\nMore.</result>\n</task-notification>"
}
private var launched: [String: Any] { result(["status": "async_launched", "agentId": "a1"]) }

@Test func anAgentIsAtWorkUntilItsNoticeComes() throws {
    let before = try #require(helpers(asked + [launched]).first)
    #expect(before.id == "a1" && before.task == "Review it" && before.kind == "reviewer" && before.ended == nil)
    #expect(try helpers(asked).first?.id == "t1")   // its call hasn't told its id yet
    let queued: [String: Any] = [
        "type": "attachment", "attachment": ["type": "queued_command", "prompt": notice("completed")]
    ]
    for line in [says(notice("completed")), says([["type": "text", "text": notice("completed")]]), queued] {
        let after = try #require(helpers(asked + [launched, line]).first)
        #expect(after.ended == JSONL.date("2026-12-22T10:00:03.000Z") && after.failed == nil)
        #expect(after.report == "All **good**.")   // the first line that isn't a heading
    }
    #expect(try helpers(asked + [launched, says(notice("killed"))]).first?.failed == true)
    #expect(try helpers(asked + [launched, says(notice("completed", id: "b2"))]).first?.ended == nil)
}

@Test func anAgentWaitedForEndsWithItsCall() throws {
    let content = [["type": "text", "text": "Nothing found."]]
    let done = try #require(
        helpers(asked + [result(["status": "completed", "agentId": "a1", "content": content])]).first)
    #expect(done.id == "a1" && done.ended != nil && done.failed == nil && done.report == "Nothing found.")
    let failed = try #require(helpers(asked + [result(nil, failed: true)]).first)
    #expect(failed.ended != nil && failed.failed == true)
}

private func says(_ message: [String: Any]) -> [String: Any] { ["type": "message", "message": message] }
private func pi(result name: String, _ details: [String: Any], failed: Bool = false) -> [String: Any] {
    says([
        "role": "toolResult", "toolCallId": name == "task" ? "c" : "w", "toolName": name, "content": [],
        "isError": failed, "details": details
    ])
}
private var split: [[String: Any]] {
    [
        says(["role": "user", "content": "Go"]),
        says([
            "role": "assistant",
            "content": [
                [
                    "type": "toolCall", "id": "c", "name": "task",
                    "arguments": ["tasks": [["task": "# Target\nFind it\nEverywhere"], ["task": "Test it"]]]
                ]
            ]
        ])
    ]
}
private var started: [String: Any] {
    pi(
        result: "task",
        [
            "async": ["state": "running"],
            "progress": [
                ["id": "Finder", "agent": "scout", "status": "pending"],
                ["id": "Tester", "agent": "task", "status": "pending"]
            ]
        ])
}

/// oh-my-pi starts several with one call, and tells of their ends in three ways.
@Test func eachOfOhMyPisAgentsHasItsOwnEnd() throws {
    let begun = try helpers(split + [started])
    #expect(begun.map(\.id) == ["Finder", "Tester"] && begun.map(\.kind) == ["scout", "task"])
    #expect(begun.map(\.task) == ["Find it", "Test it"] && begun.allSatisfy { $0.ended == nil })

    let words = "<task-result id=\"Finder\" agent=\"scout\">\n<output>\nIt is in A.swift\n</output>\n</task-result>"
    let sent: [String: Any] = [
        "type": "custom_message", "customType": "async-result", "content": words,
        "details": ["jobs": [["type": "task", "jobId": "j", "agentId": "Finder", "status": "completed"]]]
    ]
    let one = try helpers(split + [started, sent])
    #expect(one.map { $0.ended != nil } == [true, false] && one.first?.report == "It is in A.swift")

    let waited = pi(
        result: "wait",
        [
            "jobs": [
                ["id": "Finder", "status": "running"],
                ["id": "Tester", "status": "failed", "errorText": "Ran out", "settledAtMs": 1_000_000.0]
            ]
        ])
    let two = try helpers(split + [started, waited])
    #expect(two.map(\.failed) == [nil, true] && two.last?.report == "Ran out" && two.first?.ended == nil)
    #expect(two.last?.ended == Date(timeIntervalSince1970: 1000))

    let over: [String: Any] = [
        "type": "custom", "customType": "job_result",
        "data": [
            "toolName": "task", "toolCallId": "c",
            "result": [
                "details": [
                    "progress": [["id": "Finder", "status": "completed"], ["id": "Tester", "status": "aborted"]]
                ]
            ]
        ]
    ]
    let all = try helpers(split + [started, over])
    #expect(all.allSatisfy { $0.ended != nil } && all.map(\.failed) == [nil, true])
}

@Test func agentsOfACallThatFailedAreOver() throws {
    let all = try helpers(split + [pi(result: "task", [:], failed: true)])
    #expect(all.count == 2 && all.allSatisfy { $0.ended != nil && $0.failed == true })
}

/// Of most agents the file says only that a call started another: its result ends that one, with its words.
@Test func anAgentWhoseCallWaitsEndsWithItsResult() throws {
    func asked(_ words: [String: Any]) -> [[String: Any]] {
        [
            says(["role": "user", "content": "Go"]),
            says(["role": "assistant", "content": [ChatLines.call("c", "agent", words)]])
        ]
    }
    func result(_ words: String, failed: Bool = false) -> [String: Any] {
        says(ChatLines.result("c", [ChatLines.text(words)], diff: [], failed: failed))
    }
    let named = asked(["description": "Review it", "prompt": "Look closely", "subagent_type": "reviewer"])
    let begun = try #require(helpers(named).first)
    #expect(begun.task == "Review it" && begun.kind == "reviewer" && begun.ended == nil)
    #expect(
        try helpers(asked(["prompt": "# Aim\nLook closely", "agent_type": "scout"])).map(\.task) == ["Look closely"])
    let done = try #require(helpers(named + [result("Nothing found.\nAt all.")]).first)
    #expect(done.ended != nil && done.failed == nil && done.report == "Nothing found.")
    let failed = try #require(helpers(named + [result("No such agent", failed: true)]).first)
    #expect(failed.ended != nil && failed.failed == true && failed.report == "No such agent")
}

@Test func aRunSaysHowManyAgentsItStarted() throws {
    let read = says([
        "role": "assistant",
        "content": [["type": "toolCall", "id": "r", "name": "read", "arguments": ["path": "a.swift"]]]
    ])
    let runs = try ConversationTurns.chat(inTail: file(split + [started, read, read] + split.dropFirst()), cut: false)
        .turns.dropFirst()
    // Each in its place, not counted in with the other steps.
    #expect(runs.map(\.text) == ["Started 2 agents", "Read 1 file", "Started 2 agents"])
}

/// The files oh-my-pi keeps of its agents: one for each, in a folder named as the chat's own file.
@Test func ohMyPisAgentHasAJournal() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let parent = home.appendingPathComponent("s.jsonl"), folder = home.appendingPathComponent("s")
    #expect(SubagentTranscript.helperFiles(parent: parent, since: .distantPast).isEmpty)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let call: (String, [String: Any]) -> [String: Any] = { ["type": "toolCall", "id": $0, "name": $0, "arguments": $1] }
    let url = try #require(SubagentTranscript.helperFile(parent: parent, id: "Finder"))
    try file([
        ["type": "session", "cwd": "/p"],
        ["type": "session_init", "agent": "scout", "task": "Complete assignment thoroughly:\n\n# Target\nFind it"],
        says([
            "role": "user",
            "content": [["type": "text", "text": "Complete assignment thoroughly:\n\nFind it, please"]]
        ]),
        says([
            "role": "assistant", "model": "claude-sonnet-5-6", "usage": ["totalTokens": 900],
            "content": [call("read", ["path": "A.swift"])]
        ]),
        says([
            "role": "assistant", "content": [["type": "text", "text": "It is in A.swift"], call("yield", [:])]
        ])
    ]).write(to: url)
    let journal = try SubagentTranscript.journal(url)
    #expect(journal.kind == "scout" && journal.task == "Find it" && journal.told == "Find it, please")
    #expect(journal.steps.map(\.tool) == ["Read"] && journal.steps.map(\.detail) == ["A.swift"])
    #expect(journal.model == "claude-sonnet-5-6" && journal.context == 900 && journal.report == "It is in A.swift")
    #expect(SubagentTranscript.helperFiles(parent: parent, since: .distantPast).keys.sorted() == ["Finder"])
    #expect(SubagentTranscript.helperFiles(parent: parent, since: .distantFuture).isEmpty)
    for id in ["../s", "", ".hidden", "a/b"] { #expect(SubagentTranscript.helperFile(parent: parent, id: id) == nil) }
}
