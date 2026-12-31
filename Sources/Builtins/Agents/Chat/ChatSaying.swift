import Agents
import Core
import Foundation

extension ChatModel {
    /// The agent's words as it shows them, message by message, until its file has them.
    var saying: [String] {
        let drawn = app.latest(ConversationEvent.self, id)?.drawn == true, turns = turns
        let said = Array(sayingAll.drop { drawn && past.contains($0) })
        // A slash command that prints starts no turn: what was said before it isn't new under it.
        let asked = turns.indices.last {
            turns[$0].role == .user && turns[$0].amid != true && turns[($0 + 1)...].first?.printed == nil
        }
        let turn = turns[(asked.map { $0 + 1 } ?? 0)...].filter { $0.role == .agent && $0.printed == nil }
        let written = turn.map(\.text).joined(separator: "\n\n")
        return SaidWords.left(of: said, in: written, drawn: drawn, over: !working)
    }

    /// All its words of the turn, and of one that is over until the next begins.
    var sayingAll: [String] {
        let event = app.latest(ConversationEvent.self, id)
        return ((event?.earlier ?? []) + [event?.saying ?? ""])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
