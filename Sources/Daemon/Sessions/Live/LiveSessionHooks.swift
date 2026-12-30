import Agents
import Core
import Foundation

/// What an agent's hooks do to its session (`SessionHook`): its status, a Stop's verdict, its tools and commands.
extension LiveSession {
    /// Whether a hook that ran at `at` is the latest heard, or nothing says it isn't (a caller that doesn't send the
    /// time).
    /// `says` means the hook says what the status is. A tool's hook doesn't, and it runs side by side with
    /// AskUserQuestion's own hook for the same event. When the tool's hook was taken for the latest, it dropped that
    /// one, and the row kept asking.
    /// `asks` means it tells of a permission dialog. Several can be open at once, and one's hook heard first doesn't
    /// make another's old: with that one dropped, its menu was taken for the first one's. Nor does what the chat's own
    /// agent said since make the question of a subagent (`helper`) old, which goes on beside it.
    func newest(_ at: TimeInterval?, says: Bool, asks: Bool = false, by helper: String? = nil) -> Bool {
        state.withLock { st in
            st.spoke()
            guard let at else { return true }
            // The same time twice is a hook sent again after the daemon went away with its reply, and it was already
            // counted.
            if asks {
                guard at > st.newestSaid || st.isAtWork(helper), st.askedAt.insert(at).inserted else { return false }
                st.newestHook = max(st.newestHook, at)
                return true
            }
            guard says ? at > st.newestHook : at >= st.newestHook else { return false }
            if says { (st.newestHook, st.newestSaid, st.askedAt) = (at, at, []) }
            return true
        }
    }

    /// Applies a hook (`State.hook`); the record goes out when its status or what the row says changed. `at` is checked
    /// again here, in the lock the change is made in, because a newer hook on another thread may have gone first since
    /// `newest` said yes.
    func hook(
        _ event: HookEvent, trigger: String? = nil, message: String? = nil, asker: String? = nil,
        question: Bool = false,
        answered: Bool = false, goal: String? = nil, choices: [String]? = nil, notes: [String]? = nil,
        questions: [SessionQuestion]? = nil, allows: String? = nil, whole: String? = nil,
        at: TimeInterval? = nil, permission: JSONValue? = nil
    ) {
        state.withLock { st in
            if let at, at < (asker == nil ? st.newestHook : st.newestSaid), !st.isAtWork(asker) { return }
            if event == .working, !answered, st.goesOnBesideQuestion(goal: goal) { return emit(st.record) }
            let said = st.record.summary, awaited = st.record.awaiting, offered = st.record.choices
            let allowed = st.record.allowsForSession, over = st.record.answered
            st.hook(
                event, trigger: trigger, message: message, asker: asker, question: question, answered: answered,
                goal: goal, choices: choices, notes: notes, questions: questions, allows: allows, whole: whole,
                asks: st.toldAsk(permission))
            let changed =
                event == .waiting || st.record.summary != said || st.record.awaiting != awaited
                || st.record.choices != offered || st.record.allowsForSession != allowed
                || st.record.answered != over
            // A question told only once its menu is read (`defers`) isn't half told before that.
            let snapshot = st.sync() ?? (changed && st.dialog.since == nil ? st.record : nil)
            if event == .waiting, asker != nil {
                st.permissionHookAt = at
                st.approval = permission.flatMap { ApprovalSource.hook($0, agent: st.record.agent) }
            }
            emit(snapshot)
        }
    }

    /// Asks Kelp's `question` for one of the agent's commands (a database change, `Databases`). The row asks it until
    /// `kelpAsked`, whatever the screen says meanwhile (the command's own spinner), after the questions asked before
    /// it.
    func askForKelp(_ question: String, id: UUID) {
        state.withLock { st in
            st.menuID = UUID()
            st.approval = nil
            st.kelpQuestions.append((question, id))
            emit(st.sync() ?? st.record)
        }
    }

    /// Ends one of Kelp's questions, answered or not. Its command goes on (or has ended), and the row asks the next
    /// question or says what the agent does.
    func kelpAsked(_ id: UUID) {
        state.withLock { st in
            guard let index = st.kelpQuestions.firstIndex(where: { $0.id == id }) else { return }
            let question = st.kelpQuestions.remove(at: index).text
            if st.kelpQuestions.isEmpty, st.record.summary == question { st.record.summary = "" }
            emit(st.sync() ?? st.record)
        }
    }

    /// Removes background shells that ended from the record now, not at the next Stop, and ends their commands in the
    /// list with the exit code the notice gave (`exits`, by the same ids). Returns whether the record changed and
    /// whether the commands did.
    func tasksEnded(_ ids: [String], exits: [String: Int] = [:]) -> (record: Bool, commands: Bool) {
        state.withLock { st in
            let now = Date()
            var commands = false
            for index in st.commands.indices
            where ids.contains(st.commands[index].id) && st.commands[index].outcome == .background {
                st.commands[index].end(exit: exits[st.commands[index].id], at: now)
                commands = true
            }
            if commands { _ = st.newCommands() }
            let gone = st.kept.turnEnd.ended(ids), left = st.record.background?.filter { !gone.contains($0) }
            guard left != st.record.background else { return (false, commands) }
            st.record.background = left?.isEmpty == true ? nil : left
            if let awaited = st.record.awaiting, gone.contains(awaited) { st.record.awaiting = nil }
            return (true, commands)
        }
    }

    /// The agent says it has sat at its prompt for a minute. Claude Code says so only after a finished turn, not with a
    /// dialog open and not after Esc (2.1.316), so a row still working or asking missed a Stop. Droid says it instead
    /// of a Stop when Esc stopped it, and Qwen Code at once after an Esc or a "No", which finished nothing.
    func atPrompt() {
        state.withLock { st in
            guard !st.kept.holding, st.detector.status == .working || st.detector.status == .waiting else { return }
            st.nothingAsked()
            if let arm = st.interruptArmed, Date().timeIntervalSince(arm.at) < 5 {
                st.stoppedByUser()
            } else {
                st.detector.override(.done, because: "it says it sits at its prompt")
            }
            emit(st.sync())
        }
    }

    /// Whether what the agent asks is on its screen, as its hook told it.
    var menuFollows: Bool { state.withLock { $0.menuFollows } }

    /// Takes, once, the /goal the turn's prompt set, so the turn's first Stop goes by it.
    func takeGoalAsked() -> String? {
        state.withLock { st in
            defer { st.goalAsked = nil }
            return st.goalAsked
        }
    }

    /// Handles Stop: the session is done, or still working while the agent goes on by itself (TurnEnd); the record says
    /// what it works toward and what runs in the background. `failure` means an API error ended the turn, with what it
    /// said; `passes` is a failure that goes on later (`retry`); `cutShort` means the user ended the turn, so what
    /// waits for its end is theirs to send (`holdNext`), also while the agents it started go on; `serving` are the
    /// background commands that listen on a port (`serving(_:)`); `asks` means its last words ask the user something
    /// (`TurnEnd.asks`), so the turn is over even while work it started goes on, which wakes the agent all the same;
    /// `run` is what it said of the routine's run this is, whose failure is the turn's and whose quiet end is no news,
    /// and `says` the words its row and banner show. Returns the verdict and the hook's time, which `release` checks.
    func stop(
        _ tasks: [JSONValue], crons: [JSONValue] = [], goal: GoalStatus?, serving: Set<String> = [],
        failure: String? = nil, passes: Bool = false, cutShort: Bool = false, asks: Bool = false,
        run: RunVerdict? = nil, says: String? = nil, at: TimeInterval? = nil
    )
        -> (TurnEnd.Verdict, Date)?
    {
        state.withLock { st in
            if let at, at < st.newestHook { return nil }   // as in `hook`
            let now = Date(), failure = failure ?? run?.failure
            st.heard(at: now)
            st.kept.verdict = run
            var (verdict, running) = st.kept.turnEnd.stop(tasks, goal: goal, serving: serving)
            st.trail.add("stop: \(verdict)\(asks ? ", asks the user" : "")")
            switch verdict {
            case .command, .working: st.kept.askedAtWork = asks
            case .goal, .done: st.kept.askedAtWork = false   // a goal's check goes on by itself, with no answer
            }
            // A subagent that goes on still asks what it asked.
            let asked = verdict == .done ? [:] : st.kept.asking.filter { st.isAtWork($0.key) }
            if asked.isEmpty { st.nothingAsked() } else { st.kept.asking = asked }
            if st.kept.askedAtWork, asked.isEmpty { verdict = .done }
            st.compactionOver()
            st.endCommands(at: now)
            st.kept.holding = verdict != .done
            st.kept.parked = !tasks.isEmpty || !crons.isEmpty
            st.record.background = running.isEmpty ? nil : running
            if case .command(let command) = verdict { st.record.awaiting = command } else { st.record.awaiting = nil }
            // A goal's check goes on by itself, and a turn an error ended answered nothing.
            switch verdict {
            case .command, .working: st.record.answered = failure == nil && asked.isEmpty ? true : nil
            case .goal, .done: st.record.answered = nil
            }
            if st.record.answered == true { st.record.unread = true }
            if case .goal(let goalText) = verdict {
                st.record.goal = goalText
            } else if goal?.met != false {
                st.record.goal = nil
            }
            if asked.isEmpty { st.detector.hook(verdict != .done ? .working : failure == nil ? .done : .error) }
            if verdict == .done, let words = failure ?? says, !words.isEmpty { st.record.summary = words }
            if verdict == .done, failure == nil { st.retries = 0 }   // it ended well: the count starts again
            if verdict == .done, failure != nil, passes { retry(now: now, &st) }
            if cutShort { st.record.nextHeld = st.record.next?.count }
            if cutShort, verdict == .done { st.stoppedByUser() }
            emit(st.sync() ?? st.record)
            return (verdict, now)
        }
    }

    /// Whether the turn is over and the row says working all the same, for what goes on after it.
    var holds: Bool { state.withLock { $0.kept.holding } }
    /// When something was last heard of a turn that was held for subagents and has none left. nil for any other.
    var subagentsDone: Date? {
        state.withLock { $0.kept.holding && $0.record.subagents == nil ? $0.lastHookAt : nil }
    }

    /// Records that a subagent started (`kind` says what it is, `task` what it is there for) or ended (nil). Returns
    /// whether the record changed.
    func subagent(_ id: String?, kind: String?, task: String?) -> Bool {
        state.withLock { st in
            st.heard()
            let told = kind == nil || task == nil || st.record.subagentTasks?[id ?? ""] == task
            guard let id, st.record.subagents?[id] != kind || !told else { return false }
            if kind != nil, let task {
                st.record.subagentTasks = (st.record.subagentTasks ?? [:]).merging([id: task]) { $1 }
            }
            var running = st.record.subagents ?? [:]
            running[id] = kind
            st.record.subagents = running.isEmpty ? nil : running
            if kind == nil { st.record.subagentTasks?[id] = nil }
            if st.record.subagentTasks?.isEmpty == true { st.record.subagentTasks = nil }
            return true
        }
    }

    /// A side thread of the agent's own, which has no type, ended. While the row says it compacts, that was the one
    /// writing the summary. Returns whether the record changed.
    func sideThreadEnded() -> Bool { state.withLock { $0.compactionOver() } }

    static let commandLimit = 100

    /// Records that a tool started or ended, or a batch of them did (`kelp hook command`), through `State.tool`.
    /// `step` is what a starting tool does, `plan` the agent's whole plan when the tool is its plan tool.
    /// `asks` is the question it asks (`SessionHook.question`).
    func tool(
        _ hook: String?, agent: String?, step: SessionStep? = nil, plan: SessionPlan? = nil, asks: JSONValue? = nil
    ) {
        state.withLock { st in
            if agent == nil, let last = st.saying.indices.last { st.saying[last].isWhole = true }
            let stepped = st.tool(hook, agent: agent, step: step, plan: plan, asks: st.toldAsk(asks))
            emit(st.sync() ?? (stepped ? st.record : nil))
        }
    }

    /// Adds a command the shell tool started or ended (`kelp hook command`) to the session's list; the row says the one
    /// running. Returns the record when what it runs changed. `agent` is the subagent whose tool it is.
    func ran(_ command: AgentCommand, by agent: String? = nil) -> Session? {
        state.withLock { st in
            if let agent, !agent.isEmpty { st.commandAgents[command.id] = agent }
            if let index = st.commands.lastIndex(where: { $0.id == command.id }) {
                let started = st.commands[index].started   // the end keeps the start it was told of
                st.commands[index] = command
                st.commands[index].started = min(started, command.started)
            } else {
                st.commands.append(command)
                if st.commands.count > Self.commandLimit {
                    st.commands.removeFirst(st.commands.count - Self.commandLimit)
                    let kept = Set(st.commands.map(\.id))
                    st.commandAgents = st.commandAgents.filter { kept.contains($0.key) }
                }
            }
            _ = st.newCommands()
            if command.outcome == .background { st.kept.turnEnd.started(command.id, command: command.command) }
            let moved = command.outcome == .background && st.sentToBackground(command.command)
            let shown = st.showRunning()
            return moved || shown ? st.record : nil
        }
    }

    enum BrowserThread {
        case unknown, root, child(String)
    }

    /// The subagent whose `kelp browser` command this is, or nil for the main thread. `words` is what the command line
    /// says after `kelp browser` (`UIBrowser.words`).
    func browsing(toolCall: String?, thread: BrowserThread, words: String) throws -> String? {
        try state.withLock { st in
            try Self.browsing(
                (toolCall, thread), words: words, commands: st.commands, agents: st.commandAgents,
                hasSubagents: !st.record.runningSubagents.isEmpty)
        }
    }

    /// Codex names the thread and the tool call (`CODEX_THREAD_ID`, `CODEX_TOOL_CALL_ID`), so its answer is exact.
    /// Claude Code names neither: then the running `kelp browser` command with these words is the caller's.
    static func browsing(
        _ caller: (toolCall: String?, thread: BrowserThread), words: String, commands: [AgentCommand],
        agents: [String: String], hasSubagents: Bool
    ) throws -> String? {
        let (toolCall, thread) = caller
        let match = toolCall.flatMap { id in commands.first { $0.id == id } }
        let hooked = match.flatMap { agents[$0.id] }
        // Codex code mode may have no shell hook for the nested execution.
        switch thread {
        case .root:
            guard hooked == nil else { throw ambiguousBrowser }
            return nil
        case .child(let id):
            guard hooked == nil || hooked == id else { throw ambiguousBrowser }
            return id
        case .unknown:
            if let match {
                guard match.outcome == nil else { throw ambiguousBrowser }
                return hooked
            }
        }
        // A call id that no hook told of is a nested execution's: it can't be matched by its words.
        if toolCall != nil {
            guard !hasSubagents else { throw ambiguousBrowser }
            return nil
        }
        return try browsing(words, commands, agents)
    }

    /// Among the running commands that run `kelp browser`, the ones whose text has `words` (`click e12`), ignoring
    /// quotes and matching an address as typed (`open localhost:3000` for `open http://localhost:3000`); failing that,
    /// the only such command running. It returns their subagent; none found is the main thread's.
    /// Limit: two owners running the very same words at once can't be told apart, so that is refused.
    static func browsing(_ words: String, _ commands: [AgentCommand], _ agents: [String: String]) throws -> String? {
        let running = commands.filter { $0.outcome == nil && $0.command.contains("kelp browser") }
        let bare = words.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
        let matching = running.filter { command in
            let said = command.command.filter { $0 != "\"" && $0 != "'" }
            return [words, bare].contains { said.contains("browser " + $0) }
        }
        let owners = Set((matching.isEmpty && running.count == 1 ? running : matching).map { agents[$0.id] })
        guard owners.count <= 1 else { throw ambiguousBrowser }
        return owners.first ?? nil
    }

    static let ambiguousBrowser = RPCError.refused(
        "Kelp can't tell which agent sent this browser command: run it again.")

    /// The time to `release` by, if a Stop is held. The wait starts over, because an update ended the old one.
    func heldAgain() -> Date? {
        state.withLock { st in
            guard st.kept.holding else { return nil }
            let now = Date()
            st.lastHookAt = now
            return now
        }
    }

    /// Makes a held Stop wait for its next command, the one before it being a server after all (`at` is the Stop's
    /// time). Returns false when there is none, or something came after the Stop.
    func awaitNext(_ at: Date) -> Bool {
        state.withLock { st in
            guard st.lastHookAt == at, st.detector.status == .working, let next = st.kept.turnEnd.nextAwaited() else {
                return false
            }
            st.record.awaiting = next
            emit(st.record)
            return true
        }
    }

    /// Releases a Stop held as working that nothing came after (`at` is its time), because the goal was met or the wait
    /// ran out.
    func release(_ at: Date) {
        state.withLock { st in
            guard st.lastHookAt == at, st.detector.status == .working else { return }
            st.kept.holding = false
            st.record.goal = nil
            st.record.awaiting = nil
            st.detector.override(.done, because: "what the last Stop was held for is over")
            emit(st.sync())
        }
    }
}

extension LiveSession.State {
    /// What a subagent asks stays open while the chat's own agent goes on beside it (the end of another woke it), as it
    /// does over a Stop. Returns whether the turn that begins is one like that, which nothing holds yet.
    fileprivate mutating func goesOnBesideQuestion(goal: String?) -> Bool {
        guard detector.status == .waiting, kept.asking.keys.contains(where: { isAtWork($0) }) else { return false }
        heard()
        (kept.holding, record.awaiting, record.answered, goalAsked) = (false, nil, nil, goal)
        kept.turnRights.began()
        return true
    }
}
