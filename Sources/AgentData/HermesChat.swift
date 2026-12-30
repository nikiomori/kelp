import Core
import Foundation
import SQLite3
import UniformTypeIdentifiers

/// Hermes' conversations, all in one database: a row per message in `messages`, as a request to a model has them. A
/// chat is named by the database's URL with its id after a "#".
public enum HermesChat {
    public static let file = "state.db"

    public static func url(_ id: String, in db: URL) -> URL? {
        let isId = !id.isEmpty && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_-".contains($0)) }
        return isId ? URL(string: URL(fileURLWithPath: db.path).absoluteString + "#" + id) : nil
    }

    /// The chat that Hermes noted for a terminal.
    public static func url(noted note: String, in db: URL) -> URL? {
        (JSONL.object(Data(note.utf8))?["session_id"] as? String).flatMap { url($0, in: db) }
    }

    public static func has(_ id: String, in db: URL) -> Bool {
        guard url(id, in: db) != nil else { return false }
        return AgentDatabases.copied(db) { copy in
            var isThere = false
            AgentDatabases.query(copy, "SELECT 1 FROM sessions WHERE id = '\(id)'") { _ in isThere = true }
            return isThere
        } ?? false
    }

    /// The chat last written to that someone began in `cwd`.
    public static func newest(cwd: String, but others: Set<String> = [], in db: URL) -> URL? {
        find("last_activity_at DESC", cwd, .distantPast, but: others, in: db)
    }

    /// The first chat someone began in `cwd` since `since`.
    public static func first(cwd: String, since: Date, but others: Set<String> = [], in db: URL) -> URL? {
        find("started_at", cwd, since, but: others, in: db)
    }

    private static func find(
        _ order: String, _ cwd: String, _ since: Date, but others: Set<String>, in db: URL
    ) -> URL? {
        AgentDatabases.copied(db) { copy in
            var found: String?
            let folder = Paths.real(cwd) ?? cwd
            // The other sources are its agents, what it does on a schedule, and its chats in other programs.
            let sql = """
                SELECT id, cwd FROM sessions WHERE source IN ('local', 'cli') AND started_at >= ? ORDER BY \(order)
                """
            AgentDatabases.query(copy, sql, Int64(since.timeIntervalSince1970)) { st in
                let id = AgentDatabases.text(st, 0), began = AgentDatabases.text(st, 1)
                if found == nil, !others.contains(id), (Paths.real(began) ?? began) == folder { found = id }
            }
            return found.flatMap { url($0, in: db) }
        } ?? nil
    }

    /// The chats of the agents that the one in `url` started and that haven't ended, by id.
    public static func helpers(_ url: URL) -> [String: URL] {
        guard let id = url.fragment, Self.url(id, in: url) != nil else { return [:] }
        var found: [String: URL] = [:]
        _ = AgentDatabases.copied(url) { db in
            let sql = "SELECT id FROM sessions WHERE parent_session_id = '\(id)' AND source = 'subagent'"
            AgentDatabases.query(db, sql + " AND ended_at IS NULL") { st in
                let helper = AgentDatabases.text(st, 0)
                found[helper] = Self.url(helper, in: url)
            }
        }
        return found
    }

    /// Returns the last messages of the chat that take `count` bytes as pi's, and whether those are all. `slim` leaves
    /// out the pictures' bytes, which then don't count.
    static func read(_ url: URL, count: Int, slim: Bool) -> (data: Data, whole: Bool)? {
        guard let id = url.fragment, Self.url(id, in: url) != nil else { return nil }
        return AgentDatabases.copied(url) { db in
            var rows: [HermesRow] = [], size = 0, whole = true, log = HermesLog(slim: slim)
            // A compaction writes what it keeps once more, and its summary into one of those: a message stays where it
            // was first said (`display_order`). One that was taken back is neither active nor compacted.
            let sql = """
                SELECT role, content, tool_calls, tool_call_id, timestamp, finish_reason, display_kind,
                 display_metadata, coalesce(reasoning, reasoning_content), display_order, _compressed_summary, id
                FROM messages WHERE session_id = '\(id)' AND (active = 1 OR compacted = 1)
                ORDER BY display_order DESC, active, id
                """
            let isRead = AgentDatabases.query(db, sql) { st in
                let isSummary = AgentDatabases.int(st, 10) != 0, isSame = AgentDatabases.int(st, 9) == rows.last?.place
                guard isSummary || isSame || size < count else { return whole = false }
                let row = HermesRow(st)
                if isSummary { log.summaries.append((AgentDatabases.int(st, 11), row.summary)) }
                guard isSame || size < count else { return whole = false }
                size += row.size
                if !isSame { rows.append(row) } else if !isSummary { rows[rows.count - 1] = row }
            }
            guard isRead else { return nil }   // Limit: a Hermes from before it kept the places isn't read
            let own = "SELECT json_extract(model_config, '$._subagent_id'), id FROM sessions"
            AgentDatabases.query(db, own + " WHERE parent_session_id = '\(id)'") { st in
                log.helpers[AgentDatabases.text(st, 0)] = AgentDatabases.text(st, 1)
            }
            var model: String?
            AgentDatabases.query(db, "SELECT model, source FROM sessions WHERE id = '\(id)'") { st in
                model = AgentDatabases.text(st, 0)
                log.isHelper = AgentDatabases.text(st, 1) == "subagent"
            }
            log.summaries.removeAll { $0.row < rows.last?.place ?? 0 }
            for row in rows.reversed() { log.read(row) }
            log.compacted(before: .max)
            log.out.setup(model: model, effort: nil)
            return (log.out.data, whole)
        } ?? nil
    }
}

/// A row of `messages`.
private struct HermesRow {
    let role: String, calls: [[String: Any]], call: String, thought: String, at: Date
    /// How it ended, what it is besides a message, and what is known of that.
    let finish: String, kind: String, about: [String: Any]
    /// Where the chat has it, and what it takes of it.
    let place: Int, size: Int
    /// What was said, and what a compaction left of all before, which stands with it.
    var words: String, summary = ""

    init(_ st: OpaquePointer) {
        func text(_ column: Int32) -> String { AgentDatabases.text(st, column) }
        let said = ChatTail.withoutPictures(AgentDatabases.blob(st, 1))
        let sent = AgentDatabases.blob(st, 2), about = AgentDatabases.blob(st, 7)
        let parts = said.starts(with: Self.list) ? JSONL.value(said.dropFirst(Self.list.count)) : nil
        words =
            (parts as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n")
            ?? String(decoding: said, as: UTF8.self)
        calls = JSONL.value(sent) as? [[String: Any]] ?? []
        (role, call, thought) = (text(0), text(3), text(8))
        (finish, kind, self.about) = (text(5), text(6), JSONL.object(about) ?? [:])
        (at, place) = (Date(timeIntervalSince1970: sqlite3_column_double(st, 4)), AgentDatabases.int(st, 9))
        size = said.count + sent.count + thought.utf8.count
        if AgentDatabases.int(st, 10) != 0 { takeOut() }
    }
    /// What a message in parts begins with, when it was put back after a compaction.
    private static let list = Data([0]) + Data("json:".utf8)

    /// Parts the summary from the words it was put after, or before.
    private mutating func takeOut() {
        let halves = words.components(separatedBy: "[END OF PRIOR CONTEXT — COMPACTION SUMMARY BELOW]")
        let rest = (halves.last ?? "").components(separatedBy: "--- END OF CONTEXT SUMMARY")
        // Its first line tells the model what it is, and the parts Hermes adds by itself are for the model, too.
        let told = rest[0].drop(while: \.isWhitespace).drop { $0 != "\n" }
        let own = /\n## (?:Pruned Skills|Anchor Index|User Messages|Context Recovery)\b/
        summary = told[..<(told.firstRange(of: own)?.lowerBound ?? told.endIndex)]
            .replacing(/\nHistorical only; newer [^\n]*/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        words =
            halves.count > 1
            ? halves[0].replacing(/^\s*\[PRIOR CONTEXT[^\n]*\n/, with: "")
            : rest.count > 1 ? rest[1].drop { $0 != "\n" }.description : ""
        words = words.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Reads the rows in their order.
private struct HermesLog {
    /// Leaves out the pictures' bytes.
    let slim: Bool
    var out = PiLines(), isHelper = false
    /// The chats of its agents by its own names for them, and those of the ones started at once by the lot's.
    var helpers: [String: String] = [:], lots: [String: [String]] = [:]
    /// What each compaction left, and the row that came with.
    var summaries: [(row: Int, words: String)] = []

    mutating func compacted(before place: Int) {
        for one in summaries.filter({ $0.row < place }).sorted(by: { $0.row < $1.row }) { out.compacted(one.words) }
        summaries.removeAll { $0.row < place }
    }

    mutating func read(_ row: HermesRow) {
        compacted(before: row.place)
        guard row.about["model_only"] as? Bool != true else { return }
        out.at = row.at
        switch (row.role, row.kind) {
        case ("user", ""), ("user", "content_refused"):
            asked(row)
            if let why = row.about["content_refused"] { out.failed(why) }
        case ("user", "steer"): out.ask(row.words.replacing(/\[\/?OUT-OF-BAND USER MESSAGE[^\n]*\]\n?/, with: ""))
        case ("user", "async_delegation_complete"): reported(row.words)
        case ("user", _): over(row.words)
        // Without a reason the person stopped it before a word, or sent something else.
        case ("assistant", "failed_turn"):
            if let why = row.about["error"] { out.failed(why) } else { out.stopped() }
        case ("assistant", _): said(row)
        case ("tool", _): came(row)
        default: break
        }
    }

    // MARK: What was said

    private mutating func asked(_ row: HermesRow) {
        var words = row.words, files: [String] = []
        // Of a new model, of a turn that was cut, or to go on with a goal.
        guard !words.contains(/^\[(?:System(?: note)?: |Continuing toward your standing goal)/) else { return }
        // A model that sees none is told what a picture shows, over the words. One that does is told, under them, where
        // each is.
        while let told = words.prefixMatch(of: Self.told.regex) {
            files.append(String(told.1))
            words = String(words[told.range.upperBound...])
        }
        if let seen = words.firstMatch(of: Self.seen.regex) {
            files += seen.1.matches(of: /\[Image attached at: (.+)\]/).map { String($0.1) }
            words = String(words[..<seen.range.lowerBound])
        }
        if !files.isEmpty, words.contains(/^(?:\[User attached image: .*\]|What do you see in this image\?)$/) {
            words = ""
        }
        if let file = words.prefixMatch(of: /\[User attached file: ([^\n]+)\](?:\n|$)/) {   // it began with a path
            words = "\(file.1) \(words[file.range.upperBound...])".trimmingCharacters(in: .whitespaces)
        }
        words = Self.skill(words) ?? Self.command(words) ?? words
        if isHelper, out.all.isEmpty { out.begin(task: words) } else { out.ask(words, files.map(picture)) }
    }
    private static let told = HeldRegex(
        /\[The user attached an image[\s\S]*?image_url: ([^\n]+?)\](?:\n\n|$)/)
    private static let seen = HeldRegex(/\n\n((?:\[Image attached[^\n]*\]\n?)+)(?:\[screenshot[^\n]*\]\n?)*$/)

    /// A picture by its path. It may have changed since, or be gone.
    private func picture(_ path: String) -> [String: Any] {
        let file = URL(fileURLWithPath: path), mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType
        return PiLines.picture(mime ?? "image/png", slim ? nil : file)
    }

    /// A skill as it was typed. Its message has all that the skill says, and what was typed after its name.
    private static func skill(_ words: String) -> String? {
        guard let head = words.prefixMatch(of: /\[IMPORTANT: The user has invoked the "\/?([^"]+)"( skill bundle,)?/)
        else { return nil }
        let from =
            head.2 != nil
            ? words.range(of: "\nUser instruction: ")
            : words.range(of: "instruction alongside the skill invocation: ", options: .backwards)
        let typed = from.map { words[$0.upperBound...] } ?? ""
        let end = typed.range(of: head.2 != nil ? "\n\n[Loaded as part of the " : "\n\n[Runtime note:")?.lowerBound
        return "/\(head.1) \(typed[..<(end ?? typed.endIndex)])".trimmingCharacters(in: .whitespaces)
    }

    /// A command of its own as it was typed. Its message has all that Hermes tells its model to do. What was to be
    /// planned, or done again and again, is a message as any other.
    private static func command(_ words: String) -> String? {
        guard let name = words.prefixMatch(of: /\[\/(init|plan|learn|loop)\b/)?.1 else { return nil }
        let typed = words.firstMatch(of: Self.typed.regex)?.1 ?? ""
        let isMessage = ["plan", "loop"].contains(name) && !typed.isEmpty
        return isMessage ? String(typed) : "/\(name) \(typed)".trimmingCharacters(in: .whitespaces)
    }
    private static let typed = HeldRegex(
        #/
        \n(?:Task\ to\ plan|THE\ REQUEST|Recurring\ task|USER\ NOTES\ [^\n]*):\s
        (?!the\ workflow\ we\ just\ went\ through\ in\ this\ conversation)
        ([\s\S]*?)
        (?:\n\n(?:Write\ the\ plan\ for\ an|The\ request\ is\ open-ended|Stop\ condition:|This\ is\ an\ automatic)|$)
        /#)

    private mutating func said(_ row: HermesRow) {
        if row.kind != "hidden" {
            let thought = row.thought.isEmpty ? [] : [["type": "thinking", "thinking": row.thought]]
            let blocks = thought + (row.words.isEmpty ? [] : [ChatLines.text(row.words)])
            if !blocks.isEmpty { out.say(blocks) }
        }
        for call in row.calls { called(call) }
        if row.about["interrupted"] as? Bool == true {
            out.stopped()
        } else if row.calls.isEmpty, !row.finish.isEmpty {
            out.done()
        }
    }

    // MARK: In the background

    /// The end of the agents started at once. The report of each stands under a line of its own.
    private mutating func reported(_ words: String) {
        guard let lot = words.prefixMatch(of: /\[ASYNC DELEGATION BATCH COMPLETE — ([^\]\n]+)\]/),
            let ids = lots[String(lot.1)]
        else { return }
        let words = words.prefix(upTo: words.range(of: "\n\n[INTERNAL NOTIFICATION")?.lowerBound ?? words.endIndex)
        let heads = words.matches(of: Self.report.regex)
        for (head, next) in zip(heads, heads.dropFirst().map(\.range.lowerBound) + [words.endIndex]) {
            guard let task = Int(head.2), ids.indices.contains(task - 1) else { continue }
            var report = words[head.range.upperBound..<next]
            if let end = report.range(of: "\nFull live transcript (", options: .backwards)?.lowerBound {
                report = report[..<end]
            }
            out.ended(agent: ids[task - 1], failed: head.1 == "✗", report: String(report))
        }
    }
    private static let report = HeldRegex(/\n--- (\S+) TASK (\d+)\/\d+.*\(status=.*\) ---\n/)

    /// The end of commands, or what one of them printed that it waits for. The rest is for its model.
    private mutating func over(_ words: String) {
        for one in words.matches(of: Self.process.regex) {
            if one.3 == "Output" {
                out.ended(command: String(one.2), name: nil, failed: !one.1.contains("(exit code 0"))
            } else {
                out.heard(String(one.2), String(one.4))
            }
        }
    }
    private static let process = HeldRegex(
        #/
        \[(?:IMPORTANT:\ )?Background\ process\ \S+\ (.*)\n
        (?:(?:Started|Handed)\ .*\n)?
        Command:\ ([\s\S]*?)\n
        (Output|Matched\ output|Output\ since\ last\ heartbeat):\n
        ([\s\S]*?)\](?:\n\n|$)
        /#)

    // MARK: Its tools

    private mutating func called(_ call: [String: Any]) {
        guard let id = call["id"] as? String, let function = call["function"] as? [String: Any],
            var name = function["name"] as? String
        else { return }
        var sent = (function["arguments"] as? String).flatMap { JSONL.object(Data($0.utf8)) } ?? [:]
        // Most of its tools, and those of other servers, are called through this one.
        if name == "tool_call", let one = (sent["calls"] as? [[String: Any]])?.first, let tool = one["name"] as? String
        {
            (name, sent) = (tool, one["arguments"] as? [String: Any] ?? [:])
        }
        switch name {
        case "search_files": out.call(id, sent["target"] as? String == "files" ? "find" : "grep", sent)
        case "process_manage": out.call(id, "process_\(sent["action"] as? String ?? "")", sent)
        case "clarify":
            let questions = (sent["questions"] as? [[String: Any]] ?? []).map { one in
                let options = (one["choices"] as? [String] ?? []).map { ["label": $0] }
                let several = one["multi_select"] ?? false
                return ["question": one["question"] ?? "", "options": options, "multiSelect": several]
            }
            out.call(id, "ask", ["questions": questions])
        case "delegate_task" where sent["tasks"] != nil:
            let tasks = (sent["tasks"] as? [[String: Any]] ?? []).map { ["task": $0["goal"] ?? ""] }
            out.call(id, "task", ["tasks": tasks])
        default: out.call(id, name, sent)
        }
    }

    private mutating func came(_ row: HermesRow) {
        guard out.calls[row.call]?.result == nil else { return }   // a compaction may leave a short copy, further on
        let words = row.words.wholeMatch(of: Self.outside.regex).map { String($0.1) } ?? row.words
        let given = JSONL.object(Data(words.utf8)) ?? [:]
        // The chats of its agents begin a moment after the call is through.
        let ids = (given["subagent_ids"] as? [String] ?? []).map { helpers[$0] ?? $0 }
        for lot in [given] + (given["units"] as? [[String: Any]] ?? []) {
            if let name = lot["delegation_id"] as? String { lots[name] = ids }
        }
        let error = given["error"] as? String ?? ""
        out.change(row.call) { call in
            call.words = given.isEmpty ? words : Self.text(given, of: call.name)
            call.failed =
                error != "" || given["success"] as? Bool == false
                || (given["exit_code"] as? NSNumber)?.intValue ?? 0 != 0
            call.notRun = error.contains(Self.no.regex) ? .denied : error.contains(Self.gone.regex) ? .skipped : nil
            call.diff = ChatLines.numbered(diff: given["diff"] as? String ?? "")
            call.helpers = ids
            call.answers = ChatLines.answers(given["responses"]) { one in
                guard one["status"] as? String == "answered" else { return nil }
                return one["user_response"] as? String ?? (one["user_response"] as? [String])?.joined(separator: ", ")
            }
        }
        if let steps = given["todos"] { out.plan(steps, words: "content") }
    }
    /// How it words the user's no, and that its question was taken back. A rule's no is worded in another way.
    private static let no = HeldRegex(
        /^BLOCKED: (?:User denied |[\w ]+ denied by user\.|write to [^\n]* was denied by the user\.)/)
    private static let gone = HeldRegex(/^BLOCKED: [\w ]+ approval was withdrawn before/)
    /// What came from elsewhere stands between words for its model.
    private static let outside = HeldRegex(
        /[^\n]*\nThe following content [^\n]*\n\n([\s\S]*)\n<\/untrusted_tool_result>/)

    /// What a tool printed or found, of all that it says.
    private static func text(_ given: [String: Any], of name: String) -> String {
        let error = (given["user_summary"] ?? given["error"]) as? String ?? ""
        let found = (given["matches"] as? [[String: Any]])?.map { one in
            "\(one["path"] ?? ""):\(one["line"] ?? ""): \(one["content"] ?? "")"
        }
        let printed =
            ["output", "content", "matches_text"].lazy.compactMap { given[$0] as? String }.first
            ?? (found ?? given["files"] as? [String])?.joined(separator: "\n")
        if !error.isEmpty { return [printed ?? "", error].filter { !$0.isEmpty }.joined(separator: "\n") }
        if let printed { return printed }
        guard !["edit", "write", "ask", "task", "todo", "grep", "find"].contains(name) else { return "" }
        let all = probe("rewriting", "a tool's result") {
            try JSONSerialization.data(withJSONObject: given, options: [.prettyPrinted, .withoutEscapingSlashes])
        }
        return String(decoding: all ?? Data(), as: UTF8.self)
    }
}
