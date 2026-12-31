import Agents
import Core
import Foundation
import os

/// What an agent's children have told it, and which sessions are only restarting.
final class ChildReports: Sendable {
    private struct State {
        var told: [String: AgentStatus] = [:], replies: [String: String] = [:], said: [String: String] = [:],
            restarting: Set<String> = [], stoppedByParent: Set<String> = []
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    /// When this daemon started. A status from before then was told by an earlier daemon, or will be found by asking.
    private let started = Date()
    /// The queue where reports are made one after another, so a child's "needs you" can't reach its parent after the
    /// result that came next. It isn't the caller's queue, which is the session's own, because reports read the disk
    /// and take other sessions' locks.
    private let queue = DispatchQueue(label: "dev.kelp.child-reports", qos: .utility)
    /// The reports being made. A hand-over waits for them, because they're already marked as told and the next kelpd
    /// wouldn't make them.
    private let making = DispatchGroup()

    func make(_ work: @escaping @Sendable () -> Void) {
        making.enter()
        queue.async { [making] in
            work()
            making.leave()
        }
    }

    /// Waits, before a hand-over, until the reports on their way are kept (typed or owed), for up to `seconds`.
    func settle(within seconds: Double) { _ = making.wait(timeout: .now() + seconds) }

    /// Forgets an ended child's replies, which were kept only to tell its next reply from the last. Its status stays,
    /// so an exit is reported once.
    func ended(_ id: String) {
        state.withLock {
            $0.replies[id] = nil
            $0.said[id] = nil
        }
    }
    /// Forgets everything about a deleted session.
    func forget(_ id: String) {
        state.withLock {
            $0.told[id] = nil
            $0.replies[id] = nil
            $0.stoppedByParent.remove(id)
        }
        ended(id)
    }

    /// Marks a session as restarting, or unmarks it. Returns false when nothing changed, because a second restart
    /// meanwhile would start a second copy.
    @discardableResult
    func restarting(_ id: String, _ on: Bool) -> Bool {
        state.withLock { on ? $0.restarting.insert(id).inserted : $0.restarting.remove(id) != nil }
    }
    func isRestarting(_ id: String) -> Bool { state.withLock { $0.restarting.contains(id) } }

    /// Whether a saved session is news for its parent, once per stop. A session is saved for many reasons, and work
    /// begun again makes the next stop news. Exiting after a reported result says nothing new.
    func isNews(_ session: Session) -> Bool {
        state.withLock { st in
            if session.status == .working { st.told[session.id] = nil }
            if session.status == .exited, st.stoppedByParent.remove(session.id) != nil {
                st.told[session.id] = .exited
                return false
            }
            guard [.done, .error, .waiting, .exited].contains(session.status),
                (session.statusAt ?? .distantPast) >= started,
                st.told[session.id] != session.status, !(session.status == .exited && st.told[session.id] == .done)
            else { return false }
            st.told[session.id] = session.status
            return true
        }
    }

    /// Takes the exit of a child its parent stopped as told: the parent asked for it, and the report would reach the
    /// parent's chat as if the user had typed it. It's kept apart from `told`, which a "working" saved late (after the
    /// stop) clears.
    func stoppedByParent(_ id: String) { state.withLock { _ = $0.stoppedByParent.insert(id) } }

    /// What a Stop hook says the turn ended with, for the report that follows it.
    func said(_ reply: String, by id: String) { state.withLock { $0.said[id] = reply } }
    func takeSaid(by id: String) -> String? { state.withLock { $0.said.removeValue(forKey: id) } }

    /// Whether `reply` wasn't reported yet. It counts as reported from now on.
    func isNewReply(_ reply: String, of id: String) -> Bool {
        state.withLock { st in
            if st.replies[id] == reply { return false }
            st.replies[id] = reply
            return true
        }
    }

    /// What the parent reads.
    static func text(_ session: Session, body: String, most: Int = 4000) -> String {
        let read = session.bot == nil ? "terminal" : "session"   // a bot prints nothing in a terminal
        let cut =
            body.count > most
            ? "…" + body.suffix(most) + "\n(cut: kelp \(read) read \(session.id.prefix(8)) shows more)" : body
        return block(
            from: "\(session.displayTitle) \(session.id.prefix(8))", status: session.status.rawValue, cut)
    }

    /// A block of words that aren't the user's, which no closing tag in them can end.
    static func block(from: String, status: String, _ body: String) -> String {
        let name = from.filter { !"\"<>\n".contains($0) }
        // Escape the text as it will be typed, because a control character taken out later would close the tag again.
        // Spaced out ("</ kelp>"), it still reads as the closing tag, as `Untrusted.frame` allows for.
        let safe = LiveSession.typeable(body).replacingOccurrences(
            of: #"<(\s*/?\s*kelp)"#, with: "<\\\\$1", options: [.regularExpression, .caseInsensitive])
        return "<kelp from=\"\(name)\" status=\"\(status)\">\n" + safe + "\n</kelp>"
    }
}

extension Sessions {
    /// The parent of `create`, when it gets one: only an agent that an agent started has a parent. A shell or a test
    /// run has no input to report to, and a report typed there would run as a command. A command the agent runs is its
    /// own affair too.
    func parent(_ id: String?, of create: SessionCreate) throws -> String? {
        guard let id, create.command == nil, create.tmux == nil, !Session.isTerminal(create.agent),
            let agent = try store.session(id), agent.isAgent
        else { return nil }
        return agent.id
    }

    /// The agent a command belongs to. It stands in for `parent` on a command, which is no child (it hears nothing and
    /// outlives the agent).
    func starter(_ id: String?, of create: SessionCreate) throws -> String? {
        guard let id, create.command != nil, let agent = try store.session(id), agent.isAgent else { return nil }
        return agent.id
    }

    /// Hears every saved change of a session, for its parent's news and the end of its children. It never runs on the
    /// caller's queue, which is the session's own, because these read the disk and take other sessions' locks.
    func familyHeard(_ session: Session) {
        guard !reports.isRestarting(session.id) else { return }
        let listener = listener(of: session), news = listener != nil && reports.isNews(session)
        guard news || session.status == .exited else { return }
        reports.make { [weak self] in
            guard let self else { return }
            if news, let parent = listener, !askedEarlier(session), let body = reportBody(session) {
                tell(parent, ChildReports.text(session, body: body))
            }
            if session.status == .exited {
                endChildren(of: [session.id])
                reports.ended(session.id)
            }
        }
    }

    /// The session that hears how `session` is doing: the agent whose child it is, while the setting is on, or Agents
    /// Overview's, for a chat it started, or the one that answers there since. That chat is an ordinary one, so its end
    /// is the user's doing and no news.
    private func listener(of session: Session) -> String? {
        if let parent = session.parent { return settings[SettingKeys.childReports] ? parent : nil }
        guard session.status != .exited, session.isAgent, let origin = session.origin, !Caller.isMark(origin),
            settings[SettingKeys.overviewTalk] != "off",
            let first = store.look("who started \(session.id)", { try $0.session(origin) }), first.role == .overview
        else { return nil }
        guard first.status == .exited else { return origin }
        return store.look("who answers in Agents Overview", { try $0.overviewSession() })?.id
    }

    /// Whether the session asked a question it has since moved on from. What came next reports itself, and a "needs
    /// you" after it would be read as news.
    private func askedEarlier(_ session: Session) -> Bool {
        guard session.status == .waiting, let now = existing(session.id)?.snapshot else { return false }
        return (now.statusAt ?? .distantPast) > (session.statusAt ?? .distantPast) && now.status != .waiting
    }

    /// Delivers a report to `parent`. A parent that is paused, or between two kelpds, gets the report when it runs
    /// again: the report is marked as told, so nothing says it twice. So does one on a host whose connection dropped,
    /// once it is attached to again. A parent that ended has nobody to read it, and
    /// one that was typed into a terminal leaves its shell there, which would run the report as a command.
    private func tell(_ parent: String, _ text: String, wakes: Bool = false) {
        let running = existing(parent)
        if running?.report(text) == true || running?.snapshot.isTerminal == true { return }
        Log.session.attempt("keeping a report for \(parent)") {
            guard let record = try store.session(parent), record.status != .exited || record.connectionLost else {
                return
            }
            try store.owe([OwedInput(session: parent, text: text, report: true)])
            // Overview promised to say when it's done, so a pause doesn't keep the news until the user writes.
            if wakes || record.role == .overview, record.status == .paused { _ = try liveSession(parent) }
        }
    }

    /// Gives a chat something Kelp has for it, typed once it's at its prompt. A paused chat wakes for it.
    func hand(_ text: String, to id: String) {
        reports.make { [weak self] in self?.tell(id, text, wakes: true) }
    }

    /// The report's body, or nil when there's nothing to report after all.
    private func reportBody(_ session: Session) -> String? {
        // What the session printed, without the blank lines a redrawn screen leaves.
        // Limit: an agent whose replies Kelp can't read reports this, spinner frames and all.
        func tail() -> String {
            let text =
                Log.session.attempt("reading what \(session.id) printed") { try printed(session.id, bytes: 1500) } ?? ""
            return text.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }.suffix(30).joined(
                separator: "\n")
        }
        switch session.status {
        case .done:
            if let said = reports.takeSaid(by: session.id) { return said.isEmpty ? tail() : said }
            let reply = finalReply(session)
            // If it went on, it hadn't stopped: a program says "idle" for a second as a turn starts (Codex), and the
            // real stop reports.
            return existing(session.id)?.snapshot.status == .working ? nil : reply ?? tail()
        case .exited: return "Exit code \(session.exitCode ?? 0)\n" + tail()
        default: return session.summary.isEmpty ? tail() : session.summary
        }
    }

    /// The reply that ended the session's turn, for an agent whose Stop hook doesn't carry it. The reply reaches the
    /// transcript on disk a moment after the status says done; until then the last reply in the transcript is the one
    /// from the turn before. Runs off the caller's queue, so waiting here blocks nobody.
    /// Limit: without a Stop hook that carries the reply, a turn that spoke before its last tool call can report those
    /// earlier words.
    private func finalReply(_ session: Session) -> String? {
        var reply: String?
        for _ in 0..<8 {
            reply = existing(session.id).flatMap(agentUsage.conversations.lastReply(of:))
            if let reply, reports.isNewReply(reply, of: session.id) { return reply }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return reply   // the same words twice: they're this turn's as well
    }

    /// Handles sessions that were deleted, not ended (their workspace closed). No exit gets saved for them, so what an
    /// exit does happens here.
    func familyLeft(_ all: [Session]) {
        let ids = Set(all.map(\.id)), left = all.filter { $0.status != .exited && !reports.isRestarting($0.id) }
        for id in ids { reports.forget(id) }
        guard !left.isEmpty else { return }
        reports.make { [weak self] in
            guard let self else { return }
            endChildren(of: Set(left.map(\.id)))   // one read for all of them
            for var session in left {
                guard let parent = session.parent, !ids.contains(parent), settings[SettingKeys.childReports]
                else { continue }
                session.status = .exited
                tell(parent, ChildReports.text(session, body: "Closed by the user"))
            }
        }
    }

    /// Handles a restart that couldn't start the new session. The old one did end, and that went unheard while it was
    /// only restarting.
    func restartFailed(_ id: String) {
        reports.restarting(id, false)
        guard var session = Log.session.attempt("reading \(id)", { try store.session(id) }) ?? nil else { return }
        session.status = .exited   // its exit may be on its way to the record still
        familyHeard(session)
    }

    /// An agent typed into a terminal ended, and its terminal goes on: what ends with an agent ends here.
    func typedAgentLeft(_ session: Session) {
        turns.databases.databases?.agents.heard(session, closed: true)
        reports.make { [weak self] in
            self?.endChildren(of: [session.id])
            self?.reports.ended(session.id)
        }
    }

    private func endChildren(of ids: Set<String>) {
        Log.session.attempt("ending the children of \(ids.sorted().joined(separator: ", "))") {
            for child in try store.children(of: ids) where child.status != .exited {
                _ = try SessionKill(id: child.id).end(self)
            }
        }
    }

    /// A restart is a new session in the old session's place: its children stay its children (and what the old one
    /// started becomes the new one's), and what the old one hadn't typed yet the new one types.
    func passChildren(of old: String, to new: String) throws {
        // What an agent typed into the old session started (`typed:`) moves too, as do the workspaces the old session
        // or that agent made.
        let typedOld = Caller.typedAgent(old).origin, typedNew = Caller.typedAgent(new).origin
        let pass: @Sendable (inout Session) -> Void = { session in
            if session.parent == old { session.parent = new }
            if session.startedBy == old { session.startedBy = new }
            if session.origin == old {
                session.origin = new
            } else if session.origin == typedOld {
                session.origin = typedNew
            }
        }
        for child in try store.sessions()
        where [child.parent, child.startedBy, child.origin].contains(old) || child.origin == typedOld {
            try edit(child.id, pass)
            // A running child is saved in its own time, and who ends with the new session is looked up in the store:
            // closed right away, it would leave the child running.
            try store.update(Session.self, child.id, pass)
        }
        for worktree in try store.worktrees() where worktree.madeBy == old || worktree.madeBy == typedOld {
            // In one write, because a copy saved back would undo a rename or an archive meanwhile, or bring a removed
            // workspace back.
            try store.update(Worktree.self, worktree.id) {
                $0.madeBy = $0.madeBy == old ? new : $0.madeBy == typedOld ? typedNew : $0.madeBy
            }
        }
        if let was = try store.session(old) {
            try edit(new) {
                if was.next != nil { ($0.next, $0.nextHeld) = (was.next, was.next?.count) }   // its turn is over
                ($0.follow, $0.landed, $0.userWrote) = (was.follow, was.landed, was.userWrote)
            }
        }
        existing(new)?.giveBack(try store.takeOwed(old) + (existing(old)?.takeOwed() ?? []))
    }
}
