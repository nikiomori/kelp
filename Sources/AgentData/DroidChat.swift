import Core
import Foundation

/// Droid's `<id>.jsonl`, a message a line in Claude's blocks. What it runs with now is beside it, in
/// `<id>.settings.json`.
public enum DroidChat {
    static func settings(_ url: URL) -> URL { url.deletingPathExtension().appendingPathExtension("settings.json") }
    static func reads(_ url: URL) -> Bool {
        url.pathExtension == "jsonl" && FileManager.default.fileExists(atPath: settings(url).path)
    }

    /// The folder a chat was started in, from its first line.
    public static func folder(_ url: URL) -> String? {
        Data(head: 64 << 10, of: url).flatMap { JSONL.lines($0).first }.flatMap(JSONL.object)?["cwd"] as? String
    }

    static func messages(_ data: Data, settings: Data? = nil) -> Data {
        var out: [[String: Any]] = [], created: [String: String] = [:], notice: (words: String, at: Date)?
        for line in JSONL.lines(data) {
            guard let entry = JSONL.object(line) else { continue }
            if entry["type"] as? String == "agent_turn_outcome" {
                // Why a turn failed is a line for the person alone, just before.
                if entry["reason"] as? String != "completed", let notice {
                    out.append(ChatLines.message(says([ChatLines.text(notice.words)]), at: notice.at))
                }
                notice = nil
                continue
            }
            guard let message = entry["message"] as? [String: Any], message["hookEventName"] == nil,
                let at = (entry["timestamp"] as? String).flatMap(JSONL.date)
            else { continue }
            let blocks = message["content"] as? [[String: Any]] ?? []
            if message["visibility"] as? String == "llm_only" { continue }
            if message["visibility"] as? String == "user_only" {
                let words = JSONL.texts(blocks).joined(separator: "\n\n")
                if !words.isEmpty { notice = (words, at) }
                continue
            }
            if message["role"] as? String == "assistant" {
                let said = blocks.map { block -> [String: Any] in
                    guard block["type"] as? String == "tool_use", let id = block["id"] as? String,
                        let name = block["name"] as? String
                    else { return block }
                    let sent = block["input"] as? [String: Any] ?? [:]
                    if name == "Create" { created[id] = sent["content"] as? String }
                    return ChatLines.call(id, name, sent)
                }
                out.append(ChatLines.message(says(said), at: at))
                continue
            }
            let results = blocks.filter { $0["type"] as? String == "tool_result" }
            for block in results {
                guard let id = block["tool_use_id"] as? String else { continue }
                out.append(ChatLines.message(result(id, block, created: created[id]), at: at))
            }
            if results.isEmpty {
                notice = nil
                out.append(ChatLines.message(["role": "user", "content": blocks], at: at))
            }
        }
        if let now = settings.flatMap(JSONL.object) {
            let effort = now["reasoningEffort"] as? String
            out += ChatLines.setup(model: now["model"] as? String, effort: effort == "none" ? nil : effort)
        }
        return ChatLines.data(out)
    }

    private static func says(_ blocks: [[String: Any]]) -> [String: Any] { ["role": "assistant", "content": blocks] }

    /// An edit's result is JSON with the lines around it. A new file's has none, so they are the ones it was made with.
    private static func result(_ id: String, _ block: [String: Any], created: String?) -> [String: Any] {
        let failed = block["is_error"] as? Bool == true
        var content = block["content"] as? [[String: Any]] ?? [], diff: [String] = []
        if let words = block["content"] as? String {
            let edit = JSONL.object(Data(words.utf8))
            for line in edit?["diffLines"] as? [[String: Any]] ?? [] {
                let sign = ["added": "+", "removed": "-"][line["type"] as? String ?? ""] ?? " "
                let number = line["lineNumber"] as? [String: Any]
                let at = (number?["new"] ?? number?["old"]) as? Int ?? 0
                diff.append("\(sign)\(at) \(line["content"] as? String ?? "")")
            }
            let told = edit == nil ? nil : block["model_content"] as? String
            content = [ChatLines.text(told ?? words.replacing(ending.regex, with: ""))]
        }
        if diff.isEmpty, !failed, let created {
            let lines = created.hasSuffix("\n") ? String(created.dropLast()) : created
            diff = GrokChat.changed(from: "", to: lines)
        }
        return ChatLines.result(id, content, diff: diff, failed: failed)
    }

    /// What it adds to a command's output for the model.
    private static let ending = HeldRegex(/\n*\[Process exited with code -?\d+\]\s*$/)
}
