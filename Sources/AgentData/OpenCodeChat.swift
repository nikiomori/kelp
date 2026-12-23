import Core
import Foundation
import SQLite3

/// OpenCode's conversations, all in one database: a row per message in `session_message`, whose blocks are in it or,
/// in newer versions, in `session_part`. A chat is named by the database's URL with its id after a "#".
/// Limit: OpenCode 1 keeps its chats in other tables, which only OpenCode 2 copies here.
public enum OpenCodeChat {
    public static func url(_ id: String, in db: URL) -> URL? {
        id.wholeMatch(of: /ses_[0-9A-Za-z]+/) == nil ? nil : URL(string: db.absoluteString + "#" + id)
    }

    /// The chat last written to that someone started in `cwd`, and not a subagent's.
    public static func newest(cwd: String, since: Date, in db: URL) -> URL? {
        AgentDatabases.copied(db) { copy in
            var found: String?
            let folder = Paths.real(cwd) ?? cwd
            let sql = """
                SELECT id, directory FROM session_v2 WHERE parent_id IS NULL AND time_updated >= ?
                ORDER BY time_updated DESC
                """
            AgentDatabases.query(copy, sql, Int64(since.timeIntervalSince1970 * 1000)) { st in
                let started = AgentDatabases.text(st, 1)
                if found == nil, (Paths.real(started) ?? started) == folder { found = AgentDatabases.text(st, 0) }
            }
            return found.flatMap { url($0, in: db) }
        } ?? nil
    }

    /// Returns the last messages of the chat that take `count` bytes as pi's, and whether those are all. `slim` leaves
    /// out the pictures' bytes, which then don't count.
    static func read(_ url: URL, count: Int, slim: Bool) -> (data: Data, whole: Bool)? {
        guard let id = url.fragment, Self.url(id, in: url) != nil else { return nil }
        return AgentDatabases.copied(url) { db in
            var messages: [[[String: Any]]] = [], size = 0, whole = true, model: [String: Any]?
            let row = { (st: OpaquePointer) in
                guard size < count else { return whole = false }
                let raw = [AgentDatabases.blob(st, 1), AgentDatabases.blob(st, 2)]
                let kept = slim ? raw.map(ChatTail.withoutPictures) : raw, data = kept[0], parts = kept[1]
                size += data.count + parts.count
                guard let message = JSONL.object(data) else { return }
                model = model ?? message["model"] as? [String: Any]
                let own = message["content"] as? [[String: Any]] ?? []
                let blocks = own.isEmpty ? JSONL.object(parts)?["parts"] as? [[String: Any]] ?? [] : own
                messages.append(
                    AgentDatabases.text(st, 0) == "user" ? [prompt(message)] : answer(message, blocks))
            }
            let rows = "FROM session_message m WHERE session_id = '\(id)' AND type IN ('user', 'assistant')"
            let parts = """
                (SELECT json_object('parts', json_group_array(json(data))) FROM
                 (SELECT data FROM session_part WHERE message_id = m.id ORDER BY ordinal))
                """
            if !AgentDatabases.query(db, "SELECT type, data, \(parts) \(rows) ORDER BY seq DESC", row: row) {
                AgentDatabases.query(db, "SELECT type, data, '' \(rows) ORDER BY seq DESC", row: row)
            }
            let effort = model?["variant"] as? String
            let setup = ChatLines.setup(
                model: model?["id"] as? String, effort: effort == "default" ? nil : effort)
            return (ChatLines.data(messages.reversed().flatMap { $0 } + setup), whole)
        }
    }

    private static func date(_ of: Any?, _ key: String) -> Date? {
        ((of as? [String: Any])?[key] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
    }

    private static func prompt(_ message: [String: Any]) -> [String: Any] {
        let files = message["files"] as? [[String: Any]] ?? []
        let pictures = files.compactMap { picture($0["mime"], $0["data"]) }
        let content = [ChatLines.text(message["text"] as? String ?? "")] + pictures
        return ChatLines.message(
            ["role": "user", "content": content], at: date(message["time"], "created") ?? .distantPast)
    }

    /// A line for each block, at its own time, and one for what became of each call.
    private static func answer(_ message: [String: Any], _ blocks: [[String: Any]]) -> [[String: Any]] {
        var out: [[String: Any]] = [], at = date(message["time"], "created") ?? .distantPast
        func say(_ block: [String: Any]) {
            out.append(ChatLines.message(["role": "assistant", "content": [block]], at: at))
        }
        for block in blocks {
            let words = block["text"] as? String ?? "", ended = date(block["time"], "completed")
            switch block["type"] as? String {
            case "reasoning":
                at = ended ?? at
                if !words.isEmpty { say(["type": "thinking", "thinking": words]) }
            case "text": say(ChatLines.text(words))
            case "tool":
                guard let id = block["id"] as? String, let name = block["name"] as? String else { continue }
                let state = block["state"] as? [String: Any] ?? [:]
                at = date(block["time"], "created") ?? at
                say(ChatLines.call(id, name, state["input"] as? [String: Any] ?? [:]))
                guard let status = state["status"] as? String, ["completed", "error"].contains(status) else { continue }
                at = ended ?? at
                out.append(ChatLines.message(result(id, state, failed: status == "error"), at: at))
            default: break
            }
        }
        // Why a turn failed, as Claude Code's own file has it. A turn the person stopped needs no words.
        if let error = message["error"] as? [String: Any], let words = error["message"] as? String,
            (error["type"] as? String)?.contains("abort") != true
        {
            at = date(message["time"], "completed") ?? at
            say(ChatLines.text(words))
        }
        return out
    }

    private static func result(_ id: String, _ state: [String: Any], failed: Bool) -> [String: Any] {
        let detail = state["metadata"] as? [String: Any]
        var content = (state["content"] as? [[String: Any]] ?? []).compactMap { block in
            block["type"] as? String == "file" ? picture(block["mime"], block["uri"]) : block
        }
        if let error = (state["error"] as? [String: Any])?["message"] as? String {
            content.append(ChatLines.text(error))
        }
        let files = detail?["files"] as? [[String: Any]] ?? [detail?["filediff"] as? [String: Any] ?? [:]]
        let diff = files.flatMap { ChatLines.numbered(diff: $0["patch"] as? String ?? "") }
        let code = (detail?["exit"] as? NSNumber)?.intValue ?? 0
        return ChatLines.result(id, content, diff: diff, failed: failed || code != 0)
    }

    /// A picture's bytes, as they are or in a data: link.
    private static func picture(_ mime: Any?, _ data: Any?) -> [String: Any]? {
        guard let mime = mime as? String, mime.hasPrefix("image/"), let data = data as? String else { return nil }
        return ["type": "image", "data": data.split(separator: ",").last.map(String.init) ?? "", "mimeType": mime]
    }
}
