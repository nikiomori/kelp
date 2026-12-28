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
        if let add, let pasted { sessions.existing(id)?.wrote(add, pasted: pasted) }
        try sessions.edit(id) { [add, take] session in
            var next = session.next ?? []
            if let take {
                let index = next.firstIndex(of: take)
                if let index { next.remove(at: index) }
                if let index, let kept = session.nextHeld, index < kept {
                    session.nextHeld = kept > 1 ? kept - 1 : nil
                }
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
        (record.next?.count ?? 0) > (record.nextHeld ?? 0) && turnEnded && pendingPrompts.isEmpty && lineSentUp == nil
            && (kept.boxEmpty || !typedYet) && readyForText(submits: true)
    }
}

extension LiveSession {
    /// Types the first message held for the turn's end once it has ended. Those there when a turn was stopped, or
    /// failed, are the user's to send from then on. Call it inside `state.withLock`.
    func typeNext(_ state: inout State) {
        let all = state.record.next ?? [], held = state.record.nextHeld ?? 0
        if [.idle, .error].contains(state.record.status), all.count > held {
            state.record.nextHeld = all.count
            return emit(state.record)
        }
        guard !state.letGo, state.takesNext() else { return }
        let text = all[held], rest = all[..<held] + all[(held + 1)...]
        state.record.next = rest.isEmpty ? nil : Array(rest)
        state.trail.add("typed the message held for the turn's end")
        type(text, enter: true, paste: false, &state)
        emit(state.record)
    }
}

extension SessionAnswer: Handled {
    static let agents = AgentAccess.none   // the user's answer
    var fence: Fence { Fence(actsOn: id, answersQuestion: true) }
    func handle(_ permissions: PermissionWaits) throws -> Bool {
        guard let ls = permissions.live[id] else { return false }
        // Words for a question read off the agent's screen, by what it says it asks.
        if ls.snapshot.questions == nil, answers.count == 1, let own = answers[ls.snapshot.summary]?.first {
            guard try ls.say(own, to: ls.snapshot.summary) else { return false }
            ls.state.withLock { ls.emit($0.record) }
            return true
        }
        guard let asked = ls.snapshot.questions,
            Set(asked.map(\.question)) == Set(answers.keys), !answers.values.contains([])
        else { return false }
        let answer = try SessionPermissionWait.encoded(answers)
        let answered = ls.answeredThroughHook(
            ls.snapshot.summary, take: { _ in permissions.answerPermission(id, answer) })
        if answered { ls.state.withLock { ls.emit($0.record) } }
        return answered
    }
}
