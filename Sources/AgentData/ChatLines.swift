import Core
import Foundation

/// The lines of a conversation as Kelp's readers know them. Grok's updates, Copilot's events, Muse's and fx's records,
/// Droid's and Qwen Code's lines, and Antigravity's, OpenCode's, Kilo's, Crush's, Cursor's, Hermes' and OpenBot's rows
/// are rewritten as pi's messages, so whatever reads a pi chat (the chat view, a step's output, the phone) reads
/// theirs.
public enum ChatLines {
    /// Returns the end of the conversation in `url`, and whether that is all of it. A file is read by its last `count`
    /// bytes. nil when there is no such file. `slim` leaves out the pictures' bytes.
    public static func read(_ url: URL, count: Int, slim: Bool = false) -> (data: Data, whole: Bool)? {
        if url.lastPathComponent == CrushChat.file { return CrushChat.read(url, count: count, slim: slim) }
        if url.lastPathComponent == HermesChat.file { return HermesChat.read(url, count: count, slim: slim) }
        if url.lastPathComponent == CursorChat.file { return CursorChat.read(url, count: count, slim: slim) }
        if url.lastPathComponent == OpenBot.file { return OpenBotChat.read(url, count: count) }
        if url.fragment != nil { return OpenCodeChat.read(url, count: count, slim: slim) }
        if url.pathExtension == "db" { return AntigravityChat.read(url, count: count) }
        let isMuse = url.lastPathComponent == MuseChat.file, count = isMuse ? count * MuseChat.rest : count
        guard var tail = Data(tail: count, of: url) else { return nil }
        var whole = tail.count < count
        if !whole { tail = tail.firstIndex(of: 10).map { tail[($0 + 1)...] } ?? Data() }
        if whole, UsageFormat.codex.reads(url) { (tail, whole) = CodexCopy.read(url, own: tail, count: count) }
        if isMuse { return (MuseChat.messages(tail, of: url, slim: slim), whole) }
        if url.lastPathComponent == FxChat.file { return (FxChat.messages(tail, of: url, slim: slim), whole) }
        if slim { tail = ChatTail.withoutPictures(tail) }
        if url.lastPathComponent == CopilotChat.file {
            return (CopilotChat.messages(tail, list: CopilotChat.list(beside: url)), whole)
        }
        if DroidChat.reads(url) {
            let settings = FileManager.default.contents(atPath: DroidChat.settings(url).path)
            return (DroidChat.messages(tail, settings: settings), whole)
        }
        if QwenChat.reads(url) { return (QwenChat.messages(tail, of: url), whole) }
        guard let mode = planMode(beside: url) else { return (tail, whole) }
        let summary = url.deletingLastPathComponent().appendingPathComponent("summary.json")
        let kept = [summary, mode].map { FileManager.default.contents(atPath: $0.path) }
        return (GrokChat.messages(tail, summary: kept[0], mode: kept[1]), whole)
    }

    /// Where Grok keeps whether it plans, which its chat's file says later or not at all. nil for any other chat.
    public static func planMode(beside url: URL) -> URL? {
        UsageFormat.grok.reads(url) ? url.deletingLastPathComponent().appendingPathComponent("plan_mode.json") : nil
    }

    /// Whether the file's lines are read as they are, so it can be read on as it grows (`ChatReading`).
    static func plain(_ url: URL) -> Bool {
        url.pathExtension == "jsonl" && url.fragment == nil
            && ![CopilotChat.file, MuseChat.file, FxChat.file].contains(url.lastPathComponent)
            && !DroidChat.reads(url) && !QwenChat.reads(url) && !UsageFormat.grok.reads(url)
    }

    /// The same for Grok's updates that were read elsewhere (for a remote project, on its host).
    /// Limit: what is kept beside them isn't read there: its model, its effort and whether it plans.
    public static func grok(_ data: Data) -> Data { GrokChat.messages(data) }

    /// The names of pi's tools for what these agents call theirs.
    static let tools = [
        // Grok
        "read_file": "read", "run_terminal_command": "bash", "search_replace": "edit", "list_dir": "ls",
        "web_fetch": "web_extract", "WebSearch": "web_search", "XSearch": "web_search", "todo_write": "todo",
        "spawn_subagent": "task", "get_command_or_subagent_output": "wait", "wait_commands_or_subagents": "wait",
        // Antigravity
        "view_file": "read", "run_command": "bash", "edit_file": "edit", "write_file": "write",
        "write_to_file": "write", "grep_search": "grep", "find_by_name": "find", "search_web": "web_search",
        "read_url_content": "web_extract", "invoke_subagent": "task", "update_steps": "todo",
        // Copilot and OpenCode
        "view": "read", "create": "write", "rg": "grep", "apply_patch": "edit", "shell": "bash",
        "webfetch": "web_extract", "websearch": "web_search", "todowrite": "todo", "subagent": "task",
        // Droid and Qwen Code
        "Execute": "bash", "Create": "write", "ApplyPatch": "edit", "LS": "ls", "FetchUrl": "web_extract",
        "Task": "task", "TodoWrite": "todo", "run_shell_command": "bash", "list_directory": "ls", "agent": "task",
        // Crush
        "multiedit": "edit", "fetch": "web_extract", "agentic_fetch": "web_extract", "todos": "todo",
        "agent_dispatch": "task",
        // Cursor
        "Shell": "bash", "StrReplace": "edit", "WebFetch": "web_extract",
        // Muse and fx
        "write_todos": "todo", "subagent_spawn": "task", "glob_files": "find", "grep_files": "grep",
        // Hermes
        "terminal": "bash", "patch": "edit", "todo_list": "todo",
        // What they ask, and their plans
        "ask_user_question": "ask", "ask_user": "ask", "question": "ask", "AskQuestion": "ask",
        "exit_plan_mode": PlanAsk.tool, "ExitSpecMode": PlanAsk.tool, "CreatePlan": PlanAsk.tool
    ]
    /// The names of pi's arguments for theirs.
    private static let arguments = [
        "target_file": "path", "file_path": "path", "target_directory": "path", "description": "title",
        "Path": "path", "AbsolutePath": "path", "TargetFile": "path", "DirectoryPath": "path",
        "CommandLine": "command", "Cwd": "cwd", "Query": "pattern", "Pattern": "pattern", "Url": "url",
        "toolSummary": "title", "Role": "title", "filePath": "path", "patchText": "input",
        "glob_pattern": "pattern", "search_term": "query", "working_directory": "cwd", "workdir": "cwd",
        "patch": "input", "label": "title"
    ]

    static func call(_ id: String, _ name: String, _ sent: [String: Any]) -> [String: Any] {
        let named = sent.map { (arguments[$0.key] ?? $0.key, $0.value) }
        return [
            "type": "toolCall", "id": id, "name": tools[name] ?? name,
            "arguments": Dictionary(named) { first, _ in first }
        ]
    }

    /// `answers` is what the user said to what the call asked, and `helper` the agent it started.
    static func result(
        _ id: String, _ content: [[String: Any]], diff: [String], failed: Bool, answers: [Answer] = [],
        helper: Helper? = nil
    ) -> [String: Any] {
        var details = helper?.details ?? [:]
        details["diff"] = diff.joined(separator: "\n")
        details["answers"] = answers.map { ["question": $0.question, "answer": $0.answer] }
        return ["role": "toolResult", "toolCallId": id, "content": content, "isError": failed, "details": details]
    }

    /// What a chat runs on now, as pi's lines, and how full its context is.
    static func setup(
        model: String?, effort: String?, mode: ChatSetup.Mode? = nil, used: Int? = nil, window: Int? = nil
    ) -> [[String: Any]] {
        [
            mode.map { ["type": "mode", "permissionMode": $0.rawValue] },
            model.map { ["type": "model_change", "modelId": $0] },
            effort.map { ["type": "thinking_level_change", "thinkingLevel": $0] },
            used.flatMap { used in window.map { ["type": "context", "used": used, "window": $0] } }
        ]
        .compactMap { $0 }
    }

    private static let hunk = HeldRegex(/^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@.*$/)

    /// The lines of a unified diff as pi has them: a sign, a number and the line. `from` is what the text has to begin
    /// with to be one.
    static func numbered(diff: String, from: String = "") -> [String] {
        guard diff.hasPrefix(from) else { return [] }
        var out: [String] = [], old = (at: 0, left: 0), new = (at: 0, left: 0)
        for line in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            guard old.left > 0 || new.left > 0 else {
                guard let head = line.wholeMatch(of: hunk.regex) else { continue }
                if !out.isEmpty { out.append("...") }
                old = (Int(head.1) ?? 0, head.2.map { Int($0) ?? 0 } ?? 1)
                new = (Int(head.3) ?? 0, head.4.map { Int($0) ?? 0 } ?? 1)
                continue
            }
            let sign = line.first ?? " ", number = sign == "-" ? old.at : new.at
            guard sign != "\\" else { continue }   // "\ No newline at end of file"
            if sign != "+" { old = (old.at + 1, old.left - 1) }
            if sign != "-" { new = (new.at + 1, new.left - 1) }
            out.append("\(sign)\(number) \(line.dropFirst())")
        }
        return out
    }

    /// The lines that differ between two versions of a file, each with three lines around it, as pi has them.
    static func numbered(from old: String, to new: String) -> [String] {
        func lines(_ text: String) -> [Substring] {
            var all = text.split(separator: "\n", omittingEmptySubsequences: false)
            if all.last?.isEmpty == true { all.removeLast() }   // after the last newline
            return all
        }
        let before = lines(old), after = lines(new)
        var gone = IndexSet(), came = IndexSet()
        for change in after.difference(from: before) {
            switch change {
            case .remove(let place, _, _): gone.insert(place)
            case .insert(let place, _, _): came.insert(place)
            }
        }
        var all: [(sign: String, number: Int, line: Substring)] = [], i = 0, j = 0
        while i < before.count || j < after.count {
            if gone.contains(i) {
                all.append(("-", i + 1, before[i]))
                i += 1
            } else if came.contains(j) {
                all.append(("+", j + 1, after[j]))
                j += 1
            } else {
                all.append((" ", j + 1, after[j]))
                (i, j) = (i + 1, j + 1)
            }
        }
        var shown = IndexSet()
        for (place, line) in all.enumerated() where line.sign != " " {
            shown.insert(integersIn: max(0, place - 3)...min(all.count - 1, place + 3))
        }
        return Array(
            shown.rangeView.map { $0.map { "\(all[$0].sign)\(all[$0].number) \(all[$0].line)" } }.joined(separator: [
                "..."
            ]))
    }

    static func text(_ words: String) -> [String: Any] { ["type": "text", "text": words] }

    /// `id` is what the agent itself calls a message of the user's, for a copy that ends before it (`ForkPoints`).
    static func message(_ message: [String: Any], at: Date, id: String? = nil) -> [String: Any] {
        var line: [String: Any] = ["type": "message", "timestamp": stamp(at), "message": message]
        line["id"] = id
        return line
    }

    /// The user stopped the agent there.
    static func stopped(at: Date) -> [String: Any] {
        message(["role": "assistant", "content": [[String: Any]](), "stopReason": "aborted"], at: at)
    }

    /// The agent goes on from `summary`, which some put between tags, and no longer from all that was said before. How
    /// much it was and is, in tokens.
    static func compacted(_ summary: Any?, from before: Any? = nil, to after: Any? = nil, at: Date) -> [String: Any] {
        let words = summary as? String ?? "", inside = words.wholeMatch(of: tagged.regex).map { String($0.2) }
        return ["type": "compaction", "timestamp": stamp(at), "summary": headed(inside ?? words)]
            .merging(["tokensBefore": before, "tokensAfter": after].compactMapValues { $0 }) { $1 }
    }
    private static let tagged = HeldRegex(/(?s)\s*<(\w+)>(.*)<\/\1>\s*/)

    /// Copilot and Qwen Code put each part of a summary between tags. Their names are its headings: "Work done".
    private static func headed(_ summary: String) -> String {
        summary.replacing(closing.regex, with: "")
            .replacing(opening.regex) {
                $0.1.prefix(1).uppercased() + $0.1.dropFirst().replacing("_", with: " ") + "\n"
            }
            .replacing(/\n{3,}/, with: "\n\n")
    }
    private static let opening = HeldRegex(/(?m)^[ \t]*<(\w+_\w+|overview|history)>[ \t]*\n?/)
    private static let closing = HeldRegex(/(?m)[ \t]*<\/(?:\w+_\w+|overview|history)>[ \t]*$/)

    static func stamp(_ at: Date) -> String { at.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }

    /// The agent's plan as it is now. `words` is what a step's words are called.
    static func plan(_ steps: Any?, words: String = "content", at: Date) -> [String: Any] {
        let steps = (steps as? [[String: Any]] ?? []).map { ["content": $0[words], "status": $0["status"]] }
        return message(["role": "toolResult", "toolName": "todo", "details": ["phases": [["tasks": steps]]]], at: at)
    }

    /// A request that failed, as pi's messages say it.
    static func failed(_ why: Any?, at: Date) -> [String: Any] {
        message(["role": "assistant", "content": [], "stopReason": "error", "errorMessage": why ?? ""], at: at)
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
    static func messages(_ data: Data, summary: Data? = nil, mode: Data? = nil) -> Data {
        var out: [[String: Any]] = [], calls: [String: Int] = [:], prompting = false, plan = GrokPlan()
        var work = GrokWork(), said: (line: Int, stream: Int, kind: String, words: String)?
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
                if let words = GrokPlan.changes(update) {   // of a plan from before Grok was started again
                    out.append(ChatLines.message(["role": "user", "content": [ChatLines.text(words)]], at: at))
                    continue
                }
                guard own?["syntheticPrompt"] as? Bool != true, own?["hideFromScrollback"] as? Bool != true,
                    var block
                else { continue }
                // One that came amid a turn stands among words for the model.
                if let words = (block["_meta"] as? [String: Any])?["displayText"] as? String {
                    block = ChatLines.text(words)
                }
                if let model = own?["modelId"] as? String, !prompting {
                    out.append(["type": "model_change", "modelId": model])
                }
                // A prompt's pictures are updates of their own.
                if prompting, let last = out.last?["message"] as? [String: Any], last["role"] as? String == "user",
                    let content = last["content"] as? [[String: Any]]
                {
                    out[out.count - 1]["message"] = ["role": "user", "content": content + [block]]
                } else {
                    let index = (own?["promptIndex"] as? Int).map(String.init)
                    out.append(ChatLines.message(["role": "user", "content": [block]], at: at, id: index))
                }
            case "agent_thought_chunk", "agent_message_chunk":
                // The end of an agent, or another word of its work, parts what is still being said.
                let kind = kind == "agent_message_chunk" ? "text" : "thinking", stream = meta?["streamStartMs"] as? Int
                if let last = said, last.stream == stream, last.kind == kind,
                    out[(last.line + 1)...].allSatisfy({ $0["message"] == nil })
                {
                    said?.words += words
                    let whole: [String: Any] = ["type": kind, kind: last.words + words]
                    out[last.line]["message"] = ["role": "assistant", "content": [whole]] as [String: Any]
                } else {
                    said = stream.map { (out.count, $0, kind, words) }
                    out.append(say(["type": kind, kind: words], at))
                }
            case "tool_call":
                guard let id = update["toolCallId"] as? String, calls[id] == nil else { continue }
                calls[id] = out.count
                let (name, sent) = plan.read(call(update))
                work.called(id, name, sent)
                out.append(say(ChatLines.call(id, name, sent), at))
            case "tool_call_update":
                guard let id = update["toolCallId"] as? String, let status = update["status"] as? String,
                    ["completed", "failed"].contains(status)
                else { continue }
                let output = update["rawOutput"] as? [String: Any]
                // What it searched the web for comes with what it found, as a plan does with its yes.
                let query = ((output?["action"] as? [String: Any])?["query"] as? String).map {
                    ("WebSearch", ["query": $0])
                }
                if let (name, sent) = query ?? GrokPlan.approved(output), let index = calls[id] {
                    let before = out[index]
                    out[index] = say(ChatLines.call(id, name, sent), at)
                    out[index]["timestamp"] = before["timestamp"]
                }
                let result = result(id, update, output, failed: status == "failed", &work)
                out.append(ChatLines.message(result, at: at))
                if let words = GrokPlan.changes(update) {
                    out.append(ChatLines.message(["role": "user", "content": [ChatLines.text(words)]], at: at))
                }
            case "turn_completed" where update["stop_reason"] as? String == "cancelled":
                out.append(ChatLines.stopped(at: at))
            case "turn_completed":
                guard let error = update["error"] as? [String: Any] else { continue }
                // Its own message is a word or two, and under the reason stands what Grok runs on.
                let why = (error["data"] as? [String: Any])?["message"] ?? error["data"] ?? error["message"]
                out.append(ChatLines.failed((why as? String)?.components(separatedBy: "\n\n").first, at: at))
            default: if let line = work.read(update, at: at) { out.append(line) }
            }
        }
        let runs = summary.flatMap(JSONL.object), state = mode.flatMap(JSONL.object)?["state"] as? String
        out += ChatLines.setup(
            model: runs?["current_model_id"] as? String, effort: runs?["reasoning_effort"] as? String,
            mode: ["Pending", "Active"].contains(state) ? .plan : nil)   // pending: from the next prompt on
        return ChatLines.data(out)
    }

    private static let hook = Data(#""sessionUpdate":"hook_execution""#.utf8)

    private static func say(_ block: [String: Any], _ at: Date) -> [String: Any] {
        ChatLines.message(["role": "assistant", "content": [block]], at: at)
    }

    private static func call(_ update: [String: Any]) -> (name: String, sent: [String: Any]) {
        let sent = update["rawInput"] as? [String: Any] ?? [:]
        let tool = (update["_meta"] as? [String: Any])?["x.ai/tool"] as? [String: Any]
        let name = tool?["name"] as? String ?? sent["variant"] as? String ?? update["title"] as? String ?? "tool"
        // An MCP server's tool is called through one of its own.
        if name == "use_tool", let inner = sent["tool_name"] as? String {
            return (inner, sent["tool_input"] as? [String: Any] ?? [:])
        }
        return (name, sent)
    }

    private static func result(
        _ id: String, _ update: [String: Any], _ output: [String: Any]?, failed: Bool, _ work: inout GrokWork
    ) -> [String: Any] {
        let content = update["content"] as? [[String: Any]] ?? []
        let blocks = content.compactMap { $0["content"] as? [String: Any] }
        let diff = content.filter { $0["type"] as? String == "diff" }.flatMap {
            changed(from: $0["oldText"] as? String ?? "", to: $0["newText"] as? String ?? "")
        }
        let code = (output?["exit_code"] as? NSNumber)?.intValue ?? 0
        let answers = ChatLines.answers((output?["UserAnswered"] as? [String: Any])?["answers"]) { one in
            ((one["picked"] as? [String] ?? []) + [one["typed"] as? String].compactMap { $0 }).joined(separator: ", ")
        }
        return ChatLines.result(
            id, blocks, diff: diff, failed: failed || output?["type"] as? String == "Bash" && code != 0,
            answers: answers, helper: work.helper(of: id, blocks))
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
