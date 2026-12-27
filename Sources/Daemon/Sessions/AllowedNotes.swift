import Agents
import Core
import Foundation

extension LiveSession {
    /// Notes that the user allowed what `asked` asked. A plan needs no line: the work on it follows.
    func allowed(_ asked: Session) {
        guard asked.summary != PlanAsk.question, !asked.summary.isEmpty else { return }
        state.withLock {
            $0.kept.allowed = $0.kept.allowed.suffix(99) + [.init(at: Date(), what: asked.asksWhole ?? asked.summary)]
        }
    }
}

extension SessionConversation.Conversation {
    /// Puts what the user allowed after the step that asked for it.
    mutating func add(_ allowed: [LiveSession.Kept.Allowed]) {
        for one in allowed {
            guard let index = turns.lastIndex(where: { ($0.at ?? .distantFuture) <= one.at }) else { continue }
            var turn = SessionConversation.Turn(
                id: "allowed-\(one.at.timeIntervalSince1970)", role: .did, text: "", at: one.at, steps: nil, files: nil,
                pages: nil)
            let lines = one.what.split(whereSeparator: \.isNewline)
            turn.note = ChatNotice(
                .allowed, lines.first.map { lines.count > 1 ? $0 + " …" : String($0) },
                more: lines.count > 1 ? one.what : nil)
            turn.text = turn.note?.words ?? ""
            turns.insert(turn, at: index + 1)
        }
    }
}
