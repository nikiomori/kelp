import Core
import Foundation
import SQLite3

/// OpenCode's and Kilo's conversations, all of an agent's in one database: a row per message in `session_message`,
/// whose blocks are in it or, in newer versions, in `session_part`. OpenCode 1 and Kilo have them in `message` and
/// `part` (`asNow`). A chat is named by the database's URL with its id after a "#".
public enum OpenCodeChat {
    public static func url(_ id: String, in db: URL) -> URL? {
        id.wholeMatch(of: /ses_[0-9A-Za-z]+/) == nil ? nil : URL(string: db.absoluteString + "#" + id)
    }

    /// The chat last written to that someone started in `cwd`, and not a subagent's.
    public static func newest(cwd: String, but others: Set<String> = [], in db: URL) -> URL? {
        find(by: "time_updated DESC", cwd, .distantPast, but: others, in: db)
    }

    /// The first chat someone started in `cwd` since `since`, and not a subagent's.
    public static func first(cwd: String, since: Date, but others: Set<String> = [], in db: URL) -> URL? {
        find(by: "time_created", cwd, since, but: others, in: db)
    }

    private static func find(
        by order: String, _ cwd: String, _ since: Date, but others: Set<String>, in db: URL
    ) -> URL? {
        AgentDatabases.copied(db) { copy in
            var found: String?
            let folder = Paths.real(cwd) ?? cwd
            func sql(_ table: String) -> String {
                """
                SELECT id, directory FROM \(table) WHERE parent_id IS NULL AND time_created >= ?
                ORDER BY \(order)
                """
            }
            let from = Int64(since.timeIntervalSince1970 * 1000)
            let row = { (st: OpaquePointer) in
                let id = AgentDatabases.text(st, 0), started = AgentDatabases.text(st, 1)
                if found == nil, !others.contains(id), (Paths.real(started) ?? started) == folder { found = id }
            }
            if !AgentDatabases.query(copy, sql("session_v2"), from, row: row) {
                AgentDatabases.query(copy, sql("session"), from, row: row)
            }
            return found.flatMap { url($0, in: db) }
        } ?? nil
    }

    /// The chat of an agent that `parent`'s started, itself or through another one.
    public static func helper(_ id: String, of parent: URL) -> URL? {
        guard let own = parent.fragment, let chat = url(id, in: URL(fileURLWithPath: parent.path)) else { return nil }
        let isIts = AgentDatabases.copied(parent) { copy in
            var found = false
            for table in tables where !found {
                let sql = """
                    WITH RECURSIVE up(id) AS (SELECT '\(id)' UNION SELECT parent_id FROM \(table) JOIN up USING (id))
                    SELECT 1 FROM up WHERE id = '\(own)'
                    """
                AgentDatabases.query(copy, sql) { _ in found = true }
            }
            return found
        }
        return isIts == true ? chat : nil
    }
    private static let tables = ["session_v2", "session"]

    /// The whole of such an agent's chat, and first what it was started as, as oh-my-pi's file of one has it.
    static func whole(_ url: URL) -> Data? {
        guard let id = url.fragment, let chat = read(url, count: .max, slim: true)?.data else { return nil }
        var start: [String: Any] = ["type": "session_init"]
        _ = AgentDatabases.copied(url) { copy in
            for table in tables {
                AgentDatabases.query(copy, "SELECT agent, title FROM \(table) WHERE id = '\(id)'") {
                    start["agent"] = AgentDatabases.text($0, 0)
                    start["task"] = AgentDatabases.text($0, 1).replacing(#/ \(@\S+ subagent\)$/#, with: "")
                }
            }
        }
        return ChatLines.data([start]) + chat
    }

    /// Returns the last messages of the chat that take `count` bytes as pi's, and whether those are all. `slim` leaves
    /// out the pictures' bytes, which then don't count.
    static func read(
        _ url: URL, count: Int, slim: Bool, caches: URL = ModelWindows.caches
    ) -> (data: Data, whole: Bool)? {
        guard let id = url.fragment, Self.url(id, in: url) != nil else { return nil }
        return AgentDatabases.copied(url) { db in
            var messages: [[[String: Any]]] = [], size = 0, whole = true, model: [String: Any]?, old = false
            var used: Int?, window: Int?, agent: String?, isShorter = false
            let row = { (st: OpaquePointer) in
                guard size < count else { return whole = false }
                let raw = [AgentDatabases.blob(st, 1), AgentDatabases.blob(st, 2)]
                let kept = slim ? raw.map(ChatTail.withoutPictures) : raw, data = kept[0], parts = kept[1]
                size += data.count + parts.count
                guard var message = JSONL.object(data) else { return }
                let own = message["content"] as? [[String: Any]] ?? []
                var blocks = own.isEmpty ? JSONL.object(parts)?["parts"] as? [[String: Any]] ?? [] : own
                if old { (message, blocks) = asNow(message, blocks) }
                let type = AgentDatabases.text(st, 0)
                guard type != "compaction" else {   // the model, the agent and the size are its own
                    let lines = shortened(message, blocks)
                    isShorter = isShorter || lines.first?["type"] as? String == type
                    return messages.append(lines)
                }
                let runs = message["model"] as? [String: Any]
                model = model ?? runs
                agent = agent ?? message["agent"] as? String
                if used == nil, !isShorter, let tokens = tokens(message), let provider = runs?["providerID"] as? String,
                    let id = runs?["id"] as? String
                {
                    used = tokens
                    window = ModelWindows.modelsDev(provider, id, in: ModelWindows.cache(for: url, in: caches))
                }
                messages.append(lines(type, message, blocks, id: AgentDatabases.text(st, 3)))
            }
            let rows = """
                FROM session_message m WHERE session_id = '\(id)'
                AND type IN ('user', 'assistant', 'synthetic', 'compaction')
                """
            let parts = """
                (SELECT json_object('parts', json_group_array(json(data))) FROM
                 (SELECT json_set(data, '$.began', time_created) data FROM session_part
                  WHERE message_id = m.id ORDER BY ordinal))
                """
            if !AgentDatabases.query(db, "SELECT type, data, \(parts), id \(rows) ORDER BY seq DESC", row: row) {
                AgentDatabases.query(db, "SELECT type, data, '', id \(rows) ORDER BY seq DESC", row: row)
            }
            if messages.isEmpty, whole {
                old = true
                AgentDatabases.query(
                    db,
                    """
                    SELECT iif(json_extract(data, '$.summary') = 1, 'compaction', json_extract(data, '$.role')), data,
                     (SELECT json_object('parts', json_group_array(json(data))) FROM
                     (SELECT data FROM part WHERE message_id = m.id ORDER BY id)), id
                    FROM message m WHERE session_id = '\(id)' ORDER BY time_created DESC, id DESC
                    """, row: row)
            }
            var goal: [[String: Any]] = []
            if old {   // Kilo keeps it with the chat
                AgentDatabases.query(db, "SELECT metadata FROM session WHERE id = '\(id)'") { st in
                    let kept = JSONL.object(AgentDatabases.blob(st, 0))?["kilo.goal"] as? [String: Any]
                    goal = [ChatLines.goal(kept?["text"], kept?["status"])]
                }
            }
            let effort = model?["variant"] as? String
            let modes: [String: ChatSetup.Mode] = ["build": .manual, "code": .manual, "plan": .plan]
            let setup = ChatLines.setup(
                model: model?["id"] as? String, effort: effort == "default" ? nil : effort,
                mode: agent.flatMap { modes[$0] }, used: used, window: window)
            return (ChatLines.data(messages.reversed().flatMap { $0 } + goal + setup), whole)
        }
    }

    /// How many tokens the conversation took with this answer. nil for a prompt, and for an answer cut short.
    private static func tokens(_ message: [String: Any]) -> Int? {
        guard let counts = message["tokens"] as? [String: Any] else { return nil }
        let cache = counts["cache"] as? [String: Any] ?? [:]
        let all =
            ["input", "output", "reasoning"].map { JSONL.int(counts, $0) } + cache.keys.map { JSONL.int(cache, $0) }
        return all.reduce(0, +) > 0 ? all.reduce(0, +) : nil
    }

    /// A message of OpenCode 1's or Kilo's and its parts, as OpenCode 2 has them.
    private static func asNow(
        _ message: [String: Any], _ parts: [[String: Any]]
    ) -> (message: [String: Any], blocks: [[String: Any]]) {
        func time(_ of: Any?) -> [String: Any] {
            let time = of as? [String: Any] ?? [:]
            return ["created": time["start"], "completed": time["end"]].compactMapValues { $0 }
        }
        var message = message
        let chosen = message["model"] as? [String: Any]
        if let id = chosen?["modelID"] ?? message["modelID"] {
            message["model"] = [
                "id": id, "providerID": chosen?["providerID"] ?? message["providerID"],
                "variant": chosen?["variant"] ?? message["variant"]
            ].compactMapValues { $0 }
        }
        if let error = message["error"] as? [String: Any] {
            // MessageAbortedError: the person stopped it.
            let name = (error["name"] as? String ?? "").replacing("Aborted", with: "abort")
            let words = (error["data"] as? [String: Any])?["message"] ?? name
            message["error"] = ["type": name, "message": words]
        }
        // What the program added to a prompt for the model is marked, and so is the command that set Kilo a goal, which
        // its model gets in other words. A prompt to sum up says nothing else.
        let said = parts.filter {
            $0["synthetic"] as? Bool != true && $0["type"] as? String != "compaction"
                && ($0["ignored"] as? Bool != true || ($0["text"] as? String)?.hasPrefix("/goal ") == true)
        }
        if message["role"] as? String == "user" {
            message["text"] = JSONL.texts(said).joined(separator: "\n\n")
            message["woke"] = said.isEmpty ? JSONL.texts(parts) : nil
            message["files"] = said.filter { $0["type"] as? String == "file" }.map {
                ["mime": $0["mime"], "data": $0["url"]].compactMapValues { $0 }
            }
            return (message, [])
        }
        let blocks = said.map { part -> [String: Any] in
            guard part["type"] as? String == "tool", var state = part["state"] as? [String: Any] else {
                return part.merging(["time": time(part["time"])]) { $1 }
            }
            var content = (state["output"] as? String).map { [ChatLines.text($0)] } ?? []
            for file in state["attachments"] as? [[String: Any]] ?? [] {
                content.append(["type": "file", "mime": file["mime"] ?? "", "uri": file["url"] ?? ""])
            }
            state["content"] = content
            state["error"] = (state["error"] as? String).map { ["message": $0] }
            return [
                "type": "tool", "id": part["callID"] ?? "", "name": part["tool"] ?? "", "state": state,
                "time": time(state["time"])
            ]
        }
        return (message, blocks)
    }

    private static func date(_ of: Any?, _ key: String) -> Date? {
        ((of as? [String: Any])?[key] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
    }

    /// The summary that the conversation goes on from, or why there is none.
    private static func shortened(_ message: [String: Any], _ blocks: [[String: Any]]) -> [[String: Any]] {
        let words = message["summary"] as? String ?? JSONL.texts(blocks).joined(separator: "\n\n")
        let isOver = message["status"] as? String == "completed" || date(message["time"], "completed") != nil
        guard isOver, message["error"] == nil else { return answer(message, []) }
        return [ChatLines.compacted(words, at: date(message["time"], "created") ?? .distantPast)]
    }

    private static func lines(
        _ type: String, _ message: [String: Any], _ blocks: [[String: Any]], id: String
    ) -> [[String: Any]] {
        guard type != "assistant" else { return answer(message, blocks) }
        guard let woke = message["woke"] as? [String] ?? (type == "user" ? nil : JSONL.texts(message["text"])) else {
            return [prompt(message, id: id)]
        }
        // The program's own words, which wake an agent when one that it started ends, and begin each turn to a goal.
        let at = date(message["time"], "created") ?? .distantPast
        if let set = woke.first?.firstMatch(of: goalSet.regex)?.1 {
            return [ChatLines.goal(typed: String(set), at: at)]
        }
        return woke.compactMap(helper).map { ChatLines.ended($0, at: at) }
    }

    /// What its program says of an agent that was started: that it goes on, or how it went and its report.
    private static let told = HeldRegex(
        #/
        (?s) ^ <(?:task|background-result)\ [^\n]*?(?:id|sessionID)="(ses_\w+)"\ state="(\w+)" [^\n]* >\n
        (?: <summary> [^\n]* \n )? (?: <task_\w+>\n )? (.*?) (?: \n</task_\w+> )? \n</(?:task|background-result)>
        /#)

    /// What it says of a goal when the user has set it.
    private static let goalSet = HeldRegex(
        /^A goal is now active [\s\S]*?untrusted_objective>\n([\s\S]*?)\n<\/untrusted_objective>/)

    private static func helper(in words: String) -> ChatLines.Helper? {
        guard let told = words.firstMatch(of: told.regex) else { return nil }
        let id = String(told.1)
        return told.2 == "running" ? .init(id: id) : .init(id: id, done: told.2 == "completed", report: String(told.3))
    }

    /// The agent that a call started.
    private static func helper(of state: [String: Any], failed: Bool) -> ChatLines.Helper? {
        if let told = JSONL.texts(state["content"]).first.flatMap(helper) { return told }
        let detail = state["metadata"] as? [String: Any]
        guard let id = (detail?["sessionID"] ?? detail?["sessionId"]) as? String else { return nil }
        return failed
            ? .init(id: id, done: false, report: (state["error"] as? [String: Any])?["message"] as? String)
            : .init(id: id)
    }

    private static func prompt(_ message: [String: Any], id: String) -> [String: Any] {
        let files = message["files"] as? [[String: Any]] ?? []
        let pictures = files.compactMap { picture($0["mime"], $0["data"]) }
        let content = [ChatLines.text(message["text"] as? String ?? "")] + pictures
        return ChatLines.message(
            ["role": "user", "content": content], at: date(message["time"], "created") ?? .distantPast, id: id)
    }

    /// A line for each block, at its own time, and one for what became of each call.
    private static func answer(_ message: [String: Any], _ blocks: [[String: Any]]) -> [[String: Any]] {
        var out: [[String: Any]] = [], at = date(message["time"], "created") ?? .distantPast
        func say(_ block: [String: Any]) {
            out.append(ChatLines.message(["role": "assistant", "content": [block]], at: at))
        }
        for (index, block) in blocks.enumerated() {
            let words = block["text"] as? String ?? "", ended = date(block["time"], "completed")
            switch block["type"] as? String {
            case "reasoning":
                // OpenCode 2 says it is over only as its turn ends: what comes after it has begun by then.
                let next = blocks.dropFirst(index + 1).first.flatMap { date($0, "began") }
                at = [ended, next].compactMap { $0 }.min() ?? at
                if !words.isEmpty { say(["type": "thinking", "thinking": words]) }
            case "text":
                // OpenCode 2 keeps no time with a text, so the last one ends with its message.
                at = ended ?? (index == blocks.count - 1 ? date(message["time"], "completed") : nil) ?? at
                say(ChatLines.text(words))
            case "tool":
                guard let id = block["id"] as? String, let name = block["name"] as? String else { continue }
                let state = block["state"] as? [String: Any] ?? [:], status = state["status"] as? String
                let failed = status == "error"
                let helper = ["subagent", "task"].contains(name) ? helper(of: state, failed: failed) : nil
                at = date(block["time"], "created") ?? at
                say(ChatLines.call(id, name, state["input"] as? [String: Any] ?? [:]))
                guard failed || status == "completed" else {
                    if let helper { out.append(ChatLines.started(helper, by: id, at: at)) }
                    continue
                }
                at = ended ?? at
                let came = result(id, state, failed: failed, notRun: notRun(name, state), helper: helper)
                out.append(ChatLines.message(came, at: at))
            default: break
            }
        }
        // Why a turn failed. Of one the person stopped, only that.
        if let error = message["error"] as? [String: Any] {
            at = date(message["time"], "completed") ?? at
            if (error["type"] as? String)?.contains("abort") == true {
                out.append(ChatLines.stopped(at: at))
            } else {
                out.append(ChatLines.failed(error["message"], at: at))
            }
        } else if message["finish"] as? String == "stop" {
            // An agent that it started may wake it once more: what it says then is an answer of its own.
            out.append(ChatLines.message(["role": "assistant", "content": [], "stopReason": "stop"], at: at))
        }
        return out
    }

    /// Why a call never ran, which only its words tell. Those of one left out are those of one stopped amid its work:
    /// a command that began has its shell in its details, and a file is written in no time.
    private static func notRun(_ name: String, _ state: [String: Any]) -> WorkLog.NotRun? {
        let no = "The user rejected permission to use this specific tool call"   // Kilo's, with what the user said
        switch (state["error"] as? [String: Any])?["message"] as? String ?? "" {
        case "The user declined this tool call", no + ".": return .denied
        case let words where words.hasPrefix(no + " with the following feedback: "): return .denied
        case "Permission request cancelled because the location shut down.": return .skipped
        case "Tool execution interrupted" where ["shell", "write", "edit"].contains(name) && state["metadata"] == nil:
            return .skipped
        default: return nil
        }
    }

    private static func result(
        _ id: String, _ state: [String: Any], failed: Bool, notRun: WorkLog.NotRun?, helper: ChatLines.Helper?
    ) -> [String: Any] {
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
        // The answers to each question, in the questions' order.
        let asked = ChatLines.answers((state["input"] as? [String: Any])?["questions"]) { _ in "" }.map(\.question)
        let answers = (detail?["answers"] as? [[String]] ?? []).map { $0.joined(separator: ", ") }
        return ChatLines.result(
            id, content, diff: diff, failed: failed || code != 0, notRun: notRun, answers: Array(zip(asked, answers)),
            helper: helper)
    }

    /// A picture's bytes, as they are or in a data: link.
    private static func picture(_ mime: Any?, _ data: Any?) -> [String: Any]? {
        guard let mime = mime as? String, mime.hasPrefix("image/"), let data = data as? String else { return nil }
        return ["type": "image", "data": data.split(separator: ",").last.map(String.init) ?? "", "mimeType": mime]
    }
}
