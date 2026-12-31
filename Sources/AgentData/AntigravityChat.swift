import Core
import Foundation
import SQLite3

/// Antigravity's conversations: a database each, with a protobuf per step in `steps`. Kind 14 is a prompt (field 19,
/// its words in 2), 15 what the model said (field 20: 3 thinking, 1 and 8 words, 7 the calls it made), and 132 what
/// became of a call (field 140). Field 5 is the step's own: 1 when it was made, 4 the call.
public enum AntigravityChat {
    /// Returns the last steps that take `count` bytes as pi's messages, and whether those are all.
    static func read(_ url: URL, count: Int) -> (data: Data, whole: Bool)? {
        AgentDatabases.copied(url) { db in
            var steps: [[[String: Any]]] = [], size = 0, whole = true
            AgentDatabases.query(db, "SELECT step_type, status, step_payload FROM steps ORDER BY idx DESC") { st in
                guard size < count else { return whole = false }
                let payload = AgentDatabases.blob(st, 2)
                size += payload.count
                let made = messages(AgentDatabases.int(st, 0), status: AgentDatabases.int(st, 1), payload)
                if !made.isEmpty { steps.append(made) }
            }
            var entries = steps.reversed().flatMap { $0 }
            // The newest call that names its model: one that was cut short may not.
            var model: String?
            AgentDatabases.query(db, "SELECT data FROM gen_metadata ORDER BY idx DESC LIMIT 20") { st in
                model = model ?? Proto.message(AgentDatabases.blob(st, 0), 1).flatMap { Proto.string($0, 19) }
            }
            entries += ChatLines.setup(model: model, effort: nil)
            return (ChatLines.data(entries), whole)
        }
    }

    /// Whether `url` is a chat someone started, and not a subagent's: that one names the chat it works for as its root.
    /// `cwd` also asks that it was started there.
    public static func isMain(_ url: URL, cwd: String? = nil) -> Bool {
        guard let folder = began(url) else { return false }
        return cwd == nil || folder.map { Paths.real($0) ?? $0 } == cwd.map { Paths.real($0) ?? $0 }
    }

    /// The folder a chat was started in, if it says one. nil for a subagent's.
    static func began(_ url: URL) -> String?? {
        AgentDatabases.copied(url) { db in
            var folder: String??
            AgentDatabases.query(db, "SELECT data FROM trajectory_metadata_blob WHERE id = 'main'") { st in
                let data = AgentDatabases.blob(st, 0)
                guard Proto.string(data, 6) == url.deletingPathExtension().lastPathComponent else { return }
                folder = .some(Proto.string(data, 7).flatMap { URL(string: $0)?.path })
            }
            return folder
        } ?? nil
    }

    static func messages(_ kind: Int, status: Int, _ payload: Data) -> [[String: Any]] {
        let own = Proto.message(payload, 5) ?? Data(), made = Proto.message(own, 1) ?? Data()
        let at = Date(
            timeIntervalSince1970: Double(Proto.number(made, 1) ?? 0) + Double(Proto.number(made, 2) ?? 0) / 1e9)
        var said: [String: Any]?
        switch kind {
        case 14:
            let words = Proto.message(payload, 19).flatMap { Proto.string($0, 2) }
            said = words.map { ["role": "user", "content": [ChatLines.text($0)]] }
        case 15:
            guard let reply = Proto.message(payload, 20) else { break }
            var blocks: [[String: Any]] = []
            if let thought = Proto.string(reply, 3) { blocks.append(["type": "thinking", "thinking": thought]) }
            if let words = Proto.string(reply, 8) ?? Proto.string(reply, 1) { blocks.append(ChatLines.text(words)) }
            for call in Proto.messages(reply, 7) {
                guard let id = Proto.string(call, 1), let name = Proto.string(call, 2) else { continue }
                blocks.append(ChatLines.call(id, name, Proto.message(call, 3).flatMap(JSONL.object) ?? [:]))
            }
            said = ["role": "assistant", "content": blocks]
        case 132:
            // 3 is done, 6 stopped and 7 failed. Any other is still at work.
            guard [3, 6, 7].contains(status), let id = Proto.message(own, 4).flatMap({ Proto.string($0, 1) })
            else { break }
            let output = Proto.message(payload, at: [140, 2]) ?? Data()
            let error = Proto.message(payload, 31).flatMap { Proto.string($0, 2) }
            let words = Proto.message(output, 1).map { String(decoding: $0, as: UTF8.self) }
            let code = Proto.message(output, at: [3, 10, 3]).flatMap { Proto.number($0, 3) } ?? 0
            let failed = status == 7 || code != 0
            said = ChatLines.result(
                id, [ChatLines.text(words ?? error ?? "")], diff: changed(output), failed: failed)
        default: break
        }
        return said.map { [ChatLines.message($0, at: at)] } ?? []
    }

    /// The lines an edit changed, and three on each side of them. It keeps the whole file, each line with 1 for added,
    /// 2 for removed and 3 for neither.
    private static func changed(_ output: Data) -> [String] {
        guard let detail = Proto.message(output, 6), Proto.string(detail, 1)?.hasSuffix(".FileEdit") == true,
            let lines = Proto.message(detail, at: [2, 3, 3])
        else { return [] }
        let all = Proto.messages(lines, 3).map { (Proto.string($0, 1) ?? "", Proto.number($0, 2) ?? 3) }
        let near = all.indices.filter { all[$0].1 != 3 }.reduce(into: IndexSet()) {
            $0.insert(integersIn: max(0, $1 - 3)...min(all.count - 1, $1 + 3))
        }
        return near.rangeView.map { range in
            range.map { "\([1: "+", 2: "-"][all[$0].1] ?? " ")\($0 + 1) \(all[$0].0)" }
        }.joined(separator: ["..."]).map { $0 }
    }
}
