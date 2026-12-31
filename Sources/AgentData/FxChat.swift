import Core
import Foundation

/// fx's `<id>/log.jsonl`, a record a line. The words and the calls of a step are in it as the calls begin, and again
/// once they are through.
public enum FxChat {
    public static let file = "log.jsonl"

    /// The records a chat shows. Most are for fx alone, and some of those are long.
    fileprivate enum Kind: String {
        case began = "session_created", set
        case started = "turn_started", ended = "turn_committed", stopped = "turn_interrupted"
        case continued = "turn_continued", dropped = "superseded"
        case asked = "user", steered = "steering"
        case saying = "assistant_running", said = "assistant", unsaid = "tool_running_discarded"
        case calling = "tool_running", called = "tool_call", result = "tool_result", changed = "file_review"
        case requested = "model_call", cut = "interruption", compacted
        case helper = "child_spawned", helperEnded = "child_finished"

        private static let kind = Data(#""kind":""#.utf8), type = Data(#""type":""#.utf8)

        /// What a line is, by its bytes: it says so at its start.
        init?(_ line: Data) {
            let head = line.prefix(200)
            func value(_ key: Data) -> String? {
                guard let start = head.range(of: key)?.upperBound,
                    let end = head[start...].firstIndex(of: UInt8(ascii: "\""))
                else { return nil }
                return String(bytes: head[start..<end], encoding: .utf8)
            }
            guard let kind = value(Self.kind), let name = kind == "item" ? value(Self.type) : kind else { return nil }
            self.init(rawValue: name)
        }
    }

    /// `url` is the log that `data` is the end of. `slim` leaves out the pictures' bytes and the end of a long output.
    static func messages(_ data: Data, of url: URL, slim: Bool = false) -> Data {
        var log = FxLog(blobs: slim ? nil : url.deletingLastPathComponent().appendingPathComponent("blobs"))
        for line in JSONL.lines(data) {
            guard let kind = Kind(line), let entry = JSONL.object(line) else { continue }
            if let at = (entry["ts"] as? NSNumber)?.doubleValue { log.out.at = Date(timeIntervalSince1970: at / 1000) }
            log.read(kind, entry, entry["data"] as? [String: Any] ?? [:])
        }
        log.out.setup(model: log.model, effort: log.effort)
        return log.out.data
    }

    /// What a chat's first line says of it: the folder it was started in, and the chat whose agent has it.
    public static func began(_ url: URL) -> (folder: String?, parent: String?)? {
        let line = JSONL.lines(Data(head: 1 << 16, of: url) ?? Data()).first
        guard let line, Kind(line) == .began, let entry = JSONL.object(line) else { return nil }
        return (entry["workspace"] as? String, entry["parent"] as? String)
    }

    /// The folder a chat was started in. nil for one of an agent that another chat has.
    public static func folder(_ url: URL) -> String? { began(url).flatMap { $0.parent == nil ? $0.folder : nil } }

    /// The log of an agent that the chat in `url` started. It stands beside its own.
    public static func helper(_ id: String, of url: URL) -> URL? {
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-".contains($0)) })
        else { return nil }
        return url.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("\(id)/\(file)")
    }
}

/// Reads the records in their order.
private struct FxLog {
    /// Where what is long is kept, by what it holds. nil leaves it out.
    let blobs: URL?
    var out = PiLines(), model: String?, effort: String?
    private var isHelper = false
    /// Where the turn begins among the lines, and what it was asked.
    private var turn = (from: 0, asked: "")
    /// Whether the chat has why the turn failed, if it does.
    private var isExplained = false
    /// The turn before it, when that ended with fx itself.
    private var broken: (from: Int, asked: String)?
    /// How this one goes on with it: after its lines, or with all of them again.
    private var goesOn: (Bool, after: Bool) = (false, false)
    /// The step whose calls run: where it begins, the lines of its words, and those words.
    private var step: Int?, places: [Int] = [], words = ""

    init(blobs: URL?) { self.blobs = blobs }

    mutating func read(_ kind: FxChat.Kind, _ entry: [String: Any], _ data: [String: Any]) {
        let text = data["text"] as? String ?? ""
        switch kind {
        case .began: isHelper = entry["parent"] is String
        case .set:
            guard entry["key"] as? String == "prefs", let value = entry["value"] as? [String: Any] else { return }
            model = value["model"] as? String ?? model
            effort = (value["effort"] as? String).flatMap { $0 == "auto" ? nil : $0 }
        case .started:
            stepped()
            (turn, goesOn, isExplained) = ((out.all.count, ""), (false, false), false)
        case .continued: goesOn = (true, data["extends"] as? Bool == true)
        case .asked: asked(text, images(data["images"]))
        case .steered where text != Self.resumes: given(text)
        case .saying:
            step = step ?? out.all.count
            places.append(out.all.count)
            out.say([ChatLines.text(new(text))])
        case .said: said(text, data["provider_replay"])
        case .unsaid:
            if let step { out.cut(from: step) }
            stepped()
        case .calling: called(data)
        case .called:
            called(data)
            stepped()
        case .result: came(data)
        case .changed: out.change(data["call_id"]) { $0.diff = Self.diff(data["rows"]) }
        case .requested:
            guard data["purpose"] as? String == "turn" else { return }
            model = data["model"] as? String ?? model
            guard data["outcome"] as? String == "failed" else { return }
            // Without words of the provider's it is an error's name in fx's program: "UnknownHostName".
            let name = (data["failure"] as? String)?.replacing(/([a-z])([A-Z])/) { "\($0.1) \($0.2.lowercased())" }
            out.failed(data["failure_detail"] as? String ?? name)
            isExplained = true
        case .cut: out.say([ChatLines.text(new(data["partial_text"] as? String ?? ""))])
        case .ended:
            broken = nil
            out.done()
        case .stopped:
            broken = ["closed", "crash"].contains(entry["reason"] as? String) ? turn : nil
            while let id = out.open() { out.change(id) { _ in } }
            if entry["reason"] as? String == "cancel" { out.stopped() }
            // A picture that it can't send, say.
            if entry["reason"] as? String == "failed", !isExplained { out.failed("fx says why in its terminal") }
        case .dropped:
            out.cut(from: turn.from)
            stepped()
            isExplained = true
        case .compacted:
            let summary = data["summary"] as? String ?? ""
            out.compacted(summary.hasPrefix("fx-compactor-") ? "" : summary)   // one of its own making is for it alone
        case .helper:
            guard let id = entry["child"] as? String else { return }
            let name = data["agent"] as? String
            out.change(out.open { $0.name == "task" && $0.sent["agent"] as? String == name }) { $0.helpers.append(id) }
        case .helperEnded:
            guard let id = entry["child"] as? String else { return }
            out.ended(agent: id, failed: entry["outcome"] as? String != "ok")
        case .steered: break
        }
    }
    /// What it tells its model as a turn goes on that ended with fx.
    private static let resumes = "Resuming from unexpected session interruption."

    // MARK: What was said

    private mutating func asked(_ words: String, _ pictures: [[String: Any]]) {
        if goesOn.0, let broken, broken.asked == words {
            turn = broken
            if goesOn.after { return }
            out.cut(from: broken.from)
        }
        turn.asked = words
        if isHelper, out.all.isEmpty { out.begin(task: words) } else { given(words, pictures) }
    }

    /// What reached it: the user's words, or those of an agent of its own or of a command it watches.
    private mutating func given(_ words: String, _ pictures: [[String: Any]] = []) {
        guard let head = words.prefixMatch(of: Self.frame.regex),
            let sent = JSONL.object(Data(words[head.range.upperBound...].utf8))
        else { return out.ask(words, pictures) }
        let name = sent["agent"] as? String ?? "", message = sent["message"] as? String ?? ""
        switch head.1 {
        case "Subagent report":
            guard let id = sent["child_id"] as? String else { return }
            let failed = sent["outcome"] as? String != "completed"
            out.ended(agent: id, failed: failed, report: sent["output"] as? String ?? "")
        case "Monitor event" where message.hasPrefix("monitor ended: "): out.ended(command: nil, name: name)
        default: out.heard(name, message)
        }
    }
    private static let frame = HeldRegex(/(Subagent report|Subagent message|Monitor event) \(untrusted [^)\n]*\):\n/)

    /// What `text`, all that a step said so far, adds to what it had said.
    private mutating func new(_ text: String) -> String {
        defer { words = text }
        return text.hasPrefix(words) ? String(text.dropFirst(words.count)) : text
    }

    private mutating func stepped() { (step, places, words) = (nil, [], "") }

    /// All the words of a step. They stand before its calls, which may be there already.
    private mutating func said(_ text: String, _ replay: Any?) {
        var blocks = text.isEmpty ? [] : [ChatLines.text(text)]
        if let thought = Self.thought(replay) { blocks.insert(["type": "thinking", "thinking": thought], at: 0) }
        guard let step else { return out.say(blocks) }
        for place in places { out.put([], at: place) }
        out.put(blocks + out.blocks(at: step), at: step)
        (places, words) = ([], "")
    }

    /// What it thought, which each provider sends in its own shape.
    private static func thought(_ replay: Any?) -> String? {
        guard let kept = (replay as? [String: Any])?["parts_json"] as? String,
            let all = JSONL.value(Data(kept.utf8))
        else { return nil }
        let parts = all as? [[String: Any]] ?? [all as? [String: Any] ?? [:]]
        let texts = parts.filter { $0["offset"] == nil }.flatMap { part in   // one with a place is in the answer, too
            (part["summary"] as? [[String: Any]])?.compactMap { $0["text"] as? String }
                ?? [
                    ["reasoning_content", "reasoning", "thinking", "text"].lazy.compactMap { part[$0] as? String }.first
                ]
                .compactMap(\.self)
        }
        let text = texts.joined(separator: "\n\n")
        return text.isEmpty ? nil : text
    }

    private func images(_ all: Any?) -> [[String: Any]] {
        (all as? [[String: Any]] ?? []).compactMap { image in
            (image["media_type"] as? String).map { PiLines.picture($0, blob(image["blob"])) }
        }
    }

    private func blob(_ name: Any?) -> URL? {
        guard let name = name as? String, name.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return blobs?.appendingPathComponent(name)
    }

    // MARK: Its tools

    /// A call is written down as it begins, and once more with what came of it.
    private mutating func called(_ call: [String: Any]) {
        guard let id = call["call_id"] as? String, out.calls[id] == nil, let name = call["tool_name"] as? String
        else { return }
        step = step ?? out.all.count
        let sent = (call["arguments_json"] as? String).flatMap { JSONL.object(Data($0.utf8)) } ?? [:]
        let action = sent["action"] as? String
        if name == "subagent", action == "message" {
            out.call(id, "task", ["task": sent["message"] ?? "", "agent": sent["agent"] ?? ""])
        } else if name == "toolbox", let tool = sent["run"] as? String {   // an MCP server's
            out.call(id, tool, sent["arguments"] as? [String: Any] ?? [:])
        } else if name == "shell", let action, action != "run" {   // with a command that runs already
            out.call(id, "shell_\(action)", sent)
        } else {
            out.call(id, name, sent)
        }
    }

    private mutating func came(_ result: [String: Any]) {
        // The start of a long one stands in the log, all of it in a file.
        let kept = result["preview"] as? String ?? "", size = (result["output_bytes"] as? NSNumber)?.intValue ?? 0
        let name = (result["artifact_ref"] as? String)?.trimmingPrefix("result-").prefix { $0 != "." }
        let file = kept.utf8.count < size ? blob(name.map(String.init)) : nil
        let whole = file.flatMap { FileManager.default.contents(atPath: $0.path) }
        out.change(result["call_id"]) { call in
            call.failed = result["status"] as? String == "failure"
            Self.take(whole.map { String(decoding: $0, as: UTF8.self) } ?? kept, into: &call)
            call.diff = Self.diff((result["committed_file_presentation"] as? [String: Any])?["lines"])
        }
        // What the user typed with a no.
        for words in result["permission_feedback"] as? [String] ?? [] { out.ask(words) }
    }

    /// Takes what a tool said, without what is only for fx.
    private static func take(_ words: String, into call: inout PiLines.Call) {
        call.words = words
        guard let first = words.first, "{[".contains(first), let given = json(words) else {
            guard let start = words.prefixMatch(of: file.regex)?.range.upperBound else { return }
            let end = words.range(of: "\n</content>", options: .backwards)?.lowerBound ?? words.endIndex
            call.words = String(words[start..<max(start, end)])
            return
        }
        call.answers = ChatLines.answers(given) { $0["answer"] as? String }
        if !call.answers.isEmpty { call.words = "" }
        guard let given = given as? [String: Any] else { return }
        if let printed = given["output_delta"] as? String {
            call.words = printed
            call.failed = call.failed || (given["exit_code"] as? NSNumber)?.intValue ?? 0 != 0
        } else if let error = given["error"] as? [String: Any], let said = error["message"] as? String {
            call.words = said
            call.notRun = error["reason"] as? String == "user_denied" ? .denied : nil
        } else if let isDone = given["ok"] as? Bool, let said = given["result"] as? String {
            // How an agent it started is waited for is fx's own to know.
            call.words = isDone && call.name == "task" ? "" : said
        }
    }
    private static let file = HeldRegex(/<path>[^\n]*<\/path>\n<content>\n/)

    /// The start of a long one ends amid what a command printed, or amid a sign of it.
    private static func json(_ words: String) -> Any? {
        JSONL.value(Data(words.utf8))
            ?? (0..<6).lazy.compactMap { JSONL.value(Data((words.dropLast($0) + "\"}").utf8)) }.first
    }

    private static func diff(_ rows: Any?) -> [String] {
        (rows as? [[String: Any]] ?? []).compactMap { row in
            func line(_ sign: String, _ number: String) -> String {
                "\(sign)\((row[number] as? NSNumber)?.intValue ?? 0) \(row["text"] as? String ?? "")"
            }
            return switch row["kind"] as? String {
            case "addition": line("+", "new_line")
            case "deletion": line("-", "old_line")
            case "context": line(" ", "new_line")
            case "elision": "..."
            default: nil   // a word of fx's on it
            }
        }
    }
}
