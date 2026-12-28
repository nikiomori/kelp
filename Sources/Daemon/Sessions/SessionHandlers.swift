import AgentData
import Agents
import Core
import Foundation
import GitKit
import os

// Sessions: listing, attaching, typing into, stopping, reading.

extension SessionList: Handled {
    static let agents = AgentAccess.reads
    static var quick: Bool { true }
    func handle(_ sessions: Sessions) throws -> [Session] {
        let all = try sessions.store.sessions().map { s -> Session in sessions.existing(s.id)?.snapshot ?? s }
        return all.filter { (worktreeId == nil || $0.worktreeId == worktreeId) && !sessions.live.holds.contains($0.id) }
    }
}

extension SessionAttach: Handled {
    static let agents = AgentAccess.acts
    func handle(_ sessions: Sessions, conn: Int) throws -> Result {
        // An ended session returns its log's last output; a session whose host dropped is attached to again (`wake`).
        if sessions.existing(id) == nil, let rec = try sessions.store.session(id), rec.status == .exited,
            !rec.connectionLost
        {
            return Result(
                history: TerminalReplies.withoutQueries(try sessions.liveSessionOrLog(id, bytes: LiveSession.ringLimit))
                    .base64EncodedString())
        }
        // Showing a tab isn't reading it: the app marks it read once it was looked at (or typed into).
        guard let history = try sessions.liveSession(id).attach(conn) else { throw Sessions.pausedAsAttached }
        return Result(history: history.base64EncodedString())
    }

    /// For a running or paused session, the reply with the history is queued in the same step that subscribes, so no
    /// live output can reach this connection ahead of it (the screen would show the newest bytes before the history
    /// they follow). Any other session (an ended one, read from its log) is answered like any other call, by `handle`.
    static func respond(
        _ checked: () throws -> Self, _ sessions: Sessions, conn: Int,
        reply: @escaping @Sendable (Swift.Result<Data, Error>) -> Void
    ) async -> Bool {
        let wakes: (Session) -> Bool = { sessions.isPaused($0) || $0.connectionLost }
        guard let method = try? checked(),
            sessions.existing(method.id) != nil
                || sessions.store.look("session \(method.id)", { try $0.session(method.id) }).map(wakes) == true
        else { return false }
        let sid = method.id
        // A failed wake says why, once, because falling through would wake the session again, in the slow lane.
        let ls: LiveSession
        do { ls = try await sessions.offloads.runNow({ try sessions.liveSession(sid) }) } catch {
            reply(.failure(error))
            return true
        }
        // The connection subscribes first and is checked after. A connection that closed while the session woke is
        // detached again, or it would count as watching for good and the session would never pause. A connection's end
        // removes it from `clients` before detaching it from every session, so one of the two always detaches it. The
        // history (up to 1 MiB) is built under the session's lock only, not the one every event goes through.
        let attached =
            ls.attach(conn) { history in
                if let result = try? JSONEncoder().encode(Result(history: history.base64EncodedString())) {
                    reply(.success(result))
                }
            } != nil
        if attached, !sessions.clients.isConnected(conn) {
            ls.detach(conn)
            return true
        }
        if !attached { reply(.failure(Sessions.pausedAsAttached)) }
        return true
    }
}

/// Answered by the connection itself (`Daemon.serve`), which becomes a terminal's byte pipe and never gets a reply.
extension SessionStream: Handled {
    static let agents = AgentAccess.acts
    var fence: Fence { Fence(actsOn: id, typesInto: id) }   // what comes after is typing: held to session.write's rules
    func handle(_: NoService) throws -> Done {
        throw RPCError.invalidParams(
            "session.stream is a terminal's first line on a connection of its own, not a call.")
    }
}

extension SessionDetach: Handled {
    static let agents = AgentAccess.acts
    func handle(_ sessions: Sessions, conn: Int) throws -> Done {
        sessions.existing(id)?.detach(conn)
        return Done()
    }
}

extension SessionWrite: SessionInput {
    static let agents = AgentAccess.acts
    static var inOrder: Bool { true }   // keystrokes
    var fence: Fence { Fence(actsOn: id, typesInto: id) }
    func apply(to session: LiveSession) throws -> Done {
        let data: Data
        if let base64, let decoded = Data(base64Encoded: base64) {
            data = decoded
        } else if let text {
            data = Data(text.utf8)
        } else {
            throw RPCError.invalidParams("missing text")
        }
        // Keystrokes count as the user's typing; text goes to the program as it is.
        if base64 != nil {
            session.userInput(data)
        } else if !data.isEmpty {
            // A raw reply (for instance from the phone) takes precedence over a pending delegated answer too.
            session.state.withLock { state in
                state.approval = nil
                session.write(data)
            }
        }
        return Done()
    }
}

extension SessionSend: SessionInput {
    static let agents = AgentAccess.acts
    /// Two sends in a row reach the session in that order (`submit` only queues: nothing here waits on the agent).
    static var inOrder: Bool { true }
    /// An agent's send to a session that asks something (a hookless agent's "(y/n)" read off its screen included) is
    /// refused, not queued (`typesInto`), because `submit` holds text back only for a question an agent said, and the
    /// send's Enter would answer this one.
    var fence: Fence {
        Fence(
            actsOn: id,
            notForAgents: pasted.map { _ in "Only the user's own words are sent as theirs: leave out `pasted`." },
            typesInto: id)
    }
    func apply(to session: LiveSession) throws -> Done {
        if let pasted { session.wrote(text, pasted: pasted) }
        // When the session is still starting (woken just now, by this send or anyone else), has a question open, an
        // unread draft in the box, or text still waiting ahead, the text is queued and typed once the program is ready
        // for it (`LiveSession.submit`). A paused session wakes on its lane, not on the reader thread (`SessionInput`).
        try session.submit(text, enter: enter != false)
        if enter != false { session.named(by: text) }
        return Done()
    }
}

/// Resizes a running session only: a size never wakes a paused agent (a wake gets the size it's shown at anyway).
extension SessionResize: Handled {
    static let agents = AgentAccess.acts
    static var inOrder: Bool { true }
    func handle(_ sessions: Sessions) throws -> Done {
        let (width, height) = Sessions.Launch.size(cols: cols, rows: rows)
        sessions.existing(id)?.resize(cols: width, rows: height)
        return Done()
    }
}

extension SessionRedraw: Handled {
    static let agents = AgentAccess.none
    func handle(_ live: SessionTable) throws -> Done {
        live[id]?.redraw()
        return Done()
    }
}

extension SessionKill: AsyncHandled {
    static let agents = AgentAccess.acts
    var fence: Fence { Fence(actsOn: id) }
    func handle(_ sessions: Sessions, conn: Int) async throws -> Done {
        try await askUser(sessions, conn: conn)
        return try await sessions.offloads.run { try end(sessions) }
    }

    /// Runs under the session's wake lock, as waking does, so a paused session marked ended here can't be woken halfway
    /// through, and this kill can't land on the old copy while a wake starts a new one.
    func end(_ sessions: Sessions) throws -> Done {
        // A remote agent's tmux session ends with it, and its record then names none, so it reads as ended, not as an
        // agent still running on the host (`connectionLost`). The live record drops it too, before its exit is saved.
        let before = try sessions.store.session(id)
        if let parent = before?.parent, parent == Sessions.asker { sessions.reports.stoppedByParent(id) }
        try sessions.wakeLocks.withLock(id) {
            if let ls = sessions.existing(id) {
                _ = ls.update {
                    $0.tmux = nil
                    $0.resume = nil   // closed on purpose: no way back
                }
                ls.pty.terminate()
            } else if try sessions.store.session(id)?.status == .paused {
                try sessions.edit(id, held: true) { $0.status = .exited }
            }   // don't wake just to kill
        }
        guard let before else { return Done() }
        if before.status == .exited, before.resume != nil || before.shellCommand?.cut != nil {
            try sessions.edit(id) {   // an ended terminal closed on purpose: nothing to run again
                $0.resume = nil
                $0.shellCommand?.cut = nil
            }
        }
        sessions.endOwnTmux(before)
        if before.tmux != nil { try sessions.edit(id) { $0.tmux = nil } }
        return Done()
    }
}

extension SessionChoose: Handled {
    var fence: Fence { Fence(actsOn: id, answersQuestion: true) }
    func handle(_ sessions: Sessions) throws -> Bool {
        guard let ls = sessions.existing(id) else { return false }
        let token = questionId.flatMap(UUID.init(uuidString:))
        if questionId != nil {
            guard let token, let question, answer == "allow" || answer == "deny",
                sessions.permissions.questionId(ls, for: question) == token
            else { return false }
        }
        // Not Allow, Deny or This Session but one of a question's answers (`Session.choices`): it goes to the hook that
        // waits for it, or is picked in its menu, by its label.
        // A command read off the screen is allowed only from where all of it was shown.
        let unseen = ls.snapshot.asksWhole != nil && whole != ls.snapshot.asksWhole
        guard ["allow", "deny", "session"].contains(answer) else {
            if unseen { return false }
            let asked = ls.snapshot
            if ls.snapshot.bot == nil, question == nil || question == ls.snapshot.summary,
                let asked = ls.snapshot.questions, asked.count == 1,
                try SessionAnswer(id: id, answers: [asked[0].question: [answer]]).handle(sessions.permissions)
            {
                return true
            }
            // A bot has no menu: its answer goes the way Allow does.
            let words = try SessionPermissionWait.encoded([ls.snapshot.summary: [answer]])
            let picked =
                ls.snapshot.bot == nil
                ? ls.choose(answer, to: question) != nil
                : ls.answeredThroughHook(question) { _ in sessions.permissions.answerPermission(id, words) }
            if picked, asked.asksWhole != nil { ls.note(asked, denied: answer.hasPrefix("No")) }
            if picked { sessions.publish(ls) }
            return picked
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
        let asked = ls.snapshot
        // The session's hook waits for the answer (`session.permissionWait`), so the answer goes there, not into the
        // menu. A banner's answer goes only to the question it showed, since the hook waiting now may be a newer one's.
        if ls.answeredThroughHook(
            question,
            take: { menuID in
                sessions.permissions.answerPermission(id, answer, only: token, menuID: token == nil ? nil : menuID)
            })
        {
            ls.note(asked, denied: answer == "deny")
            sessions.publish(ls)
            return true
        }
        guard ls.choose(answer, to: question, menuID: token) != nil else { return false }
        ls.note(asked, denied: answer == "deny")
        sessions.publish(ls)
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

extension AgentSetSecret: Handled {
    func handle(_: NoService) throws -> Done {
        let account = AgentManifest.secretAccount(agent: agent, key: key)
        if let value, !value.isEmpty { try Keychain.set(value, account: account) } else { Keychain.delete(account) }
        return Done()
    }
}

extension AgentSave: Handled {
    func handle(_ setup: SessionSetup) throws -> Done {
        let dir = Paths.agents(in: setup.root)
        guard let manifest else {
            AgentManifest.resetOverride(id: agent, dir: dir)
            return Done()
        }
        let file = try manifest.decode(AgentManifest.self)
        guard file.id == agent else { throw RPCError.invalidParams("the manifest is \(file.id)'s, not \(agent)'s") }
        try AgentManifest.saveOverride(file, dir: dir)
        return Done()
    }
}

extension SessionBusy: Handled {
    static let agents = AgentAccess.reads
    func handle(_ sessions: Sessions) throws -> String? {
        guard let ls = sessions.existing(id) else { return nil }
        // In a terminal's own tmux session tmux is always in front: what runs is in its panes (closing ends them).
        if let name = Tmux.session(ls.snapshot.argv), Tmux.isOwn(name) {
            return sessions.tmuxBusy(name, cwd: ls.snapshot.cwd)
        }
        return ls.pty.foregroundProgram
    }
}

extension SessionCommands: Handled {
    static let agents = AgentAccess.reads
    static var quick: Bool { true }
    func handle(_ live: SessionTable) throws -> [AgentCommand] { live[id]?.commands ?? [] }
}
extension SessionWhy: Handled {
    static let agents = AgentAccess.reads
    static var quick: Bool { true }
    func handle(_ table: SessionTable) throws -> String? { table[id]?.statusWhy }
}
extension SessionTrail: Handled {
    static let agents = AgentAccess.reads
    func handle(_ sessions: Sessions) throws -> String {
        guard let trail = try sessions.trail(id) else { throw RPCError.noSession(id) }
        return trail.read()
    }
}
extension SessionRead: Handled {
    static let agents = AgentAccess.reads
    func handle(_ sessions: Sessions) throws -> String {
        screen == true ? try Screen.text(of: id, in: sessions) : try sessions.printed(id, bytes: bytes ?? 8192)
    }
}
extension SessionContext: Handled {
    static let agents = AgentAccess.reads
    func handle(_ sessions: Sessions) throws -> String { try sessions.printed(id, bytes: bytes ?? 24_000) }
}

/// Never re-inserts a deleted session (publish and edit only update).
extension SessionMarkRead: Handled {
    static let agents = AgentAccess.acts
    // Not `quick`: these wait for a wake of the same session (`Sessions.setUnread`), as slow as a locked keychain.
    func handle(_ sessions: Sessions) throws -> Done {
        try sessions.setUnread(id, false)
        return Done()
    }
}
extension SessionMarkUnread: Handled {
    static let agents = AgentAccess.acts
    func handle(_ sessions: Sessions) throws -> Done {
        try sessions.setUnread(id, true)
        return Done()
    }
}

extension SessionContinueAt: Handled {
    static let agents = AgentAccess.acts
    var fence: Fence { Fence(actsOn: id) }   // it types "continue" into the session later
    func handle(_ live: SessionTable) throws -> Done {
        guard let ls = live[id] else { throw RPCError.notRunning(id) }
        ls.continueAt(at)
        return Done()
    }
}

extension SessionSettleLimit: Handled {
    static let agents = AgentAccess.acts
    var fence: Fence { Fence(actsOn: id) }
    func handle(_ live: SessionTable) throws -> Done {
        guard let ls = live[id] else { throw RPCError.notRunning(id) }   // the strip is over a running chat
        ls.settleLimit()
        return Done()
    }
}

extension SessionStop: AsyncHandled {
    static let agents = AgentAccess.none   // the user's Stop; an agent asks the user, or ends the session it started
    func handle(_ live: SessionTable) async throws -> String? { try await live[id]?.stop(takes: takes) }
}

extension SessionLastReply: Handled {
    static let agents = AgentAccess.reads
    func handle(_ turns: Turns) throws -> String? {
        turns.live[id].flatMap(turns.setup.agentUsage.conversations.lastReply(of:))
    }
}

extension Methods {
    static let sessionMethods: [any Answered.Type] = [
        SessionList.self, SessionAttach.self, SessionStream.self, SessionDetach.self, SessionWrite.self,
        SessionSend.self, SessionResize.self, SessionRedraw.self, SessionKill.self, SessionChoose.self,
        SessionApproval.self, SessionDecide.self,
        SessionOffers.self, SessionTune.self, SessionGoBack.self, SessionPermissionWait.self, SessionGiven.self,
        SessionAside.self, SessionAsideStop.self, SessionNext.self, SessionAnswer.self,
        AgentSetSecret.self, AgentSave.self, SessionBusy.self, SessionCommands.self, SessionWhy.self, SessionTrail.self,
        SessionRead.self, SessionFind.self, SessionContext.self, SessionMarkRead.self, SessionMarkUnread.self,
        SessionContinueAt.self, SessionSettleLimit.self, SessionLastReply.self, SessionStop.self, SessionHold.self,
        SessionUnhold.self
    ]
}
