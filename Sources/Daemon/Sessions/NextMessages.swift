import Agents
import Core
import Foundation
import os

/// Messages held until the agent's turn ends (`Session.next`). They are in the session's record, so a pause, an update
/// or a restart keeps them.
extension SessionNext: Handled {
    static let agents = AgentAccess.none   // the user's own words, waiting to be sent
    var fence: Fence { Fence(actsOn: id) }
    func handle(_ sessions: Sessions) throws -> Bool {
        let held = OSAllocatedUnfairLock(initialState: true)
        try sessions.edit(id) { [add, take] session in
            var next = session.next ?? []
            if let take {
                let index = next.firstIndex(of: take)
                if let index { next.remove(at: index) }
                held.withLock { $0 = index != nil }
            }
            if let add { next.append(add) }
            session.next = next.isEmpty ? nil : next
        }
        return held.withLock(\.self)
    }
}

extension LiveSession.State {
    /// Whether the agent's turn is over by itself. One the user stopped, or that failed or hit a limit, leaves the
    /// message held: what comes next is the user's to say.
    var turnEnded: Bool { record.status == .done && record.limitHit == nil || record.answeredAtWork }

    /// Whether the first held message can be typed now, at an empty prompt, with the turn of the last one sent begun.
    func takesNext() -> Bool {
        record.next?.isEmpty == false && turnEnded && pendingPrompts.isEmpty && lineSentUp == nil
            && (kept.boxEmpty || !typedYet) && readyForText(submits: true)
    }
}

extension LiveSession {
    /// Types the first held message once the turn has ended. Call it inside `state.withLock`.
    func typeNext(_ state: inout State) {
        guard !state.letGo, state.takesNext(), let text = state.record.next?.first else { return }
        state.record.next = state.record.next.flatMap { $0.count > 1 ? Array($0.dropFirst()) : nil }
        state.trail.add("typed the message held for the turn's end")
        type(text, enter: true, paste: false, &state)
        emit(state.record)
    }
}

extension SessionAnswer: Handled {
    static let agents = AgentAccess.none   // the user's answer
    var fence: Fence { Fence(actsOn: id, answersQuestion: true) }
    func handle(_ permissions: PermissionWaits) throws -> Bool {
        guard let ls = permissions.live[id], let asked = ls.snapshot.questions,
            Set(asked.map(\.question)) == Set(answers.keys), !answers.values.contains([])
        else { return false }
        let answer = try SessionPermissionWait.encoded(answers)
        let answered = ls.answeredThroughHook(
            ls.snapshot.summary, take: { _ in permissions.answerPermission(id, answer) })
        if answered { ls.state.withLock { ls.emit($0.record) } }
        return answered
    }
}
