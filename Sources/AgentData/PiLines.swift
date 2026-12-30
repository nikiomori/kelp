import Core
import Foundation

/// A conversation rewritten as pi's lines, one after another, from a log that says a thing at a time.
struct PiLines {
    /// When what comes next was said.
    var at = Date.distantPast
    private(set) var all: [[String: Any]] = []

    var data: Data { ChatLines.data(all) }

    mutating func add(_ message: [String: Any]) { all.append(ChatLines.message(message, at: at)) }

    mutating func say(_ blocks: [[String: Any]], _ more: [String: Any] = [:]) {
        add(["role": "assistant", "content": blocks].merging(more) { $1 })
    }

    /// How a turn ended: with an answer, with a request that failed, or because the person stopped it.
    mutating func done() { say([], ["stopReason": "stop"]) }
    mutating func failed(_ why: Any?) { all.append(ChatLines.failed(why, at: at)) }
    mutating func stopped() { say([], ["stopReason": "aborted"]) }

    mutating func ask(_ words: String, _ pictures: [[String: Any]] = []) {
        guard !words.isEmpty || !pictures.isEmpty else { return }
        add(["role": "user", "content": [ChatLines.text(words)] + pictures])
    }

    /// What an agent that another one started has to do.
    mutating func begin(task: String, agent: String? = nil) {
        all.append(["type": "session_init", "agent": agent, "task": task].compactMapValues { $0 })
        ask(task)
    }

    mutating func compacted(_ summary: String) {
        all.append(["type": "compaction", "timestamp": ChatLines.stamp(at), "summary": summary])
    }

    mutating func setup(model: String?, effort: String?) { all += ChatLines.setup(model: model, effort: effort) }

    /// Its plan as it is now. `words` is what a step's words are called.
    mutating func plan(_ steps: Any?, words: String) {
        let steps = (steps as? [[String: Any]] ?? []).map { step in
            let status = step["status"] as? String
            return ["content": step[words], "status": status == "cancelled" ? "abandoned" : status]
        }
        add(["role": "toolResult", "toolName": "todo", "details": ["phases": [["tasks": steps]]]])
    }

    /// The blocks of the line at `place`.
    func blocks(at place: Int) -> [[String: Any]] {
        (all[place]["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
    }

    mutating func put(_ blocks: [[String: Any]], at place: Int) {
        all[place]["message"] = ["role": "assistant", "content": blocks]
    }

    /// Takes back what was said from the line at `place` on. A call before it whose end was after it is open again.
    mutating func cut(from place: Int) {
        all.removeSubrange(min(place, all.count)...)
        calls = calls.filter { $0.value.line < place }
        for (id, call) in calls where call.result.map({ $0 >= place }) == true { calls[id]?.result = nil }
    }

    // MARK: Calls

    /// A call as pi names it, and what is known of its end.
    struct Call {
        let name: String, sent: [String: Any]
        var words = "", failed = false, diff: [String] = [], answers: [ChatLines.Answer] = []
        /// The chats of the agents it started, which go on by themselves.
        var helpers: [String] = []
        /// Where it is among the lines, and what came of it.
        fileprivate let line: Int
        fileprivate(set) var result: Int?

        fileprivate init(_ name: String, _ sent: [String: Any], at line: Int) {
            (self.name, self.sent, self.line) = (name, sent, line)
        }
    }
    private(set) var calls: [String: Call] = [:]

    mutating func call(_ id: String, _ name: String, _ sent: [String: Any]) {
        let block = ChatLines.call(id, name, sent)
        calls[id] = Call(block["name"] as? String ?? name, sent, at: all.count)
        say([block])
    }

    /// Notes what came of a call, a line for each. One that isn't among the lines is left out.
    mutating func change(_ id: Any?, _ change: (inout Call) -> Void) {
        guard let id = id as? String, var call = calls[id] else { return }
        change(&call)
        var made = ChatLines.result(
            id, [ChatLines.text(call.words)], diff: call.diff, failed: call.failed, answers: call.answers)
        if call.name == "task" {
            let progress = call.helpers.map { ["id": $0, "status": "running"] }
            made.merge(["toolName": "task", "details": ["async": true, "progress": progress]]) { $1 }
        }
        if let place = call.result {
            all[place]["message"] = made
        } else {
            call.result = all.count
            add(made)
        }
        calls[id] = call
    }

    /// The first call nothing came of yet that `fits`.
    func open(_ fits: (Call) -> Bool = { _ in true }) -> String? {
        calls.filter { $0.value.result == nil && fits($0.value) }.min { $0.value.line < $1.value.line }?.key
    }

    // MARK: In the background

    /// The end of a command there.
    mutating func ended(command: String?, name: String?, failed: Bool = false) {
        came(["type": "bash", "status": failed ? "failed" : "completed", "intent": name, "label": command])
    }

    /// The end of an agent that this one started, and its report.
    mutating func ended(agent id: String, failed: Bool, report: String = "") {
        came(
            ["agentId": id, "status": failed ? "failed" : "completed"],
            "<task-result id=\"\(id)\"><output>\(report)</output></task-result>")
    }

    private mutating func came(_ job: [String: String?], _ words: String = "") {
        all.append([
            "type": "custom_message", "timestamp": ChatLines.stamp(at), "customType": "async-result", "content": words,
            "details": ["jobs": [job.compactMapValues { $0 }]]
        ])
    }

    /// A line of what is watched there. Those that came one right after another are one note.
    mutating func heard(_ name: String, _ line: String) {
        let last = (all.last?["details"] as? [String: Any])?["reports"] as? [[String: Any]]
        var lines = [line]
        if let before = last?.first, before["id"] as? String == name {
            lines = (before["lines"] as? [String] ?? []) + lines
            all.removeLast()
        }
        all.append([
            "type": "custom_message", "timestamp": ChatLines.stamp(at), "customType": "async-notify",
            "details": ["reports": [["id": name, "lines": lines]]]
        ])
    }

    // MARK: Pictures

    /// A picture as pi has it. Without its `file` there is only that it was there.
    static func picture(_ mime: String, _ file: URL?) -> [String: Any] {
        let kept = file.flatMap { FileManager.default.contents(atPath: $0.path) }
        return ["type": "image", "data": kept?.base64EncodedString() ?? "", "mimeType": mime]
    }
}
