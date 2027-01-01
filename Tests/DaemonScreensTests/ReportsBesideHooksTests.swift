import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// What an agent with hooks says of itself in OSC 7501 beside them (`State.besideHooks`), and whose its records are.

private func hooked(_ transport: HookTransport = .settingsFlag("--settings"), asks: [AgentManifest.AutoAnswer] = [])
    -> LiveSession.State
{
    LiveSession.State(
        record: Session(cwd: "/", command: "claude", agent: "claude"),
        manifest: AgentManifest(
            id: "claude", name: "Claude Code", command: "claude", hooks: transport, autoAnswers: asks),
        logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "s"))
}

extension LiveSession.State {
    /// The program writes these reports (OSC 7501) to its terminal, one after another.
    fileprivate mutating func reports(_ bodies: String...) {
        for body in bodies {
            let text = "\u{1B}]7501;\(body)\u{1B}\\"
            _ = readReports(text, Data(text.utf8))
            dialog.since = .distantPast   // the moment its answers are looked for is over (`defers`)
            _ = sync()
        }
    }
}

/// Codex's questions, its MCP servers' and a sign-in have no hook: only its report says it waits. The question is over
/// when the report says so, not at a key, because it may have more to ask.
@Test(arguments: [
    ("question", "Needs your answer"), ("auth", "Needs a password"), ("permission", "Needs your permission")
])
func aQuestionWithNoHookIsReadFromTheReport(kind: String, line: String) {
    var s = hooked(.codexConfig)
    s.hook(.working)
    s.reports("state=working:app=codex", "state=blocked:kind=\(kind):app=codex")
    #expect(s.record.status == .waiting && s.record.summary == line && s.asked)
    let answered = s.answeredOne()
    #expect(!answered)
    s.reports("state=working:app=codex")
    #expect(s.record.status == .working && s.record.summary.isEmpty && !s.asked)
}

/// Grok says that its turn is over and that the agents it sent go on, so nobody waits for them to go on with it. What
/// one of them asks is no news of the turn, and the end of one wakes it.
@Test func aTurnOfGroksIsOverWhileItsAgentsGoOn() {
    var s = LiveSession.State(
        record: Session(cwd: "/", command: "grok", agent: "grok"),
        manifest: AgentManifest(id: "grok", name: "Grok", command: "grok"), logSize: 0, callbacks: .init(),
        trail: .init(history: tmp(), session: "s"))
    for (state, words, status, isOver, isNews) in [
        ("working", "Waiting for 2 subagents…", AgentStatus.working, false, false),   // its turn waits for them
        ("working", "2 subagents still running", .working, true, true),
        ("blocked:kind=permission", "Read the tests", .waiting, false, true),
        ("working", "2 subagents still running", .working, true, false),
        ("working", "Working", .working, false, false),   // one is back
        ("working", "1 subagent still running", .working, true, true),
        ("idle", "1 command still running", .done, true, true),   // a server, which nobody waits for
        ("working", "1 subagent still running", .working, true, true)
    ] {
        s.record.unread = false   // it was looked at
        s.reports("state=\(state):app=grok:msg=\(Data(words.utf8).base64EncodedString())")
        #expect(s.record.status == status && s.record.unread == isNews, "\(words)")
        #expect(s.turnEnded == isOver && s.record.answeredAtWork == (isOver && status == .working), "\(words)")
    }
}

/// Behind a gateway Claude Code asks with no hook, and its report is all there is of the question: it reads as every
/// permission does. Its trust question has the one name too.
@Test(arguments: [
    ("approve Bash: Scripts/test.sh", "Allow Scripts/test.sh?"), ("trust this folder", "Trust this folder?")
])
func aQuestionWithNoHookReadsLikeOneWithIt(words: String, line: String) {
    var s = hooked()
    s.hook(.working)
    s.reports("state=blocked:kind=permission:app=claude:msg=" + Data(words.utf8).base64EncodedString())
    #expect(s.record.status == .waiting && s.record.summary == line)
}

/// A dialog before the first prompt is a record of its own: it asks, is no subagent, and leaves the row as it was. Another
/// record's news doesn't end it, and one Kelp answers itself calls nobody.
@Test func aDialogAtStartAsks() {
    var s = hooked(.codexConfig)
    s.reports("state=blocked:kind=permission:id=startup/hooks:app=codex")
    #expect(s.record.status == .waiting && s.record.subagentRuns == nil)
    s.reports("state=idle:app=codex")
    #expect(s.record.status == .waiting)
    s.reports("state=clear:id=startup/hooks")
    #expect(s.record.status == .idle && s.record.subagentRuns == nil)

    var trusted = hooked(.codexConfig, asks: [AgentManifest.trust])
    trusted.ring = Data("Do you trust the contents of this directory?".utf8)
    trusted.reports("state=blocked:kind=permission:id=startup/trust:app=codex")
    #expect(trusted.record.status == .idle)
}

/// A question it reported stays asked however long no hook comes, since they may be off. Once it is over, the screen
/// tells the rest.
@Test func aReportedQuestionOutlastsHooksThatNeverCome() {
    var s = hooked()
    s.expectHook(after: "Fix it")
    s.reports("state=blocked:kind=permission")
    s.hooksSilent(at: 1e9)
    #expect(s.sync()?.status ?? s.record.status == .waiting && s.asked)
    s.reports("state=working")
    s.hooksSilent(at: 1e9)
    #expect(s.sync()?.status == .working && !s.asked && s.record.summary == LiveSession.State.noHooks)
    s.reports("state=idle")
    #expect(s.kept.ownTurn == .cut)   // a stop is still told by it
}

/// A dialog a hook told of stays the hook's, whichever of the two comes first: it isn't asked twice, and it ends once.
@Test(arguments: [false, true]) func aDialogBothTellOfIsOne(reportFirst: Bool) {
    var s = hooked()
    s.hook(.working)
    if reportFirst { s.reports("state=blocked:kind=permission") }
    s.hook(.waiting, message: "Run npm test?", asker: "")
    _ = s.sync()
    if !reportFirst { s.reports("state=blocked:kind=permission") }
    #expect(s.record.status == .waiting && s.record.summary == "Run npm test?")
    if s.answeredOne() { s.detector.override(.working) }
    s.reports("state=working")
    #expect(s.record.status == .working && !s.asked)
}

/// What a report says of a turn counts beside hooks only where no hook tells: the user's stop, and Codex's failed turn.
/// A turn's end is its Stop's, and a turn held for what it waits on stays held.
@Test(arguments: [
    (HookTransport.codexConfig, "idle", true, AgentStatus.idle),
    (.settingsFlag("--settings"), "idle", true, .idle),
    (.codexConfig, "idle", false, .working),
    (.codexConfig, "error", false, .error),
    (.settingsFlag("--settings"), "error", false, .working),
    (.codexConfig, "done", false, .working)
])
func aReportBesideHooksEndsATurnNoHookEnds(
    transport: HookTransport, state: String, stopped: Bool, becomes: AgentStatus
) {
    var s = hooked(transport)
    s.hook(.working)
    _ = s.sync()
    if stopped { s.stopKeyAt = Date() }
    s.reports("state=\(state)")
    #expect(s.record.status == becomes)
    #expect(s.record.summary == (stopped ? "Stopped by you" : ""))

    var held = hooked(transport)
    held.hook(.working)
    held.kept.holding = true
    if stopped { held.stopKeyAt = Date() }
    held.reports("state=\(state)")
    #expect(held.record.status == .working)
}

/// "idle" right after an answer is a "No" that ended the turn, unless the agent said how it ended or says it after every
/// turn. It counts as it comes: the notice of the question it was asked may be heard after the answer, and then nobody
/// looks out for a stop any more.
@Test(arguments: [
    ("claude", "idle", true, true), ("claude", "idle", false, false), ("claude", "done idle", true, false),
    ("codex", "working idle", true, true), ("codex", "working done idle", true, false),
    ("codex", "working error idle", true, false), ("opencode", "working idle", true, false)
])
func anAgentRestsAfterANo(agent: String, reports: String, answered: Bool, ends: Bool) {
    var s = hooked()
    s.record.agent = agent
    s.hook(.working)
    s.reports("state=working")
    if answered { s.interruptArmed = (Date(), "") }
    for state in reports.split(separator: " ") { s.reports("state=\(state)") }
    #expect(s.record.status == (ends ? .idle : .working))
    #expect(s.record.summary == (ends ? "Stopped by you" : ""))
}

/// A stop is of what was sent before it, also when the agent hadn't begun with that yet. What is sent after it is
/// another turn, whose idle is no stop: where a Stop follows it waits for that, else it is the turn's end.
@Test(arguments: [("working stop idle", true), ("send stop working idle", true), ("stop send working idle", false)])
func aStopIsOfWhatWasSentBeforeIt(steps: String, stopped: Bool) {
    for hooks in [HookTransport.settingsFlag("--settings"), nil] {
        var s = LiveSession.State(
            record: Session(cwd: "/", command: "grok", agent: "grok"),
            manifest: AgentManifest(id: "grok", name: "Grok", command: "grok", hooks: hooks), logSize: 0,
            callbacks: .init(), trail: .init(history: tmp(), session: "s"))
        s.hook(.working)
        for (index, step) in steps.split(separator: " ").enumerated() {
            let at = Date(timeIntervalSinceNow: Double(index) / 10 - 1)
            switch step {
            case "stop": s.stopKeyAt = at
            case "send": s.lastSentAt = at
            default: s.reports("state=\(step)")
            }
        }
        #expect(s.record.status == (stopped ? .idle : hooks == nil ? .done : .working))
        #expect(s.record.summary == (stopped ? "Stopped by you" : ""))
    }
}

/// Esc turns Claude Code's plan down and ends the turn, and only its report says so. The row waited on, with the
/// answers of a menu that was gone, and what was sent then waited behind it. Without the key a report that comes late
/// ends no question.
@Test(arguments: [(true, true), (false, true), (true, false)])
func aQuestionClosedWithEscIsOver(reportFirst: Bool, stopped: Bool) {
    var s = hooked()
    s.hook(.working)
    if reportFirst { s.reports("state=blocked:kind=permission") }
    s.hook(.waiting, message: PlanAsk.question, asker: "")
    if !reportFirst { s.reports("state=blocked:kind=permission") }
    s.record.choices = ["Yes, and use auto mode", "Yes, manually approve edits"]
    if stopped { s.stopKeyAt = Date() }
    s.reports("state=idle")
    #expect(s.record.status == (stopped ? .idle : .waiting) && s.asked == !stopped)
    #expect(s.record.summary == (stopped ? "Stopped by you" : PlanAsk.question))
    #expect((s.record.choices == nil) == stopped)
}

/// Claude Code reports a command in the background as it does a subagent, and OpenCode the conversation itself: an agent
/// whose hooks tell of subagents has only those. A report starts one where nothing else tells (fx, an agent with no hooks).
@Test func aReportIsASubagentOnlyWhereHooksTellOfNone() {
    let shell = "state=working:id=b1:title=" + Data("npm test".utf8).base64EncodedString()
    var claude = hooked()
    claude.hook(.working)
    claude.reports(shell)
    #expect(claude.record.subagentRuns == nil)
    var fx = hooked(.herdr)
    fx.hook(.working)
    fx.reports(shell)
    #expect(fx.record.runningSubagents.map(\.task) == ["npm test"])
}

/// A clear takes the records under its id along, and one with no id takes them all (the protocol's rule).
@Test func aClearTakesTheRecordsUnderIt() {
    var s = hooked(.herdr)
    s.hook(.working)
    let start = ["a", "a/1", "ab", "c"].map { "state=working:id=\($0)" }
    for body in start { s.reports(body) }
    s.reports("state=clear:id=a")
    #expect(s.record.subagents?.keys.sorted() == ["ab", "c"])
    s.reports("state=clear")
    #expect(s.record.subagents == nil)
}
