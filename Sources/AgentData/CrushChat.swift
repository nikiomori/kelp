import Core
import Foundation
import SQLite3

/// Crush's conversations: a database for each project, with a row per message in `messages`, whose blocks are in
/// `parts`. A chat is named by the database's URL with its id after a "#".
public enum CrushChat {
    static let file = "crush.db"
    /// Crush's data folder, with the list of its projects.
    public static var root: URL {
        let env = ProcessInfo.processInfo.environment
        let data = env["XDG_DATA_HOME"] ?? NSHomeDirectory() + "/.local/share"
        return URL(fileURLWithPath: env["CRUSH_GLOBAL_DATA"] ?? data + "/crush")
    }

    /// The database Crush keeps for `cwd`. It lists its projects in `root` with where each one's
    /// is, which is `.crush` in the project unless its config or `--data-dir` says otherwise.
    public static func database(cwd: String, root: URL) -> URL {
        let folder = Paths.real(cwd) ?? cwd
        let list = FileManager.default.contents(atPath: root.appendingPathComponent("projects.json").path)
        let projects = list.flatMap(JSONL.object)?["projects"] as? [[String: Any]] ?? []
        let own = projects.first { ($0["path"] as? String).map { Paths.real($0) ?? $0 } == folder }
        return URL(fileURLWithPath: own?["data_dir"] as? String ?? folder + "/.crush").appendingPathComponent(file)
    }

    /// The chat last written to since `since`, and not a subagent's.
    public static func newest(since: Date, but others: Set<String> = [], in db: URL) -> URL? {
        find("updated_at >= ? ORDER BY updated_at DESC", since, but: others, in: db)
    }

    /// The first chat begun since `since`, and not a subagent's.
    public static func first(since: Date, but others: Set<String> = [], in db: URL) -> URL? {
        find("created_at >= ? ORDER BY created_at", since, but: others, in: db)
    }

    private static func find(_ which: String, _ since: Date, but others: Set<String>, in db: URL) -> URL? {
        AgentDatabases.copied(db) { copy in
            var found: URL?
            let sql = "SELECT id FROM sessions WHERE parent_session_id IS NULL AND " + which
            AgentDatabases.query(copy, sql, Int64(since.timeIntervalSince1970)) {
                let id = AgentDatabases.text($0, 0)
                if found == nil, !others.contains(id) { found = url(id, in: db) }
            }
            return found
        } ?? nil
    }

    public static func url(_ id: String, in db: URL) -> URL? {
        UUID(uuidString: id) == nil ? nil : URL(string: db.absoluteString + "#" + id)
    }

    /// Returns the last messages of the chat that take `count` bytes as pi's, and whether those are all. `slim` leaves
    /// out the pictures' bytes, which then don't count. `withAgents` puts those of the agents it sent among them.
    static func read(_ url: URL, count: Int, slim: Bool, withAgents: Bool = false) -> (data: Data, whole: Bool)? {
        guard let id = url.fragment, UUID(uuidString: id) != nil else { return nil }
        let sent = withAgents ? "OR session_id IN (SELECT id FROM sessions WHERE parent_session_id = '\(id)')" : ""
        return AgentDatabases.copied(url) { db in
            var messages: [[[String: Any]]] = [], size = 0, whole = true, model: String?
            let sql = """
                SELECT role, json_object('parts', json(parts)), created_at, model, is_summary_message FROM messages
                WHERE session_id = '\(id)' \(sent) ORDER BY created_at DESC, rowid DESC
                """
            AgentDatabases.query(db, sql) { st in
                guard size < count else { return whole = false }
                let raw = AgentDatabases.blob(st, 1), data = slim ? ChatTail.withoutPictures(raw) : raw
                size += data.count
                var blocks = Self.blocks(of: data)
                // The words of a long message are kept as a picture's bytes are.
                if slim, blocks.contains(where: { isPaste($0.data) }) { blocks = Self.blocks(of: raw) }
                let named = AgentDatabases.text(st, 3)
                if model == nil, !named.isEmpty { model = named }
                // An answer is there from its first word on. When it was done is said at its end.
                let ended = blocks.last { $0.0 == "finish" }?.1["time"] as? Double ?? 0
                let at = Date(timeIntervalSince1970: max(TimeInterval(AgentDatabases.int(st, 2)), ended))
                let role = AgentDatabases.text(st, 0)
                let isSummary = AgentDatabases.int(st, 4) != 0
                messages.append(isSummary ? shortened(blocks, at: at) : lines(role, blocks, at: at))
            }
            let setup = ChatLines.setup(model: model, effort: nil)
            return (ChatLines.data(messages.reversed().flatMap { $0 } + setup), whole)
        }
    }

    private static func blocks(of row: Data) -> [(type: String, data: [String: Any])] {
        (JSONL.object(row)?["parts"] as? [[String: Any]] ?? []).compactMap { block in
            (block["data"] as? [String: Any]).map { (block["type"] as? String ?? "", $0) }
        }
    }

    /// Whether that is a message, or a part of one, that Crush attached as a file: what is pasted in more than ten
    /// lines. One that the person attached has its path.
    private static func isPaste(_ data: [String: Any]) -> Bool {
        (data["Path"] as? String)?.wholeMatch(of: paste.regex) != nil
    }

    /// The summary that the conversation goes on from, or why there is none. Crush adds to it what it stands for.
    private static func shortened(_ blocks: [(type: String, data: [String: Any])], at: Date) -> [[String: Any]] {
        let ends = blocks.filter { $0.type == "finish" }, words = blocks.first { $0.type == "text" }?.data["text"]
        guard let why = ends.last?.data["reason"] as? String, !["error", "content_filter", "canceled"].contains(why)
        else { return lines("assistant", ends, at: at) }
        return [
            ChatLines.compacted((words as? String)?.components(separatedBy: "\n\n<compaction_info ").first, at: at)
        ]
    }

    private static func lines(
        _ role: String, _ blocks: [(type: String, data: [String: Any])], at: Date
    ) -> [[String: Any]] {
        if role == "tool" {
            return blocks.filter { $0.type == "tool_result" }.compactMap { result($0.data) }
                .map { ChatLines.message($0, at: at) }
        }
        // Crush summed up amid the turn, and gives itself the turn's message once more, in words of its own.
        if role == "user", (blocks.first?.data["text"] as? String)?.hasPrefix(goingOn) == true { return [] }
        let content = blocks.compactMap { type, data -> [String: Any]? in
            switch type {
            case "text":
                return (data["text"] as? String).map { ChatLines.text(role == "assistant" ? withoutMarks($0) : $0) }
            case "binary" where isPaste(data):
                let words = (data["Data"] as? String).flatMap { Data(base64Encoded: $0) } ?? Data()
                return ChatLines.text(String(decoding: words, as: UTF8.self))
            case "binary":
                guard let mime = data["MIMEType"] as? String, mime.hasPrefix("image/") else { return nil }
                return ["type": "image", "data": data["Data"] ?? "", "mimeType": mime]
            case "reasoning":
                let words = data["thinking"] as? String ?? ""
                return words.isEmpty ? nil : ["type": "thinking", "thinking": words]
            case "tool_call":
                guard let id = data["id"] as? String, let name = data["name"] as? String else { return nil }
                return ChatLines.call(id, name, JSONL.object(Data((data["input"] as? String ?? "").utf8)) ?? [:])
            default: return nil
            }
        }
        // Why a turn failed. One the person stopped needs no words.
        let failed = blocks.filter { $0.type == "finish" && $0.data["reason"] as? String == "error" }.map { end in
            let words = [end.data["message"], end.data["details"]].compactMap { $0 as? String }
            return ChatLines.failed(words.filter { !$0.isEmpty }.joined(separator: ": "), at: at)
        }
        return (content.isEmpty ? [] : [ChatLines.message(["role": role, "content": content], at: at)]) + failed
    }

    private static func result(_ data: [String: Any]) -> [String: Any]? {
        guard let id = data["tool_call_id"] as? String else { return nil }
        let detail = JSONL.object(Data((data["metadata"] as? String ?? "").utf8)) ?? [:]
        var output = detail["output"] as? String ?? data["content"] as? String ?? "", failed = false
        // A command's exit code is only in its words.
        if data["name"] as? String == "bash", let end = output.firstMatch(of: exit.regex) {
            output.removeSubrange(end.range)
            failed = true
        }
        var content = [ChatLines.text(output)]
        if let mime = data["mime_type"] as? String, mime.hasPrefix("image/") {
            content.append(["type": "image", "data": data["data"] ?? "", "mimeType": mime])
        }
        var diff = ChatLines.numbered(diff: detail["diff"] as? String ?? "")
        if let old = detail["old_content"] as? String, let new = detail["new_content"] as? String {
            diff = ChatLines.numbered(from: old, to: new)
        }
        return ChatLines.result(
            id, content, diff: diff, failed: failed || data["is_error"] as? Bool == true, answers: answers(detail))
    }

    /// What was answered in its form, as the form's last page has it: the answers picked, one's own words, Yes or No.
    private static func answers(_ detail: [String: Any]) -> [ChatLines.Answer] {
        let given = detail["answers"] as? [[String: Any]] ?? []
        return ChatLines.answers(detail["questions"]) { asked in
            let one = given.first { $0["question_id"] as? String == asked["id"] as? String }
            let ids = one?["selected_ids"] as? [String] ?? []
            var said = (asked["choices"] as? [[String: Any]] ?? [])
                .filter { ($0["id"] as? String).map(ids.contains) == true }.compactMap { $0["label"] as? String }
            if let own = one?["fill_in_text"] as? String, !own.isEmpty { said.append(own) }
            if let yes = one?["yes"] as? Bool { said.append(yes ? "Yes" : "No") }
            return said.isEmpty ? nil : said.joined(separator: ", ")
        }
    }

    /// `words` without the lines that Crush has its model write around a plan. It doesn't show them either.
    private static func withoutMarks(_ words: String) -> String {
        words.contains("<!-- CRUSH_PLAN_") ? words.replacing(planMark.regex, with: "") : words
    }

    private static let goingOn = "The previous session was interrupted because it got too long, the initial user "
    private static let paste = HeldRegex(/paste_\d+\.txt/)
    private static let planMark = HeldRegex(/(?m)^[ `]*<!-- CRUSH_PLAN_(?:START|READY) -->[ `]*(?:\n|$)/)
    private static let exit = HeldRegex(/\n*(?:exit status \d+\n+)?Exit code \d+\s*$/)
}
