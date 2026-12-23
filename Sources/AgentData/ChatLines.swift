import Core
import Foundation

/// The lines of a conversation as Kelp's readers know them. Grok's updates and Antigravity's rows are rewritten as
/// pi's messages, so whatever reads a pi chat (the chat view, a step's output, the phone) reads theirs too.
public enum ChatLines {
    /// Returns the end of the conversation in `url`, and whether that is all of it. A file is read by its last `count`
    /// bytes. nil when there is no such file. `slim` leaves out the pictures' bytes.
    public static func read(_ url: URL, count: Int, slim: Bool = false) -> (data: Data, whole: Bool)? {
        if url.pathExtension == "db" { return AntigravityChat.read(url, count: count) }
        guard var tail = Data(tail: count, of: url) else { return nil }
        let whole = tail.count < count
        if !whole { tail = tail.firstIndex(of: 10).map { tail[($0 + 1)...] } ?? Data() }
        if slim { tail = ChatTail.withoutPictures(tail) }
        guard UsageFormat.grok.reads(url) else { return (tail, whole) }
        let summary = url.deletingLastPathComponent().appendingPathComponent("summary.json")
        return (GrokChat.messages(tail, summary: FileManager.default.contents(atPath: summary.path)), whole)
    }

    /// The same for Grok's updates that were read elsewhere (for a remote project, on its host).
    public static func grok(_ data: Data) -> Data { GrokChat.messages(data) }

    /// The names of pi's tools for what these agents call theirs.
    static let tools = [
        // Grok
        "read_file": "read", "run_terminal_command": "bash", "search_replace": "edit", "list_dir": "ls",
        "web_fetch": "web_extract", "WebSearch": "web_search", "XSearch": "web_search", "todo_write": "todo",
        // Antigravity
        "view_file": "read", "run_command": "bash", "edit_file": "edit", "write_file": "write",
        "write_to_file": "write", "grep_search": "grep", "find_by_name": "find", "search_web": "web_search",
        "read_url_content": "web_extract", "invoke_subagent": "task", "update_steps": "todo"
    ]
    /// The names of pi's arguments for theirs.
    private static let arguments = [
        "target_file": "path", "file_path": "path", "target_directory": "path", "description": "title",
        "Path": "path", "AbsolutePath": "path", "TargetFile": "path", "DirectoryPath": "path",
        "CommandLine": "command", "Cwd": "cwd", "Query": "pattern", "Pattern": "pattern", "Url": "url",
        "toolSummary": "title", "Role": "title"
    ]

    static func call(_ id: String, _ name: String, _ sent: [String: Any]) -> [String: Any] {
        let named = sent.map { (arguments[$0.key] ?? $0.key, $0.value) }
        return [
            "type": "toolCall", "id": id, "name": tools[name] ?? name,
            "arguments": Dictionary(named) { first, _ in first }
        ]
    }

    static func result(_ id: String, _ content: [[String: Any]], diff: [String], failed: Bool) -> [String: Any] {
        [
            "role": "toolResult", "toolCallId": id, "content": content, "isError": failed,
            "details": ["diff": diff.joined(separator: "\n")]
        ]
    }

    static func text(_ words: String) -> [String: Any] { ["type": "text", "text": words] }

    static func message(_ message: [String: Any], at: Date) -> [String: Any] {
        let time = at.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        return ["type": "message", "timestamp": time, "message": message]
    }

    /// Slashes stay as they are: a picture's base64 is full of them, and it is found by its bytes.
    static func data(_ entries: [[String: Any]]) -> Data {
        var out = Data()
        for entry in entries where JSONSerialization.isValidJSONObject(entry) {
            let line = probe("rewriting", "a chat's line") {
                try JSONSerialization.data(withJSONObject: entry, options: .withoutEscapingSlashes)
            }
            guard let line else { continue }
            out += line
            out.append(10)
        }
        return out
    }
}

/// Grok's `updates.jsonl`: each line is one update of its session, a whole prompt, thought or answer, a call, or what
/// became of a call.
enum GrokChat {
    static func messages(_ data: Data, summary: Data? = nil) -> Data {
        var out: [[String: Any]] = [], calls: [String: Int] = [:], prompting = false
        for line in JSONL.lines(data) {
            // Most lines are its hooks', and long: they are told by their bytes.
            guard line.range(of: hook) == nil, let entry = JSONL.object(line),
                let params = entry["params"] as? [String: Any], let update = params["update"] as? [String: Any]
            else { continue }
            let meta = params["_meta"] as? [String: Any], own = update["_meta"] as? [String: Any]
            let seconds = (meta?["agentTimestampMs"] as? NSNumber).map { $0.doubleValue / 1000 }
            let at = Date(timeIntervalSince1970: seconds ?? (entry["timestamp"] as? NSNumber)?.doubleValue ?? 0)
            let block = update["content"] as? [String: Any], words = block?["text"] as? String ?? ""
            let kind = update["sessionUpdate"] as? String
            defer { prompting = kind == "user_message_chunk" }
            switch kind {
            case "user_message_chunk":
                guard own?["syntheticPrompt"] as? Bool != true, own?["hideFromScrollback"] as? Bool != true, let block
                else { continue }
                if let model = own?["modelId"] as? String, !prompting {
                    out.append(["type": "model_change", "modelId": model])
                }
                // A prompt's pictures are updates of their own.
                if prompting, let last = out.last?["message"] as? [String: Any], last["role"] as? String == "user",
                    let content = last["content"] as? [[String: Any]]
                {
                    out[out.count - 1]["message"] = ["role": "user", "content": content + [block]]
                } else {
                    out.append(ChatLines.message(["role": "user", "content": [block]], at: at))
                }
            case "agent_thought_chunk":
                out.append(say(["type": "thinking", "thinking": words], at))
            case "agent_message_chunk":
                out.append(say(ChatLines.text(words), at))
            case "tool_call":
                guard let id = update["toolCallId"] as? String, calls[id] == nil else { continue }
                calls[id] = out.count
                out.append(say(call(id, update), at))
            case "tool_call_update":
                guard let id = update["toolCallId"] as? String, let status = update["status"] as? String,
                    ["completed", "failed"].contains(status)
                else { continue }
                let output = update["rawOutput"] as? [String: Any]
                // What it searched the web for comes with what it found.
                if let query = (output?["action"] as? [String: Any])?["query"] as? String, let index = calls[id] {
                    let before = out[index]
                    out[index] = say(ChatLines.call(id, "WebSearch", ["query": query]), at)
                    out[index]["timestamp"] = before["timestamp"]
                }
                out.append(ChatLines.message(result(id, update, output, failed: status == "failed"), at: at))
            default: break
            }
        }
        if let summary = summary.flatMap(JSONL.object) {
            if let model = summary["current_model_id"] as? String {
                out.append(["type": "model_change", "modelId": model])
            }
            if let effort = summary["reasoning_effort"] as? String {
                out.append(["type": "thinking_level_change", "thinkingLevel": effort])
            }
        }
        return ChatLines.data(out)
    }

    private static let hook = Data(#""sessionUpdate":"hook_execution""#.utf8)

    private static func say(_ block: [String: Any], _ at: Date) -> [String: Any] {
        ChatLines.message(["role": "assistant", "content": [block]], at: at)
    }

    private static func call(_ id: String, _ update: [String: Any]) -> [String: Any] {
        let sent = update["rawInput"] as? [String: Any] ?? [:]
        let tool = (update["_meta"] as? [String: Any])?["x.ai/tool"] as? [String: Any]
        let name = tool?["name"] as? String ?? sent["variant"] as? String ?? update["title"] as? String ?? "tool"
        // An MCP server's tool is called through one of its own.
        if name == "use_tool", let inner = sent["tool_name"] as? String {
            return ChatLines.call(id, inner, sent["tool_input"] as? [String: Any] ?? [:])
        }
        return ChatLines.call(id, name, sent)
    }

    private static func result(
        _ id: String, _ update: [String: Any], _ output: [String: Any]?, failed: Bool
    ) -> [String: Any] {
        let content = update["content"] as? [[String: Any]] ?? []
        let blocks = content.compactMap { $0["content"] as? [String: Any] }
        let diff = content.filter { $0["type"] as? String == "diff" }.flatMap {
            changed(from: $0["oldText"] as? String ?? "", to: $0["newText"] as? String ?? "")
        }
        let code = (output?["exit_code"] as? NSNumber)?.intValue ?? 0
        return ChatLines.result(
            id, blocks, diff: diff, failed: failed || output?["type"] as? String == "Bash" && code != 0)
    }

    /// The lines that differ, as pi has them: a sign, a number and the line.
    static func changed(from old: String, to new: String) -> [String] {
        func lines(_ text: String) -> [Substring] {
            text.isEmpty ? [] : text.split(separator: "\n", omittingEmptySubsequences: false)
        }
        var before = lines(old)[...], after = lines(new)[...], out: [String] = []
        while let first = before.first, first == after.first {
            before.removeFirst()
            after.removeFirst()
        }
        while let last = before.last, last == after.last {
            before.removeLast()
            after.removeLast()
        }
        // Limit: lines that stayed between two changed ones count as changed.
        for (index, line) in zip(before.indices, before) { out.append("-\(index + 1) \(line)") }
        for (index, line) in zip(after.indices, after) { out.append("+\(index + 1) \(line)") }
        return out
    }
}
