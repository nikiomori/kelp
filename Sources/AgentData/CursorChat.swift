import Core
import Foundation
import SQLite3

/// Cursor Agent's conversations: a database each, `chats/<folder's hash>/<id>/store.db`, of blobs named by their hash.
/// The newest root's field 1 lists the messages for the model, in JSON; 4 is the one being written, 5 how full the
/// context is, and 8 the turns. A turn has the prompt and each step with its times: 1 is words, 2 a call and 3 a
/// thought. What a call was sent and what came back is read from the messages.
public enum CursorChat {
    public static let file = "store.db"

    /// What a chat says of itself, beside its database. A subagent's says nothing.
    private static func about(_ url: URL) -> [String: Any]? {
        let about = url.deletingLastPathComponent().appendingPathComponent("meta.json")
        return FileManager.default.contents(atPath: about.path).flatMap(JSONL.object)
    }
    /// Whether `url` is a chat someone started, and not a subagent's.
    public static func isMain(_ url: URL) -> Bool { about(url) != nil }

    /// The chat last written to that was started in `cwd`, or the one with the id `named`.
    public static func newest(cwd: String, since: Date, named: String? = nil, in root: URL) -> URL? {
        let fm = FileManager.default, folder = Paths.real(cwd) ?? cwd
        func written(_ url: URL) -> Date {
            [url.path, url.path + "-wal"].compactMap(fm.modified).max() ?? .distantPast
        }
        return fm.items(in: root).flatMap(fm.items).map { $0.appendingPathComponent(file) }
            .filter { url in
                named.map { url.deletingLastPathComponent().lastPathComponent == $0 } ?? (written(url) >= since)
            }
            .sorted { written($0) > written($1) }
            .first { (about($0)?["cwd"] as? String).map { Paths.real($0) ?? $0 } == folder }
    }

    /// Returns the last turns that take `count` bytes as pi's messages, and whether those are all. `slim` leaves out
    /// the pictures' bytes.
    static func read(_ url: URL, count: Int, slim: Bool) -> (data: Data, whole: Bool)? {
        AgentDatabases.copied(url) { db in
            var about: [String: Any] = [:]
            AgentDatabases.query(db, "SELECT value FROM meta WHERE key = '0'") { st in
                about = JSONL.object(Data(hex: AgentDatabases.text(st, 0))) ?? [:]
            }
            var messages = Messages(db: db, slim: slim)
            guard let root = (about["latestRootBlobId"] as? String).map({ messages.blob(Data(hex: $0)) }) else {
                return (Data(), true)
            }
            messages.left = Proto.messages(root, 1)
            let writing = Proto.messages(root, 4).compactMap(JSONL.object)
            writing.forEach { messages.keep($0) }
            var turns: [[[String: Any]]] = [], rest = Proto.messages(root, 8)
            while messages.size < count, let id = rest.popLast() {
                turns.append(messages.turn(Proto.message(messages.blob(id), 1) ?? Data()))
            }
            var out = turns.reversed().flatMap { $0 }
            // A step is written down when it's done, so the ones at work are only in the message being written.
            let at = (out.last?["timestamp"] as? String).flatMap(JSONL.date) ?? .distantPast
            for call in writing.flatMap(Messages.calls) where !messages.told.contains(call.id) {
                out += messages.call(call.id, at: at, done: nil)
            }
            // Auto is "default" here and "auto" in its list.
            let model = (about["lastUsedModel"] as? String).map { $0 == "default" ? "auto" : $0 }
            let context = Proto.message(root, 5)
            out += ChatLines.setup(
                model: model, effort: nil, used: context.flatMap { Proto.number($0, 1) }.map(Int.init),
                window: context.flatMap { Proto.number($0, 2) }.map(Int.init))
            return (ChatLines.data(out), rest.isEmpty)
        }
    }

    /// A chat's messages, read from the newest back only as far as its calls need.
    private struct Messages {
        let db: URL, slim: Bool
        var left: [Data] = [], size = 0, told: Set<String> = []
        private var sent: [String: (name: String, args: [String: Any])] = [:]
        private var came: [String: [String: Any]] = [:]

        init(db: URL, slim: Bool) {
            self.db = db
            self.slim = slim
        }

        func blob(_ id: Data) -> Data {
            var found = Data()
            let name = id.map { String(format: "%02x", $0) }.joined()
            AgentDatabases.query(db, "SELECT data FROM blobs WHERE id = '\(name)'") {
                found = AgentDatabases.blob($0, 0)
            }
            return found
        }

        /// A call's id has two lines, and the first is enough. A step is looked up by its id as the file has it, where
        /// a line's end would be escaped.
        private static func id(_ of: Any?) -> String? {
            (of as? String)?.split(separator: "\n").first.map(String.init)
        }

        /// The calls of a message. A tool that isn't always there is called through another.
        static func calls(_ message: [String: Any]) -> [(id: String, name: String, args: [String: Any])] {
            (message["content"] as? [[String: Any]] ?? []).compactMap { block in
                guard block["type"] as? String == "tool-call", let id = id(block["toolCallId"]),
                    let name = block["toolName"] as? String
                else { return nil }
                let args = block["args"] as? [String: Any] ?? [:]
                guard name == "CallDynamicTool", let inner = args["toolName"] as? String else {
                    return (id, name, args)
                }
                return (id, inner, args["arguments"] as? [String: Any] ?? [:])
            }
        }

        mutating func keep(_ message: [String: Any]) {
            for call in Self.calls(message) { sent[call.id] = (call.name, call.args) }
            guard message["role"] as? String == "tool" else { return }
            for block in message["content"] as? [[String: Any]] ?? [] {
                guard let id = Self.id(block["toolCallId"]) else { continue }
                let own = (message["providerOptions"] as? [String: Any])?["cursor"] as? [String: Any]
                came[id] = (own?["highLevelToolCallResult"] as? [String: Any] ?? [:])
                    .merging(["words": block["result"] ?? "", "blocks": block["experimental_content"] ?? []]) { $1 }
            }
        }

        /// One turn as pi's messages.
        mutating func turn(_ turn: Data) -> [[String: Any]] {
            var out: [[String: Any]] = []
            func time(_ of: Data, _ field: Int) -> Date? {
                Proto.number(of, field).map { Date(timeIntervalSince1970: Double($0) / 1000) }
            }
            func say(_ block: [String: Any], _ at: Date?) {
                out.append(ChatLines.message(["role": "assistant", "content": [block]], at: at ?? .distantPast))
            }
            if let prompt = Proto.message(turn, 1).map(blob) {
                size += prompt.count
                out.append(
                    ChatLines.message(
                        ["role": "user", "content": [ChatLines.text(Proto.string(prompt, 1) ?? "")]],
                        at: time(prompt, 25) ?? .distantPast))
            }
            for step in Proto.messages(turn, 2).map(blob) {
                size += step.count
                if let words = Proto.message(step, 1) {
                    say(ChatLines.text(Proto.string(words, 1) ?? ""), time(words, 3) ?? time(words, 2))
                } else if let thought = Proto.message(step, 3) {
                    say(["type": "thinking", "thinking": Proto.string(thought, 1) ?? ""], time(thought, 4))
                } else if let call = Proto.message(step, 2), let id = Self.id(Proto.string(call, 57)) {
                    let at = time(call, 59) ?? .distantPast
                    out += self.call(id, at: at, done: time(call, 60) ?? at)
                }
            }
            return out
        }

        /// A call, and what came of it if it's `done`.
        /// Limit: /summarize takes old messages out, and with them what their calls were.
        mutating func call(_ id: String, at: Date, done: Date?) -> [[String: Any]] {
            while sent[id] == nil, let next = left.popLast() {
                let raw = blob(next)
                size += raw.count
                if let message = JSONL.object(slim ? ChatTail.withoutPictures(raw) : raw) { keep(message) }
            }
            told.insert(id)
            var (name, args) = sent[id] ?? ("tool", [:])
            guard name != "GetDynamicTools" else { return [] }   // it only reads how another tool is called
            let result = came[id], outcome = result?["output"] as? [String: Any]
            let good = outcome?["success"] as? [String: Any], bad = outcome?["failure"] as? [String: Any]
            let answers = name == "AskQuestion" ? Self.answers(good?["answers"], &args) : []
            if let todos = good?["todos"] as? [[String: Any]] {
                // It sends only the lines that changed, and is told the whole list.
                args["todos"] = todos.map { todo in
                    let status = (todo["status"] as? String ?? "").replacing("TODO_STATUS_", with: "").lowercased()
                    return ["content": todo["content"] ?? "", "status": status]
                }
            }
            let call = ChatLines.message(
                ["role": "assistant", "content": [ChatLines.call(id, name, args)]], at: at)
            guard let done, let result else { return [call] }
            let own = good ?? bad, steps = own?["conversationSteps"] as? [[String: Any]]
            let answer = steps?.last { $0["assistantMessage"] != nil }?["assistantMessage"] as? [String: Any]
            // The words made for the model have line numbers and notes on the sandbox among them.
            let words = (own?["interleavedOutput"] ?? own?["content"] ?? answer?["text"]) as? String
            let diff = ChatLines.numbered(diff: own?["diffString"] as? String ?? "")
            let pictures = (result["blocks"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "image" }
            let failed = result["isError"] as? Bool == true || outcome?["success"] == nil && outcome != nil
            return [
                call,
                ChatLines.message(
                    ChatLines.result(
                        id, [ChatLines.text(words ?? result["words"] as? String ?? "")] + pictures, diff: diff,
                        failed: failed, answers: answers),
                    at: done)
            ]
        }

        /// What was answered to `args`' questions, which become ones as the other agents write them.
        private static func answers(_ given: Any?, _ args: inout [String: Any]) -> [ChatLines.Answer] {
            let given = given as? [[String: Any]] ?? []
            let asked = (args["questions"] as? [[String: Any]] ?? []).map { one in
                one.merging(["question": one["prompt"] ?? ""]) { $1 }
            }
            args["questions"] = asked
            return ChatLines.answers(asked) { one in
                guard let answer = given.first(where: { $0["questionId"] as? String == one["id"] as? String }) else {
                    return nil
                }
                let picked = answer["selectedOptionIds"] as? [String] ?? [], own = answer["freeformText"] as? String
                let labels = (one["options"] as? [[String: Any]] ?? []).filter {
                    picked.contains($0["id"] as? String ?? "")
                }.compactMap { $0["label"] as? String }
                return (labels + [own ?? ""].filter { !$0.isEmpty }).joined(separator: ", ")
            }
        }
    }
}

extension Data {
    /// The bytes that pairs of hexadecimal digits stand for.
    fileprivate init(hex: String) {
        let digits = hex.utf8.map { UInt8(Character(UnicodeScalar($0)).hexDigitValue ?? 0) }
        self.init(stride(from: 0, to: digits.count - 1, by: 2).map { digits[$0] << 4 | digits[$0 + 1] })
    }
}
