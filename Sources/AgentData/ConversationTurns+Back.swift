import Foundation

extension ConversationTurns {
    /// Where each entry of a conversation's file stands among its turns, to know what the conversation left behind. The
    /// file keeps a message its agent gave back when it was stopped before a word, and what a /rewind undid. The next
    /// message names an entry from before them.
    /// Limit: a conversation that returns to a branch it had left (pi's /tree) is shown without that branch.
    struct Places {
        private var places: [String: Int] = [:]
        /// Where Codex's turns begin. It takes back a number of them.
        private var starts: [Int] = []

        /// How many turns there were at the place `entry` goes on from, when it may be one that goes back.
        mutating func back(with entry: [String: Any]) -> Int? {
            if let payload = entry["payload"] as? [String: Any] {
                guard payload["type"] as? String == "thread_rolled_back" else { return nil }
                let undone = starts.suffix(max(0, JSONL.int(payload, "num_turns")))
                starts.removeLast(undone.count)
                return undone.first
            }
            return Self.goesOn(entry) ? place(before: entry) : nil
        }

        /// Notes where `entry` stands: after what it added to the `before` turns there were, or else where the entry it
        /// names does. An agent may go back with an entry nobody said, a note or a hook's result.
        mutating func note(_ entry: [String: Any], before: Int, turns: Int) {
            if (entry["payload"] as? [String: Any])?["type"] as? String == "task_started" { starts.append(turns) }
            guard let id = (entry["uuid"] ?? entry["id"]) as? String else { return }
            places[id] = turns > before ? turns : place(before: entry) ?? turns
        }

        /// The place of the entry that `entry` names as the one before it: the file's start when it says there is none.
        private func place(before entry: [String: Any]) -> Int? {
            guard let parent = entry["parentUuid"] ?? entry["parentId"] else { return nil }
            return (parent as? String).map { places[$0] } ?? 0
        }

        /// Whether a branch can begin with `entry`: a message of the user's, pi's summary of the branch it left, or
        /// what oh-my-pi notes as it ends, which stands where the chat goes on (a copy that was taken back). Results
        /// come in any order, and name the calls they are of.
        private static func goesOn(_ entry: [String: Any]) -> Bool {
            let message = entry["message"] as? [String: Any]
            switch entry["type"] as? String {
            case "user":
                let items = message?["content"] as? [[String: Any]] ?? []
                return !["isSidechain", "isMeta", "isCompactSummary"].contains { entry[$0] as? Bool == true }
                    && !items.contains { $0["type"] as? String == "tool_result" }
            case "message": return message?["role"] as? String == "user"
            case "branch_summary": return true
            case "custom": return entry["customType"] as? String == "session_exit"
            default: return false
            }
        }
    }
}
