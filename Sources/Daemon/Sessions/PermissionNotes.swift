import Agents
import Core
import Foundation

extension LiveSession {
    /// Notes what the user said to what `asked` asked. A plan needs no line: the work on it follows, or their words.
    func note(_ asked: Session, denied: Bool) {
        guard asked.summary != PlanAsk.question, !asked.summary.isEmpty else { return }
        let noted = Kept.Permission(at: Date(), what: asked.asksWhole ?? asked.summary, denied: denied)
        state.withLock { $0.kept.permissions = $0.kept.permissions.suffix(99) + [noted] }
    }

    /// The same for one of the agent's own answers, where `asked` asked for a permission. What was picked for a
    /// question of the agent's own is in its file.
    func note(_ asked: Session, picked answer: String) {
        let isPermission = asked.summary.hasPrefix("Allow ") && asked.choices?.contains(where: AgentMenu.isNo) == true
        if asked.asksWhole != nil || isPermission { note(asked, denied: AgentMenu.isNo(answer)) }
    }
}

extension LiveSession.State {
    /// Notes what the agent's program said in its terminal and wrote down nowhere.
    mutating func note(said words: String) {
        kept.permissions = kept.permissions.suffix(99) + [.init(at: Date(), what: words, denied: nil)]
        stoppedWords += 1
    }
}

extension SessionConversation.Conversation {
    /// Puts what the user allowed or denied over the run of tools it was asked in. Some agents write the call down only
    /// once it is allowed: that run comes next. What the program said comes after what was there.
    mutating func add(_ answered: [LiveSession.Kept.Permission]) {
        for one in answered {
            guard let index = turns.lastIndex(where: { ($0.at ?? .distantFuture) <= one.at }) else { continue }
            var turn = SessionConversation.Turn(
                id: "permission-\(one.at.timeIntervalSince1970)", role: .did, text: "", at: one.at)
            let lines = one.what.split(whereSeparator: \.isNewline)
            turn.note = ChatNotice(
                one.denied.map { $0 ? .denied : .allowed } ?? .said,
                lines.first.map { lines.count > 1 ? $0 + " …" : String($0) },
                more: lines.count > 1 ? one.what : nil)
            turn.text = turn.note?.words ?? ""
            let isRun = one.denied != nil && turns[index].role == .did && turns[index].note == nil
            turns.insert(turn, at: isRun ? index : index + 1)
        }
    }
}
