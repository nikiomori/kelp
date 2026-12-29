import Agents
import Core
import Foundation

extension ChatModel {
    /// The agent's words as it shows them, message by message, until its file has them.
    var saying: [String] {
        let drawn = app.latest(ConversationEvent.self, id)?.drawn == true
        let said = Array(sayingAll.drop { drawn && past.contains($0) })
        let turn = turns.reversed().prefix { $0.role != .user || $0.amid == true }.filter { $0.role == .agent }
        let written = turn.reversed().map(\.text).joined(separator: "\n\n")
        return SaidWords.left(of: said, in: written, drawn: drawn, over: !working)
    }

    /// All its words of the turn, and of one that is over until the next begins.
    var sayingAll: [String] {
        let event = app.latest(ConversationEvent.self, id)
        return ((event?.earlier ?? []) + [event?.saying ?? ""])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
