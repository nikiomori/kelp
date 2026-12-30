import Core
import Foundation
import Testing

@testable import AgentData

// A chat's goal and plan, as each agent's file keeps them.

private let start = Date(timeIntervalSince1970: 1_798_000_000)

private func aims(_ lines: [[String: Any]]) throws -> ChatAims? {
    let data = try lines.enumerated().map { index, line in
        let at = (start + Double(index)).formatted(.iso8601)
        return try JSONSerialization.data(withJSONObject: line.merging(["timestamp": at]) { old, _ in old })
            + Data("\n".utf8)
    }
    return ConversationTurns.chat(inTail: Data(data.joined()), cut: false).aims
}
private func call(_ name: String, _ input: [String: Any], id: String = "t") -> [String: Any] {
    [
        "type": "assistant",
        "message": [
            "role": "assistant", "content": [["type": "tool_use", "id": id, "name": name, "input": input]]
        ]
    ]
}
private func made(_ call: String, _ id: String) -> [String: Any] {
    [
        "type": "user", "toolUseResult": ["task": ["id": id, "subject": "x"]],
        "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": call, "content": "ok"]]]
    ]
}
private func attached(_ type: String, _ fields: [String: Any]) -> [String: Any] {
    ["type": "attachment", "attachment": fields.merging(["type": type]) { old, _ in old }]
}
private func marks(_ aims: ChatAims?) -> [String] {
    aims?.steps.items.map { ["done": "✓ ", "now": "• ", "todo": "○ "][$0.state.rawValue, default: ""] + $0.text } ?? []
}

@Test func claudesTaskListIsAPlan() throws {
    let list = [
        call("TaskCreate", ["subject": "Find it", "activeForm": "Finding it"], id: "a"), made("a", "1"),
        call("TaskCreate", ["subject": "Fix it"], id: "b"), made("b", "2"),
        call("TaskUpdate", ["taskId": "1", "status": "in_progress"])
    ]
    #expect(marks(try aims(list)) == ["• Finding it", "○ Fix it"])
    let on = list + [call("TaskUpdate", ["taskId": "1", "status": "completed"])]
    #expect(marks(try aims(on)) == ["✓ Find it", "○ Fix it"])
    #expect(marks(try aims(on + [call("TaskUpdate", ["taskId": "1", "status": "deleted"])])) == ["○ Fix it"])
    let over = on + [call("TaskUpdate", ["taskId": "2", "status": "completed"])]
    #expect(try aims(over) == nil)
    // The next list isn't added to the finished one.
    #expect(marks(try aims(over + [call("TaskCreate", ["subject": "Ship"], id: "c"), made("c", "3")])) == ["○ Ship"])
    // A reminder has the whole list, for a chat whose start isn't read.
    let reminder = attached(
        "task_reminder",
        ["content": [["id": "7", "subject": "Fix it", "activeForm": "Fixing it", "status": "in_progress"]]])
    #expect(marks(try aims([reminder])) == ["• Fixing it"])
    #expect(marks(try aims([reminder, attached("task_reminder", ["content": []])])) == ["• Fixing it"])
}

@Test func aListSentWholeIsAPlan() throws {
    let todos: [[String: Any]] = [
        ["content": "Find it", "activeForm": "Finding it", "status": "completed"],
        ["content": "Fix it", "activeForm": "Fixing it", "status": "in_progress"]
    ]
    #expect(marks(try aims([call("TodoWrite", ["todos": todos])])) == ["✓ Find it", "• Fixing it"])
    #expect(try aims([call("TodoWrite", ["todos": todos]), call("TodoWrite", ["todos": []])]) == nil)
    let codex: [String: Any] = [
        "type": "response_item",
        "payload": [
            "type": "function_call", "name": "update_plan", "call_id": "p",
            "arguments": #"{"plan":[{"step":"Find it","status":"completed"},{"step":"Fix it","status":"pending"}]}"#
        ]
    ]
    #expect(marks(try aims([codex])) == ["✓ Find it", "○ Fix it"])
}

@Test func claudesGoalLastsUntilItIsMet() throws {
    let set = attached("goal_status", ["condition": "Tests pass", "met": false, "sentinel": true])
    let again = attached("goal_status", ["condition": "Tests pass", "met": false, "reason": "Two fail"])
    let goal = try #require(try aims([set, again, again])?.goal)
    #expect(goal.text == "Tests pass" && goal.since == start)   // from when it was set
    let other = attached("goal_status", ["condition": "Docs read well", "met": false])
    #expect(try aims([set, other])?.goal?.since == start + 1)
    #expect(try aims([set, attached("goal_status", ["condition": "Tests pass", "met": true])]) == nil)
}

private func mode(_ mode: String, _ goal: [String: Any]? = nil) -> [String: Any] {
    ["type": "mode_change", "mode": mode, "data": goal.map { ["goal": $0] } ?? [:]]
}

@Test func ohMyPisGoalCountsTheTimeWorked() throws {
    let goal: [String: Any] = [
        "objective": "Uploads survive", "status": "active", "tokensUsed": 310_000, "timeUsedSeconds": 2520
    ]
    let on = try #require(try aims([mode("goal", goal)])?.goal)
    #expect(on == .init("Uploads survive", since: start - 2520, tokens: 310_000))
    #expect(try aims([mode("goal_paused", goal)])?.goal == .init("Uploads survive", paused: 2520, tokens: 310_000))
    for end in [mode("none"), mode("goal", goal.merging(["status": "complete"]) { $1 })] {
        #expect(try aims([mode("goal", goal), end]) == nil)
    }
}

@Test func ohMyPisPlanHasParts() throws {
    func todo(_ state: String, failed: Bool = false) -> [String: Any] {
        let phases: [[String: Any]] = [
            ["name": "Find", "tasks": [["content": "Read", "status": "completed"]]],
            [
                "name": "Fix",
                "tasks": [["content": "Write", "status": state], ["content": "Old idea", "status": "abandoned"]]
            ]
        ]
        return [
            "type": "message",
            "message": [
                "role": "toolResult", "toolName": "todo", "isError": failed, "content": [],
                "details": ["phases": phases]
            ]
        ]
    }
    let plan = try #require(try aims([todo("in_progress")]))
    #expect(plan.plan.map(\.name) == ["Find", "Fix"] && plan.plan.map(\.done) == [1, 0])
    #expect(marks(plan) == ["✓ Read", "• Write"])
    #expect(try aims([todo("in_progress"), todo("completed", failed: true)]) == plan)
    #expect(try aims([todo("in_progress"), todo("completed")]) == nil)
}

/// The other agents send the whole list with each call: Kilo Code and OpenCode, Crush, Qwen Code, Droid.
@Test(arguments: ["todowrite", "todos", "todo_write", "TodoWrite"]) func aListIsAPlanAsItIsSent(tool: String) throws {
    func sends(_ last: String, _ more: [String: Any] = [:]) -> [String: Any] {
        let list = [("Read", "completed"), ("Ask", "cancelled"), ("Write", last)].map {
            ["content": $0.0, "status": $0.1]
        }
        let call = ChatLines.call("t", tool, ["todos": list].merging(more) { $1 })
        return ChatLines.message(["role": "assistant", "content": [ChatLines.text("I go on."), call]], at: start)
    }
    #expect(marks(try aims([sends("in_progress")])) == ["✓ Read", "• Write"])
    #expect(try aims([sends("in_progress"), sends("completed")]) == nil)
    // Only what changes. The whole is told as it comes of the call.
    #expect(marks(try aims([sends("in_progress"), sends("completed", ["merge": true])])) == ["✓ Read", "• Write"])
}

/// A plan that is finished stays with the work it was finished in, also when the next one follows it.
@Test func aFinishedPlanStaysWithItsTurn() throws {
    func says(_ role: String, _ text: String) -> [String: Any] {
        ["type": role, "message": ["role": role, "content": [["type": "text", "text": text]]]]
    }
    func list(_ steps: KeyValuePairs<String, String>) -> [String: Any] {
        call("TodoWrite", ["todos": steps.map { ["content": $0.key, "status": $0.value] }])
    }
    func plans(_ lines: [[String: Any]]) throws -> [String] {
        let data = try lines.enumerated().map { index, line in
            let at = (start + Double(index)).formatted(.iso8601)
            return try JSONSerialization.data(withJSONObject: line.merging(["timestamp": at]) { old, _ in old })
                + Data("\n".utf8)
        }
        return ConversationTurns.chat(inTail: Data(data.joined()), cut: false).turns.map { turn in
            turn.role.rawValue + (turn.plan.map { ":" + $0.flatMap(\.items).map(\.text).joined(separator: ",") } ?? "")
        }
    }
    let run = call("Bash", ["command": "ls"], id: "r"), read = call("Read", ["file_path": "/a"], id: "s")
    let half = list(["Find": "completed", "Fix": "in_progress"]),
        whole = list(["Find": "completed", "Fix": "completed"])
    let turn = [says("user", "Go"), half, run]
    #expect(try plans(turn) == ["user", "did"])
    #expect(try plans(turn + [whole]) == ["user", "did:Find,Fix"])
    #expect(try plans(turn + [says("assistant", "It works."), whole]) == ["user", "did:Find,Fix", "agent"])
    #expect(try plans([says("user", "Go"), whole, read]) == ["user", "did:Find,Fix"])   // the work came after
    #expect(try plans([says("user", "Go"), whole, says("assistant", "Ok.")]) == ["user", "agent"])   // no work, no line
    let next = [says("assistant", "Done."), says("user", "And the next"), list(["Ship": "in_progress"]), read]
    #expect(try plans(turn + [whole] + next) == ["user", "did:Find,Fix", "agent", "user", "did"])
    #expect(
        try plans(turn + [whole] + next + [list(["Ship": "completed"])])
            == ["user", "did:Find,Fix", "agent", "user", "did:Ship"])
    // A reminder of an old list, all done, doesn't finish it once more.
    let reminder = attached("task_reminder", ["content": [["id": "7", "subject": "Fix it", "status": "completed"]]])
    #expect(try plans([says("user", "Go"), read, reminder]) == ["user", "did"])
}

/// Keeping a list isn't work done.
@Test func aTaskListIsNoStep() throws {
    let line = call("TaskUpdate", ["taskId": "1", "status": "completed"])
    let data = try JSONSerialization.data(withJSONObject: line) + Data("\n".utf8)
    #expect(ConversationTurns.chat(inTail: data, cut: false).turns.isEmpty)
}
