import AgentData
import Agents
import Core
import Foundation

// session.hook and session.annotate: what an agent's hooks, and Kelp's window, say about a session.

/// A late hook (its session was paused or ended since) wakes nothing.
extension SessionHook: Handled {
    static let agents = AgentAccess.acts
    var fence: Fence { Fence(reportsFor: id) }
    static var quick: Bool { true }   // the agent waits for its hook
    func handle(_ sessions: Sessions) throws -> Done {
        guard let ls = sessions.existing(id) else {
            try sessions.trail(id)?.add("\(trailLine): nothing runs here")
            return Done()
        }
        if heardWords(ls, sessions.watches) { return Done() }
        // A subagent's hooks name its own, in Codex.
        if let transcript, !transcript.isEmpty, agentId == nil, sessions.setup.follow(ls, transcript: transcript) {
            sessions.publish(ls)
        }
        // Before the status its report goes out on.
        if let reply, ls.snapshot.parent != nil || ls.snapshot.origin != nil { sessions.reports.said(reply, by: id) }
        if let cwd, let chat = ls.workIn(cwd) {
            sessions.publish(ls)
            // Noted now as well as at the turn's end, when the agent may be on its next branch, or done with this one.
            let began = ls.turnStarted ?? Date(), turns = sessions.turns
            ls.turnWork.async { turns.noteBranch(of: chat, since: began) }
        }
        if let notification, Hooks.isInformational(notification) {
            ls.trail.add("\(trailLine): asks nothing")
            if Hooks.atPrompt(notification), ls.newest(at, says: true) { ls.atPrompt() }
            return Done()
        }
        guard let name = event else { throw RPCError.invalidParams("missing event") }
        guard let event = HookEvent(rawValue: name) else {
            // A hooks file from another Kelp, or a typo in an agent's, is logged here, where it arrives, and nothing
            // more happens.
            Log.session.error("a hook said \(name, privacy: .public), which is no event")
            ls.trail.add("\(trailLine): no such event")
            return Done()
        }
        if event == .command, let command {   // a Bash command for the list and the row, whenever its hook arrives
            if ls.ran(command, by: agentId) != nil { sessions.publish(ls) }
            sessions.touchCommands(ls)
        }
        noteEndedTasks(ls, sessions)
        noteEdit(ls, sessions)
        // A subagent starting or stopping says nothing of the turn; its Stop does. Codex's start with a prompt.
        if event == .subagent || agentId != nil && hookName == "UserPromptSubmit" {
            ls.trail.add(trailLine)
            let kind = agentType == "default" ? "" : agentType ?? ""   // Codex's word for no kind
            let task = agentTask ?? transcript.flatMap { SubagentTranscript.task(URL(fileURLWithPath: $0)) }
            let changed = ls.subagent(agentId, kind: hookName == "SubagentStop" ? nil : kind, task: task)
            let own = hookName == "SubagentStop" && agentType == "" && ls.sideThreadEnded()
            if changed || own { sessions.publish(ls) }
            return Done()
        }
        guard ls.newest(at, says: event != .command, asks: event == .waiting, by: agentId) else {
            ls.trail.add("\(trailLine): older than what it said since")
            return Done()
        }
        if event == .command {   // a tool started or ended, which says something of its turn
            ls.tool(hookName, agent: agentId, step: step, plan: plan, asks: notification)
            notePage(ls, sessions)
            return Done()
        }
        ls.trail.add(trailLine)
        leavePage(ls, sessions)
        guard event == .done else {
            ls.state.withLock { $0.dialogCame(for: hookName == "Notification" ? agentId : nil) }
            ls.hook(
                event, trigger: trigger,
                message: notification.flatMap {
                    Hooks.message($0, alreadyWaiting: ls.snapshot.status == .waiting || ls.menuFollows)
                },
                asker: hookName == "PermissionRequest" ? agentId ?? "" : nil, question: hookName == "PreToolUse",
                answered: hookName == "PostToolUse",
                // Any agent's prompt may begin with "/goal": only Claude Code writes down how its check went.
                goal: ls.snapshot.agent == Session.claudeAgent ? goal : nil,
                choices: notification.flatMap(Hooks.choices),
                notes: notification.flatMap(Hooks.choiceNotes), questions: notification.flatMap(Hooks.questions),
                allows: notification.flatMap(Hooks.allowsForSession), whole: notification.flatMap(Hooks.asksWhole),
                at: at,
                permission: notification)
            return Done()
        }
        let tasks = backgroundTasks ?? SubagentWatch.atWork(ls, sessions)
        // The turn is over, and so is every command of it, so a question Kelp asked for one of them goes unanswered. A
        // command in the background goes on, and may be what asks (`kelp browser ask`); its question ends with it.
        if tasks.isEmpty { sessions.permissions.endKelpQuestions(id) }
        let limit = notification.flatMap(Hooks.limitHit)
        if let limit { ls.hitLimit(limit) }
        let path = ls.transcriptPath
        let last = path.flatMap(GoalStatus.last(inFile:))
        let asked = ls.takeGoalAsked().map { GoalStatus(met: false, condition: $0, id: "") }   // its first check isn't written yet
        let open = ls.codexsGoal() ?? goal.map { GoalStatus(met: false, condition: $0, id: "") }
        let failure = limit == nil ? notification.flatMap(Hooks.failure) : nil
        ls.replied(reply)
        let isRun = reply != nil && sessions.store.isOpenRun(id)
        guard
            let (verdict, stoppedAt) = ls.stop(
                // An agent that goes on with its goal by itself does so at once, whatever else of its is at work.
                open == nil ? tasks : [], crons: sessionCrons ?? [], goal: open ?? asked ?? last,
                serving: ls.serving(tasks), failure: failure,
                passes: notification.map(Hooks.passes) ?? false, cutShort: notification.map(Hooks.cutShort) ?? false,
                asks: reply.map(TurnEnd.asks) ?? false,
                run: isRun ? reply.flatMap(RunVerdict.init) : nil,
                // What Agents Overview says by itself is told as it stands, on the phone too.
                says: isRun && ls.snapshot.role == .overview ? reply.map(Routines.firstLine) : nil, at: at)
        else {
            return Done()
        }
        switch verdict {
        case .goal where open != nil: break   // the end of the last turn toward it is told too
        case .goal:
            guard let path, let after = last ?? asked else {
                ls.release(stoppedAt)
                break
            }
            Self.watchGoal(ls, path: path, after: after, stoppedAt: stoppedAt)
        case .command: Self.watchCommand(ls, stoppedAt: stoppedAt)
        case .working where backgroundTasks == nil: SubagentWatch.start(ls, sessions)
        case .done, .working: break
        }
        return Done()
    }

    /// For whoever follows its edits.
    private func noteEdit(_ ls: LiveSession, _ sessions: Sessions) {
        guard let edited else { return }
        ls.edited(edited)
        sessions.touchEdits(ls)
    }

    /// Takes the background shells a `<task-notification>` prompt says ended off the record, and ends their commands.
    private func noteEndedTasks(_ ls: LiveSession, _ sessions: Sessions) {
        guard let endedTasks else { return }
        let (changed, commands) = ls.tasksEnded(endedTasks, exits: endedExits ?? [:])
        if changed { sessions.publish(ls) }
        if commands { sessions.touchCommands(ls) }
    }

    /// What the hook said, as a line for the session's trail.
    private var trailLine: String {
        ["hook", event, hookName, trigger, notification?["notification_type"]?.string].compactMap { $0 }.joined(
            separator: " ")
    }

    /// How long a command the agent waits for may run before its row says done anyway: a watcher that serves nothing
    /// never ends. It is the wait `releaseStale` gives a held row with no sign of life.
    static let commandWait: TimeInterval = 1800
    /// How often a held row looks whether the command it waits for has opened a port since (a slow server).
    static let serverLook: TimeInterval = 5

    /// Waits again for what a held Stop waits for, in the kelpd that took the session over, because the wait ended with
    /// the kelpd before.
    static func waitAgain(_ ls: LiveSession, _ sessions: Sessions) {
        guard let at = ls.heldAgain() else { return }
        let held = ls.snapshot
        if held.goal != nil, let path = ls.transcriptPath, let goal = GoalStatus.last(inFile: path) {
            watchGoal(ls, path: path, after: goal, stoppedAt: at)
        } else if held.awaiting != nil {
            watchCommand(ls, stoppedAt: at)
        } else if held.agent != Session.claudeAgent {
            SubagentWatch.start(ls, sessions)
        }
    }

    /// Holds the row working while the agent waits for its command, which wakes it when it ends. A command that opens
    /// a port meanwhile is a server after all: the row waits for the Stop's next command (`awaitNext`), and with none
    /// left the turn was over at its Stop. The wait ends with a newer hook
    /// (`release` checks the Stop's time), or after `commandWait`.
    static func watchCommand(_ ls: LiveSession, stoppedAt: Date, left: TimeInterval = commandWait) {
        DispatchQueue.global().asyncAfter(deadline: .now() + min(serverLook, left)) {
            guard ls.snapshot.awaiting != nil else { return }   // a newer turn took its place
            if left <= serverLook || ls.awaitedServes() && !ls.awaitNext(stoppedAt) { return ls.release(stoppedAt) }
            watchCommand(ls, stoppedAt: stoppedAt, left: left - serverLook)
        }
    }

    /// After a Stop with a goal open, Claude Code checks the goal (a model's answer, in seconds). When it is met, the
    /// turn is done; when not, the agent goes on and stops again. With no answer within a minute, the turn is done.
    static func watchGoal(_ ls: LiveSession, path: String, after: GoalStatus, stoppedAt: Date, tries: Int = 30) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            guard let now = GoalStatus.last(inFile: path), now.id != after.id else {
                if tries > 1 {
                    watchGoal(ls, path: path, after: after, stoppedAt: stoppedAt, tries: tries - 1)
                } else {
                    ls.release(stoppedAt)
                }
                return
            }
            if now.met { ls.release(stoppedAt) }
        }
    }
}

extension SessionHook {
    /// Puts on the agent's row the page its own thread's tool starts on (`page`), for its face on that page, and keeps
    /// it, or a subagent's, among the pages the chat has used (`Session.pages`). Only a hook newer than what the
    /// session said since gets here (`newest`), so a late one puts back no page.
    fileprivate func notePage(_ ls: LiveSession, _ sessions: Sessions) {
        guard let page else { return }
        let roots = [ls.snapshot.cwd] + [ls.snapshot.workDir].compactMap { $0 }
        guard let target = Artifacts.target(of: page, roots: roots) else { return }
        let first = ls.change { $0.use(page: target) }
        let moved = agentId == nil && ls.works(on: SessionPage(target: target, doing: page.doing, at: Date())) != nil
        if first || moved { sessions.publish(ls) }
    }

    /// A new prompt starts a new turn, which hasn't touched a page yet. (A turn's end keeps it: a held Stop goes on
    /// working, and the faces show only while the chat works or waits.)
    fileprivate func leavePage(_ ls: LiveSession, _ sessions: Sessions) {
        if hookName == "UserPromptSubmit", ls.works(on: nil) != nil { sessions.publish(ls) }
    }
}

extension SessionAnnotate: Handled {
    static var quick: Bool { true }
    /// The window's own reading of a session (its notifier's summary). No agent may set another session's status or
    /// summary.
    var fence: Fence { Fence(onlyFromKelp: "Only Kelp's window annotates a session.") }
    func handle(_ sessions: Sessions) throws -> Done {
        guard let ls = sessions.existing(id), ifStatus.map({ $0 == ls.snapshot.status.rawValue }) ?? true else {
            return Done()
        }
        // What it asks may have come meanwhile, and nothing is written over that.
        if let summary, status != nil || !ls.state.withLock(\.saysWhatItAsks) {
            _ = ls.update { $0.summary = summary }
            sessions.publish(ls)
        }
        if let st = status.flatMap(AgentStatus.init(rawValue:)) { ls.overrideStatus(st) }
        return Done()
    }
}

extension SessionReport: Handled {
    static let agents = AgentAccess.acts
    var fence: Fence { Fence(reportsFor: id) }
    static var quick: Bool { true }   // `kelp report`: the agent waits for it
    func handle(_ sessions: Sessions) throws -> Done {
        guard ProgramStatus.states.contains(state) else {
            throw RPCError.invalidParams("state is one of idle, working, blocked, done, error, clear")
        }
        guard let ls = sessions.existing(id) else { return Done() }   // ended or paused: there's nothing to show it on
        let report = ProgramStatus.Report(
            state: state, kind: state == "blocked" ? kind : nil, msg: message,
            progress: state == "working" ? progress.map { min(100, max(0, $0)) } : nil)
        if ls.report(report) != nil { sessions.publish(ls) }
        return Done()
    }
}

/// herdr has no "done": idle after work is a finished turn (`StatusDetector.program`).
extension PaneReportAgent: Handled {
    static let agents = AgentAccess.acts
    var fence: Fence { Fence(reportsFor: paneId) }
    static var quick: Bool { true }   // fx waits for the reply
    func handle(_ sessions: Sessions) throws -> Done {
        guard ["idle", "working", "blocked"].contains(state) else {
            throw RPCError.invalidParams("state is one of idle, working, blocked")
        }
        guard let ls = sessions.existing(paneId) else { return Done() }
        if ls.report(ProgramStatus.Report(state: state)) != nil { sessions.publish(ls) }
        return Done()
    }
}

extension Methods {
    static let hookMethods: [any Answered.Type] = [
        SessionHook.self, SessionAnnotate.self, SessionReport.self, PaneReportAgent.self
    ]
}
