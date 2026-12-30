import Core
import Foundation

/// A chat's turn on the comments it was sent. It begins when the chat starts to work, which may be a while after the
/// comments went, and ends when it stops.
struct CommentTurn {
    let chat: String
    private var began = false

    init(chat: String) { self.chat = chat }

    /// What the turn ended with, short enough for a comment: its first paragraph, within the editor's 4 KB. nil when
    /// the agent said nothing after the comments.
    static func lastWords(_ told: SessionConversation.Conversation) -> String? {
        guard let last = told.turns.last, last.role == .agent else { return nil }
        let first = last.text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n\n")[0]
        return String(first.prefix(1000))
    }

    /// Whether a chat with this status is in a turn, which it may have stopped to ask in.
    static func isOn(_ status: AgentStatus) -> Bool { status == .working || status == .waiting }

    /// Takes the chat's status now, and returns whether the turn is over.
    mutating func ends(at status: AgentStatus) -> Bool {
        if Self.isOn(status) { began = true }
        return status == .exited || began && !Self.isOn(status)
    }
}
