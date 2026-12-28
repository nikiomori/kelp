import Core
import Foundation

/// Copilot's `events.jsonl`, an event a line: a prompt, a message with the calls it makes, or what became of a call.
public enum CopilotChat {
    public static let file = "events.jsonl"

    static func messages(_ data: Data) -> Data {
        var out: [[String: Any]] = [], assets: [String: [String: Any]] = [:], model: String?, effort: String?
        var mode: ChatSetup.Mode?
        var used: Int?, window: Int?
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
                let content = [ChatLines.text(words)] + pictures(event["attachments"], assets)
                out.append(ChatLines.message(["role": "user", "content": content], at: at))
            case "assistant.message":
                model = event["model"] as? String ?? model
                out.append(ChatLines.message(["role": "assistant", "content": said(event)], at: at))
            case "session.error":
                let failed = ["role": "assistant", "content": [], "stopReason": "error"] as [String: Any]
                out.append(ChatLines.message(failed.merging(["errorMessage": event["message"] ?? ""]) { $1 }, at: at))
            case "assistant.turn_start":
                mode = (event["agentMode"] as? String).flatMap { modes[$0] } ?? mode
            case "session.usage_record":
                let usage = event["usage"] as? [String: Any]
                // Its other calls (a title, a summary) are not the conversation.
                guard usage?["interactionType"] as? String == "conversation-agent",
                    let sent = usage?["inputTokens"] as? Int, let most = usage?["maxPromptTokens"] as? Int
                else { continue }
                (used, window) = (sent + (usage?["outputTokens"] as? Int ?? 0), most)
            case "session.model_change": effort = event["reasoningEffort"] as? String ?? effort
            case "session.binary_asset":
                if let id = event["assetId"] as? String { assets[id] = event }
            case "tool.execution_complete":
                if let id = event["toolCallId"] as? String {
                    out.append(ChatLines.message(result(id, event, assets), at: at))
                }
            default: break
            }
        }
        return ChatLines.data(
            out + ChatLines.setup(model: model, effort: effort, mode: mode, used: used, window: window))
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

    private static func said(_ event: [String: Any]) -> [[String: Any]] {
        var blocks: [[String: Any]] = []
        if let thought = event["reasoningText"] as? String, !thought.isEmpty {
            blocks.append(["type": "thinking", "thinking": thought])
        }
        if let words = event["content"] as? String, !words.isEmpty { blocks.append(ChatLines.text(words)) }
        for call in event["toolRequests"] as? [[String: Any]] ?? [] {
            guard let id = call["toolCallId"] as? String, let name = call["name"] as? String else { continue }
            // A patch is sent as it is, and not in an object.
            let patch = (call["arguments"] as? String).map { ["input": $0] as [String: Any] }
            blocks.append(ChatLines.call(id, name, patch ?? call["arguments"] as? [String: Any] ?? [:]))
        }
        return blocks
    }

    private static func result(
        _ id: String, _ event: [String: Any], _ assets: [String: [String: Any]]
    ) -> [String: Any] {
        let result = event["result"] as? [String: Any]
        let words =
            result?["content"] as? String ?? (event["error"] as? [String: Any])?["message"] as? String ?? ""
        // A file it only looked at comes as a diff too, one that changes nothing.
        let diff = ChatLines.numbered(diff: result?["detailedContent"] as? String ?? "", from: "\ndiff --git ")
        let code = ((event["shellExecution"] as? [String: Any])?["exitCode"] as? NSNumber)?.intValue ?? 0
        return ChatLines.result(
            id,
            [ChatLines.text(words.replacing(ending.regex, with: ""))]
                + pictures(result?["binaryResultsForLlm"], assets),
            diff: diff.contains { !$0.hasPrefix(" ") } ? diff : [],
            failed: event["success"] as? Bool == false || code != 0)
    }

    /// The pictures sent with a message, or shown by a tool. Their bytes are in an event of their own, before it.
    private static func pictures(_ shown: Any?, _ assets: [String: [String: Any]]) -> [[String: Any]] {
        (shown as? [[String: Any]] ?? []).filter { ($0["mimeType"] as? String)?.hasPrefix("image/") == true }.map {
            let kept = ($0["assetId"] as? String).flatMap { assets[$0] } ?? $0
            return ["type": "image", "data": kept["data"] ?? "", "mimeType": $0["mimeType"] ?? ""]
        }
    }

    /// What it adds to a command's output for the model.
    private static let ending = HeldRegex(/\n?<shellId: [^>\n]*>\s*$/)
}
