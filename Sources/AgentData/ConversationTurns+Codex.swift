import Core
import Foundation

extension ConversationTurns {
    /// The calls with which Codex tells or asks the user something and works on. They are no steps: its file has the
    /// words as its own.
    static let asides: Set<String> = ["send_message_to_user_async", "request_user_input_async"]
}

extension ConversationTurns.Reader {
    /// The words that an agent said, if there are any. Codex writes its plan between tags, which its terminal leaves out.
    static func said(_ raw: String) -> String? {
        let text = ["<proposed_plan>", "</proposed_plan>"].reduce(raw) { $0.replacingOccurrences(of: $1, with: "") }
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Adds what Codex said that way. Whatever else it says is a message in the file as well.
    mutating func aside(_ item: Any?) {
        guard let item = item as? [String: Any], item["delivery"] as? String == "async" else { return }
        add(JSONL.texts(item["content"]).joined(separator: "\n\n"), role: .agent)
    }

    /// Codex goes on from a summary of the conversation. One that it wrote itself stands in the file as if it had
    /// said it.
    mutating func shorten(to summary: String?) {
        var note = ChatNotice(.compacted)
        let whole = summary?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = turns.last, last.role == .agent, whole?.hasSuffix(last.text) == true {
            note.more = ConversationTurns.rest(last.text)
            turns.removeLast()
            sources.removeLast()
        }
        if commands { add(note) }
    }

    /// What was read of its goal and isn't told yet.
    struct Goal {
        /// The user set it, to the words that come next.
        var isSet = false
        /// The call that says how it went, and whether that was that it is met.
        var said: String?, isMet = false
    }

    /// Adds that the user set the goal or took it up again, as they would type it, and that it is met, after what Codex
    /// said of that. Its file has the first two among what Codex tells its model.
    mutating func noteGoal(_ item: [String: Any]) {
        switch item["type"] as? String {
        case "message" where item["role"] as? String == "user":
            let text = JSONL.texts(item["content"]).first ?? ""
            let told = text.hasPrefix(#"<codex_internal_context source="user_goal">"#) ? text : ""
            goal.isSet = told.contains("\nUser set the goal: ")
            if commands, !goal.isSet, told.contains(#"User set goal status: "active""#) {
                add("/goal resume", role: .user, at: at)
            }
        case "thread_goal_updated" where goal.isSet:
            goal.isSet = false
            let words = (item["goal"] as? [String: Any])?["objective"] as? String
            words.map { add("/goal " + $0, role: .user, at: at) }
        case "function_call" where item["name"] as? String == "update_goal": goal.said = item["call_id"] as? String
        case "function_call_output" where goal.said != nil && item["call_id"] as? String == goal.said:
            let told = (item["output"] as? String).flatMap { JSONL.object(Data($0.utf8)) }?["goal"] as? [String: Any]
            goal.isMet = told?["status"] as? String == "complete"
        case "task_complete", "turn_aborted":
            if commands, goal.isMet { add(ChatNotice(.goalMet)) }
            goal = Goal()
        default: break
        }
    }
}
