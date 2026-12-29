import Foundation

extension SessionHook {
    /// The tools Qwen Code names otherwise, and Codex's question, by Claude Code's names, which the rest of Kelp reads.
    private static let names = [
        "run_shell_command": "Bash", "read_file": "Read", "write_file": "Write", "edit": "Edit",
        "notebook_edit": "NotebookEdit", "grep_search": "Grep", "glob": "Glob", "web_fetch": "WebFetch",
        "web_search": "WebSearch", "todo_write": "TodoWrite", "agent": "Agent", "skill": "Skill",
        "enter_worktree": "EnterWorktree", "exit_worktree": "ExitWorktree", "exit_plan_mode": PlanAsk.tool,
        "ask_user_question": "AskUserQuestion", "request_user_input": "AskUserQuestion"
    ]

    /// A hook's payload as Claude Code would have written it: the tool's name, what came of a command, and which
    /// subagents are at work. One of another agent's stays as it is.
    public static func inClaudesWords(_ payload: JSONValue) -> JSONValue {
        guard case .object(var fields) = payload else { return payload }
        if let tasks = payload["background_tasks"]?.array {
            fields["background_tasks"] = .array(tasks.compactMap(atWork))
            return .object(fields)
        }
        guard let name = payload["tool_name"]?.string.flatMap({ names[$0] }),
            payload["tool_input"]?["details"] == nil   // Kelp's own plugins say theirs in full
        else { return payload }
        fields["tool_name"] = .string(name)
        if let said = payload["tool_response"]?["llmContent"]?.string {
            var response: [String: JSONValue] = ["stdout": payload["tool_response"]?["returnDisplay"] ?? .null]
            if payload["tool_input"]?["is_background"]?.bool == true, let id = said.firstMatch(of: /\nid: (\S+)/)?.1 {
                response["backgroundTaskId"] = .string(String(id))
            }
            fields["tool_response"] = .object(response)
        }
        // "Directory: …\nOutput (stdout and stderr combined): …\nExecution Error: …\nExit Code: 3\nSignal: …"
        let failed = /(?s)\nOutput[^:]*: (.*)\nExecution Error: .*?\nExit Code: (\d+)\n/
        if let found = payload["error"]?.string?.firstMatch(of: failed) {
            fields["error"] = .string("Exit code \(found.2)\n\(found.1)")
        }
        return .object(fields)
    }

    /// Qwen Code lists its subagents alone, so with no type, and also those that are over.
    private static func atWork(_ task: JSONValue) -> JSONValue? {
        guard case .object(var fields) = task, fields["type"] == nil, fields["agent_type"] != nil else { return task }
        fields["type"] = "subagent"
        return fields["status"] == "running" ? .object(fields) : nil
    }

    /// The agent's own question, as the tool that asks it starts: what a permission's hook tells of one.
    public static func question(of payload: JSONValue) -> JSONValue? {
        guard payload["hook_event_name"]?.string == "PreToolUse",
            payload["tool_name"]?.string == "AskUserQuestion"
        else { return nil }
        return ask(of: payload)
    }
}
