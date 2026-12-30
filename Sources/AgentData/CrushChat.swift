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
        id.wholeMatch(of: ids.regex) == nil ? nil : URL(string: db.absoluteString + "#" + id)
    }
    /// A chat's id, and that of an agent's: the message and the call that started it.
    private static let ids = HeldRegex(/[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}(?:\$\$[0-9A-Za-z_.:-]+)?/)

    /// The chat of the agent that a call in the chat `parent` started.
    public static func helper(_ call: String, of parent: URL) -> URL? {
        guard let own = parent.fragment, UUID(uuidString: own) != nil else { return nil }
        return AgentDatabases.copied(parent) { copy in
            var found: URL?
            AgentDatabases.query(copy, "SELECT id FROM sessions WHERE parent_session_id = '\(own)'") {
                let id = AgentDatabases.text($0, 0)
                if id.hasSuffix("$$" + call) { found = url(id, in: URL(fileURLWithPath: parent.path)) }
            }
            return found
        } ?? nil
    }

    /// Returns the last messages of the chat that take `count` bytes as pi's, and whether those are all. `slim` leaves
    /// out the pictures' bytes, which then don't count.
    static func read(_ url: URL, count: Int, slim: Bool) -> (data: Data, whole: Bool)? {
        guard let id = url.fragment, id.wholeMatch(of: ids.regex) != nil else { return nil }
        return AgentDatabases.copied(url) { db in
            var rows: [Row] = [], size = 0, whole = true, model: String?
            // A summary is what the model goes on from after /compact: the person sees the chat go on.
            let sql = """
                SELECT role, json_object('parts', json(parts)), created_at, model FROM messages
                WHERE session_id = '\(id)' AND is_summary_message = 0 ORDER BY created_at DESC, rowid DESC
                """
            AgentDatabases.query(db, sql) { st in
                guard size < count else { return whole = false }
                let raw = AgentDatabases.blob(st, 1), data = slim ? ChatTail.withoutPictures(raw) : raw
                size += data.count
                let blocks = parts(data), named = AgentDatabases.text(st, 3)
                if model == nil, !named.isEmpty { model = named }
                rows.append(
                    (
                        AgentDatabases.text(st, 0), blocks,
                        Date(timeIntervalSince1970: TimeInterval(AgentDatabases.int(st, 2)))
                    ))
            }
            // A report names its agent, not the call that sent it, and that one is in an older row.
            var agents: [String: String] = [:]
            var all = start(of: id, in: db)
            for row in rows.reversed() { all += lines(row.role, row.blocks, at: row.at, &agents) }
            return (ChatLines.data(all + ChatLines.setup(model: model, effort: nil)), whole)
        }
    }
    private typealias Row = (role: String, blocks: [(type: String, data: [String: Any])], at: Date)

    private static func parts(_ row: Data) -> [(type: String, data: [String: Any])] {
        (JSONL.object(row)?["parts"] as? [[String: Any]] ?? []).compactMap { block in
            (block["data"] as? [String: Any]).map { (block["type"] as? String ?? "", $0) }
        }
    }

    /// What the agent whose chat this is was sent for, and the first name it was given.
    private static func start(of id: String, in db: URL) -> [[String: Any]] {
        var title = ""
        AgentDatabases.query(db, "SELECT title FROM sessions WHERE id = '\(id)'") { title = AgentDatabases.text($0, 0) }
        guard let sent = title.wholeMatch(of: titled.regex) else { return [] }
        return [["type": "session_init", "agent": String(sent.1), "task": String(sent.2)]]
    }
    private static let titled = HeldRegex(/(?s)Subagent: ([^-]+)-(.+)/)

    /// The lines of a row. `agents` has the calls that started the chat's agents, by the agents' names.
    private static func lines(
        _ role: String, _ blocks: [(type: String, data: [String: Any])], at: Date, _ agents: inout [String: String]
    ) -> [[String: Any]] {
        if role == "tool" {
            return blocks.filter { $0.type == "tool_result" }.compactMap { result($0.data, &agents) }
                .map { ChatLines.message($0, at: at) }
        }
        let content = blocks.compactMap { type, data -> [String: Any]? in
            switch type {
            case "text":
                return (data["text"] as? String).map { ChatLines.text(role == "assistant" ? withoutMarks($0) : $0) }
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
        let started = blocks.filter { $0.type == "tool_call" && startsAgent($0.data) }
            .compactMap { $0.data["id"] as? String }.map { ChatLines.started(.init(id: $0), by: $0, at: at) }
        let ended = blocks.filter { $0.type == "sub_agent_report" }.compactMap { _, data -> [String: Any]? in
            guard let agent = (data["label"] as? String).flatMap({ agents[$0] }) else { return nil }
            let report = data["output"] as? String
            return ChatLines.ended(.init(id: agent, done: data["failed"] as? Bool != true, report: report), at: at)
        }
        let said = content.isEmpty ? [] : [ChatLines.message(["role": role, "content": content], at: at)]
        return said + started + ended + failed
    }

    private static func startsAgent(_ call: [String: Any]) -> Bool {
        (call["name"] as? String).flatMap { ChatLines.tools[$0] } == "task"
    }

    /// The agent that a call started, named as the call is. It works on in the background, unless the call waited.
    private static func helper(
        _ data: [String: Any], _ detail: [String: Any], said: String, _ agents: inout [String: String]
    ) -> ChatLines.Helper? {
        guard startsAgent(data), let id = data["tool_call_id"] as? String else { return nil }
        let isSent = data["name"] as? String == "agent_dispatch"
        guard let name = detail["label"] as? String, isSent || detail["backgrounded"] as? Bool == true else {
            return .init(id: id, done: !isSent && data["is_error"] as? Bool != true, report: said)
        }
        agents[name] = id
        return .init(id: id, kind: String(name.prefix { $0 != "-" }))
    }

    private static func result(_ data: [String: Any], _ agents: inout [String: String]) -> [String: Any]? {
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
            id, content, diff: diff, failed: failed || data["is_error"] as? Bool == true, answers: answers(detail),
            helper: helper(data, detail, said: output, &agents))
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

    private static let planMark = HeldRegex(/(?m)^[ `]*<!-- CRUSH_PLAN_(?:START|READY) -->[ `]*(?:\n|$)/)
    private static let exit = HeldRegex(/\n*(?:exit status \d+\n+)?Exit code \d+\s*$/)
}
