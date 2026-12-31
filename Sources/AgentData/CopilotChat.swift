import Core
import Foundation

/// Copilot's `events.jsonl`, an event a line: a prompt, a message with the calls it makes, or what became of a call.
public enum CopilotChat {
    public static let file = "events.jsonl"

    /// `url` is the file that `data` is the end of, and `list` its list of steps.
    static func messages(_ data: Data, of url: URL, list: [[String: Any]] = []) -> Data {
        var out: [[String: Any]] = [], assets: [String: [String: Any]] = [:], model: String?, effort: String?
        var mode: ChatSetup.Mode?
        var used: Int?, window: Int?, forms: [String: CopilotForm] = [:], left: [String: WorkLog.NotRun] = [:]
        for line in JSONL.lines(data) {
            // Most lines are its hooks', and long: they are told by their bytes.
            guard line.range(of: hook) == nil, let entry = JSONL.object(line), entry["agentId"] == nil,
                let event = entry["data"] as? [String: Any], event["parentToolCallId"] == nil,
                let at = (entry["timestamp"] as? String).flatMap(JSONL.date)
            else { continue }
            switch entry["type"] as? String {
            case "user.message":
                effort = (event["responsesReasoning"] as? [String: Any])?["effort"] as? String ?? effort
                // What a skill or a timer says in the person's place names its source.
                guard ["user", nil].contains(event["source"] as? String), let words = event["content"] as? String
                else { continue }
                let sent = ChatLines.text(PastedFiles.words(ofCopilots: words, in: url))
                let content = [sent] + pictures(event["attachments"], assets)
                out.append(ChatLines.message(["role": "user", "content": content], at: at, id: entry["id"] as? String))
            case "assistant.message":
                model = event["model"] as? String ?? model
                for call in event["toolRequests"] as? [[String: Any]] ?? [] where call["name"] as? String == "ask_user"
                {
                    guard let id = call["toolCallId"] as? String, let sent = call["arguments"] as? [String: Any]
                    else { continue }
                    forms[id] = CopilotForm(sent, in: line)
                }
                out.append(ChatLines.message(["role": "assistant", "content": said(event, forms)], at: at))
            case "session.error":
                out.append(ChatLines.failed(event["message"], at: at))
            case "abort": out.append(ChatLines.stopped(at: at))
            case "assistant.turn_start":
                mode = (event["agentMode"] as? String).flatMap { modes[$0] } ?? mode
            case "session.usage_record":
                let usage = event["usage"] as? [String: Any]
                // Its other calls (a title, a summary) are not the conversation.
                guard usage?["interactionType"] as? String == "conversation-agent",
                    let sent = usage?["inputTokens"] as? Int, let most = usage?["maxPromptTokens"] as? Int
                else { continue }
                (used, window) = (sent + (usage?["outputTokens"] as? Int ?? 0), most)
            case "session.compaction_complete":
                guard event["success"] as? Bool == true, let summary = event["summaryContent"] else { continue }
                let (before, after) = (event["preCompactionTokens"], event["postCompactionTokens"])
                used = after as? Int ?? used
                out.append(ChatLines.compacted(summary, from: before, to: after, at: at))
            case "session.model_change": effort = event["reasoningEffort"] as? String ?? effort
            case "session.binary_asset":
                if let id = event["assetId"] as? String { assets[id] = event }
            case "human_response.recorded":
                // What the user wants changed in its plan, which they typed at the plan and not as a prompt.
                guard let words = (event["response"] as? [String: Any])?["feedback"] as? String, !words.isEmpty
                else { continue }
                out.append(ChatLines.message(["role": "user", "content": [ChatLines.text(words)]], at: at))
            case "permission.completed":
                guard let id = event["toolCallId"] as? String else { continue }
                switch (event["result"] as? [String: Any])?["kind"] as? String {
                // Also said of the no of a check that stands in for the user.
                case "denied-interactively-by-user" where event["decisionSource"] as? String == "human_response":
                    left[id] = .denied
                case "cancelled": left[id] = .skipped
                default: break
                }
            case "tool.execution_complete":
                if let id = event["toolCallId"] as? String {
                    out.append(ChatLines.message(result(id, event, assets, forms[id], left[id]), at: at))
                }
            default: break
            }
        }
        return ChatLines.data(
            out + list + ChatLines.setup(model: model, effort: effort, mode: mode, used: used, window: window))
    }

    /// Its list, which it keeps in a table beside the chat's file and changes with SQL.
    static func list(beside url: URL) -> [[String: Any]] {
        var steps: [[String: Any]] = []
        let file = url.deletingLastPathComponent().appendingPathComponent("session.db")
        AgentDatabases.copied(file) { copy in
            let sql = "SELECT title, replace(status, 'done', 'completed') FROM todos ORDER BY rowid"
            AgentDatabases.query(copy, sql) { row in
                steps.append(["content": AgentDatabases.text(row, 0), "status": AgentDatabases.text(row, 1)])
            }
        }
        return [ChatLines.plan(steps, at: Date())]
    }

    private static let modes: [String: ChatSetup.Mode] = ["interactive": .manual, "plan": .plan, "autopilot": .auto]

    /// The folder a chat was started in, from its first line.
    public static func folder(_ url: URL) -> String? {
        guard let first = Data(head: 64 << 10, of: url).flatMap({ JSONL.lines($0).first }).flatMap(JSONL.object) else {
            return nil
        }
        return ((first["data"] as? [String: Any])?["context"] as? [String: Any])?["cwd"] as? String
    }

    private static let hook = Data(#"{"type":"hook."#.utf8)

    private static func said(_ event: [String: Any], _ forms: [String: CopilotForm]) -> [[String: Any]] {
        var blocks: [[String: Any]] = []
        if let thought = event["reasoningText"] as? String, !thought.isEmpty {
            blocks.append(["type": "thinking", "thinking": thought])
        }
        if let words = event["content"] as? String, !words.isEmpty { blocks.append(ChatLines.text(words)) }
        for call in event["toolRequests"] as? [[String: Any]] ?? [] {
            guard let id = call["toolCallId"] as? String, let name = call["name"] as? String else { continue }
            // A patch is sent as it is, and not in an object.
            let patch = (call["arguments"] as? String).map { ["input": $0] as [String: Any] }
            var sent = forms[id]?.call ?? patch ?? call["arguments"] as? [String: Any] ?? [:]
            if name == "exit_plan_mode" { sent["plan"] = sent["summary"] }
            blocks.append(ChatLines.call(id, name, sent))
        }
        return blocks
    }

    private static func result(
        _ id: String, _ event: [String: Any], _ assets: [String: [String: Any]], _ form: CopilotForm?,
        _ left: WorkLog.NotRun?
    ) -> [String: Any] {
        let result = event["result"] as? [String: Any], detail = result?["detailedContent"] as? String
        let error = event["error"] as? [String: Any]
        let words = result?["content"] as? String ?? error?["message"] as? String ?? ""
        // A file it only looked at comes as a diff too, one that changes nothing.
        let diff = ChatLines.numbered(diff: detail ?? "", from: "\ndiff --git ")
        let code = ((event["shellExecution"] as? [String: Any])?["exitCode"] as? NSNumber)?.intValue ?? 0
        let end = words.suffix(200).startIndex..<words.endIndex
        return ChatLines.result(
            id,
            [ChatLines.text(words.replacing(ending.regex, with: "", subrange: end))]
                + pictures(result?["binaryResultsForLlm"], assets),
            diff: diff.contains { !$0.hasPrefix(" ") } ? diff : [],
            failed: event["success"] as? Bool == false || code != 0,
            // An agent ends at the user's no to a call of its own, which is asked about there.
            notRun: left ?? (error?["code"] as? String == "rejected" ? .denied : nil),
            answers: form?.answers(in: detail) ?? [])
    }

    /// The pictures sent with a message, or shown by a tool. Their bytes are in an event of their own, before it.
    private static func pictures(_ shown: Any?, _ assets: [String: [String: Any]]) -> [[String: Any]] {
        (shown as? [[String: Any]] ?? []).filter { ($0["mimeType"] as? String)?.hasPrefix("image/") == true }.map {
            let kept = ($0["assetId"] as? String).flatMap { assets[$0] } ?? $0
            return ["type": "image", "data": kept["data"] ?? "", "mimeType": $0["mimeType"] ?? ""]
        }
    }

    /// What it adds to the end of a command's output for the model. Looked for at each letter of a long output, it took
    /// longer than reading all the rest of a chat.
    private static let ending = HeldRegex(/\n?<shellId: [^>\n]*>\s*$/)
}
