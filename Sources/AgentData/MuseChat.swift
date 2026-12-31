import Core
import Foundation

/// Muse's `<id>/session.jsonl`, a record a line. A turn is a run of its own, and so is what a command in the background
/// or an agent of its wakes it for.
public enum MuseChat {
    public static let file = "session.jsonl"
    /// How much longer the log is than what the chat shows of it: Muse writes its own instructions down at each turn.
    static let rest = 16

    /// The records a chat shows. Most are for Muse alone, and some of those are long.
    fileprivate enum Kind: String {
        case began = "runtime.session.metadata", model = "run.model.configured", goal = "goal_run_binding"
        case sent = "runtime.user_intent.accepted"
        case started, retracted = "run_retracted", ended = "terminal", forked = "session.fork.turn"
        case thought = "reasoning_summary_committed", said = "assistant_message_committed"
        case called = "assistant_tool_calls_committed", over = "tool_batch.effect.terminal"
        case results = "tool_result_batch_committed", plan = "todo_snapshot_updated"
        case given = "inbox_item_drained", compacted = "context_compaction_installed"
        case typed = "user_shell.command", printed = "user_shell.result"
        case helper = "subagent.control.start_attested", reported = "subagent.control.result_ready"
        case tried = "status"

        private static let type = Data(#""payload_type":""#.utf8), event = Data(#""event":{"kind":""#.utf8)

        /// What a line is, by its bytes: it says so near its start.
        init?(_ line: Data) {
            let head = line.prefix(1000)
            func value(_ key: Data) -> String? {
                guard let start = head.range(of: key)?.upperBound,
                    let end = head[start...].firstIndex(of: UInt8(ascii: "\""))
                else { return nil }
                return String(bytes: head[start..<end], encoding: .utf8)
            }
            guard let type = value(Self.type), let name = type == "runtime.session" ? value(Self.event) : type else {
                return nil
            }
            self.init(rawValue: name)
        }
    }

    /// `url` is the log that `data` is the end of. `slim` leaves out the pictures' bytes.
    static func messages(_ data: Data, of url: URL, slim: Bool = false) -> Data {
        let folder = url.deletingLastPathComponent()
        var log = MuseLog(
            pictures: slim ? nil : folder.appendingPathComponent("input-assets/v1/sha256"),
            isHelper: folder.deletingLastPathComponent().lastPathComponent == helpers)
        for line in JSONL.lines(data) {
            // A task has events of the same names. How its requests fare is told by nothing else.
            guard let kind = Kind(line), let entry = JSONL.object(line),
                let payload = entry["payload"] as? [String: Any],
                (payload["kind"] as? String == "task") == (kind == .tried)
            else { continue }
            log.out.at = MuseLog.date(entry["recorded_at"]) ?? log.out.at
            log.read(kind, (payload["event"] ?? payload["record"]) as? [String: Any] ?? payload, payload["run_id"])
        }
        log.out.setup(model: log.model, effort: nil)
        return log.out.data
    }

    /// The folder a chat was started in.
    public static func folder(_ url: URL) -> String? {
        // The turns of a chat it was forked from come first.
        let facts = JSONL.lines(Data(head: 1 << 20, of: url) ?? Data()).first { Kind($0) == .began }
        let record = facts.flatMap(JSONL.object)?["payload"] as? [String: Any]
        return (record?["record"] as? [String: Any])?["workspace_root"] as? String
    }

    static let helpers = "subagent"
    /// Whether the log at `path` is one of an agent that a chat started.
    public static func isHelper(_ path: some StringProtocol) -> Bool { path.contains("/\(helpers)/") }

    /// The log of an agent that the chat in `url` started.
    public static func helper(_ id: String, of url: URL) -> URL? {
        guard UUID(uuidString: id) != nil else { return nil }
        return url.deletingLastPathComponent().appendingPathComponent("\(helpers)/\(id)/\(file)")
    }
}

/// Reads the records in their order.
private struct MuseLog {
    /// Where the pictures are, by what they hold. nil leaves their bytes out.
    let pictures: URL?
    /// Whether it is the log of an agent another one started.
    let isHelper: Bool
    var out = PiLines(), model: String?
    /// The pictures a prompt came with, and the prompt's place in `out`, by its run.
    private var shown: [String: [[String: Any]]] = [:], prompts: [String: Int] = [:]
    /// The runs that go on with a goal, with words of Muse's own.
    private var goals: Set<String> = []
    /// The commands typed after !, and the ids of the helpers' chats by the helpers' own.
    private var typed: [String: String] = [:], helpers: [String: String] = [:]

    init(pictures: URL?, isHelper: Bool) {
        self.pictures = pictures
        self.isHelper = isHelper
    }

    static func date(_ microseconds: Any?) -> Date? {
        (microseconds as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1_000_000) }
    }

    mutating func read(_ kind: MuseChat.Kind, _ event: [String: Any], _ run: Any?) {
        let run = run as? String ?? "", text = event["text"] as? String ?? ""
        switch kind {
        case .began: break
        case .model: model = event["model_id"] as? String ?? model
        case .sent:
            if let id = event["intent_id"] as? String { shown[id] = images(event["refill_blocks"]) }
        case .goal:
            if (event["record"] as? [String: Any])?["authority_kind"] as? String == "continuation" { goals.insert(run) }
        case .started:
            guard !goals.contains(run) else { return }
            prompts[run] = out.all.count
            ask(event["prompt"] as? String ?? "", shown[run] ?? [])
        case .retracted:   // stopped before a word: the prompt is in Muse's field again
            if let place = prompts.removeValue(forKey: run) { out.cut(from: place) }
        case .ended:
            switch event["terminal"] as? String {
            case "completed": out.done()
            case "failed": out.failed(event["reason"])
            case "cancelled": out.stopped()
            default: break
            }
        case .forked: forked(event["turn"] as? [String: Any] ?? [:])
        case .thought: out.say([["type": "thinking", "thinking": text]])
        case .said: out.say([ChatLines.text(text)])
        case .called: for call in event["tool_calls"] as? [[String: Any]] ?? [] { called(call) }
        case .over:
            let outcome = event["outcome"] as? [String: Any], end = outcome?["task_completion"] as? [String: Any]
            let ends = [outcome, end?["terminal"] as? [String: Any]].map { $0?["kind"] as? String }
            out.change(event["call_id"]) { $0.failed = ends.contains("failed") }
        case .results:   // of all the calls made at once, which may be over long before
            for result in event["results"] as? [[String: Any]] ?? [] {
                came(of: result["tool_call_id"], result["text"] as? String ?? "")
            }
        case .plan: out.plan(event["items"], words: "text")
        case .given: given(event["delivery_snapshot"] as? [String: Any] ?? [:])
        case .compacted:   // how much it left is Muse's guess
            let words = (event["replacement"] as? [String: Any])?["text"] as? String ?? ""
            out.compacted(words.firstMatch(of: Self.summary.regex).map { String($0.1) } ?? words)
        case .typed:
            if let id = event["command_id"] as? String { typed[id] = event["command_text"] as? String }
        case .printed:
            guard let id = event["command_id"] as? String, let command = typed[id] else { return }
            out.add(["role": "bashExecution", "command": command, "output": event["visible_output"] ?? ""])
        case .helper:
            guard let id = event["subagent_session_id"] as? String else { return }
            if let own = event["subagent_id"] as? String { helpers[own] = id }
            out.change(event["dispatched_via_tool_call_id"]) { $0.helpers.append(id) }
        case .reported:
            guard let id = (event["subagent_id"] as? String).flatMap({ helpers[$0] }) else { return }
            out.ended(agent: id, failed: !(event["error_kind"] is NSNull? ?? true), report: text)
        case .tried: tried(event)
        }
    }

    /// A request that failed and is sent again: one that broke off is told in words, one that wasn't taken by its kind.
    private mutating func tried(_ event: [String: Any]) {
        let details = event["details"] as? [String: Any], facets = details?["facets"] as? [[String: Any]]
        guard let failed = facets?.first(where: { $0["next_attempt"] != nil }) else { return }
        guard let kind = failed["error_kind"] as? String,
            Self.failures[kind] != nil || details?["phase"] as? String == "retry_scheduled"
        else { return out.failed(event["message"]) }
        let status = (failed["http_status"] as? NSNumber).map { " (HTTP \($0))" } ?? ""
        out.failed((Self.failures[kind] ?? kind.replacing("_", with: " ")) + status)
    }
    /// As Muse's terminal words them. Each fourth try that reaches nobody is of the last two kinds.
    private static let failures = [
        "server": "server error", "transport": "connection failed",
        "transport_connect_unreachable": "connection failed", "transport_local_offline": "connection failed"
    ]

    private static let summary = HeldRegex(/<summary>([\s\S]*)<\/summary>/)
    private static let role = HeldRegex(/Role: (.*)\nObjective: ([\s\S]*)/)

    // MARK: What was said

    private mutating func ask(_ words: String, _ pictures: [[String: Any]]) {
        guard isHelper, let told = words.wholeMatch(of: Self.role.regex) else {
            return out.ask(MusePath.unmarked(words), pictures)
        }
        out.begin(task: String(told.2), agent: String(told.1))
    }

    /// A turn from before the chat was forked, or gone back in.
    /// Limit: its steps aren't in this log.
    private mutating func forked(_ turn: [String: Any]) {
        let times = turn["source"] as? [String: Any]
        out.at = Self.date(times?["started_recorded_at"]) ?? out.at
        ask(turn["prompt"] as? String ?? "", [])
        out.at = Self.date(times?["answer_recorded_at"]) ?? out.at
        out.say([ChatLines.text(turn["answer"] as? String ?? "")])
        out.done()
    }

    /// What reached it while it worked: the user's words, or the end of a command in the background.
    private mutating func given(_ item: [String: Any]) {
        let source = item["source"] as? [String: Any], body = item["body"] as? String ?? ""
        switch source?["source"] as? String {
        case "user_steer":
            let sent = item["payload"] as? [String: Any]
            guard sent?["user_shell"] == nil else { return }   // it has records of its own
            ask(sent?["prompt"] as? String ?? body, images(sent?["refill_blocks"]))
        case "goal_control" where source?["action"] as? String == "set":   // the turn it begins has no prompt
            guard let goal = body.firstMatch(of: /<objective>([\s\S]*?)<\/objective>/)?.1 else { return }
            out.ask("/goal " + (CFXMLCreateStringByUnescapingEntities(nil, String(goal) as CFString, nil) as String))
        case "background_task_terminal":
            func value(_ key: String) -> String? {
                body.split(whereSeparator: \.isNewline).first { $0.hasPrefix(key) }.map {
                    String($0.dropFirst(key.count))
                }
            }
            let command = value("bash_command_json: ").flatMap { JSONL.value(Data($0.utf8)) }
            guard let name = value("bash_description: ") ?? command as? String else { return }
            out.ended(
                command: command as? String, name: name, failed: source?["terminal_kind"] as? String != "completed")
        case "monitor_event":   // a line of what it watches, or its end without a word
            let name = String((item["summary"] as? String ?? "").trimmingPrefix("Monitor event: "))
            if body.isEmpty { out.ended(command: nil, name: name) } else { out.heard(name, body) }
        default: break
        }
    }

    private func images(_ blocks: Any?) -> [[String: Any]] {
        (blocks as? [[String: Any]] ?? []).compactMap { block in
            guard let asset = block["asset"] as? [String: Any], let mime = asset["media_type"] as? String,
                mime.hasPrefix("image/"), let name = asset["digest"] as? String,
                name.allSatisfy({ $0.isASCII && $0.isHexDigit })
            else { return nil }
            return PiLines.picture(mime, pictures?.appendingPathComponent("\(name.prefix(2))/\(name)"))
        }
    }

    // MARK: Its tools

    private mutating func called(_ call: [String: Any]) {
        guard let id = call["call_id"] as? String, let name = call["name"] as? String else { return }
        let sent = (call["args"] as? String).flatMap { JSONL.object(Data($0.utf8)) } ?? [:]
        switch name {
        case "search": out.call(id, "grep", sent)
        case Self.spawn: out.call(id, name, ["task": sent["objective"] ?? "", "agent": sent["role"] ?? ""])
        default: out.call(id, name, sent)
        }
    }
    private static let spawn = "subagent_spawn"

    private mutating func came(of id: Any?, _ words: String) {
        let given = JSONL.object(Data(words.utf8))
        out.change(id) { call in
            // What a command printed comes in an object.
            call.notRun = words.hasPrefix("tool denied: approval aborted") ? .denied : nil
            call.failed =
                call.failed || call.notRun != nil || (given?["exit_code"] as? NSNumber)?.intValue ?? 0 != 0
            call.words = given.map { Self.text($0) ?? words } ?? words
            call.answers = Self.answers(given, to: call.sent["questions"])
            // Its result has the lines only for an edit in one place.
            if !call.failed { call.diff = Self.diff(call.sent) }
        }
        // What the user typed in place of an answer.
        if let own = (given?["clarification"] as? [String: Any])?["content"] as? String { out.ask(own) }
    }

    /// What it printed or found. nil for what isn't a command's. The rest of what Muse is told is for Muse.
    private static func text(_ given: [String: Any]) -> String? {
        guard let printed = given["output"] as? String else { return given["execution_state"] == nil ? nil : "" }
        guard printed.hasPrefix("<persisted-output>") else { return printed }   // the regex would read all of it
        return printed.wholeMatch(of: long.regex).map { String($0.1) } ?? printed
    }
    private static let long = HeldRegex(
        /<persisted-output>\nOutput too large[^\n]*\n\nPreview [^\n]*\n([\s\S]*)\n<\/persisted-output>\s*/)

    /// The lines an edit changed.
    private static func diff(_ sent: [String: Any]) -> [String] {
        let places = (sent["edits"] as? [[String: Any]] ?? [sent]).compactMap { edit -> [String]? in
            guard let old = edit["find"] as? String, let new = edit["replace"] as? String else { return nil }
            return AskedEdit.numbered(from: old, to: new)
        }
        return Array(places.joined(separator: ["..."]))
    }

    private static func answers(_ given: [String: Any]?, to asked: Any?) -> [ChatLines.Answer] {
        let given = given?["answers"] as? [[String: Any]] ?? []
        return ChatLines.answers(asked) { question in
            guard let one = given.first(where: { $0["id"] as? String == question["id"] as? String }) else { return nil }
            let picked = one["selected_labels"] as? [String] ?? [one["selected_label"] as? String].compactMap { $0 }
            let own = ["free_text", "note"].compactMap { one[$0] as? String }.filter { !$0.isEmpty }
            return ConversationTurns.Reader.plain(picked + own)
        }
    }
}
