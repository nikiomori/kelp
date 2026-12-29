import Core
import Foundation

/// The turns a chat can be forked after, read from its conversation file. Of Claude Code's and Codex's only those count
/// that ended, with an answer or because the agent was stopped: a copy cut in the middle of a tool call can't go on.
/// The last turn isn't one: a plain fork goes on from there.
public enum ForkPoints {
    /// The end of a copy's title. Claude Code makes the copy as it answers a /rename to that title.
    public static let mark = "(fork)"
    /// Ends the /rename that makes a copy: a word joiner, which nobody sees or types. Claude Code leaves it out of the
    /// title and keeps it in the conversation, also when that is copied again.
    public static let unseen = "\u{2060}"

    /// Whether Kelp made a copy with the /rename to `title`, so it isn't the user's.
    static func copied(_ title: String) -> Bool { title.hasSuffix(unseen) || title.hasSuffix(mark) }

    /// How much of the file's end is read, and how many turns are offered.
    /// Limit: earlier turns of a very long chat aren't offered.
    static let tailBytes = 16 << 20, most = 20

    /// The turns of Claude Code's conversation in `url`, newest first. `id` is the entry the turn ended with
    /// (`--resume-session-at`).
    public static func claude(_ url: URL) -> [SessionForkPoints.Point] {
        Data(tail: tailBytes, of: url).map(claude(tail:)) ?? []
    }

    /// The turns of Codex's thread in `url`, newest first. `id` is Codex's own turn id (`thread/fork`'s `lastTurnId`).
    public static func codex(_ url: URL) -> [SessionForkPoints.Point] {
        ChatLines.read(url, count: tailBytes).map { codex(tail: $0.data) } ?? []
    }

    /// The turns of an agent whose chat is read as pi's messages (`ChatLines`), newest first. `id` is what the agent
    /// calls the message after the turn: its copy ends before that one.
    public static func others(_ url: URL) -> [SessionForkPoints.Point] {
        ChatLines.read(url, count: tailBytes, slim: true).map { others($0.data) } ?? []
    }

    static func others(_ data: Data) -> [SessionForkPoints.Point] {
        var asked: [(id: String?, prompt: String, at: Date?)] = [], places = ConversationTurns.Places()
        for line in JSONL.lines(data) {
            guard let entry = JSONL.object(line) else { continue }
            if let place = places.back(with: entry) { asked.removeLast(max(0, asked.count - place)) }
            let before = asked.count, message = entry["message"] as? [String: Any]
            if message?["role"] as? String == "user", message?["synthetic"] as? Bool != true,
                let prompt = JSONL.promptText(message?["content"])
            {
                asked.append((entry["id"] as? String, prompt, JSONL.date(entry["timestamp"])))
            }
            places.note(entry, before: before, turns: asked.count)
        }
        return zip(asked, asked.dropFirst()).reversed().lazy.compactMap { turn, next in
            next.id.map { SessionForkPoints.Point(id: $0, prompt: JSONL.clip(turn.prompt, 200), at: turn.at) }
        }
        .prefix(most).map { $0 }
    }

    private struct Turn {
        var prompt: String, at: Date?, isCommand = false
        var end: String?
    }

    static func claude(tail: Data) -> [SessionForkPoints.Point] {
        var entries: [String: [String: Any]] = [:], leaf: String?
        for line in JSONL.lines(tail) {
            guard let entry = JSONL.object(line), let id = entry["uuid"] as? String,
                entry["isSidechain"] as? Bool != true
            else { continue }
            entries[id] = entry
            leaf = id
        }
        // Each entry names the one before it, so what a /rewind left behind isn't on the way back from the last one.
        // A compaction starts with an entry that names none: the turns before it are in its summary only.
        var path: [(id: String, entry: [String: Any])] = []
        while let id = leaf, let entry = entries.removeValue(forKey: id) {
            path.append((id, entry))
            leaf = entry["parentUuid"] as? String
        }
        var turns: [Turn] = []
        for (id, entry) in path.reversed() {
            let content = (entry["message"] as? [String: Any])?["content"]
            switch entry["type"] as? String {
            case "user":
                guard entry["isMeta"] as? Bool != true, entry["isCompactSummary"] as? Bool != true else { continue }
                if JSONL.isStop(content), !turns.isEmpty { turns[turns.count - 1].end = id }
                guard let prompt = JSONL.promptText(content) else { continue }
                turns.append(Turn(prompt: prompt, at: JSONL.date(entry["timestamp"])))
            case "assistant" where !turns.isEmpty:
                let kinds = (content as? [[String: Any]] ?? []).compactMap { $0["type"] as? String }
                turns[turns.count - 1].end = kinds.contains("text") && !kinds.contains("tool_use") ? id : nil
            case "system" where entry["subtype"] as? String == "local_command" && !turns.isEmpty:
                // A command Claude Code answers itself (/rename …) is no turn of the agent's.
                if turns[turns.count - 1].end == nil { turns[turns.count - 1].isCommand = true }
            default: break
            }
        }
        return points(turns)
    }

    static func codex(tail: Data) -> [SessionForkPoints.Point] {
        var turns: [Turn] = [], started = false
        for line in JSONL.lines(tail) {
            guard let entry = JSONL.object(line), let payload = entry["payload"] as? [String: Any] else { continue }
            switch (entry["type"] as? String, payload["type"] as? String) {
            case ("event_msg", "task_started"): started = true
            case ("response_item", "message") where payload["role"] as? String == "user":
                guard let prompt = JSONL.promptText(payload["content"]) else { continue }
                if started { turns.append(Turn(prompt: prompt, at: nil)) }
                started = false   // what is typed while it works belongs to the same turn
                if !turns.isEmpty { turns[turns.count - 1].at = JSONL.date(entry["timestamp"]) }
            case ("event_msg", "task_complete") where !started && !turns.isEmpty,
                ("event_msg", "turn_aborted") where !started && !turns.isEmpty:
                turns[turns.count - 1].end = payload["turn_id"] as? String
            case ("event_msg", "thread_rolled_back"):
                turns.removeLast(min(turns.count, JSONL.int(payload, "num_turns")))
            default: break
            }
        }
        return points(turns)
    }

    private static func points(_ turns: [Turn]) -> [SessionForkPoints.Point] {
        turns.filter { !$0.isCommand }.dropLast().reversed().lazy.compactMap { turn in
            turn.end.map { SessionForkPoints.Point(id: $0, prompt: JSONL.clip(turn.prompt, 200), at: turn.at) }
        }
        .prefix(most).map { $0 }
    }
}
