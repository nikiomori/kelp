import Core
import Foundation

/// Qwen Code's `chats/<id>.jsonl`, an entry a line in Gemini's parts, and `subagents/<id>/agent-<its id>.jsonl` for
/// each agent that the chat started.
enum QwenChat {
    static func reads(_ url: URL) -> Bool { UsageFormat.qwen.reads(url) || isHelper(url) }
    private static func isHelper(_ url: URL) -> Bool {
        url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "subagents"
    }

    /// The file of an agent that the chat in `parent` started. Its id has the call's in it, whichever model gave that,
    /// and Qwen Code writes what a file's name can't have as "_".
    static func helper(_ id: String, of parent: URL) -> URL {
        let name = id.replacingOccurrences(of: "[^a-zA-Z0-9_-]", with: "_", options: .regularExpression)
        return parent.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("subagents/\(parent.deletingPathExtension().lastPathComponent)")
            .appendingPathComponent("agent-\(name).jsonl")
    }

    static func messages(_ data: Data, of url: URL) -> Data {
        let isHelper = Self.isHelper(url)
        var out: [[String: Any]] = [], model: String?, used: Int?, window: Int?
        var places: [String: Int] = [:]   // how much of `out` there was once an entry was read
        var kept: Set<String> = []   // the messages it goes back to: those typed in its terminal
        for line in JSONL.lines(data) {
            guard let entry = JSONL.object(line), (entry["isSidechain"] as? Bool == true) == isHelper,
                let at = (entry["timestamp"] as? String).flatMap(JSONL.date)
            else { continue }
            defer { if let id = entry["uuid"] as? String { places[id] = out.count } }
            let parts = (entry["message"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            switch entry["type"] as? String {
            case "user" where [nil, "mid_turn_user_message"].contains(entry["subtype"] as? String):
                let id = entry["promptId"] as? String   // one sent while it worked has none
                // It doesn't note that it was stopped, but a turn that wasn't ends with its words.
                let last = out.last { $0["message"] != nil }?["message"] as? [String: Any]
                if id != nil, let last, last["role"] as? String != "assistant" {
                    out.append(ChatLines.stopped(at: at))
                }
                out.append(ChatLines.message(["role": "user", "content": asked(parts)], at: at, id: id))
            case "user" where entry["subtype"] as? String == "notification":
                // An agent it started has ended. It says so as Claude Code does, but for what is escaped.
                let words = parts.compactMap { $0["text"] as? String }.joined()
                let told = CFXMLCreateStringByUnescapingEntities(nil, words as CFString, nil) as String? ?? words
                out.append(["type": "attachment", "timestamp": ChatLines.stamp(at), "attachment": ["prompt": told]])
            case "assistant":
                model = entry["model"] as? String ?? model
                window = entry["contextWindowSize"] as? Int ?? window
                used = (entry["usageMetadata"] as? [String: Any])?["totalTokenCount"] as? Int ?? used
                out.append(ChatLines.message(["role": "assistant", "content": parts.compactMap(block)], at: at))
            case "system" where entry["subtype"] as? String == "chat_compression":
                let payload = entry["systemPayload"] as? [String: Any], info = payload?["info"] as? [String: Any]
                let (before, after) = (info?["originalTokenCount"], info?["newTokenCount"])
                used = after as? Int ?? used
                out.append(
                    ChatLines.compacted(summary(payload?["compressedHistory"]), from: before, to: after, at: at))
            case "system" where entry["subtype"] as? String == "goal_state":
                let told = entry["systemPayload"] as? [String: Any], cause = told?["cause"] as? String ?? ""
                let goal = (told?["snapshot"] as? [String: Any])?["goal"] as? [String: Any]
                let words = goal?["objective"] as? String, worked = goal?["activeTimeMs"] as? Double ?? 0
                if let words, ["create", "replace", "resume"].contains(cause) {
                    out.append(ChatLines.goal(typed: cause == "resume" ? cause : words, at: at))
                }
                out.append(
                    ChatLines.goal(words, goal?["status"], seconds: worked / 1000, tokens: goal?["tokensUsed"], at: at))
            case "system" where entry["subtype"] as? String == "file_history_snapshot":
                let snapshots = (entry["systemPayload"] as? [String: Any])?["snapshots"] as? [[String: Any]] ?? []
                kept.formUnion(snapshots.compactMap { $0["promptId"] as? String })
            case "system" where entry["subtype"] as? String == "rewind":   // goes on from the entry it names
                out = Array(out.prefix((entry["parentUuid"] as? String).map { places[$0] ?? out.count } ?? 0))
            case "tool_result":
                let result = entry["toolCallResult"] as? [String: Any]
                for part in parts {
                    guard let response = part["functionResponse"] as? [String: Any], let id = response["id"] as? String
                    else { continue }
                    out.append(ChatLines.message(self.result(id, response, result, parts), at: at))
                }
            default: break
            }
        }
        for at in out.indices where (out[at]["id"] as? String).map(kept.contains) == false { out[at]["id"] = nil }
        return ChatLines.data(out + ChatLines.setup(model: model, effort: nil, used: used, window: window))
    }

    /// What the model goes on from, without Qwen Code's own words to it. nil when it only let go of old results.
    private static func summary(_ history: Any?) -> String? {
        let parts = (history as? [[String: Any]] ?? []).prefix(2).flatMap { $0["parts"] as? [[String: Any]] ?? [] }
        let texts = parts.lazy.compactMap { ($0["text"] as? String)?.components(separatedBy: goOn) }
        return texts.first { $0.count > 1 }?.first
    }
    private static let goOn = "\n\nResume the prior task using the summary above."

    /// The user's words and pictures. After them come the files they name, whole, and a picture pasted at the prompt is
    /// named by the copy Qwen Code made of it.
    private static func asked(_ parts: [[String: Any]]) -> [[String: Any]] {
        let own = parts.prefix { ($0["text"] as? String) != "\n--- Content from referenced files ---" }
        return own.compactMap { part in
            let words = (part["text"] as? String)?.replacing(pasted.regex, with: "")
            return words.map(ChatLines.text) ?? block(part)
        } + parts.dropFirst(own.count).compactMap(picture)
    }
    private static let pasted = HeldRegex(/@(?:\\ |\S)*\/\.qwen\/tmp\/clipboard\/clipboard-[\w-]+\.\w+\s*/)

    private static func block(_ part: [String: Any]) -> [String: Any]? {
        if let words = part["text"] as? String {
            return part["thought"] as? Bool == true ? ["type": "thinking", "thinking": words] : ChatLines.text(words)
        }
        if let call = part["functionCall"] as? [String: Any], let id = call["id"] as? String,
            let name = call["name"] as? String
        {
            let sent = call["args"] as? [String: Any] ?? [:]
            // Its helpers and other tools it rarely needs are called through one of its everyday ones.
            let meant = name == "tool_call" ? sent["name"] as? String : nil
            return ChatLines.call(id, meant ?? name, meant == nil ? sent : sent["arguments"] as? [String: Any] ?? [:])
        }
        return picture(part)
    }

    private static func picture(_ part: [String: Any]) -> [String: Any]? {
        guard let data = part["inlineData"] as? [String: Any], let mime = data["mimeType"] as? String,
            mime.hasPrefix("image/")
        else { return nil }
        return ["type": "image", "data": data["data"] ?? "", "mimeType": mime]
    }

    private static func result(
        _ id: String, _ response: [String: Any], _ shown: [String: Any]?, _ parts: [[String: Any]]
    ) -> [String: Any] {
        let sent = response["response"] as? [String: Any], drawn = shown?["resultDisplay"] as? [String: Any]
        let words = [shown?["resultDisplay"], sent?["output"], sent?["error"]].compactMap { $0 as? String }
        let told = words.first { !$0.isEmpty } ?? ""
        let output = printed(drawn) ?? told.wholeMatch(of: wrapped.regex).map { String($0.1) } ?? told
        let pictures = (response["parts"] as? [[String: Any]] ?? parts).compactMap(picture)
        let diff = drawn?["fileDiff"] as? String ?? "", status = shown?["status"] as? String
        // One that was stopped as it ran is cancelled too, and so is one that never got its turn.
        let isLeft = status == "cancelled" && shown?["executionStatus"] as? String == "not_started"
        let isRefused = told.contains("User did not allow")
        return ChatLines.result(
            id, [ChatLines.text(output)] + pictures, diff: ChatLines.numbered(diff: diff),
            failed: ["error", "cancelled"].contains(status),
            notRun: !isLeft ? nil : isRefused ? .denied : .skipped,
            answers: ChatLines.answers(drawn?["answers"]) { $0["answer"] as? String },
            helper: helper(id, drawn, said: output))
    }

    /// The agent that a call started. It works on in the background, unless its call waited for it.
    private static func helper(_ call: String, _ shown: [String: Any]?, said: String) -> ChatLines.Helper? {
        guard shown?["type"] as? String == "task_execution", let name = shown?["subagentName"] as? String else {
            return nil
        }
        let id = "\(name)-\(call)", status = shown?["status"] as? String
        return status == "background" ? .init(id: id) : .init(id: id, done: status == "completed", report: said)
    }

    /// What a command printed, and why it didn't end by itself.
    private static func printed(_ shown: [String: Any]?) -> String? {
        guard shown?["type"] as? String == "shell_result" else { return nil }
        let words = [shown?["error"], shown?["output"]].compactMap { $0 as? String }
        return words.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Before that, a failed command's output came as the model is told it.
    private static let wrapped = HeldRegex(
        /Command: [\s\S]*?\nOutput: ([\s\S]*)\nError: [\s\S]*?\nExit Code: [\s\S]*/)
}
