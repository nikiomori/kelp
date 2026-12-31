import Core
import Foundation

/// The agents that Codex starts. Each is a chat of its own, in a file beside its parent's. Most of its models name one
/// by a path ("/root/look_at_retries"), and what it is to do is written for the server's eyes only; the rest say it.
extension WorkLog {
    /// The calls that start an agent, or give one more to do.
    static let codexStarts: Set<String> = ["spawn_agent", "followup_task", "send_input"]

    static func codexHelpers(_ args: [String: Any], of call: Call) -> [Helper] {
        guard codexStarts.contains(call.tool) else { return [] }
        let path = args["task_name"] ?? (call.tool == "followup_task" ? args["target"] : nil)
        let told = args["message"] as? String ?? JSONL.texts(args["items"]).first
        return [
            Helper(
                id: call.id, task: (path as? String).map(named) ?? firstLine(told) ?? "",
                kind: args["agent_type"] as? String, started: call.at)
        ]
    }

    /// The last part of an agent's path, as words.
    static func named(_ path: String) -> String {
        let words = (path as NSString).lastPathComponent.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// Which agent a call started, or that one is over: what the file says beside the calls.
    mutating func codexHelper(_ item: [String: Any], at: Date) {
        guard let id = item["agent_thread_id"] as? String ?? (item["receiver_thread_ids"] as? [String])?.first else {
            return
        }
        switch item["kind"] as? String {
        case "completed": ended(id, at: at, failed: false, report: nil)
        case "interrupted": ended(id, at: at, failed: true, report: nil)
        default:   // "started", "interacted", or the older tools' item, which has none
            guard let by = item["id"] as? String, call(by)?.helpers.isEmpty == false else { return }
            works(id, for: by, at: at)
            if let path = item["agent_path"] as? String { starters[path] = by }
            change(by) { $0.helpers[0].id = id }
        }
    }

    /// What an agent said in the end, as the one that started it hears it.
    mutating func codexReport(_ payload: [String: Any], at: Date) {
        let text = JSONL.texts(payload["content"]).joined(separator: "\n")
        if let author = payload["author"] as? String, text.hasPrefix("Message Type: FINAL_ANSWER"),
            let id = starters[author].flatMap(call)?.helpers.first?.id, let words = text.range(of: "\nPayload:\n")
        {
            // It is heard once its parent works again, and that may have given it more to do by then.
            let done = calls.last {
                $0.helpers.first.map { $0.id == id && $0.ended != nil && $0.report == nil } == true
            }
            if let done { change(done.id) { $0.helpers[0].report = Self.firstLine(String(text[words.upperBound...])) } }
        } else if text.hasPrefix("<subagent_notification>"), let start = text.firstIndex(of: "{"),
            let end = text.lastIndex(of: "}"), start < end, let told = JSONL.object(Data(text[start...end].utf8)),
            let id = told["agent_path"] as? String
        {
            let status = told["status"] as? [String: Any]   // else a word, such as "shutdown"
            ended(id, at: at, failed: status?["completed"] == nil, report: status?.values.first as? String)
        }
    }
}

extension SubagentTranscript {
    /// The same for Codex.
    public static func codexFile(parent: URL, id: String) -> URL? { CodexCopy.file(id, beside: parent) }

    /// The agents at work that Codex's chat `parent` started, by id, each with what it is there for. `known` are those
    /// whose start was heard. No hook tells of one given more to do, nor that one was stopped or its request failed.
    /// `since` is when this Codex began: the file of one that ended with the Codex before doesn't say so.
    public static func codexAtWork(parent: URL, known: Set<String>, since: Date) -> [String: String] {
        var log = WorkLog()
        log.read(ChatLines.read(parent, count: 262_144, slim: true)?.data ?? Data())
        let said = log.calls.flatMap(\.helpers).filter { $0.ended == nil }
        let tasks = Dictionary(said.map { ($0.id, $0.task) }) { $1 }.merging(known.map { ($0, "") }) { task, _ in task }
        return tasks.filter { id, _ in
            guard let file = codexFile(parent: parent, id: id) else { return known.contains(id) }
            return (FileManager.default.modified(file.path) ?? .distantPast) >= since && codexEnd(file) == nil
        }
    }

    /// `chat` with how those of its agents went that its own file says less of: what one said in the end comes there
    /// with the chat's next turn, and of one that failed nothing does.
    public static func codexEnds(
        _ chat: SessionConversation.Conversation, parent: URL, atWork: Set<String>
    ) -> SessionConversation.Conversation {
        var chat = chat, seen = atWork   // the end in an agent's file is that of the last thing it was asked
        for turn in chat.turns.indices.reversed() {
            for step in (chat.turns[turn].steps ?? []).indices.reversed() {
                guard var helper = chat.turns[turn].steps?[step].helpers?.first, seen.insert(helper.id).inserted,
                    helper.report == nil, let end = codexFile(parent: parent, id: helper.id).flatMap(codexEnd)
                else { continue }
                helper.ended = helper.ended ?? end.at
                helper.failed = end.failed ? true : nil
                helper.report = WorkLog.firstLine(end.report)
                chat.turns[turn].steps?[step].helpers = [helper]
            }
        }
        return chat
    }

    /// How the last turn in a file of Codex's ended. nil while it goes on.
    public static func codexEnd(_ url: URL) -> (at: Date, failed: Bool, report: String?)? {
        for line in JSONL.lines(ChatLines.read(url, count: 262_144, slim: true)?.data ?? Data()).reversed() {
            let entry = JSONL.object(line), payload = entry?["payload"] as? [String: Any]
            let at = JSONL.date(entry?["timestamp"]) ?? .distantPast
            switch payload?["type"] as? String {
            case "task_started": return nil
            case "turn_aborted": return (at, true, nil)
            case "task_complete":
                let error = (payload?["error"] as? [String: Any])?["message"] as? String
                return (at, error != nil, error.map(ProviderError.words) ?? payload?["last_agent_message"] as? String)
            default: continue
            }
        }
        return nil   // it began further back
    }

    /// One's own part of its file, which may begin with a copy of the chat that started it.
    static func codexOwn(_ data: Data) -> Data {
        guard let turn = data.range(of: Data(#""parent_turn_id":""#.utf8)) else { return data }
        return data[(data[..<turn.lowerBound].lastIndex(of: 10).map { $0 + 1 } ?? data.startIndex)...]
    }

    /// What one was started for, by its path in the first line of its file.
    static func codexTask(_ url: URL) -> String? {
        guard let head = Data(head: 262_144, of: url), let first = JSONL.lines(head).first else { return nil }
        return ((JSONL.object(first)?["payload"] as? [String: Any])?["agent_path"] as? String).map(WorkLog.named)
    }

    static func codexJournal(_ url: URL) throws -> SessionSubagentJournal.Journal {
        let own = codexOwn(try Data(contentsOf: url, options: .mappedIfSafe))
        var journal = SessionSubagentJournal.Journal(kind: "", task: codexTask(url)), log = WorkLog()
        log.read(own)
        journal.steps = log.calls.map(step)
        for line in JSONL.lines(own) {
            guard let entry = JSONL.object(line), let payload = entry["payload"] as? [String: Any] else { continue }
            switch (entry["type"] as? String, payload["type"] as? String) {
            case ("turn_context", _): journal.model = payload["model"] as? String ?? journal.model
            case ("response_item", "message"?) where payload["role"] as? String == "user":
                journal.told = journal.told ?? JSONL.promptText(payload["content"])
            case ("event_msg", "token_count"?):
                let last = (payload["info"] as? [String: Any])?["last_token_usage"] as? [String: Any]
                journal.context = last?["input_tokens"] as? Int ?? journal.context
            case ("event_msg", "task_complete"?):
                journal.report = payload["last_agent_message"] as? String ?? journal.report
            default: break
            }
        }
        journal.task = journal.task ?? WorkLog.firstLine(journal.told)
        return journal
    }

    /// A step by the names of Claude Code's tools, which Kelp has words for.
    static func step(_ call: WorkLog.Call) -> SubagentStep {
        let tool = call.command != nil ? "Bash" : call.patch != nil ? "Edit" : call.tool
        return SubagentStep(tool: tool, detail: ConversationTurns.step(call).detail, at: call.at)
    }
}
