import Core
import Foundation
import SQLite3

/// A bot's chat in OpenBot: a thread of `projection_thread_messages`. It is named by the database's URL with the
/// thread after a "#", and a job in it by the ids of what was sent for it (`projection_deliveries`) after a "/".
/// Limit: what a step did is known once its turn ends, and what it printed isn't kept.
public enum OpenBotChat {
    static func url(_ thread: String, sent: [String] = [], in db: URL) -> URL? {
        let name = ([thread] + (sent.isEmpty ? [] : [sent.joined(separator: ",")])).joined(separator: "/")
        return ([thread] + sent).allSatisfy(plain) ? URL(string: db.absoluteString + "#" + name) : nil
    }
    /// Whether an id can stand in a URL and a statement as it is.
    private static func plain(_ id: String) -> Bool {
        !id.isEmpty && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
    /// The same chat with only what `sent` asked for in it.
    public static func job(_ chat: URL, sent: [String]) -> URL? {
        chat.fragment.flatMap { url($0, sent: sent, in: URL(fileURLWithPath: chat.path)) }
    }

    /// The rows of `chat`'s thread in a table that has a `turn_id`.
    private static func rows(_ chat: URL) -> String {
        let parts = (chat.fragment ?? "").split(separator: "/")
        let sent = parts.dropFirst().flatMap { $0.split(separator: ",") }.map(String.init)
        let job = "(SELECT turn_id FROM projection_deliveries WHERE delivery_id IN \(list(sent)))"
        return "m.thread_id = '\(parts.first ?? "")'" + (sent.isEmpty ? "" : " AND m.turn_id IN \(job)")
    }

    /// The ids of deliveries as a statement's list.
    static func list(_ sent: [String]) -> String {
        "(\(sent.filter(plain).map { "'\($0)'" }.joined(separator: ",")))"
    }
    /// The states of a delivery that hasn't ended.
    static let going = "('queued', 'starting', 'running')"
    /// The turns that ran for nothing but the deliveries in `sent`. OpenBot takes up all that waits in one turn.
    static func turns(only sent: String) -> String {
        let turns = "SELECT turn_id FROM projection_deliveries WHERE turn_id IS NOT NULL AND delivery_id"
        return "(\(turns) IN \(sent) EXCEPT \(turns) NOT IN \(sent))"
    }

    /// What `job` came to, asked of the bot that `whole` is a look at.
    static func look(at job: OpenBot.Job, of whole: OpenBot.Look, in db: URL) -> OpenBot.Look {
        var look = OpenBot.Look(bot: whole.bot, chat: whole.chat, folder: whole.folder)
        look.job = job.session
        let mine =
            "FROM projection_deliveries d LEFT JOIN projection_turns t ON t.turn_id = d.turn_id "
            + "WHERE d.delivery_id IN \(list(job.sent))"
        let active = "(SELECT active_turn_id FROM projection_threads WHERE thread_id = '\(whole.chat.fragment ?? "")')"
        AgentDatabases.query(
            db, "SELECT COALESCE(MAX(d.status IN \(going)), 0), COALESCE(MAX(d.turn_id = \(active)), 0) \(mine)"
        ) { st in
            look.works = AgentDatabases.int(st, 0) == 1
            look.holds = AgentDatabases.int(st, 1) == 1 && !whole.holds
        }
        var ended: [String: (ran: Bool, why: String)] = [:]
        let over = "d.status NOT IN \(going) AND (d.turn_id IS NULL OR t.completed_at IS NOT NULL)"
        AgentDatabases.query(db, "SELECT d.delivery_id, d.turn_id IS NOT NULL, d.error \(mine) AND \(over)") { st in
            ended[AgentDatabases.text(st, 0)] = (AgentDatabases.int(st, 1) == 1, AgentDatabases.text(st, 2))
        }
        guard let id = job.sent.last(where: { ended[$0] != nil }), let end = ended[id] else { return look }
        var turn = OpenBot.Turn(id: id)
        if end.ran, let only = self.job(whole.chat, sent: [id]), let last = last(only, in: db).turn {
            (turn.answer, turn.failure) = (last.answer, last.failure)
        } else if !end.why.isEmpty {
            turn.failure = end.why
        }
        look.last = turn
        return look
    }

    /// What it says on its way isn't its answer, and neither is a card in the chat.
    private static let asides = """
        ('commentary', 'question_prompt', 'plan', 'subagents', 'memory-changes', 'agent_attachment', \
        'routine_quiet_answer')
        """

    /// The last turn that ended, but for those in `others`, and whether its answer was looked at in OpenBot.
    static func last(_ chat: URL, but others: String = "()", in db: URL) -> (turn: OpenBot.Turn?, seen: Bool) {
        var turn: OpenBot.Turn?, seen = false
        let sql = """
            SELECT m.turn_id, m.status,
             (SELECT json_extract(message_json, '$.text') FROM projection_thread_messages
              WHERE thread_id = m.thread_id AND turn_id = m.turn_id AND author = 'assistant'
               AND COALESCE(item_type, '') NOT IN \(asides) AND json_extract(message_json, '$.text') <> ''
              ORDER BY created_at DESC, ordinal DESC LIMIT 1),
             COALESCE(
              (SELECT json_extract(message_json, '$.text') FROM projection_thread_messages
               WHERE thread_id = m.thread_id AND message_id = m.turn_id || ':turn-failure'),
              (SELECT error FROM projection_deliveries WHERE turn_id = m.turn_id AND error <> '')),
             (SELECT COALESCE(MAX(created_at), '') FROM projection_thread_messages
              WHERE thread_id = m.thread_id AND author = 'assistant')
             <= (SELECT created_at FROM projection_thread_messages
              WHERE thread_id = m.thread_id AND message_id IN
               (SELECT through_message_id FROM projection_thread_reads WHERE thread_id = m.thread_id)
              ORDER BY created_at DESC LIMIT 1)
            FROM projection_turns m WHERE \(rows(chat)) AND m.completed_at IS NOT NULL AND m.turn_id NOT IN \(others)
            ORDER BY m.completed_at DESC, m.rowid DESC LIMIT 1
            """
        AgentDatabases.query(db, sql) { st in
            let answer = AgentDatabases.text(st, 2), why = AgentDatabases.text(st, 3)
            turn = .init(id: AgentDatabases.text(st, 0))
            switch AgentDatabases.text(st, 1) {
            case "completed": turn?.answer = answer.isEmpty ? nil : answer
            case "failed": turn?.failure = why
            default: break
            }
            seen = AgentDatabases.int(st, 4) == 1
        }
        return (turn, seen)
    }

    /// A line of the chat, when its turn began, and when it was written.
    private struct Line {
        var began: String, at: String, message: [String: Any]
        var entry: [String: Any] { ChatLines.message(message, at: JSONL.date(at) ?? .distantPast) }
    }

    /// Returns the last messages of the chat that take `count` bytes as pi's, and whether those are all.
    static func read(_ url: URL, count: Int) -> (data: Data, whole: Bool)? {
        guard let thread = url.fragment?.split(separator: "/").first else { return nil }
        return AgentDatabases.copied(url) { db in
            var names: [String: String] = [:], setup: [[String: Any]] = []
            AgentDatabases.query(db, "SELECT agent_json, thread_id FROM projection_agents") { st in
                guard let own = JSONL.object(AgentDatabases.blob(st, 0)), let id = own["id"] as? String else { return }
                names[id] = own["name"] as? String
                guard AgentDatabases.text(st, 1) == thread else { return }
                setup = ChatLines.setup(model: own["model"] as? String, effort: own["reasoningEffort"] as? String)
            }
            var messages: [[Line]] = [], size = 0, whole = true
            // What is sent while it works waits with an earlier time than the end of the turn before it.
            let sql = """
                SELECT m.message_json,
                 COALESCE((SELECT started_at FROM projection_turns WHERE turn_id = m.turn_id), m.created_at),
                 (SELECT json_group_object(attachment_id, path) FROM projection_attachments WHERE attachment_id IN
                  (SELECT json_extract(value, '$.id') FROM json_each(m.message_json, '$.attachments')))
                FROM projection_thread_messages m WHERE \(rows(url)) ORDER BY m.created_at DESC, m.ordinal DESC
                """
            AgentDatabases.query(db, sql) { st in
                guard size < count else { return whole = false }
                let raw = AgentDatabases.blob(st, 0)
                size += raw.count
                guard let message = JSONL.object(raw) else { return }
                let files = JSONL.object(AgentDatabases.blob(st, 2)) as? [String: String] ?? [:]
                messages.append(lines(message, began: AgentDatabases.text(st, 1), files: files, names: names))
            }
            let sorted = messages.reversed().flatMap { $0 }.enumerated().sorted {
                ($0.element.began, $0.element.at, $0.offset) < ($1.element.began, $1.element.at, $1.offset)
            }
            return (ChatLines.data(sorted.map(\.element.entry) + setup), whole)
        }
    }

    private static func lines(
        _ message: [String: Any], began: String, files: [String: String], names: [String: String]
    ) -> [Line] {
        let at = message["createdAt"] as? String ?? "", kind = message["itemType"] as? String ?? ""
        let words = message["text"] as? String ?? "", from = message["author"] as? String
        func said(_ role: String, _ words: String) -> [Line] {
            words.isEmpty
                ? [] : [Line(began: began, at: at, message: ["role": role, "content": [ChatLines.text(words)]])]
        }
        let sent = (message["attachments"] as? [[String: Any]] ?? []).compactMap { file -> String? in
            guard let name = file["name"] as? String else { return nil }
            guard from == "assistant", let path = (file["id"] as? String).flatMap({ files[$0] }) else { return name }
            let picture = (file["mimeType"] as? String)?.hasPrefix("image/") == true
            return "\(picture ? "!" : "")[\(name)](\(URL(fileURLWithPath: path).absoluteString))"
        }
        let all = ([words] + sent).filter { !$0.isEmpty }.joined(separator: "\n\n")
        switch (from, kind) {
        case ("user", "agent_welcome"): return []   // what OpenBot has a new bot say hello with
        case ("user", "routine"):
            let name = (message["routine"] as? [String: Any])?["name"] as? String ?? ""
            return said("user", [name, all].filter { !$0.isEmpty }.joined(separator: "\n\n"))
        case ("user", _): return said("user", all)
        case ("agent", _):   // another bot
            let name = (message["senderAgentId"] as? String).flatMap { names[$0] }
            return said("user", [name, all].compactMap { $0 }.joined(separator: ": "))
        case ("assistant", "question_prompt"): return question(message, began: began, at: at)
        case ("assistant", _): return steps(message, began: began) + said("assistant", all)
        case ("system", "context-reset"): return said("user", "/clear")
        case ("system", "turn-failure-notice"), ("system", "no-answer-notice"): return said("assistant", words)
        default: return []
        }
    }

    /// A call, and what is known of what came of it: nothing while it waits.
    private static func call(
        _ id: String, _ name: String, _ sent: [String: Any], _ time: (began: String, at: String, ended: String?),
        result: String, failed: Bool = false, answers: [ChatLines.Answer] = []
    ) -> [Line] {
        let call = Line(
            began: time.began, at: time.at, message: ["role": "assistant", "content": [ChatLines.call(id, name, sent)]])
        guard let ended = time.ended else { return [call] }
        let came = ChatLines.result(id, [ChatLines.text(result)], diff: [], failed: failed, answers: answers)
        return [call, Line(began: time.began, at: ended, message: came)]
    }

    /// What it asked in the chat, and the answer. `resolution` is null while it waits for one.
    private static func question(_ message: [String: Any], began: String, at: String) -> [Line] {
        guard let id = message["id"] as? String, let prompt = message["questionPrompt"] as? [String: Any] else {
            return []
        }
        let questions = prompt["questions"] as? [[String: Any]] ?? [], outcome = prompt["resolution"] as? [String: Any]
        let given = outcome?["responses"] as? [String: [String: Any]] ?? [:]
        let answers = ChatLines.answers(questions) { question in
            (question["id"] as? String).flatMap { given[$0]?["answers"] as? [String] }?.joined(separator: ", ")
        }
        return call(
            id, "AskUserQuestion", ["questions": questions], (began, at, outcome.map { _ in at }),
            result: answers.map { "\($0.question) \($0.answer)" }.joined(separator: "\n"), answers: answers)
    }

    /// The tools of a turn, which its last message holds. Each has a sentence about it, a command or not.
    private static func steps(_ message: [String: Any], began: String) -> [Line] {
        let trace = message["trace"] as? [String: Any]
        return (trace?["steps"] as? [[String: Any]] ?? []).flatMap { step -> [Line] in
            guard step["kind"] as? String == "tool", let id = step["id"] as? String,
                let at = step["startedAt"] as? String, case let name = step["toolName"] as? String ?? "tool",
                name != "AskUserQuestion"   // it is a message of its own
            else { return [] }
            let words = (step["text"] as? String ?? "").trimmingCharacters(in: ["…", " "])
            let command = step["command"] as? String, reads = "Reading the file "
            var sent: [String: Any] = ["title": words]
            if let command { sent = ["command": command] }
            if name == "Read", words.hasPrefix(reads) { sent = ["path": String(words.dropFirst(reads.count))] }
            // A connector's tool is named as Claude Code names one.
            let own = name.split(separator: ".", maxSplits: 1)
            let result = [command.map { "$ " + $0 } ?? words, step["error"] as? String].compactMap { $0 }
            return call(
                id, own.count == 2 ? "mcp__" + own.joined(separator: "__") : name, sent,
                (began, at, step["endedAt"] as? String ?? trace?["endedAt"] as? String ?? at),
                result: result.joined(separator: "\n\n"), failed: step["failed"] as? Bool == true)
        }
    }
}
