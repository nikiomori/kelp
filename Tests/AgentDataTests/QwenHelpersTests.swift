import Core
import Foundation
import Testing

@testable import AgentData

// The agents that Qwen Code's start: what each was asked, how it went, and its own file.

private func at(_ second: Int) -> String { String(format: "2026-12-30T10:00:%02d.000Z", second) }
private func line(
    _ type: String, _ parts: [[String: Any]], _ second: Int, _ more: [String: Any] = [:]
) -> [String: Any] {
    ["type": type, "timestamp": at(second), "message": ["parts": parts]].merging(more) { $1 }
}
/// Its everyday tool, through which it calls the one that starts an agent.
private func call(_ id: String, _ name: String = "tool_call", _ sent: [String: Any]? = nil) -> [String: Any] {
    let asked: [String: Any] = ["description": "Look at " + id, "prompt": "Look closely", "subagent_type": "explore"]
    return ["functionCall": ["id": id, "name": name, "args": sent ?? ["name": "agent", "arguments": asked]]]
}
private func gave(_ id: String, _ status: String, _ words: String) -> [String: Any] {
    let shown = ["type": "task_execution", "subagentName": "explore", "status": status]
    return line(
        "tool_result", [["functionResponse": ["id": id, "response": ["output": words]]]], 2,
        ["toolCallResult": ["status": "success", "resultDisplay": shown]])
}
private func notice(_ id: String, _ status: String, _ result: String?, _ second: Int) -> [String: Any] {
    let words = """
        <task-notification>
        <task-id>explore-\(id)</task-id>
        <tool-use-id>\(id)</tool-use-id>
        <status>\(status)</status>
        <summary>Agent "Look at \(id)" \(status).</summary>\(result.map { "\n<result>\($0)</result>" } ?? "")
        </task-notification>
        """
    return line("user", [["text": words]], second, ["subtype": "notification"])
}

/// It works on after its call, whose turn is over by then, until a notice comes, unless the call waited for it.
@Test func aQwenChatNamesItsAgents() throws {
    let ids = ["done", "stopped", "failed", "at work", "waited", "ran out", "begun"]
    let launched = "Background agent launched successfully.\ntask_id: explore-it (internal ID)"
    let chat = try chatScratch("projects/-p/chats/id.jsonl")
    try ChatLines.data(
        [line("user", [["text": "Send some"]], 0), line("assistant", ids.map { call($0) }, 1)]
            + ids[..<4].map { gave($0, "background", launched) }
            + [
                gave("waited", "completed", "Nothing found."), gave("ran out", "failed", "It ran out of turns."),
                line("assistant", [["text": "They are at work."]], 3),
                notice("done", "completed", "a &lt; b &amp;&amp; c\nMore.", 5),
                line("assistant", [["text": "One is back."]], 6), notice("stopped", "cancelled", nil, 7),
                notice("failed", "failed", "Error: No model", 8)
            ]
    ).write(to: chat)
    let read = try readChat(chat), all = read.turns.flatMap { $0.steps ?? [] }.flatMap { $0.helpers ?? [] }
    #expect(all.map(\.id) == ids[..<6].map { "explore-" + $0 } + ["begun 0"])
    #expect(all.map(\.task) == ids.map { "Look at " + $0 } && all.allSatisfy { $0.kind == "explore" })
    #expect(all.map(\.ended) == [5, 7, 8, nil, 2, 2, nil].map { $0.flatMap { JSONL.date(at($0)) } })
    #expect(all.map(\.failed) == [nil, true, true, nil, nil, true, nil])
    let words = ["a < b && c", nil, "Error: No model", nil, "Nothing found.", "It ran out of turns.", nil]
    #expect(all.map(\.report) == words)
    // What woke it is no message of the person's.
    #expect(read.turns.map(\.role) == [.user, .did, .agent])
    #expect(read.turns.last?.text == "They are at work.\n\nOne is back.")
}

@Test func aQwenAgentHasAJournal() throws {
    let chat = try chatScratch("projects/-p/chats/id.jsonl"), folder = chat.deletingLastPathComponent().path
    let own = try #require(SubagentTranscript.file(parent: chat, id: "explore-functions.agent:0"))
    // Qwen Code's own name for it, whatever its model calls a call by. No id leads out of the folder.
    let agents = folder.dropLast("chats".count) + "subagents/id/agent-"
    #expect(own.path == agents + "explore-functions_agent_0.jsonl")
    #expect(SubagentTranscript.file(parent: chat, id: "../../a")?.path == agents + "______a.jsonl")
    #expect(SubagentTranscript.file(parent: chat, id: "") == nil)
    #expect(try SubagentTranscript.lastStep(own) == nil)

    try FileManager.default.createDirectory(at: own.deletingLastPathComponent(), withIntermediateDirectories: true)
    let its = ["isSidechain": true]
    try ChatLines.data([
        line("user", [["text": "Look closely"]], 1, its), line("assistant", [["text": "I look."]], 2, its),
        line("assistant", [call("a", "read_file", ["file_path": "/p/A.swift"])], 3, its),
        line("assistant", [call("b", "run_shell_command", ["command": "swift test\nls"])], 4, its),
        line("assistant", [["text": "They pass."]], 5, its)
    ]).write(to: own)
    try Data(#"{"agentType":"explore","description":"Look at the tests"}"#.utf8)
        .write(to: own.deletingPathExtension().appendingPathExtension("meta.json"))
    let journal = try SubagentTranscript.journal(own)
    #expect(journal.kind == "explore" && journal.task == "Look at the tests" && journal.told == "Look closely")
    #expect(
        journal.steps.map(\.tool) == ["Read", "Bash"] && journal.steps.map(\.detail) == ["/p/A.swift", "swift test"])
    #expect(journal.report == "They pass." && SubagentTranscript.lastStep(own)?.detail == "swift test")
    #expect(SubagentTranscript.task(own) == "Look at the tests")
}
