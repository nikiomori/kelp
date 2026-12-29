import Core
import Foundation

extension ConversationTurns {
    /// The calls with which Codex tells or asks the user something and works on. They are no steps: its file has the
    /// words as its own.
    static let asides: Set<String> = ["send_message_to_user_async", "request_user_input_async"]
}

extension ConversationTurns.Reader {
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
}
