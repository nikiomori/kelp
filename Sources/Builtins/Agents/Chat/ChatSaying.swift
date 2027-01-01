import Agents
import Core
import Foundation

extension ChatModel {
    /// The agent's words as it shows them, message by message, until its file has them.
    var saying: [String] {
        let drawn = app.latest(ConversationEvent.self, id)?.drawn == true
        let said = Array(sayingAll.drop { drawn && past.contains($0) })
        let written = turnNow.said.map(\.text).joined(separator: "\n\n")
        return SaidWords.left(of: said, in: written, drawn: drawn, over: !working)
    }

    /// The message the agent's last turn answers, and the agent's words in it that its file has.
    var turnNow: (asked: String?, said: [Turn]) {
        let turns = turns
        // A slash command that prints starts no turn: what was said before it isn't new under it.
        let asked = turns.indices.last {
            turns[$0].role == .user && turns[$0].amid != true && turns[($0 + 1)...].first?.printed == nil
        }
        let said = turns[(asked.map { $0 + 1 } ?? 0)...].filter { $0.role == .agent && $0.printed == nil }
        return (asked.map { turns[$0].id }, said)
    }

    /// All its words of the turn, and of one that is over until the next begins.
    var sayingAll: [String] {
        let event = app.latest(ConversationEvent.self, id)
        return ((event?.earlier ?? []) + [event?.saying ?? ""])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
