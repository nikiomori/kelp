import Core
import Foundation
import Testing

@testable import AgentData

// What Grok's file says of the agents it starts, of its list and its goal, and an agent's own file.

private let began = Date(timeIntervalSince1970: 1_797_947_321)
private func id(_ number: Int) -> String { String(format: "01a2c547-30d7-7e22-b739-%012d", number) }
private func text(_ words: String) -> [String: Any] { ["type": "text", "text": words] }
private func said(_ kind: String, _ words: String) -> [String: Any] {
    ["sessionUpdate": kind, "content": text(words)]
}
private func call(_ id: String, _ name: String, _ sent: [String: Any]) -> [String: Any] {
    ["sessionUpdate": "tool_call", "toolCallId": id, "rawInput": sent, "_meta": ["x.ai/tool": ["name": name]]]
}
private func start(_ task: String, call id: String? = nil) -> [String: Any] {
    call(id ?? task, "spawn_subagent", ["description": task, "prompt": "Look closely"])
}
private func result(_ id: String, _ words: String, _ status: String = "completed") -> [String: Any] {
    [
        "sessionUpdate": "tool_call_update", "toolCallId": id, "status": status,
        "content": [["type": "content", "content": text(words)]]
    ]
}
private func behind(_ agent: Int) -> String {
    "Subagent started in background.\nsubagent_id: \(id(agent))\n\nWhen you need its result, ask for it."
}
private func spawned(_ agent: Int, _ task: String) -> [String: Any] {
    ["sessionUpdate": "subagent_spawned", "subagent_id": id(agent), "description": task]
}
private func finished(_ agent: Int, _ status: String, _ more: [String: Any]) -> [String: Any] {
    ["sessionUpdate": "subagent_finished", "subagent_id": id(agent), "status": status].merging(more) { $1 }
}

/// A chat with these updates a second apart. `answers` says which answer an update is a part of.
private func write(_ updates: [[String: Any]], answers: [Int: Int] = [:], to url: URL) throws {
    let lines = updates.enumerated().map { index, update -> [String: Any] in
        let at = 1_797_947_321_000 + index * 1000
        let meta = ["agentTimestampMs": at, "streamStartMs": answers[index] ?? at]
        return ["method": "session/update", "params": ["update": update, "_meta": meta]]
    }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try ChatLines.data(lines).write(to: url)
}
private func read(
    _ updates: [[String: Any]], answers: [Int: Int] = [:]
) throws -> SessionConversation.Conversation {
    let url = try chatScratch("sessions/%2Fp/id/updates.jsonl")
    try write(updates, answers: answers, to: url)
    return try readChat(url)
}

/// It names an agent only as it starts and as it ends. Which call an agent is of, its task says until the call's result
/// does.
@Test func aGrokChatNamesItsAgents() throws {
    let error = """
        Session error: Internal error: {
          "message": "Unauthorized (401): a wrong key\\n\\n  Model:     grok-4.7", "http_status": 401
        }
        """
    let chat = try read([
        said("user_message_chunk", "Send some"), start("Read"), start("Write"), start("Same", call: "a"),
        start("Same", call: "b"), start("Fail"), start("Stop"), start("Refused"), start("Begun"),
        result("Read", behind(1)), spawned(1, "Read"), spawned(2, "Write"), result("Write", behind(2)),
        result("a", behind(3)), spawned(3, "Same"), spawned(4, "Same"), spawned(5, "Fail"), spawned(6, "Stop"),
        spawned(7, "goal plan writer"),   // that nothing in the chat started
        result("Refused", "User rejected the execution for tool `spawn_subagent`", "failed"),
        finished(4, "completed", ["output": "**Nothing** found.\n\nMore."]), result("b", "Nothing. subagent_id: x"),
        finished(5, "failed", ["error": error]), result("Fail", "Tool `spawn_subagent` failed", "failed"),
        finished(6, "cancelled", ["error": "Subagent was cancelled"]), finished(7, "completed", ["output": "A plan."]),
        call("c", "get_command_or_subagent_output", ["task_ids": [id(1)]]),
        call("d", "wait_commands_or_subagents", ["task_ids": [id(1)]]),
        said("agent_message_chunk", "They are at work."), finished(1, "completed", ["output": "All read."]),
        start("Refused", call: "again"), spawned(8, "Refused")
    ])
    // Waiting for one is no work.
    #expect(chat.turns.map(\.text) == ["Send some", "Started 8 agents", "They are at work.", "Started 1 agent"])
    let all = chat.turns.flatMap { $0.steps ?? [] }.flatMap { $0.helpers ?? [] }
    #expect(all.map(\.task) == ["Read", "Write", "Same", "Same", "Fail", "Stop", "Refused", "Begun", "Refused"])
    #expect(all.map(\.id) == (1...6).map(id) + ["Refused 0", "Begun 0", id(8)])
    let ends = [29, nil, nil, 20, 22, 24, 19, nil, nil].map { $0.map { began.addingTimeInterval($0) } }
    #expect(all.map(\.ended) == ends)
    #expect(all.map { $0.failed == true } == [false, false, false, false, true, true, true, false, false])
    let refused = "User rejected the execution for tool `spawn_subagent`"
    let reports = [
        "All read.", nil, nil, "**Nothing** found.", "Unauthorized (401): a wrong key", "Subagent was cancelled",
        refused, nil, nil
    ]
    #expect(all.map(\.report) == reports)
}

/// An agent's end wakes Grok with words that it hides. What it says then has a time and buttons of its own.
@Test func whatGrokSaysOnceItIsWokenIsAnAnswerOfItsOwn() throws {
    let over: [String: Any] = ["sessionUpdate": "turn_completed", "stop_reason": "end_turn"]
    let woke = said("user_message_chunk", "The agent is done").merging(["_meta": ["hideFromScrollback": true]]) { $1 }
    let chat = try read([
        said("user_message_chunk", "Send one"), said("agent_message_chunk", "It's at work."), over, woke,
        said("agent_message_chunk", "It's done."), over
    ])
    #expect(chat.turns.map(\.text) == ["Send one", "It's at work.", "It's done."])
}

@Test func groksListIsItsPlan() throws {
    func step(_ words: String, _ status: String, isDropped: Bool = false) -> [String: Any] {
        ["content": words, "status": status].merging(isDropped ? ["_meta": ["cancelled": true]] : [:]) { $1 }
    }
    let sent: [String: Any] = ["merge": true, "todos": [["id": "2", "status": "in_progress"]]]
    func list(_ entries: [[String: Any]]) throws -> SessionConversation.Conversation {
        try read([
            said("user_message_chunk", "Go"), call("a", "todo_write", sent), result("a", ""),
            ["sessionUpdate": "plan", "entries": entries], said("agent_message_chunk", "I go.")
        ])
    }
    let chat = try list([
        step("Read", "completed"), step("Free", "in_progress"), step("Ask", "completed", isDropped: true),
        step("Test", "pending")
    ])
    #expect(chat.aims?.steps.items == [.init("Read", .done), .init("Free", .now), .init("Test", .todo)])
    #expect(chat.turns.map(\.role) == [.user, .agent])   // no work of its own
    #expect(try list([step("Read", "completed")]).aims == nil)
}

@Test(arguments: ["active", "user_paused", "budget_limited", "interrupted", "cleared", "complete"])
func groksGoalStandsUntilItIsMet(status: String) throws {
    let goal = try read([
        said("user_message_chunk", "Go"),
        ["sessionUpdate": "goal_updated", "objective": "Make it pass", "status": "active", "tokens_used": 1],
        [
            "sessionUpdate": "goal_updated", "objective": status == "cleared" ? "" : "Make it pass",
            "status": status, "tokens_used": 1200, "elapsed_ms": 65_000
        ]
    ]).aims?.goal
    let expected: ChatAims.Goal? =
        switch status {
        case "active": .init("Make it pass", since: began.addingTimeInterval(2 - 65), tokens: 1200)
        case "cleared", "complete": nil
        default: .init("Make it pass", paused: 65, tokens: 1200)
        }
    #expect(goal == expected)
}

/// What the user typed to give it one is in no message of its file, only the goal, which that tells of again and again.
@Test func aGoalOfGroksStandsAsItWasTyped() throws {
    func goal(_ id: String, _ words: String, _ event: String = "goal_created") -> [String: Any] {
        ["sessionUpdate": "goal_updated", "goal_id": id, "objective": words, "status": "active", "last_event": event]
    }
    let told = "<system-reminder>\nA goal has been set: Make it pass\n</system-reminder>"
    let chat = try read([
        goal("a", "Make it pass"), goal("a", "Make it pass"), said("user_message_chunk", told),
        said("agent_message_chunk", "I look."), goal("a", "Make it pass", "goal_resumed"),
        goal("b", "Make it fast"), said("agent_message_chunk", "It is.")
    ])
    #expect(chat.turns.map(\.text) == ["/goal Make it pass", "I look.", "/goal Make it fast", "It is."])
    #expect(chat.aims?.goal?.text == "Make it fast")
}

/// The end of an agent stands amid an answer that is still being said.
@Test func anAnswerThatGrokPartsIsOne() throws {
    let updates = [
        said("user_message_chunk", "Go"), start("Read"), result("Read", behind(1)),
        said("agent_message_chunk", "It is **ha"), finished(1, "completed", ["output": "All read."]),
        said("agent_message_chunk", "lf** done."), said("agent_message_chunk", "More.")
    ]
    #expect(try read(updates, answers: [3: 1, 5: 1]).turns.last?.text == "It is **half** done.\n\nMore.")
    // A step parts it into two.
    let parted = updates[..<4] + [call("b", "read_file", ["file_path": "/p/a"])] + updates[5...]
    #expect(try read(Array(parted), answers: [3: 1, 5: 1]).turns.last?.text == "lf** done.\n\nMore.")
    // So with a thought, which stands at the work before it. What it says next is no part of it.
    let thinks = [said("agent_thought_chunk", "The slot "), updates[4], said("agent_thought_chunk", "first.")]
    let turns = try read(updates[..<3] + thinks + updates[6...], answers: [3: 1, 5: 1, 6: 1]).turns
    #expect(turns.map { $0.thought?.text } == [nil, "The slot first.", nil] && turns.last?.text == "More.")
}

@Test func aGrokAgentHasAJournal() throws {
    let chat = try chatScratch("sessions/%2Fp/id/updates.jsonl"), folder = chat.deletingLastPathComponent()
    let sessions = folder.deletingLastPathComponent().deletingLastPathComponent()
    let own = sessions.appendingPathComponent("%2Fits%2Ftree/\(id(1))/updates.jsonl")   // in a tree of its own
    try write([said("user_message_chunk", "Send one")], to: chat)
    try write(
        [
            said("user_message_chunk", "# Task\nLook at the tests"),
            call("a", "read_file", ["file_path": "/p/A.swift"]), result("a", "x"),
            call("b", "run_terminal_command", ["command": "swift test\nls"]), result("b", "ok"),
            said("agent_message_chunk", "They pass.")
        ], to: own)
    #expect(SubagentTranscript.helperFile(parent: chat, id: id(1))?.standardizedFileURL == own.standardizedFileURL)
    #expect(SubagentTranscript.helperFile(parent: chat, id: "../%2Fp/id") == nil)

    let journal = try SubagentTranscript.journal(own)
    #expect(journal.task == "Look at the tests" && journal.told == "# Task\nLook at the tests")
    #expect(journal.steps.map(\.detail) == ["/p/A.swift", "swift test"] && journal.report == "They pass.")
    #expect(SubagentTranscript.lastStep(own)?.detail == "swift test")
}

/// The chat of a Grok that was started by hand is the newest of its folder's, and its agents' are among those.
@Test func anAgentsChatIsNotItsGroks() throws {
    let root = try chatScratch("sessions/x").deletingLastPathComponent()
    let files = ["main", "subagent"].map { root.appendingPathComponent("%2Fno%20such/\($0)/updates.jsonl") }
    for (file, kind) in zip(files, ["main", "subagent"]) {
        try write([said("user_message_chunk", kind)], to: file)
        try Data(#"{"session_kind":"\#(kind)"}"#.utf8)
            .write(to: file.deletingLastPathComponent().appendingPathComponent("summary.json"))
    }
    try FileManager.default.setAttributes(
        [.modificationDate: Date(timeIntervalSinceNow: -5)], ofItemAtPath: files[0].path)
    let newest = PiHistory.newestGrok(cwd: "/no such", since: Date(timeIntervalSinceNow: -60), root: root)
    #expect(newest?.deletingLastPathComponent().lastPathComponent == "main")
}
