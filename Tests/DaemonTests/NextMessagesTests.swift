import Agents
import Core
import Foundation
import Testing

@testable import Daemon

// What a chat sends later (`session.next`), and the answers to several questions at once (`session.answer`).

private struct Chat {
    let w: World, id: String
    func row() async throws -> Session? { try await w.c.call(SessionList()).first { $0.id == id } }
    func say(_ state: String) async throws { _ = try await w.c.call(SessionReport(id: id, state: state)) }
    func screen() async throws -> String { try await w.c.call(SessionRead(id: id)) }
    /// Whether what is held is still held after a tick that found the program started and quiet.
    func tickKeeps() async throws -> Bool {
        let ls = try #require(w.d.sessions.existing(id))
        #expect(
            try await waitFor(10) {
                ls.state.withLock {
                    $0.startedUp && Date().timeIntervalSince($0.lastOutputAt ?? $0.started) > 1.6
                }
            })
        ls.tick()
        return ls.state.withLock { $0.record.next != nil }
    }
}

private func chat(hooks: HookTransport? = nil) async throws -> Chat {
    let w = try await world(agents: [
        AgentManifest(id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat"], hooks: hooks)
    ])
    return Chat(w: w, id: try await w.c.call(SessionCreate(cwd: w.root.path, agent: "fake")).id)
}

/// Held messages go in one turn at a time, in order, and not while the agent works.
@Test func aHeldMessageGoesInWhenTheTurnEnds() async throws {
    let f = try await chat()
    defer { f.w.d.stop() }
    try await f.say("working")
    #expect(try await f.w.c.call(SessionNext(id: f.id, add: "first words")))
    #expect(try await f.w.c.call(SessionNext(id: f.id, add: "second words")))
    #expect(try await f.tickKeeps())
    #expect(try await f.row()?.next == ["first words", "second words"])
    #expect(try await !f.screen().contains("words"))
    try await f.say("done")
    #expect(try await waitFor(10) { try await f.screen().contains("first words") })
    #expect(try await waitFor(10) { try await f.row()?.next == ["second words"] })
    try await f.say("working")
    try await f.say("done")
    #expect(try await waitFor(10) { try await f.screen().contains("second words") })
    #expect(try await waitFor(10) { try await f.row()?.next == nil })
}

/// A turn that didn't end by itself leaves the message to the user, and so does a question.
@Test func aHeldMessageStaysWhenTheTurnDidNotEndByItself() async throws {
    let f = try await chat()
    defer { f.w.d.stop() }
    let ls = try #require(f.w.d.sessions.existing(f.id))
    for status in [AgentStatus.idle, .error, .waiting] {
        ls.state.withLock { $0.detector.override(status) }
        if status == .idle { _ = try await f.w.c.call(SessionNext(id: f.id, add: "words")) }
        #expect(try await f.tickKeeps(), "\(status)")
    }
}

/// What is taken back isn't sent; taken a second time, it says so. A restart keeps what is held.
@Test func aHeldMessageCanBeTakenBack() async throws {
    let f = try await chat()
    defer { f.w.d.stop() }
    try await f.say("working")
    for words in ["one", "two"] { _ = try await f.w.c.call(SessionNext(id: f.id, add: words)) }
    #expect(try await f.w.c.call(SessionNext(id: f.id, take: "one")))
    #expect(try await !f.w.c.call(SessionNext(id: f.id, take: "one")))
    #expect(try await f.row()?.next == ["two"])
    let again = try await f.w.c.call(SessionRestart(id: f.id))
    #expect(try await f.w.c.call(SessionList()).first { $0.id == again.id }?.next == ["two"])
}

/// A chat started again goes on with its followed pull request, and what waited in it is the user's to send.
@Test func aRestartKeepsTheFollowedPullRequestAndWhatIsHeld() async throws {
    let f = try await chat()
    defer { f.w.d.stop() }
    let follow = PRFollow(number: 7, title: "Fix it", url: "https://example.com/pull/7", base: "main", project: "atlas")
    try f.w.d.sessions.edit(f.id) { ($0.next, $0.follow) = (["one", "two"], follow) }
    let again = try await f.w.c.call(SessionRestart(id: f.id))
    let row = try await f.w.c.call(SessionList()).first { $0.id == again.id }
    #expect(row?.next == ["one", "two"] && row?.nextHeld == 2)
    #expect(row?.follow?.id == follow.id)
}

/// Several questions are answered whole through the hook that waits for them, and only while it waits.
@Test func severalQuestionsAreAnsweredThroughTheirHook() async throws {
    let f = try await chat()
    defer { f.w.d.stop() }
    let c = f.w.c, id = f.id
    func question(_ words: String) -> JSONValue {
        .obj(["question": .string(words), "options": .array([.obj(["label": "Yes"]), .obj(["label": "No"])])])
    }
    _ = try await c.call(
        "session.hook",
        .obj([
            "id": .string(id), "event": "waiting", "hook_event_name": "PermissionRequest",
            "notification": .obj([
                "notification_type": "permission_request", "tool_name": "AskUserQuestion",
                "tool_input": .obj(["questions": .array([question("A?"), question("B?")])])
            ])
        ]))
    #expect(try await waitFor { try await f.row()?.questions?.map(\.question) == ["A?", "B?"] })
    let answers = ["A?": ["Yes"], "B?": ["No"]]
    #expect(try await !c.call(SessionAnswer(id: id, answers: answers)))   // nothing waits for them yet
    let waiting = Task { try await c.call(SessionPermissionWait(id: id)) }
    #expect(try await waitFor(5) { f.w.d.sessions.permissions.waits.withLock { $0[id] != nil } })
    #expect(try await !c.call(SessionAnswer(id: id, answers: ["A?": ["Yes"]])))   // one is missing
    #expect(try await c.call(SessionAnswer(id: id, answers: answers)))
    #expect(try await waiting.value == #"{"A?":"Yes","B?":"No"}"#)
    _ = try await c.call("session.hook", .obj(["id": .string(id), "event": "working"]))
    #expect(try await waitFor { try await f.row()?.questions == nil })
}

/// What waited when a turn was stopped waits for the user from then on: the next turn's end sends only what was added
/// after. Taken out to be sent, it leaves the others held.
@Test func aStopHoldsWhatWaits() async throws {
    let f = try await chat()
    defer { f.w.d.stop() }
    try await f.plays("send")
    #expect(try await waitFor(10) { try await f.screen().contains("words") })
    try await f.say("working")
    for words in ["one", "two"] { _ = try await f.w.c.call(SessionNext(id: f.id, add: words)) }
    try await f.plays("stop")
    try await f.say("idle")
    #expect(try await f.row()?.nextHeld == 2)
    try await f.say("working")
    _ = try await f.w.c.call(SessionNext(id: f.id, add: "three"))
    try await f.say("done")
    #expect(try await waitFor(10) { try await f.screen().contains("three") })
    #expect(try await waitFor(10) { try await f.row()?.next == ["one", "two"] })
    #expect(try await f.w.c.call(SessionNext(id: f.id, take: "one")))
    let left = try await f.row()
    #expect(left?.next == ["two"] && left?.nextHeld == 1)
    #expect(try await f.w.c.call(SessionNext(id: f.id, take: "two")))
    let none = try await f.row()
    #expect(none?.next == nil && none?.nextHeld == nil)
}

extension Chat {
    /// What the user and the agent do in turn: `stop` and `send`, a `helper` started or `helped`, `idle` in the
    /// terminal, what the agent `reports:` itself, and its hooks, of which `cut` is the Stop of a turn the user ended,
    /// `goal` that of one the agent goes on after, and an error or a `limit` that of a failed one.
    fileprivate func plays(_ steps: String) async throws {
        let ls = try #require(w.d.sessions.existing(id))
        for step in steps.split(separator: " ").map(String.init) {
            switch step {
            case "stop": _ = try await w.c.call(SessionStop(id: id))
            case "send": _ = try await w.c.call(SessionSend(id: id, text: "words", enter: true))
            case "idle":
                let report = "\u{1B}]7501;state=idle\u{07}"
                ls.state.withLock {
                    _ = $0.readReports(report, Data(report.utf8))
                    ls.emit($0.sync())
                }
            case "helper", "helped":
                let hook = step == "helper" ? "SubagentStart" : "SubagentStop"
                _ = try await w.c.call(SessionHook(id: id, event: "subagent", hookName: hook, agentId: "a"))
            case "goal": _ = ls.stop([], goal: GoalStatus(met: false, condition: "Uploads survive", id: ""))
            case "cut":
                let cut = JSONValue.obj(["notification_type": "interrupted"])
                _ = try await w.c.call(SessionHook(id: id, event: "done", notification: cut, hookName: "Stop"))
            case "authentication_failed", "overloaded", "limit":
                let words = step == "limit" ? "You've hit your 5-hour limit · resets 3:40pm (Europe/Helsinki)" : step
                let why = JSONValue.obj([
                    "notification_type": "stop_failure", "error": .string(step), "message": .string(words)
                ])
                _ = try await w.c.call(SessionHook(id: id, event: "done", notification: why, hookName: "StopFailure"))
            case "compacting":
                var hook = SessionHook(id: id, event: step)
                hook.trigger = "manual"
                _ = try await w.c.call(hook)
            case _ where step.hasPrefix("reports:"): try await say(String(step.dropFirst(8)))
            default: _ = try await w.c.call(SessionHook(id: id, event: step))
            }
        }
    }
}

/// A turn the user ended, with a stop or a no, sends nothing by itself, however that is told: most agents only rest,
/// OpenCode 2 rests before its plugin's Stop comes, and Kilo has only the Stop. Nor when an agent it started goes on, or
/// once its goal is taken up again.
@Test(arguments: [
    ("stop idle", AgentStatus.idle), ("stop idle cut", .idle), ("stop cut idle", .idle), ("cut", .idle),
    ("send stop working idle cut", .idle), ("helper stop cut", .working), ("helper stop cut idle", .idle),
    ("stop idle send working goal", .working)
])
func aTurnCutShortSendsNothing(steps: String, ends: AgentStatus) async throws {
    let f = try await chat(hooks: .settingsFlag("--settings"))
    defer { f.w.d.stop() }
    try await f.plays("working")
    for words in ["one", "two"] { _ = try await f.w.c.call(SessionNext(id: f.id, add: words)) }
    #expect(try await f.tickKeeps())
    try await f.plays(steps)
    #expect(try await f.tickKeeps())
    let row = try await f.row()
    #expect(row?.status == ends && row?.next == ["one", "two"] && row?.nextHeld == 2)
    #expect((row?.summary == "Stopped by you") == (ends == .idle))
}

/// What waits goes in as its turn ends, also while an agent it started works on, whose seconds Claude Code counts on
/// its screen.
@Test func whatWaitsGoesInBesideAnAgentAtWork() async throws {
    let f = try await chat(hooks: .settingsFlag("--settings"))
    defer { f.w.d.stop() }
    try await f.plays("working helper")
    _ = try await f.w.c.call(SessionNext(id: f.id, add: "words"))
    #expect(try await f.tickKeeps())
    let ls = try #require(f.w.d.sessions.existing(f.id))
    try await f.plays("done")
    #expect(try await f.row()?.answeredAtWork == true)
    #expect(ls.state.withLock { !$0.nextIsDue })   // the agent has a moment to come to rest first
    #expect(
        try await waitFor(10) {
            ls.state.withLock { $0.lastOutputAt = Date() }
            return try await f.screen().contains("words")
        })
}

/// An agent may go on by itself the moment its turn ends: with its goal, though it said that it is done, or woken by
/// what it started. What waited for that end goes in then, however much the agent prints, one message for each end.
@Test(
    arguments: [
        (.settingsFlag("--settings"), "working", "goal"), (.settingsFlag("--settings"), "working", "done working"),
        (.settingsFlag("--settings"), "working helper", "done helped working"),
        (nil, "reports:working", "reports:done reports:working")
    ] as [(HookTransport?, String, String)])
func whatWaitsGoesInAsTheAgentGoesOn(hooks: HookTransport?, begins: String, goesOn: String) async throws {
    let f = try await chat(hooks: hooks)
    defer { f.w.d.stop() }
    let ls = try #require(f.w.d.sessions.existing(f.id))
    for left in [["second"], nil] {
        try await f.plays(begins)
        if left != nil {
            for words in ["first", "second"] { _ = try await f.w.c.call(SessionNext(id: f.id, add: words)) }
        }
        #expect(try await f.tickKeeps())
        try await f.plays(goesOn)
        #expect(
            try await waitFor(10) {
                ls.state.withLock { $0.lastOutputAt = Date() }
                return try await f.row()?.next == left
            })
        #expect(try await f.row()?.status == .working)
    }
}

/// What came after the end waits for the next one, also in place of a message that had waited and was taken back. So
/// does what the user sent something else before, and what waited for a turn that failed.
@Test func whatWasNotWaitingAtTheEndWaitsForTheNext() async throws {
    let f = try await chat(hooks: .settingsFlag("--settings")), goal = GoalStatus(met: false, condition: "Go", id: "")
    defer { f.w.d.stop() }
    let ls = try #require(f.w.d.sessions.existing(f.id))
    try await f.plays("working")
    _ = try await f.w.c.call(SessionNext(id: f.id, add: "early"))
    ls.state.withLock { ($0.typedYet, $0.kept.boxEmpty) = (true, false) }   // a draft in the terminal keeps it back
    try await f.plays("goal")
    #expect(try await f.w.c.call(SessionNext(id: f.id, take: "early")))
    _ = try await f.w.c.call(SessionNext(id: f.id, add: "later"))
    ls.state.withLock { $0.kept.boxEmpty = true }
    #expect(try await f.tickKeeps())
    _ = ls.stop([], goal: goal)
    try ls.submit("now", enter: true)
    #expect(try await f.tickKeeps())
    _ = ls.stop([], goal: goal, failure: "overloaded")
    #expect(try await f.tickKeeps())
    try await f.plays("goal")
    #expect(try await waitFor(10) { try await f.row()?.next == nil })
}

/// What waits is the user's to send after a turn that failed. It goes in once a turn that Kelp goes on with ends (an
/// error that passes), or the first one after a limit, and as soon as a /compact is over.
@Test(
    arguments: [
        ("authentication_failed", true, 2), ("overloaded", true, nil), ("limit", true, nil),
        ("compacting compacted", false, nil)
    ] as [(String, Bool, Int?)])
func aTurnThatGoesOnSendsWhatWaited(ends: String, goesOn: Bool, held: Int?) async throws {
    let f = try await chat(hooks: .settingsFlag("--settings"))
    defer { f.w.d.stop() }
    try await f.plays("working")
    for words in ["first", "second"] { _ = try await f.w.c.call(SessionNext(id: f.id, add: words)) }
    try await f.plays(ends)
    // With no turn to wait for they go in at once, one after the other.
    if goesOn { #expect(try await f.tickKeeps()) }
    #expect(try await f.row()?.nextHeld == held)
    if goesOn {
        try await f.plays("working")
        _ = try await f.tickKeeps()
        #expect(try await f.row()?.next?.count == 2)
        try await f.plays("done")
    }
    _ = try await f.tickKeeps()
    #expect(try await waitFor(10) { try await f.screen().contains("first") == (held == nil) })
}
