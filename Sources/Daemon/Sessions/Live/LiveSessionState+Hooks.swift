import Agents
import Core
import Foundation

// What the agent says about itself: reports, hooks and the commands its tools ran.

extension LiveSession.State {
    /// What the program says about itself (OSC 7501 or `kelp report`): its state, a message for its row, how far it got.
    /// `looked` once its subagents were looked at for it.
    mutating func apply(_ report: ProgramStatus.Report, looked: Bool = false) {
        spoke()
        // Its extension told the whole question (`Hooks.extensionJS`), and tells its end too: anything in the session
        // can say "working", and the agent says it between two dialogs.
        if ["blocked", "working"].contains(report.state), self.asked { return }
        if isUnsettled(by: report, looked: looked) { return }
        if restsBehindDialog(report.state) { return }
        let open = kept.hostAsks
        if dialog.isSignIn, ["idle", "working", "done"].contains(report.state) { signedIn() }
        dialogOver()
        dialog.isSignIn = report.state == "blocked" && report.kind == "auth"
        dialog.isOwnQuestion = report.kind == "question"
        if report.state == "blocked" {
            menuID = UUID()
            approval = ApprovalSource.report(report, agent: record.agent)
        } else {
            nothingAsked()
            record.questions = nil
        }
        if report.state == "working", ![.working, .waiting].contains(detector.status) { kept.turnRights.began() }
        let worked = detector.status == .working && record.tmux == nil
        let state = report.state == "done" && refusesNow ? "idle" : report.state   // it finished nothing
        detector.program(state, cutShort: stopsNow, by: report.app)
        lastHookAt = Date()
        // A new turn has to clear what the last one left. Hooks on a host say nothing of a turn but its state.
        let fresh = state == "idle" || state == "clear" || (state == "working" && !worked)
        // A host's dialog says what it asks, as a hook here would: Allow / Deny, or its answers, where it's shown. A
        // turn that failed there says why.
        let failed =
            report.state == "error" ? report.hook.flatMap(SessionHook.notification).flatMap(Hooks.failure) : nil
        let asked =
            report.state == "error"
            ? nil
            : report.hook.map { hook in
                JSONValue.object([
                    "notification_type": "permission_request", "tool_name": hook["tool_name"] ?? .null,
                    "tool_input": hook["tool_input"] ?? .null, "cwd": hook["cwd"] ?? .null
                ])
            }
        let said = report.state == "error" ? report.msg.map(ProviderError.words) : report.msg
        let question = asked.map(Hooks.permissionAsk)
        kept.hostAsks = hostAsks(open, after: report, asking: question)
        let isOne = kept.hostAsks.count < 2
        let msg =
            said ?? failed ?? (isOne ? question : whoAsks(kept.hostAsks.filter { !$0.isEmpty }))
            ?? ProgramStatus.ask(report.kind)
        if let msg, !msg.isEmpty { record.summary = msg } else if fresh { record.summary = "" }
        if report.state == "idle", stopsNow { record.summary = "Stopped by you" }
        if let app = report.app { record.reportedBy = app } else if report.state == "clear" { record.reportedBy = nil }
        if report.state != "blocked" || asked != nil {
            (record.choices, record.choiceNotes) =
                isOne ? (asked.flatMap(Hooks.choices), asked.flatMap(Hooks.choiceNotes)) : (nil, nil)
            (record.asksWhole, record.choiceKeys, record.choiceAt) = (nil, nil, nil)
            record.allowsForSession = nil   // a host's menu is answered by its keys, which can't say "this session"
        }
        record.progress = report.progress
        if agent.id == "grok" { noteHeld(report) }
        // After /clear or /resume on a host, the conversation a wake brings back is the one the agent is in now
        // (`Sessions.follow`).
        if let conv = report.conv, report.id == nil {
            if record.agent == Session.codexAgent, record.tmux != nil {
                if let id = UUID(uuidString: conv) { record.codexThread = id }
            } else {
                record.argv = agent.following(record.argv, conversation: conv)
            }
        }
    }

    /// Grok says by itself that its turn is over and what it started goes on: "2 subagents still running". A turn that
    /// waits for them says what they do. What one of them asks meanwhile changes nothing of that.
    private mutating func noteHeld(_ report: ProgramStatus.Report) {
        guard report.state != "blocked" else { return }
        let isHeld = report.state == "working" && report.msg?.hasSuffix(" still running") == true
        if isHeld, !kept.holding { record.unread = true }
        (kept.holding, record.answered) = (isHeld, isHeld ? true : nil)
    }

    /// What an agent with hooks reports of itself (OSC 7501), read only for what none of its hooks say, because the
    /// hooks say the rest and the two would race:
    /// - a question without a hook: Codex's own, its MCP servers', a sign-in, a dialog at start (a record of its own,
    ///   `startup/hooks`). It is over when the same record says anything else, not at a key, because one question may
    ///   have more to ask;
    /// - a turn the user just stopped, with a key or a "No", which each agent words differently on screen;
    /// - a turn of Codex's that failed, which ends with no Stop. Claude Code and Qwen Code have StopFailure.
    /// Limit: with hooks that never spoke (`hooksSilent`) the screen is read, not this. So it is on a host, where tmux
    /// passes on only what hooks write: a "No" to an edit there is over when the screen stood still (`releaseStale`).
    mutating func besideHooks(_ report: ProgramStatus.Report) {
        let who = report.id ?? ""
        if who.isEmpty { turnReported(report.state) }
        guard detector.hooked else { return }
        if report.state == "blocked" {
            let isNew = names(report.msg, by: who)
            if isNew == true { reportOver(by: who) }
            guard isNew != false || dialog.goal == nil, !asksOne, !kept.questionOpen, detector.status != .waiting,
                record.subagents?[who] == nil, !answersItself
            else { return }
            kept.reportAsked = .init(by: who, before: detector.status)
            kept.questionOpen = true
            dialogOver()   // but for what the hook of Codex's question told, just before
            dialog.isSignIn = report.kind == "auth"
            approval = ApprovalSource.report(report, agent: record.agent)
            record.summary = report.msg ?? ProgramStatus.ask(report.kind) ?? ""
            (record.choices, record.questions, record.allowsForSession, record.asksWhole) = (nil, nil, nil, nil)
            detector.program(report.state, by: report.app)
            return
        }
        namesNone(by: who, isWorking: report.state == "working")
        reportOver(by: who)
        // Esc at a question may end the turn too, with nothing but this to say so (Claude Code's plan), and so does a
        // "No" to its own that was given elsewhere (a hook of the user's, another device). A turn cut short that was
        // held for the agents it started is through with them.
        let isHeldCut = kept.holding && kept.cut
        let isStopped =
            report.state == "idle"
            && (isHeldCut || stopsNow || kept.ownTurn == .cut && (interruptArmed != nil || kept.asking[""] != nil))
        guard report.id == nil, detector.status == .working || isStopped && detector.status == .waiting,
            !kept.holding || isHeldCut && isStopped
        else { return }
        if isStopped {
            kept.holding = false
            detector.program(report.state, cutShort: true, by: report.app)
            wasStopped()
        } else if report.state == "error", agent.hooks == .codexConfig {
            record.summary = report.msg ?? ""
            detector.program(report.state, by: report.app)
        }
    }

    /// The question `who` reported is over, by its next report.
    private mutating func reportOver(by who: String) {
        guard let question = kept.reportAsked, question.by == who else { return }
        reportTold()
        leavesUnnamed(by: who)
        kept.toldAsks.removeAll(where: \.isForm)
        if dialog.isSignIn { signedIn() }
        if detector.status == .waiting, !asksOne {
            record.summary = ""
            detector.override(question.before, because: "the question it reported is over")
        }
    }

    /// Nothing is asked in a report's words any more: it is over, or a hook told it after all.
    mutating func reportTold() {
        guard kept.reportAsked != nil else { return }
        (kept.reportAsked, kept.questionOpen) = (nil, false)
    }

    /// Whether Kelp answers the agent's first question itself (`autoAnswers`), so nobody needs to be called for it.
    var answersItself: Bool {
        steering != nil || answersDue > 0 || (!autoAnswers.isEmpty && !typedYet && trustQuestionOpen())
    }

    /// Applies a hook event the agent sent: its new status, and what a compaction or a question shows on the session's
    /// row. The parameters:
    /// - `trigger`: PreCompact's "manual" or "auto".
    /// - `message`: the text of a Notification ("Claude needs your permission to use Bash").
    /// - `asker`: whose permission dialog this is, for `tool`.
    /// - `question`: an AskUserQuestion dialog opened; `answered`: its result came back.
    /// - `goal`: what the prompt set as a /goal.
    /// - `choices`, `notes`, `questions`, `allows`, `whole`: what the question offers (`Session`).
    /// - `asks`: the call it asks about, by which a menu that comes after this hook, or the agent's report, names it.
    /// - `at`: when the hook ran.
    mutating func hook(
        _ event: HookEvent, trigger: String? = nil, message: String? = nil, asker: String? = nil,
        question: Bool = false, answered: Bool = false,
        goal: String? = nil, choices: [String]? = nil, notes: [String]? = nil, questions: [SessionQuestion]? = nil,
        allows: String? = nil, whole: String? = nil, asks: ToldAsk? = nil, at: TimeInterval? = nil
    ) {
        heard()
        if answered {
            formOver()
            if front != nil { return }   // the next one is on the screen by now
        }
        let who = asker ?? (question && !menusName ? "" : nil)
        let ask = who.map {
            let says = OpenAsk.Words(
                summary: message, choices: choices, notes: notes, questions: questions, allows: allows, whole: whole)
            return OpenAsk(by: $0, at: at, says: says, told: asks, isForm: question || questions != nil)
        }
        if event == .waiting, takes(ask) { return }
        // A question's answers hold only while the agent waits on it; what it says next (another dialog, its work) has
        // its own. A menu read off the screen stays while it is there, whatever the agent comes to ask after it, but
        // for one that was taken for a command's.
        let stays =
            event == .waiting && menuFollows && !asksBack && (dialog.menu != nil || asker == nil && !question)
        if !stays { dialogOver() }
        if event != .waiting {
            (record.choices, record.questions, record.allowsForSession, record.asksWhole) = (nil, nil, nil, nil)
        }
        // A prompt after a Stop held for its command (yours, or the <task-notification> that it ended) starts a new
        // turn, which isn't waiting for the command. The next Stop says again.
        if kept.holding, event == .working { record.awaiting = nil }
        if event == .working { record.answered = nil }
        // What a subagent asks, or a question told again, is no word of the turn that is over.
        if event != .waiting || detector.status != .waiting && !isAtWork(asker) { kept.holding = false }
        let compacting = Session.compactingSummary
        switch event {
        case .compacting:
            compactManual = trigger == "manual"
            // Claude Code also compacts a conversation left idle (trigger "auto", nothing running): no turn follows to end
            // it, so the row keeps its status and only says what is going on.
            if record.summary != compacting { compactSummary = record.summary }   // one may start during another
            record.summary = compacting
            if compactManual || detector.status == .working { detector.hook(.working) }
        case .compacted:
            told = nil   // the summary may not name them
            compactionOver()
            if compactManual { detector.override(.idle, because: Self.compacted) }   // back at the prompt; an auto one carries on
            compactManual = false
        case .waiting:
            // A new dialog comes with PermissionRequest (`asker`) or a status change (`sync`).
            if asker != nil, !stays { menuID = UUID() }
            if question { kept.questionOpen = true }
            if let asks, menusName {
                tells(asks)   // its words come with its menu, or once there is none (`saysUnseen`)
                if !stays, unseen?.id == ask?.id { tellsAnother() }
            } else if let message, !message.isEmpty {
                record.summary = message
                (record.choices, record.choiceNotes, record.allowsForSession) = (choices, notes, allows)
                (record.questions, record.asksWhole) = (questions, whole)
                (record.choiceKeys, record.choiceAt) = (nil, nil)
            }
            detector.hook(event)
        case .working:
            // This doesn't end a dialog a hook counted, because a prompt can't be sent past one, and anything in the
            // session can say "working" (`kelp report`, a hook run by hand), after which an Enter typed in would answer
            // the dialog (`asked`). The dialog ends with its answer: a key, Kelp's Allow or Deny, its tools' batch
            // (`tool`), or the turn's end.
            if !answered {
                kept.turnRights.began()
                leavesItsOwn()
            }
            goalAsked = goal
            compactSummary = nil
            if record.summary != compacting { record.summary = "" }   // the last turn's words, or the question just answered
            detector.hook(event)
        default: detector.hook(event)
        }
    }

    /// Takes the compaction's words off the row and puts back what it said before. Claude Code may compact beside a
    /// turn or while idle and send no hook when that is over, so whatever shows it is over calls this too: its summary
    /// written, a tool of the main thread, the turn's end. Returns whether the row said it.
    @discardableResult
    mutating func compactionOver() -> Bool {
        defer { compactSummary = nil }
        guard record.summary == Session.compactingSummary else { return false }
        record.summary = compactSummary ?? ""
        return true
    }

    /// Notes a tool of the agent or of a subagent (`agent`). It is a sign of life, not a hook that says what the turn
    /// does, so an Esc that stopped it is still read off the screen. It does say two things. A tool of the main thread
    /// after its turn ended means the turn goes on with no prompt (a Stop hook that blocked, a goal's first step,
    /// something that woke it). A batch that a permission dialog held back being through means the dialog was answered,
    /// wherever that was, and with several dialogs open this is the first hook that means all of them (a PostToolUse
    /// comes with the next one still open).
    /// A tool of the main thread that starts also puts what it does on the row (`step`, see `took`). Returns whether
    /// that changed.
    /// Limit: when the dialog is answered outside Kelp, a long command reads Needs You until it ends.
    @discardableResult
    mutating func tool(
        _ hook: String?, agent: String?, step: SessionStep? = nil, plan: SessionPlan? = nil, asks: ToldAsk? = nil
    ) -> Bool {
        lastLifeUp = ProcessInfo.processInfo.systemUptime
        switch hook {
        case "PreToolUse":
            guard agent == nil else { return false }   // a subagent's plan is its own
            asks.map { tells($0) }
            var stepped = compactionOver()   // it works on, so any compaction goes on beside it
            if took(step) { stepped = true }
            if record.answered == true {   // woken with no prompt
                record.answered = nil
                stepped = true
            }
            if let plan, plan != record.plan {
                record.plan = plan.items.isEmpty ? nil : plan
                stepped = true
            }
            if [.done, .idle, .error].contains(detector.status) {
                record.summary = ""   // the words are the last turn's
                detector.override(.working, because: "a tool started after its turn ended")
            }
            return stepped
        case "PostToolBatch":
            guard over(allOf: [agent ?? ""]), !asksOne, detector.status == .waiting else { return false }
            if self.agent.hooks == .codexConfig, kept.ownTurn == .cut {
                stoppedByUser()   // only what an agent it started asked was left of that turn
            } else {
                detector.override(.working, because: "the tools it asked about ran")
            }
        default: break
        }
        return false
    }

    /// Puts what a tool of the main thread does on the row (`Session.step`), or nothing for a tool Kelp has no words
    /// for. Reads in a row count their files ("Reading 3 files"). Returns whether the step changed.
    mutating func took(_ step: SessionStep?) -> Bool {
        var step = step
        if let file = step?.what, step?.doing == .reading, record.step?.doing == .reading {
            guard !readFiles.contains(file) else { return false }   // read again: the same Reads
            readFiles.insert(file)
            step?.files = readFiles.count
        } else {
            readFiles = step.map { [$0.what] } ?? []
        }
        guard step != record.step else { return false }
        record.step = step
        return true
    }

    static let noHooks = "No hooks from this agent: its status is read off the screen"

    /// `line` went in, and an agent with hooks answers that with a hook, if they run at all. A command it may answer
    /// alone, as Codex does /plan.
    mutating func expectHook(after line: String) {
        guard hooked, !kept.hooksSpoke, lineSentUp == nil, !Self.isCommand(line) else { return }
        lineSentUp = ProcessInfo.processInfo.systemUptime
    }

    /// Whether `line` is a command by itself, which says nothing of the work.
    static func isCommand(_ line: String) -> Bool { line.hasPrefix("/") && !line.contains(" ") }

    /// A hook came. Whatever the row said about them being off is over.
    mutating func spoke() {
        guard !kept.hooksSpoke else { return }
        kept.hooksSpoke = true
        lineSentUp = nil
        if record.summary == Self.noHooks { record.summary = "" }
    }

    /// A line went in and no hook came. They're off (disableAllHooks, a managed policy) or can't run (`kelp` not on PATH, a
    /// version that refuses the file), and with heuristics off the row would stay Idle however long the agent worked.
    /// A hook that comes after all turns the heuristics back off (`StatusDetector.hook`). A question the agent reported
    /// stays until its report says it is over: read as quiet, it was Done, and nobody was asked.
    mutating func hooksSilent(at up: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let sent = lineSentUp, up - sent > 15, kept.reportAsked == nil else { return }
        lineSentUp = nil
        detector.hooksSilent()
        record.summary = Self.noHooks
    }

    /// Puts Kelp's question on the row, and takes the agent's own off it once that is over, however it was answered:
    /// not every agent's hooks say so. What was said since stays. Returns whether the row's words changed.
    mutating func wordQuestion() -> Bool {
        let before = record.summary
        if detector.status == .waiting {
            if kelpQuestion == nil { askedWords = before }
        } else if let asked = askedWords {
            askedWords = nil
            if record.status == .waiting, before == asked { record.summary = "" }
        }
        if let question = kelpQuestion { record.summary = question }
        return record.summary != before
    }

    /// Whether a dialog that a hook reported (a permission dialog, AskUserQuestion) is still open, whatever the status
    /// says since. While it is, an agent's keystrokes are kept out (`asksSomething`).
    /// Limit: hooks are the session's own word, so a program in the session that sends an answer's hooks
    /// (PostToolBatch, Stop) by hand still clears its question.
    var asked: Bool { !kept.open.isEmpty || kept.questionOpen }

    /// Clears every open question: whatever the agent asked is over. What an agent that Codex started asks is not:
    /// that one goes on when the turn it was started in is cut short.
    mutating func nothingAsked() {
        let others = agent.hooks == .codexConfig ? kept.open.filter { isAtWork($0.by) } : []
        (kept.open, kept.front, kept.reportAsked) = (others, nil, nil)
        (kept.questionOpen, kept.hostAsks, noticesDue) = (false, [], [])
        kept.named?.isOver = true
        dialogOver()
    }

    /// The turn the user cut short, with a key or a "No", finished nothing.
    mutating func stoppedByUser() {
        detector.interrupted()
        wasStopped()
    }
    private mutating func wasStopped() {
        let stands = onlyHelpersAsk
        nothingAsked()
        interruptArmed = nil
        if asksOne {
            if !stands { tellsAnother() }
            detector.hook(.waiting)
        } else {
            record.summary = "Stopped by you"
        }
    }

    /// A sign of life from the agent: a hook, or what it printed.
    mutating func heard(at now: Date = Date()) {
        lastHookAt = now
        lastLifeUp = ProcessInfo.processInfo.systemUptime
    }
}
