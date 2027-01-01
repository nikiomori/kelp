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
            if let add {
                next.append(add)
                session.userWrote = true
            }
            session.next = next.isEmpty ? nil : next
        }
        return held.withLock(\.self)
    }
}

extension LiveSession.State {
    /// Whether the agent's turn is over by itself, or a /compact of the user's, which ends at the prompt. A turn they
    /// stopped, or that failed or hit a limit, leaves the message held: what comes next is the user's to say.
    var turnEnded: Bool {
        record.status == .done && record.limitHit == nil || record.answeredAtWork
            || record.status == .idle && detector.source == Self.compacted
    }
    static let compacted = "/compact finished"

    /// Leaves what waits to the user from now on, as its turn comes to rest and didn't end by itself: the end of a
    /// later one doesn't send it. A turn that Kelp goes on with by itself (`retry`) isn't over.
    mutating func holdNext() {
        guard [.idle, .error].contains(record.status), !turnEnded, record.continueAt == nil else { return }
        record.nextHeld = record.next?.count
    }

    /// The first message that goes in at the turn's end, those left to the user aside.
    var firstNext: String? { record.next?.dropFirst(record.nextHeld ?? 0).first }

    /// Whether that message waited for the end of a turn after which the agent goes on by itself: with its goal, or
    /// woken by what it started. It may never rest for long in between, so the message goes in amid what it does now,
    /// or, to Hermes, whose turn that would end, before it goes on. One that was added since waits for the next end,
    /// and so does one that something else was sent before.
    /// Limit: Hermes first asks its model whether the goal is met. If that takes less than half a second, it isn't seen
    /// to rest, and the message waits for the next end.
    var nextIsDue: Bool {
        nextDue != nil && nextDue == firstNext && (showsState ? turnEnded : record.status == .working && !turnEnded)
    }

    /// Whether the first held message can be typed now, at an empty prompt, with the turn of the last one sent begun.
    /// It is for the agent as it was chosen by then, so an agent about to be opened again gets it after.
    func takesNext() -> Bool {
        firstNext != nil && (turnEnded || nextIsDue) && pendingPrompts.isEmpty && lineSentUp == nil
            && AgentTuning.due(record) == nil
            && (kept.boxEmpty || !typedYet) && readyForText(submits: true)
    }

    /// Holds what waits to be typed over the chat's field while the agent asks something, so it doesn't look sent
    /// there, and gives it back once that is over (`answerCame`). An Esc has a moment to close the question first. What
    /// an agent is started with stays in the chat, unless it has no account. Returns whether there was any.
    mutating func holdForAnswer() -> Bool {
        if answerCame {
            giveHeld()
            return true
        }
        guard record.status == .waiting, !onlyHelpersAsk, typedYet || signsIn, !pendingPrompts.isEmpty,
            Date().timeIntervalSince(stopKeyAt) > 2
        else { return false }
        let held = record.nextHeld ?? 0
        var next = record.next ?? []
        next.insert(contentsOf: pendingPrompts.map(\.text), at: min(held, next.count))
        (record.next, record.nextHeld) = (next, held + pendingPrompts.count)
        // What was held for a sign-in before stays the user's to send.
        if dialog.isForSignIn != signsIn { (dialog.held, dialog.isForSignIn) = ([], signsIn) }
        dialog.held += pendingPrompts
        pendingPrompts = []
        return true
    }

    /// Whether what was held for an answer can be typed: not while that is on its way, as a form may have another page.
    /// A sign-in has more screens than its first, and text typed as that one went would land in the next: what was held
    /// for one is the user's to send, unless the agent reports that it is signed in. So is what an agent that ended
    /// leaves.
    var answerCame: Bool {
        !dialog.held.isEmpty && !dialog.isForSignIn && dialog.goal == nil && dialog.answered == nil
            && ([.working, .done, .idle, .error].contains(record.status) || onlyHelpersAsk)
    }

    /// The agent reports that the sign-in it asked for is over.
    mutating func signedIn() {
        (dialog.isSignIn, dialog.isForSignIn) = (false, false)
        giveHeld()
    }

    /// Has typed what was held for an answer, but for what the user sent, changed or took back meanwhile.
    private mutating func giveHeld() {
        var back: [(text: String, draft: Bool, paste: Bool)] = []
        for one in dialog.held {
            guard let held = record.nextHeld, let index = record.next?.prefix(held).firstIndex(of: one.text) else {
                continue
            }
            record.next?.remove(at: index)
            record.nextHeld = held > 1 ? held - 1 : nil
            back.append(one)
        }
        pendingPrompts.insert(contentsOf: back, at: 0)   // ahead of what was sent since
        dialog.held = []
        if record.next?.isEmpty == true { record.next = nil }
    }
}

extension LiveSession {
    /// Types the first message held for the turn's end once it has ended. Call it inside `state.withLock`.
    func typeNext(_ state: inout State) {
        let all = state.record.next ?? [], held = state.record.nextHeld ?? 0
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
            ls.userWrote()
            return true
        }
        guard let asked = ls.snapshot.questions,
            Set(asked.map(\.question)) == Set(answers.keys), !answers.values.contains([])
        else { return false }
        let answer = try SessionPermissionWait.encoded(answers)
        guard
            ls.answeredThroughHook(
                ls.snapshot.summary, take: { permissions.answerPermission(id, answer, to: $0?.id) }) != nil
        else { return false }
        ls.state.withLock { ls.emit($0.record) }
        // An answer picked by its label isn't writing.
        let picked = asked.flatMap { $0.options.map(\.label) }
        if !answers.values.joined().allSatisfy(picked.contains) { ls.userWrote() }
        return true
    }
}
