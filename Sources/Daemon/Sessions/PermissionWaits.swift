import Agents
import Core
import Foundation
import os

/// Permission questions' hooks waiting for Allow or Deny, by session (`session.permissionWait`): several, where an
/// agent asks for several calls at once.
final class PermissionWaits: Sendable {
    let live: SessionTable
    struct HookWait: Sendable {
        /// `question` is the one its hook told (`OpenAsk.id`), and no other's answer goes to it. An older `kelp`
        /// doesn't say which (nil): that takes the answer to a question that no other hook waits for.
        let token: UUID, question: UUID?, answer: @Sendable (String?) -> Void
    }
    let waits = OSAllocatedUnfairLock<[String: [HookWait]]>(initialState: [:])

    init(live: SessionTable) { self.live = live }

    /// Questions Kelp asks on behalf of an agent's commands (such as a database change), by session, oldest first. A
    /// status change doesn't end a question, since the agent's screen changes while the command runs. A question ends
    /// with an answer, the agent's Stop, the end of the command's program (Esc, or a tool's time limit: nobody is left
    /// to run it for), or its timeout. Two commands asking at once (parallel tool calls) wait their turn, oldest first.
    struct KelpWait: Sendable {
        let question: String, token: UUID
        /// The database run the question is for, or the login question's (`AgentSites.run`), if any
        /// (`SessionChoose.run`).
        let run: String?
        let answer: CheckedContinuation<String?, Never>
        let exit: DispatchSourceProcess?
    }
    let kelpWaits = OSAllocatedUnfairLock<[String: [KelpWait]]>(initialState: [:])
    /// What `waitForKelp` gives when the asking program ended first.
    static let askerGone = "gone"

    /// Waits for the answer (Allow or Deny) to Kelp's question `question` for `id`. Returns nil when nobody answered,
    /// or `askerGone` when `asker` (the program the command runs in) ended before an answer. `run` is the database run
    /// the question is for, so an answer can name it. `asked` shows it elsewhere too; an answer it returns, given
    /// meanwhile, ends the question. No answer is taken until the question shows everywhere, or what an answer clears
    /// would be shown after it.
    func waitForKelp(
        _ session: LiveSession, question: String, within seconds: TimeInterval, asker: pid_t? = nil,
        run: String? = nil, asked: () -> String? = { nil }
    ) async -> String? {
        let token = UUID(), id = session.snapshot.id
        defer { session.kelpAsked(token) }
        return await withCheckedContinuation { continuation in
            let exit = asker.map { pid in
                let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global())
                source.setEventHandler { [weak self] in
                    self?.answerKelp(id, question: nil, Self.askerGone, only: token)
                }
                return source
            }
            let given = kelpWaits.withLockUnchecked {
                $0[id, default: []].append(
                    KelpWait(question: question, token: token, run: run, answer: continuation, exit: exit))
                session.askForKelp(question, id: token)
                return asked()
            }
            if let given { answerKelp(id, question: nil, given, only: token) }
            exit?.activate()
            // If the asker was gone before the watch began, its exit came before the source and won't be seen.
            if let asker, kill(asker, 0) != 0, errno == ESRCH {
                answerKelp(id, question: nil, Self.askerGone, only: token)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [weak self] in
                self?.answerKelp(id, question: nil, nil, only: token)
            }
        }
    }

    /// Hands `answer` to Kelp's oldest question for `id` (the oldest that is `question`, when given; the one with
    /// `token`, or for `run`, when given). Returns whether one was waiting.
    @discardableResult
    func answerKelp(
        _ id: String, question: String?, _ answer: String?, only token: UUID? = nil, run: String? = nil
    ) -> Bool {
        let waiting = kelpWaits.withLock { waits -> KelpWait? in
            guard var queue = waits[id],
                let index = queue.firstIndex(where: {
                    (token == nil || $0.token == token) && (question == nil || $0.question == question)
                        && (run == nil || $0.run == run)
                })
            else { return nil }
            let wait = queue.remove(at: index)
            waits[id] = queue.isEmpty ? nil : queue
            return wait
        }
        waiting?.exit?.cancel()
        waiting?.answer.resume(returning: answer)
        return waiting != nil
    }

    /// What the user denied an agent (`KelpWait.run`), by session, until its turn ends: it isn't asked again meanwhile.
    let denied = OSAllocatedUnfairLock<[String: Set<String>]>(initialState: [:])

    /// Ends every question Kelp asks for `id`'s commands with no answer, because the turn and its commands are over.
    func endKelpQuestions(_ id: String) {
        denied.withLock { $0[id] = nil }
        let all = kelpWaits.withLock { $0.removeValue(forKey: id) } ?? []
        for wait in all {
            wait.exit?.cancel()
            wait.answer.resume(returning: nil)
        }
    }

    /// Waits for Allow or Deny for the hook of `id`'s permission question that ran at `at`.
    func waitForPermission(_ id: String, at: TimeInterval?, within seconds: TimeInterval) async -> String? {
        await withCheckedContinuation { continuation in
            listen(id, at: at, within: seconds) { continuation.resume(returning: $0) }
        }
    }

    /// As `waitForPermission`, but an answer is taken from the moment this returns. `answered` is called once, maybe
    /// under the session's lock.
    func listen(
        _ id: String, at: TimeInterval?, within seconds: TimeInterval, answered: @escaping @Sendable (String?) -> Void
    ) {
        guard let session = live[id] else { return answered(nil) }
        let token = UUID()
        let older = session.state.withLock { state -> [HookWait]? in
            let question = at.flatMap { at in state.kept.open.first { $0.at == at }?.id }
            guard at == nil || question != nil else { return nil }   // it is over
            let older = take(id) { $0.question == question }
            waits.withLockUnchecked {
                $0[id, default: []].append(HookWait(token: token, question: question, answer: answered))
            }
            return older
        }
        guard let older else { return answered(nil) }
        older.forEach { $0.answer(nil) }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.take(id) { $0.token == token }.forEach { $0.answer(nil) }
        }
    }

    /// Hands `answer` to the hook of `question`. Returns whether it waits.
    @discardableResult
    func answerPermission(_ id: String, _ answer: String?, to question: UUID?) -> Bool {
        let its = take(id) { $0.question == question }, waiting = its.isEmpty ? take(id) { $0.question == nil } : its
        waiting.forEach { $0.answer(answer) }
        return !waiting.isEmpty
    }

    /// Lets the hooks go whose questions are over some other way: answered in the terminal, or by the end of the turn.
    func endOver(_ session: LiveSession) {
        let over = session.state.withLock { state in
            take(state.record.id) { wait in
                wait.question.map { id in !state.kept.open.contains { $0.id == id } }
                    ?? (state.record.status != .waiting)
            }
        }
        over.forEach { $0.answer(nil) }
    }

    private func take(_ id: String, _ which: (HookWait) -> Bool) -> [HookWait] {
        waits.withLockUnchecked { waits in
            guard let all = waits[id] else { return [] }
            let left = all.filter { !which($0) }
            waits[id] = left.isEmpty ? nil : left
            return all.filter(which)
        }
    }
}

extension SessionChoose: Handled {
    var fence: Fence { Fence(actsOn: id, answersQuestion: true) }
    func handle(_ sessions: Sessions) throws -> Bool {
        guard let ls = sessions.existing(id) else { return false }
        // An answer that doesn't say what to (`kelp agents`, an older page) is for the only question there is.
        if question == nil, questionId == nil, run == nil, ls.state.withLock(\.asksSeveral) {
            throw RPCError.refused("This chat asks several things at once: say which one the answer is for.")
        }
        // The question it was given to is over, though the next may have the same words.
        if let questionId, questionId != ls.snapshot.questionId { return false }
        let token = questionId.flatMap(UUID.init(uuidString:))
        // Not Allow, Deny or This Session but one of a question's answers (`Session.choices`): it goes to the hook that
        // waits for it, or is picked in its menu, by its label.
        // A command read off the screen is allowed only from where all of it was shown.
        let unseen = ls.snapshot.asksWhole != nil && whole != ls.snapshot.asksWhole
        guard ["allow", "deny", "session"].contains(answer) else {
            if unseen { return false }
            var asked: Session? = ls.snapshot
            if ls.snapshot.bot == nil, question == nil || question == ls.snapshot.summary,
                let asked = ls.snapshot.questions, asked.count == 1,
                try SessionAnswer(id: id, answers: [asked[0].question: [answer]]).handle(sessions.permissions)
            {
                return true
            }
            // A bot has no menu: its answer goes the way Allow does.
            let words = try SessionPermissionWait.encoded([ls.snapshot.summary: [answer]])
            if ls.snapshot.bot != nil {
                asked = ls.answeredThroughHook(question, menuID: token) {
                    sessions.permissions.answerPermission(id, words, to: $0?.id)
                }
            } else if ls.choose(answer, to: question, menuID: token) == nil {
                asked = nil
            }
            guard let asked else { return false }
            ls.note(asked, picked: answer)
            sessions.publish(ls)
            sessions.permissions.endOver(ls)
            return true
        }
        // Kelp's own question (a database change): its command waits on it, whatever the screen says meanwhile. An
        // answer shown for one run's change goes to that change alone.
        if let run { return sessions.permissions.answerKelp(id, question: nil, answer, only: token, run: run) }
        if answer != "session", sessions.permissions.answerKelp(id, question: question, answer, only: token) {
            return true
        }
        // A question cut short (a long or many-line command) is answered where it shows whole: in the agent's dialog.
        if unseen || question.map(Hooks.shownWhole) == false && whole == nil { return false }
        // oh-my-pi has no "no" to its plan but Esc, which closes its review: the agent waits for what the user says.
        if answer == "deny", ls.snapshot.agent == "omp", ls.snapshot.summary == PlanAsk.question,
            question == nil || question == PlanAsk.question
        {
            ls.write(Data([0x1B]))
            return true
        }
        // The question's own hook waits for the answer (`session.permissionWait`), so the answer goes there, not into
        // the menu. A banner's answer goes only to the question it showed. A No ends the turn, as in Claude Code's own
        // menu, unless words follow it. An agent it started goes on without what it asked for: a No that ended its turn
        // would end that agent.
        let shown = ls.snapshot, ends = answer == "deny" && wordsFollow != true && shown.agent == Session.claudeAgent
        let asked =
            ls.answeredThroughHook(
                question, menuID: token, lasts: answer == "session", ends: ends,
                take: {
                    sessions.permissions.answerPermission(id, ends && $0?.by == "" ? "stop" : answer, to: $0?.id)
                })
            ?? ls.choose(answer, to: question, menuID: token).map { _ in shown }
        guard let asked else { return false }
        ls.note(asked, denied: answer == "deny")
        sessions.publish(ls)
        sessions.permissions.endOver(ls)   // a No that ended the turn is the end of all it asked
        return true
    }
}

extension SessionPermissionWait: AsyncHandled {
    static let agents = AgentAccess.acts
    static let within: TimeInterval = 600   // for Kelp's answer; the hook's own timeout is longer (`Hooks.listens`)
    var fence: Fence { Fence(reportsFor: id) }   // only the session's own hook waits for its answer
    func handle(_ permissions: PermissionWaits) async throws -> String? {
        await permissions.waitForPermission(id, at: at, within: Self.within)
    }
}
