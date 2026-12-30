import Agents
import Core
import Foundation
import Testing

@testable import Daemon

/// An agent that reports itself through hooks (Claude Code's), as the daemon reads them.
func hooked() -> LiveSession.State {
    LiveSession.State(
        record: Session(cwd: "/", command: "claude", agent: "claude"),
        manifest: AgentManifest(
            id: "claude", name: "Claude Code", command: "claude", hooks: .settingsFlag("--settings")),
        logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "s"))
}

/// An agent in tmux on a host: no hooks here, it writes its status to the terminal (`Hooks.hostSettingsJSON`).
private func onHost() -> LiveSession.State {
    var r = Session(cwd: "/", command: "claude", agent: "claude")
    r.tmux = "kelp_agent"
    return LiveSession.State(
        record: r, manifest: AgentManifest(id: "claude", name: "Claude Code", command: "claude"),
        logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "s"))
}

/// A new turn doesn't go on showing what the last one said; a compaction under way still says so.
@Test func aPromptClearsTheLastTurnsWords() {
    var s = hooked()
    s.record.summary = "Counted 356 files"
    s.hook(.working)
    #expect(s.record.summary == "")
    s.hook(.compacting, trigger: "auto")
    let compacting = s.record.summary
    s.hook(.working)
    #expect(!compacting.isEmpty && s.record.summary == compacting)
}

/// Not every agent's hooks or reports tell that a question was answered, or clear what the last turn said (a failure). What
/// is said since stays.
@Test func aRowStopsSayingWhatIsOver() {
    var s = hooked()
    s.hook(.working)
    for since in ["", "Stopped by you"] {
        s.hook(.waiting, message: "Allow npm test?", asker: "")
        _ = s.sync()
        #expect(s.record.status == .waiting && s.record.summary == "Allow npm test?")
        if s.answeredOne() { s.detector.override(.working) }
        if !since.isEmpty { s.record.summary = since }
        _ = s.sync()
        #expect(s.record.status == .working && s.record.summary == since)
    }
    s.apply(.init(state: "error", msg: "401: Wrong key"))
    s.apply(.init(state: "working"))
    #expect(s.record.summary.isEmpty)
    s.apply(.init(state: "working", msg: "Migrating table 3 of 10"))
    s.apply(.init(state: "working", progress: 30))
    #expect(s.record.summary == "Migrating table 3 of 10")
}

/// A Stop that never reached Kelp, or a turn cut short, leaves nothing to say so on a host either: the same wait ends it,
/// longer while a subagent runs, as nothing prints then. Without it the row kept the Mac awake until the next prompt.
@Test func aHostsWorkingRowThatWentQuietIsReleased() {
    var s = onHost()
    s.apply(.init(state: "working"))
    _ = s.sync()
    let t = s.lastLifeUp
    s.record.subagents = ["a": ""]
    s.releaseStale(at: t + 200)
    #expect(s.detector.status == .working)
    s.record.subagents = nil
    s.releaseStale(at: t + 200)
    #expect(s.detector.status == .done)
}

/// On a host, an answer typed at a dialog is the same as here, and one that says No gets its turn read off the screen.
@Test func aHostsDialogAnsweredStopsAsking() {
    var s = onHost()
    s.apply(.init(state: "blocked"))
    _ = s.sync()
    #expect(s.saysItself && s.record.status == .waiting)
    // Hooks that never spoke, or no status from the host yet: the screen says, and an answer settles once it's quiet.
    #expect(!onHost().saysItself)
    var silent = hooked()
    silent.detector.hooksSilent()
    #expect(!silent.saysItself)
}

/// A program that only reports what it's told to (`kelp report working`, a long quiet script) isn't released: nothing
/// says its turns end.
@Test func aReportingShellStaysAsItSaid() {
    var s = LiveSession.State(
        record: Session(cwd: "/", command: "sh", agent: "custom"),
        manifest: AgentManifest(id: "custom", name: "x", command: "sh"),
        logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "s"))
    s.apply(.init(state: "working"))
    _ = s.sync()
    s.releaseStale(at: s.lastLifeUp + 5000)
    #expect(s.detector.status == .working)
}

/// Five edits, each asked about, are one turn: its snapshot isn't taken again at each answer, and what came before the
/// last dialog still counts.
@Test func aDialogDoesntEndTheTurn() {
    var s = hooked()
    #expect(s.turnMoved(to: .working) == (true, false))
    #expect(s.turnMoved(to: .waiting) == (false, false))
    #expect(s.turnMoved(to: .working) == (false, false))
    #expect(s.turnMoved(to: .done) == (false, true))
    #expect(s.turnMoved(to: .waiting) == (false, false))   // no turn to end
}

/// Esc in an empty box leaves it empty: a report waiting for that would wait for the next Return, and nothing says so.
@Test func escLeavesTheBoxEmpty() {
    var s = hooked()
    s.kept.boxEmpty = true
    _ = s.noteTyping(Data([0x1B]))
    _ = s.noteTyping(Data("\u{1B}[27u".utf8))
    #expect(s.kept.boxEmpty)
    _ = s.noteTyping(Data("a".utf8))
    #expect(!s.kept.boxEmpty)
}

/// Claude Code compacts a conversation that sits idle ("Compacted while idle…", trigger "auto"): no turn follows to end it,
/// so the row must not turn working (it stayed so for hours, with the Mac kept awake) nor done (a notification for nothing).
@Test func anIdleCompactionLeavesTheRowAsItWas() {
    var s = hooked()
    s.hook(.working)
    s.hook(.done)
    _ = s.sync()
    s.record.summary = "Asked what to do next"
    s.record.unread = false
    s.hook(.compacting, trigger: "auto")
    #expect(s.sync() == nil && s.record.status == .done)
    #expect(s.record.summary == "Compacting the conversation…")
    s.hook(.compacted)
    #expect(s.sync() == nil && s.record.status == .done && !s.record.unread)
    #expect(s.record.summary == "Asked what to do next")
}

/// One in the middle of a turn goes on with it; a /compact the user typed ends at the prompt.
@Test func aCompactionDuringATurnCarriesOnAndATypedOneEndsIdle() {
    var s = hooked()
    s.hook(.working)
    _ = s.sync()
    s.hook(.compacting, trigger: "auto")
    s.hook(.compacted)
    _ = s.sync()
    #expect(s.record.status == .working && s.record.summary.isEmpty)
    s.hook(.done)
    _ = s.sync()
    s.hook(.compacting, trigger: "manual")
    _ = s.sync()
    #expect(s.record.status == .working && s.record.summary == "Compacting the conversation…")
    s.hook(.compacted)
    _ = s.sync()
    #expect(s.record.status == .idle && s.record.summary.isEmpty)
}

/// A row that says working while the screen stood still and no hook came is released: a Stop it missed. A Stop held for
/// what the agent waits for is quiet by design, so it gets longer; a live screen or a hook starts the wait again.
@Test func aWorkingRowThatWentQuietIsReleased() {
    var s = hooked(), t = s.lastLifeUp
    s.hook(.working)
    _ = s.sync()
    t = s.lastLifeUp
    s.releaseStale(at: t + 120)
    #expect(s.detector.status == .working)
    s.lastLifeUp = t + 100   // it printed
    s.releaseStale(at: t + 250)
    #expect(s.detector.status == .working)
    s.releaseStale(at: t + 290)
    #expect(s.sync() != nil && s.record.status == .done)
    #expect(s.detector.source == "no sign of life for 180 s")   // no hook said so

    s.hook(.working)
    s.kept.holding = true   // a Stop held for its subagents
    t = s.lastLifeUp
    s.record.goal = "tests pass"
    s.releaseStale(at: t + 1000)
    #expect(s.detector.status == .working)
    s.releaseStale(at: t + 1900)
    #expect(s.detector.status == .done && s.record.goal == nil)
}

/// `kelp report clear` takes back what an agent's row said. With hooks the status is theirs: it went on working, and its row
/// said Idle until the next hook.
@Test func aClearedReportLeavesTheStatusToTheHooks() {
    var s = hooked()
    s.hook(.working)
    _ = s.sync()
    s.apply(.init(state: "working", msg: "Migrating table 3 of 10", progress: 30))
    s.apply(.init(state: "clear"))
    #expect(s.sync() == nil && s.detector.status == .working)
    #expect(s.record.summary.isEmpty && s.record.progress == nil)
}

/// The row of a chat whose turn failed has the provider's words, without the JSON pi reports them in.
@Test func aReportedErrorIsInWords() {
    var s = hooked()
    s.apply(.init(state: "error", msg: #"429: {"message":"Too many requests","type":"rate_limit_error"}"#, app: "pi"))
    #expect(s.record.summary == "429: Too many requests")
}

/// A tool of the main thread after its turn ended: it went on with no prompt (a Stop hook that blocked, as /goal's first step
/// does). A subagent's says nothing of the main thread, and a row held as working stays held.
@Test func aToolAfterTheTurnEndedMeansItWentOn() {
    var s = hooked()
    s.hook(.done)
    _ = s.sync()
    #expect(s.record.status == .done)
    s.tool("PreToolUse", agent: "a1")
    s.tool("PostToolUse", agent: nil)
    #expect(s.sync() == nil)
    s.tool("PreToolUse", agent: nil)
    #expect(s.sync()?.status == .working)
    #expect(s.detector.source == "a tool started after its turn ended")
    s.kept.holding = true
    s.tool("PreToolUse", agent: nil)
    #expect(s.kept.holding)
}

/// A permission dialog answered anywhere ends with its batch of tools. As Claude Code 2.1.316 sends it, two parallel dialogs:
/// the first tool's PostToolUse comes with the second still open, so only the batch counts; and a subagent's stays its own.
@Test func aPermissionIsAnsweredWhenItsToolsRan() {
    var s = hooked()
    s.hook(.working)
    _ = s.sync()
    s.hook(.waiting, asker: "")
    s.tool("PreToolUse", agent: nil)
    s.hook(.waiting, asker: "")
    _ = s.sync()
    s.tool("PostToolUse", agent: nil)
    #expect(s.sync() == nil && s.record.status == .waiting)
    s.tool("PostToolBatch", agent: "other")
    #expect(s.sync() == nil)
    s.tool("PostToolBatch", agent: nil)
    #expect(s.sync()?.status == .working)
    #expect(s.detector.source == "the tools it asked about ran")

    s.hook(.waiting, asker: "")
    s.hook(.waiting, asker: "a1")
    let first = s.sync()?.questionId
    s.tool("PostToolBatch", agent: nil)
    #expect(s.sync()?.status == .waiting && s.record.questionId != first)   // the subagent's dialog is still open
    s.tool("PostToolBatch", agent: "a1")
    #expect(s.sync()?.status == .working)

    s.hook(.waiting)
    _ = s.sync()   // a Notification's question: no batch answers that
    s.tool("PostToolBatch", agent: nil)
    #expect(s.sync() == nil && s.record.status == .waiting)
}

/// A quiet row with a menu on screen is a question whose hook never came: it asks, and what its turn was held for stays. A menu
/// answered since (the newer cursor is the input box's) doesn't count.
@Test func aQuietRowWithAMenuOnScreenAsks() {
    var s = hooked()
    s.hook(.working)
    _ = s.sync()
    s.kept.holding = true
    s.record.goal = "tests pass"
    s.ring = Data("Do you want to proceed?\r\n❯ 1. Yes\r\n  2. No\r\n".utf8)
    s.releaseStale(at: s.lastLifeUp + 1900)
    #expect(s.sync()?.status == .waiting)
    #expect(s.detector.source == "no sign of life for 1800 s, and a menu on screen")
    #expect(s.record.unread && s.record.goal == "tests pass")

    s.hook(.working)
    _ = s.sync()
    s.ring += Data("\r\n❯ fix the login page\r\n".utf8)
    s.releaseStale(at: s.lastLifeUp + 200)
    #expect(s.sync()?.status == .done)
}

/// What no hook reports (a plain shell, a heuristic agent) isn't released by a quiet screen: its status comes from the screen.
@Test func anAgentWithoutHooksIsNotReleased() {
    var s = LiveSession.State(
        record: Session(cwd: "/", command: "aider", agent: "aider"),
        manifest: AgentManifest(id: "aider", name: "Aider", command: "aider"), logSize: 0, callbacks: .init(),
        trail: .init(history: tmp(), session: "s"))
    s.detector.override(.working)
    s.releaseStale(at: s.lastLifeUp + 5000)
    #expect(s.detector.status == .working)
}

/// What the watchdog reads off a still screen is a guess, marked as one like any other read off the screen: after a lost
/// Stop the row said Done as if the agent had, and a banner fired that a guessed Done is spared. A hook's word isn't one.
@Test func whatAStillScreenSaysIsMarkedAsAGuess() {
    let screens: [(String, AgentStatus)] = [
        ("", .done), ("Do you want to proceed?\r\n❯ 1. Yes\r\n  2. No\r\n", .waiting),
        ("⏺\r\n Interrupted · What should Claude do instead?\r\n ❯ \r\n", .idle)
    ]
    for (screen, status) in screens {
        var s = hooked()
        s.hook(.working)
        #expect(s.sync()?.guessed == nil)
        s.ring = Data(screen.utf8)
        s.releaseStale(at: s.lastLifeUp + 200)
        #expect(s.sync()?.status == status && s.record.guessed == true, "\(status) off a still screen")
        s.hook(.working)
        #expect(s.sync()?.guessed == nil)
    }
}

/// The guess mark follows where the status came from even when the status stays: a working row read off the screen is
/// marked, and a hook saying "working" again takes the mark off.
@Test func theGuessMarkFollowsItsSourceWhileTheStatusStays() {
    var s = hooked()
    s.hook(.working)
    #expect(s.sync()?.guessed == nil)
    s.detector.hooksSilent()   // still working, now read off the screen
    #expect(s.sync() != nil && s.record.guessed == true)
    s.hook(.working)
    #expect(s.sync() != nil && s.record.guessed == nil)
}

/// Notifications that ask nothing leave the row alone (a finished background agent turned an idle row into "needs you").
@Test func aNotificationThatAsksNothingIsNoQuestion() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s: Session = try await w.c.call(
        "session.create", .obj(["cwd": .string(w.root.path), "command": .string(staysUp)]), as: Session.self)
    func status() async throws -> AgentStatus? {
        try await w.c.call("session.list", as: [Session].self).first { $0.id == s.id }?.status
    }
    func notify(_ type: String) async throws {
        _ = try await w.c.call(
            "session.hook",
            .obj([
                "id": .string(s.id), "event": "waiting",
                "notification": .obj(["notification_type": .string(type), "message": "x"])
            ]))
    }
    _ = try await w.c.call("session.hook", .obj(["id": .string(s.id), "event": "working"]))
    _ = try await w.c.call("session.hook", .obj(["id": .string(s.id), "event": "done"]))
    #expect(try await waitFor { try await status() == .done })
    for type in ["agent_completed", "push_notification", "computer_use_exit", "quota_auto_resume_fired"] {
        try await notify(type)
    }
    let ls = try #require(w.d.sessions.existing(s.id))
    await withCheckedContinuation { c in ls.inOrder { c.resume() } }   // every change so far saved and sent
    #expect(try await status() == .done)
    try await notify("permission_prompt")
    #expect(try await waitFor { try await status() == .waiting })
    _ = try await w.c.call("session.kill", .obj(["id": .string(s.id)]))
}

/// Claude Code's PermissionRequest makes the row ask at once, saying what it would run; the vague Notification that
/// follows six seconds later leaves that text.
@Test func aPermissionRequestAsksAtOnceAndKeepsItsText() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s: Session = try await w.c.call(
        "session.create", .obj(["cwd": .string(w.root.path), "command": .string(staysUp)]), as: Session.self)
    func row() async throws -> Session? {
        try await w.c.call("session.list", as: [Session].self).first { $0.id == s.id }
    }
    _ = try await w.c.call("session.hook", .obj(["id": .string(s.id), "event": "working"]))
    _ = try await w.c.call(
        "session.hook",
        .obj([
            "id": .string(s.id), "event": "waiting",
            "notification": .obj([
                "notification_type": "permission_request", "tool_name": "Bash",
                "tool_input": .obj(["command": "npm test"])
            ])
        ]))
    #expect(try await waitFor { try await row()?.status == .waiting })
    #expect(try await row()?.summary == "Allow npm test?")
    _ = try await w.c.call(
        "session.hook",
        .obj([
            "id": .string(s.id), "event": "waiting",
            "notification": .obj([
                "notification_type": "permission_prompt", "message": "Claude needs your permission to use Bash"
            ])
        ]))
    let ls = try #require(w.d.sessions.existing(s.id))
    await withCheckedContinuation { c in ls.inOrder { c.resume() } }   // every change so far saved and sent
    #expect(try await row()?.summary == "Allow npm test?")
    _ = try await w.c.call("session.kill", .obj(["id": .string(s.id)]))
}

/// Answering a permission menu turns the row back to working: Return and ⇧Tab as the kitty protocol sends them too
/// (Claude Code turns it on), and the row stayed "needs you" until the turn ended.
@Test func menuAnswersAreSeenInKittyKeyboardMode() {
    for k in ["\r", "2", "\u{1B}[Z", "\u{1B}[13u", "\u{1B}[9;2u"] {
        #expect(LiveSession.answersMenu(Data(k.utf8)), "\(k.debugDescription)")
    }
    for k in ["\u{1B}[B", "\u{1B}[9u", "\u{1B}[13;2u", "a", "0"] {
        #expect(!LiveSession.answersMenu(Data(k.utf8)), "\(k.debugDescription)")
    }
}

/// Hooks can be off without Kelp being told (disableAllHooks, a managed policy, `kelp` not on PATH). A line went in and none
/// came: the row is read off the screen, says why, and a hook that comes after all takes that back.
@Test func anAgentWhoseHooksStaySilentIsReadOffTheScreen() {
    var s = hooked()
    s.hooksSilent(at: 1e9)   // nothing was sent yet: a resumed agent sits at its prompt, and hooks have nothing to say
    #expect(s.detector.hooked && s.sync() == nil)
    s.expectHook(after: "/plan")   // the agent does that alone
    #expect(s.lineSentUp == nil)
    s.expectHook(after: "/plan the uploads")
    let sent = s.lineSentUp
    #expect(sent != nil)
    s.hooksSilent(at: (sent ?? 0) + 5)
    #expect(s.detector.hooked)
    s.hooksSilent(at: (sent ?? 0) + 16)
    #expect(!s.detector.hooked && s.sync()?.status == .working && s.record.summary == LiveSession.State.noHooks)
    s.detector.output("still working on it")
    #expect(s.record.status == .working)

    s.spoke()
    s.hook(.done)
    #expect(s.detector.hooked && s.sync()?.status == .done && s.record.summary.isEmpty)
    s.expectHook(after: "Go on")
    #expect(s.lineSentUp == nil)   // they spoke once: an agent between turns isn't suspect
}

/// A question a program without hooks asked and the user answered: the row doesn't wait for words that may never come.
@Test func anAnswerToAnAgentWithoutHooksEndsItsQuestion() {
    var d = StatusDetector(manifest: AgentManifest(id: "a", name: "A", command: "a", waitingPatterns: ["Allow\\?"]))
    d.input()
    d.output("Allow?", at: Date(timeIntervalSinceReferenceDate: 1000))
    #expect(d.tick(at: Date(timeIntervalSinceReferenceDate: 2000)) == .waiting)
    d.answered(at: Date(timeIntervalSinceReferenceDate: 3000))
    #expect(d.status == .working)
    d.input()
    #expect(d.tick(at: Date(timeIntervalSinceReferenceDate: 4000)) == .done)
}

/// Claude Code blinks a dot beside the tool a dialog is about, and within 20 s the menu is out of the last bytes though it's
/// still on screen. Seen with 2.1.316: Allow in a notification found no menu, and `kelp send`, seeing none, typed its text
/// and pressed Enter, which said yes to the permission.
@Test func aDialogHoldsTextBackHoweverLongADotBlinksBesideIt() throws {
    var s = hooked()
    s.startedUp = true
    s.dialogSettled = true
    s.ring = Data("Do you want to proceed?\r\n ❯ 1. Yes\r\n   2. No\r\n Esc to cancel · Tab to amend\r\n".utf8)
    for _ in 0..<500 { s.ring.append(Data("\u{1B}[3;1H\u{1B}[38;2;1;1;1m⏺\u{1B}[3;1H\u{1B}[0m ".utf8)) }
    #expect(!StartupQuestion.menuOpen(s.screen(1500)))
    s.hook(.waiting)
    _ = s.sync()
    #expect(s.menuOpen() && s.menuScreen().contains("2. No"))
    #expect(!s.readyForText(submits: true) && !s.readyForText(submits: false))

    // Allow from a notification: the row works from then on, and the keys still need the menu.
    s.steering = (try NSRegularExpression(pattern: "Yes"), Date(), .distantPast, nil, nil)
    s.detector.override(.working)
    _ = s.sync()
    #expect(s.menuOpen() && !s.readyForText(submits: true))
    s.steering = nil
    s.hook(.waiting)
    _ = s.sync()

    // A hook said so and no menu can be read (an AskUserQuestion, say): Enter would still answer it.
    s.ring = Data("Which one?".utf8)
    #expect(!s.menuOpen() && !s.readyForText(submits: true))
    s.hook(.working)
    _ = s.sync()
    #expect(s.readyForText(submits: true))
}

/// A pause would end a question unanswered, so an agent that asks stays, however long nobody looks; one that finished goes.
@Test func anAgentThatAsksIsntPaused() async throws {
    let sleepy = AgentManifest(
        id: "sleepy", name: "Sleepy", command: "/bin/zsh", args: ["-c", staysUp, "x"], resumeArgs: ["--resume"])
    let w = try await world(agents: [sleepy])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    func started() async throws -> Session {
        try await w.c.call("session.create", .obj(["worktreeId": .string(wt.id), "agent": "sleepy"]), as: Session.self)
    }
    func status(_ s: Session) async throws -> AgentStatus? {
        try await w.c.call("session.list", as: [Session].self).first { $0.id == s.id }?.status
    }
    let asks = try await started(), done = try await started()
    _ = try await w.c.call(SessionHook(id: asks.id, event: "waiting"))
    _ = try await w.c.call(SessionHook(id: done.id, event: "done"))
    #expect(try await pausedWhenIdle(w, done.id))
    #expect(try await status(asks) == .waiting)
}

/// At rest an agent with hooks still redraws (Claude Code's "Checking for updates"): that isn't work, so it pauses all the same.
@Test func anAgentThatRedrawsAtRestStillPauses() async throws {
    let ticks = AgentManifest(
        id: "ticks", name: "Ticks", command: "/bin/zsh", args: ["-c", "while :; do echo tick; sleep 0.2; done", "x"],
        hooks: .settingsFlag("--settings"), resumeArgs: ["--resume"])
    let w = try daemon(agents: [ticks])
    defer { w.d.stop() }
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "ticks"))
    #expect(try await waitFor { try await w.c.call(SessionRead(id: s.id)).contains("tick") })
    _ = try await w.c.call(SessionHook(id: s.id, event: "done"))
    try await hibernate(after: 0.03, w.c)   // ~2 s
    #expect(try await waitFor(15) { try await w.c.call(SessionList()).first { $0.id == s.id }?.status == .paused })
    try await hibernate(after: 0, w.c)
}

/// Two dialogs in one batch: Claude Code shows them one after another and says nothing for the second once the first is
/// answered, so a key leaves the row asking. A batch through says all of them are.
@Test func aKeyAnswersOneDialogOfABatch() {
    var s = hooked()
    s.hook(.working)
    s.hook(.waiting, asker: "")
    s.hook(.waiting, asker: "")
    _ = s.sync()
    #expect(!s.answeredOne() && s.answeredOne())
    s.hook(.waiting, asker: "")
    s.hook(.waiting, asker: "")
    _ = s.sync()
    s.tool("PostToolBatch", agent: nil)
    #expect(s.kept.asking.isEmpty && s.sync()?.status == .working)
}

/// A turn cut short outside Kelp sends no hook: after the quiet, what it printed decides. A menu still open keeps it asking.
@Test func aTurnCutShortElsewhereGoesIdleWhenItsScreenSaysSo() {
    for status in [HookEvent.working, .waiting] {
        var s = hooked()
        s.hook(status)
        _ = s.sync()
        s.ring = Data("⏺\r\n Interrupted · What should Claude do instead?\r\n ❯ \r\n".utf8)
        s.releaseStale(at: s.lastLifeUp + 200)
        #expect(s.sync()?.status == .idle)
    }
    var open = hooked()
    open.hook(.waiting)
    _ = open.sync()
    open.ring = Data(
        "Do you want to proceed?\r\n ❯ 1. Yes\r\n   2. No, and tell Claude what to do differently\r\n".utf8)
    open.releaseStale(at: open.lastLifeUp + 200)
    #expect(open.sync() == nil && open.record.status == .waiting)
}

/// Claude Code says it sits at its prompt only after a finished turn: a row that still works or asks missed a Stop. One held
/// for its subagents isn't that.
@Test func anAgentAtItsPromptIsDone() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s: Session = try await w.c.call(
        "session.create", .obj(["cwd": .string(w.root.path), "command": .string(staysUp)]), as: Session.self)
    let idle: JSONValue = .obj(["notification_type": "idle_prompt", "message": "Claude is waiting for your input"])
    func status() -> AgentStatus? { w.d.sessions.existing(s.id)?.snapshot.status }
    _ = try await w.c.call(SessionHook(id: s.id, event: "working"))
    _ = try await w.c.call(SessionHook(id: s.id, event: "done", backgroundTasks: [.obj(["type": "subagent"])]))
    _ = try await w.c.call(SessionHook(id: s.id, event: "waiting", notification: idle))
    #expect(status() == .working)
    _ = try await w.c.call(SessionHook(id: s.id, event: "working"))
    _ = try await w.c.call(SessionHook(id: s.id, event: "waiting", notification: idle))
    #expect(try await waitFor { status() == .done })
}

/// A whole turn, hook by hook with the times Claude Code's hooks carry: a dialog answered, a Stop while a subagent works,
/// the notifications that ask nothing, and the subagent's own tools. Each rule holds on its own in the tests above; here they
/// meet, as a row that read Needs You after an answer, or after its turn, would.
@Test func aWholeTurnReadsRightHookByHook() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s: Session = try await w.c.call(
        "session.create", .obj(["cwd": .string(w.root.path), "command": .string(staysUp)]), as: Session.self)
    func status() -> AgentStatus? { w.d.sessions.existing(s.id)?.snapshot.status }
    func hook(
        _ event: String, _ name: String, at: TimeInterval, says: [String: JSONValue]? = nil, tasks: [JSONValue]? = nil,
        agent: String? = nil
    ) async throws {
        _ = try await w.c.call(
            SessionHook(
                id: s.id, event: event, notification: says.map(JSONValue.object), backgroundTasks: tasks,
                hookName: name, agentId: agent, at: at))
    }
    try await hook("working", "UserPromptSubmit", at: 1)
    try await hook("command", "PreToolUse", at: 2)
    try await hook("waiting", "PermissionRequest", at: 3)
    #expect(status() == .waiting)
    try await hook(
        "waiting", "Notification", at: 9, says: ["notification_type": "permission_prompt", "message": "Allow?"])
    try await hook("command", "PostToolUse", at: 10)
    try await hook("command", "PostToolBatch", at: 11)
    #expect(status() == .working)
    try await hook("subagent", "SubagentStart", at: 12, agent: "a1")
    try await hook("command", "PreToolUse", at: 13, agent: "a1")
    try await hook("done", "Stop", at: 14, tasks: [.obj(["type": "subagent", "status": "running"])])
    try await hook("waiting", "Notification", at: 15, says: ["notification_type": "agent_completed", "message": "Done"])
    try await hook("subagent", "SubagentStop", at: 20, agent: "a1")
    #expect(status() == .working)
    try await hook("working", "UserPromptSubmit", at: 21)
    try await hook("done", "Stop", at: 30)
    #expect(try await waitFor { status() == .done })
    try await hook(
        "waiting", "Notification", at: 90,
        says: ["notification_type": "idle_prompt", "message": "Claude is waiting for your input"])
    #expect(status() == .done)
}

/// AskUserQuestion can ask several things: a key answers one, the form stays, and only its PostToolUse says it's through.
@Test func aKeyDoesntEndAQuestionWithMoreToAsk() {
    var s = hooked()
    s.hook(.working)
    s.hook(.waiting, question: true)
    _ = s.sync()
    let through = s.answeredOne()
    #expect(!through)
    s.hook(.working, answered: true)   // its PostToolUse
    let nothingLeft = s.answeredOne()
    #expect(nothingLeft && s.sync()?.status == .working)
}

/// A turn's summary, written a moment after it ended, isn't laid over the question the agent has gone on to ask.
@Test func aSummaryOfATurnLeavesAQuestionAlone() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let s: Session = try await w.c.call(
        "session.create", .obj(["cwd": .string(w.root.path), "command": .string(staysUp)]), as: Session.self)
    func summary() -> String? { w.d.sessions.existing(s.id)?.snapshot.summary }
    _ = try await w.c.call(SessionHook(id: s.id, event: "done"))
    _ = try await w.c.call(SessionAnnotate(id: s.id, summary: "Added the test", ifStatus: "done"))
    #expect(summary() == "Added the test")
    _ = try await w.c.call(SessionHook(id: s.id, event: "working"))
    _ = try await w.c.call(SessionHook(id: s.id, event: "waiting", notification: .obj(["message": "Allow rm?"])))
    _ = try await w.c.call(SessionAnnotate(id: s.id, summary: "Added the test", ifStatus: "done"))
    #expect(summary() == "Allow rm?")
}

/// A dialog on a host says what it asks, as a hook here does: a permission gets Allow / Deny where it's shown, a question
/// its answers; the turn going on clears them.
@Test func aHostsDialogIsWordedAsHere() throws {
    var s = onHost()
    func json(_ text: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
    s.apply(
        .init(
            state: "blocked", kind: "permission",
            hook: try json(#"{"tool_name":"Bash","tool_input":{"command":"rm -rf build"}}"#)))
    _ = s.sync()
    #expect(s.record.summary == "Allow rm -rf build?" && s.record.asksPermission)
    s.apply(.init(state: "working"))
    let question =
        #"{"tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Which one?","options":[{"label":"A"},{"label":"B"}]}]}}"#
    s.apply(.init(state: "blocked", kind: "question", hook: try json(question)))
    #expect(s.record.summary == "Which one?" && s.record.choices == ["A", "B"])
    s.apply(.init(state: "working"))
    #expect(s.record.choices == nil && s.record.summary == "")
}

/// On a host, the conversation the agent is in comes with its turns: after /clear the one a wake brings back is the new
/// one; a turn that failed says why.
@Test func aHostsConversationAndFailureAreFollowed() throws {
    var claude = AgentManifest(id: "claude", name: "Claude Code", command: "claude")
    claude.sessionIdFlag = "--session-id"
    claude.resumeIdFlag = "--resume"
    var r = Session(cwd: "/", command: "claude", agent: "claude")
    r.tmux = "kelp_agent"
    r.argv = ["claude", "--session-id", "0f3c9a2e-5b7d-4e1a-9c2f-1a2b3c4d5e6f"]
    var s = LiveSession.State(
        record: r, manifest: claude, logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "s"))
    let new = "1a2b3c4d-5e6f-4a1b-8c2d-3e4f5a6b7c8d"
    s.apply(.init(state: "working", conv: new))
    #expect(s.record.argv == ["claude", "--session-id", new])
    let failed = try JSONDecoder().decode(
        JSONValue.self,
        from: Data(
            #"{"hook_event_name":"StopFailure","error":"overloaded","last_assistant_message":"API Error: Overloaded"}"#
                .utf8))
    s.apply(.init(state: "error", hook: failed))
    #expect(s.record.summary == "API Error: Overloaded")
}

/// What is sent while a turn runs (marks sent with Send Now) is kept with that turn, so its end hands those marks back
/// too; the turn stays named after the prompt that started it, and the next turn starts with nothing kept.
@Test func whatIsSentDuringATurnIsKeptWithIt() {
    var s = hooked()
    s.sent("make the header")
    #expect(s.turnMoved(to: .working) == (true, false))
    s.turnPrompt = s.lastSent
    s.sent("Marks on .kelp/artifacts/home/canvas.json (version 3)")
    #expect(
        s.turnPrompt == "make the header" && s.turnSent == ["Marks on .kelp/artifacts/home/canvas.json (version 3)"])
    #expect(s.turnMoved(to: .done) == (false, true))
    s.sent("next")
    #expect(s.turnSent.count == 1, "sent between turns starts the next, as its prompt")
    #expect(s.turnMoved(to: .working) == (true, false) && s.turnSent.isEmpty)
}

/// The row says what the main thread's tool does now: Reads in a row count their files, a tool without words says
/// nothing, a subagent's tool isn't the agent's step, and the step goes when the turn ends.
@Test func aToolThatStartsPutsItsStepOnTheRow() {
    var s = hooked()
    s.hook(.working)
    _ = s.sync()
    let first = s.tool("PreToolUse", agent: nil, step: .init(.reading, "a.ts"))
    #expect(first)
    #expect(s.record.step == .init(.reading, "a.ts"))
    s.tool("PreToolUse", agent: nil, step: .init(.reading, "b.ts"))
    s.tool("PreToolUse", agent: nil, step: .init(.reading, "c.ts"))
    let again = s.tool("PreToolUse", agent: nil, step: .init(.reading, "b.ts"))
    #expect(!again)
    #expect(s.record.step == .init(.reading, "c.ts", files: 3))
    let subagents = s.tool("PreToolUse", agent: "a1", step: .init(.editing, "x.ts"))
    #expect(!subagents)
    s.tool("PreToolUse", agent: nil, step: .init(.editing, "a.ts"))
    s.tool("PreToolUse", agent: nil, step: .init(.reading, "d.ts"))
    #expect(s.record.step == .init(.reading, "d.ts"))   // a new run of Reads counts from one
    let wordless = s.tool("PreToolUse", agent: nil, step: nil)
    #expect(wordless && s.record.step == nil)
    s.tool("PreToolUse", agent: nil, step: .init(.running, "npm test"))
    s.hook(.done)
    _ = s.sync()
    #expect(s.record.status == .done && s.record.step == nil)
}

/// The chat keeps the plan its main thread last sent whole: the same list changes nothing, a subagent's is its own,
/// another tool keeps it, an empty list clears it. A plan left unfinished stays when the turn ends; one with every step
/// done goes.
@Test func aPlanToolPutsThePlanOnTheChat() {
    var s = hooked()
    s.hook(.working)
    _ = s.sync()
    let plan = SessionPlan([.init("Read the test", .done), .init("Running tests", .now), .init("Ship it", .todo)])
    let sent = s.tool("PreToolUse", agent: nil, plan: plan)
    #expect(sent && s.record.plan == plan)
    let again = s.tool("PreToolUse", agent: nil, plan: plan)
    let subagents = s.tool("PreToolUse", agent: "a1", plan: SessionPlan([.init("Its own", .now)]))
    #expect(!again && !subagents && s.record.plan == plan)
    s.tool("PreToolUse", agent: nil, step: .init(.running, "npm test"))
    s.hook(.done)
    _ = s.sync()
    #expect(s.record.plan == plan)
    s.hook(.working)
    _ = s.sync()
    let finished = SessionPlan(plan.items.map { .init($0.text, .done) })
    s.tool("PreToolUse", agent: nil, plan: finished)
    s.hook(.done)
    _ = s.sync()
    #expect(s.record.status == .done && s.record.plan == nil)
    s.hook(.working)
    _ = s.sync()
    s.tool("PreToolUse", agent: nil, plan: plan)
    s.tool("PreToolUse", agent: nil, plan: SessionPlan([]))
    #expect(s.record.plan == nil)
}

private func shellReporting() -> LiveSession.State {
    LiveSession.State(
        record: Session(cwd: "/", command: "zsh", agent: Session.shellAgent),
        manifest: AgentManifest(id: Session.shellAgent, name: "Shell", command: "zsh", tracksStatus: false),
        logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "s"))
}

/// A blocked program (OSC 7501) that says only what it waits for gets its ask line from that; its own words win, and a
/// kind the protocol doesn't have says nothing.
@Test(arguments: [
    ("kind=auth", "Needs a password"),
    ("kind=permission", "Needs your permission"),
    ("kind=question", "Needs your answer"),
    ("kind=auth:msg=" + Data("Password for devbox".utf8).base64EncodedString(), "Password for devbox"),
    ("kind=sudo", "")
])
func aBlockedProgramsAskIsWordedByWhatItWaitsFor(keys: String, line: String) throws {
    var s = shellReporting()
    guard case .report(let report) = try #require(ProgramStatus.parse("state=blocked:" + keys)) else {
        Issue.record("not a report")
        return
    }
    s.apply(report)
    _ = s.sync()
    #expect(s.record.status == .waiting && s.record.summary == line)
}

/// A program that names itself (OSC 7501's `app`) is named on the hover card and in `kelp why` until its prompt is
/// back.
@Test func aProgramThatNamesItselfIsSaidToReport() throws {
    var s = shellReporting()
    guard case .report(let report) = try #require(ProgramStatus.parse("state=working:app=codex")) else {
        Issue.record("not a report")
        return
    }
    s.apply(report)
    _ = s.sync()
    #expect(s.record.reportedBy == "codex" && s.detector.source == "reported by codex: working")
    s.apply(.init(state: "done"))   // a report that doesn't say it again is still that program's
    #expect(s.record.reportedBy == "codex")
    let prompt = "\u{1B}]133;A;aid=kelp\u{07}"
    s.readMarks(prompt, Data(prompt.utf8))
    #expect(s.record.reportedBy == nil)
}
