import Core
import Foundation
import Testing

@testable import Agents
@testable import Daemon
@testable import DaemonTestKit

// The question on the agent's screen has the agent's own answers, which are given with its keys. Kelp's Deny, This
// Session and Allow, which its hook takes, are for all the rest.

private let own = ["Yes", "Yes, and don't ask again for: touch *", "No"]

/// The agent's own answers stay as long as its report names the question alone. Then Kelp's are back, and none once it
/// is over, whoever answered it and however that was said.
@Test(
    arguments: [
        ("B", "a", true), ("S", "a", true), ("n", "a", true), ("t", "a", true), ("A", "a", false), ("x", "x", false),
        ("y", "-", false), ("k", "-", false), ("w", "-", false), ("P", "-", false), ("i", "-", false)
    ] as [(Character, Character, Bool)])
func theAgentsAnswersStayWhileItsReportNamesTheQuestionAlone(next: Character, asks: Character, stay: Bool) {
    var heard = HeardAsks()
    for step in "Aa" { _ = heard.hears(step) }
    let shown = heard.s.show(AgentMenu(options: own.map { .init(label: $0) }), command: nil)
    #expect(shown && heard.s.record.choices == own)
    #expect(heard.hears(next) == asks)
    #expect(heard.s.record.choices == (stay ? own : nil))
}

/// Its menu isn't on the screen any more, as under its transcript: the hook still waits, so Kelp's answers are there,
/// with all of the command.
@Test func withoutTheMenuKelpsAnswersAreBack() {
    var heard = HeardAsks()
    let ask = permissionHook("Bash", .obj(["command": "touch a.txt\ntouch b.txt"]))
    heard.s.hook(
        .waiting, message: Hooks.permissionAsk(ask), asker: "", allows: "touch", whole: Hooks.asksWhole(ask),
        asks: ToldAsk(ask), at: 0.5)
    let report = claudesReport("approve Bash: touch a.txt touch b.txt")
    _ = heard.s.readReports(report, Data(report.utf8))
    let command = heard.s.front?.says.whole
    #expect(command != nil && heard.s.isNamedAlone)
    let shown = heard.s.show(AgentMenu(options: own.map { .init(label: $0) }), command: command)
    #expect(shown && heard.s.record.choices == own && heard.s.record.asksWhole == command)
    let first = heard.s.show(nil, command: nil), second = heard.s.show(nil, command: nil)
    #expect(!first && second)   // a screen half drawn has none either
    let row = heard.s.record
    #expect(row.choices == nil && row.summary == "Allow touch a.txt …?")
    #expect(row.asksWhole == command && row.allowsForSession == "touch")
}

/// The dialog of `command`, with the cursor on its answer `at`, and what is reported of it.
private func dialog(_ command: String, at: Int, reported: String? = nil) -> String {
    let rows = own.enumerated().map { ($0 == at ? " ❯ " : "   ") + "\($0 + 1). \($1)" }
    return claudesReport(reported ?? "approve Bash: " + command)
        + " Bash command\n\n   \(command)\n\n Do you want to proceed?\n"
        + rows.joined(separator: "\n")
}

/// Two commands of one message. The one on the screen has the agent's own answers, and the one picked is given with its
/// keys: its hook goes without. After a yes to this time the other is asked, with its own again. One that lasts may be
/// the answer to the other too, and a No ends the turn: that isn't asked again.
@Test(arguments: [
    (0, "RET;", dialog("touch b.txt", at: 0), "Allow touch b.txt?"), (1, "ARROW;RET;", claudesReport(nil), ""),
    (2, "ARROW;ARROW;RET;", claudesReport(nil, else: "idle"), "Stopped by you")
])
func theQuestionOnTheScreenHasTheAgentsAnswers(at: Int, keys: String, then next: String, says: String) async throws {
    let chat = try await AskingChat(
        agent: Session.claudeAgent, screens: ["ready"] + (0...at).map { dialog("touch a.txt", at: $0) } + [next])
    defer { chat.w.d.stop() }
    _ = try await chat.w.c.call(SessionHook(id: chat.id, event: "working", hookName: "UserPromptSubmit", at: 1))
    chat.live.state.withLock { $0.kept.ownTurn = .runs }
    try await chat.asks("touch a.txt", at: 2)
    try await chat.asks("touch b.txt", at: 3)
    chat.live.write(Data("\r".utf8))
    try #require(try await waitFor(15) { try await chat.row()?.choices == own })
    let card = try #require(try await chat.row())
    #expect(card.summary == "Allow touch a.txt?" && card.asksWhole == nil)
    #expect(try await chat.choose(own[at], on: card))
    #expect(chat.told["touch a.txt"] == "none")
    #expect(try await waitFor(15) { chat.pressed == "RET;" + keys })
    try #require(try await waitFor(10) { try await chat.row()?.summary == says })
    if at == 0 {
        try #require(try await waitFor(15) { try await chat.row()?.choices == own })
        #expect(chat.told["touch b.txt"] == nil)
    } else {
        // The moment in which the next in line would be asked.
        chat.live.state.withLock { ($0.namesNextBy, $0.dialog.answered) = (.distantPast, nil) }
        chat.live.tick()
        #expect(try await chat.row()?.status == (at == 1 ? .working : .idle))
        #expect(try await waitFor(10) { chat.told["touch b.txt"] == (at == 1 ? nil : "none") })
    }
    let noted = chat.live.state.withLock(\.kept.permissions)
    #expect(noted.map(\.what) == ["Allow touch a.txt?"] && noted.map(\.denied) == [at == 2])
}

/// A command of several lines stands whole over the agent's own answers, in its hook's words.
@Test func theAgentsAnswersComeWithAllOfTheCommand() async throws {
    let command = "touch a.txt\ntouch b.txt", reported = "approve Bash: touch a.txt touch b.txt"
    let chat = try await AskingChat(screens: ["ready", dialog(command, at: 0, reported: reported)])
    defer { chat.w.d.stop() }
    try await chat.asks(command, at: 1)
    chat.live.write(Data("\r".utf8))
    try #require(try await waitFor(15) { try await chat.row()?.choices == own })
    #expect(try await chat.row()?.asksWhole == command)
}

/// A question is told once, whole: its words from its hook, its answers from its menu. Whichever comes first, the hook
/// or the report, waits for the rest, and the notice six seconds on changes nothing. So is the next one, once the first
/// was answered in the terminal.
@Test(arguments: [true, false]) func aQuestionIsToldOnceWithItsAnswers(hookFirst: Bool) async throws {
    let commands = ["touch a.txt", "touch b.txt"], names = commands.map { "approve Bash: " + $0 }
    let chat = try await AskingChat(
        agent: Session.claudeAgent,
        screens: ["ready"] + zip(commands, names).flatMap { [claudesReport($1), dialog($0, at: 0)] })
    defer { chat.w.d.stop() }
    chat.live.state.withLock { $0.kept.ownTurn = .runs }
    /// Its hooks come, and no report for longer than a busy Mac takes.
    func hooks() async throws {
        for (at, command) in commands.enumerated() { try await chat.asks(command, at: Double(at + 2)) }
        chat.live.state.withLock { $0.namesNextBy = .distantFuture }
    }
    if hookFirst { try await hooks() }
    for (at, name) in names.enumerated() {
        chat.live.write(Data("\r".utf8))
        try await waitFor { chat.live.state.withLock { $0.kept.named?.words == name } }
        chat.live.state.withLock { $0.dialog.since = .distantFuture }   // and no menu
        if at == 0, !hookFirst { try await hooks() }
        #expect(chat.asked.count == at)
        chat.live.write(Data("\r".utf8))
        try #require(try await waitFor(15) { chat.asked.count > at })
        let notice = JSONValue.obj(["notification_type": "permission_prompt", "message": "Claude needs your permission"]
        )
        _ = try await chat.w.c.call(
            SessionHook(
                id: chat.id, event: "waiting", notification: notice, hookName: "Notification", at: Double(at + 8)))
        chat.live.tick()
    }
    #expect(chat.asked == commands.map { (["waiting", "Allow \($0)?"] + own).joined(separator: " | ") })
}

/// One whose menu can't be read is told all the same after a moment, with Kelp's answers. What agents in the background
/// ask has none on the screen.
@Test func aQuestionWithoutItsMenuIsToldAfterAMoment() async throws {
    let chat = try await AskingChat(
        agent: Session.claudeAgent, screens: ["ready", claudesReport("approve Bash: touch a.txt")])
    defer { chat.w.d.stop() }
    chat.live.state.withLock { $0.kept.ownTurn = .runs }
    try await chat.asks("touch a.txt", at: 2)
    try await chat.asks("touch s.txt", at: 3, by: "helper")
    chat.live.write(Data("\r".utf8))
    try #require(try await waitFor(10) { chat.asked == ["waiting | Allow touch a.txt?"] })
    #expect(try await chat.choose("allow", "Allow touch a.txt?"))
    try #require(try await waitFor(10) { chat.asked.count > 1 })
    #expect(chat.asked == ["waiting | Allow touch a.txt?", "waiting | Allow touch s.txt?"])
}

/// Until it is told the row says what it said before, also as another tool of the same message starts, and nothing of a
/// question that was over by then.
@Test(arguments: ["Aa", "aA", "a"]) func theWordsOfAQuestionComeWithIt(steps: String) {
    var heard = HeardAsks(holds: true)
    for step in steps { #expect(heard.hears(step) == "-") }
    #expect(!heard.s.record.summary.isEmpty && heard.s.row.summary.isEmpty && heard.s.row.status == .working)
    if heard.s.asksOne {
        _ = heard.hears("k")
        #expect(heard.s.record.summary.isEmpty && heard.s.row.status == .working)
    }
    // The next one has a moment of its own, and its hook one to come first.
    for step in "wBb" { #expect(heard.hears(step) == "-") }
    #expect(heard.s.row.summary.isEmpty)
    let now = Date()
    for step in "wd" { _ = heard.hears(step) }
    #expect(heard.s.dialog.next.timeIntervalSince(now) >= 0.25)
}

/// A command that no card can show whole is answered in the terminal alone. Claude Code reports a long one without it.
@Test func aCommandThatCantBeShownWholeHasNoAnswers() async throws {
    let chat = try await AskingChat(screens: ["ready", dialog("touch a.txt", at: 0, reported: "permission prompt")])
    defer { chat.w.d.stop() }
    try await chat.asks(String(repeating: "touch a.txt\n", count: 800), at: 1, waits: false)
    chat.live.write(Data("\r".utf8))
    try #require(try await waitFor(10) { chat.live.state.withLock(\.isNamedAlone) })
    chat.live.state.withLock { ($0.dialog.read, $0.dialog.next) = (-1, .distantPast) }
    chat.live.readDialog()
    let row = try #require(try await chat.row())
    #expect(row.status == .waiting && row.choices == nil && row.asksWhole == nil)
    #expect(try await !chat.choose("allow", on: row))
    #expect(chat.pressed == "RET;")
}

/// Kelp's Deny ends the turn of the chat's own agent, as the No in its menu does: what else that asked is over, and
/// what waits for the turn's end is held. Words that follow it are for the turn, which goes on.
@Test(arguments: [(false, "stop"), (true, "deny")])
func denyEndsTheTurnAsTheMenusNoDoes(wordsFollow: Bool, told: String) async throws {
    let chat = try await AskingChat(agent: Session.claudeAgent)
    defer { chat.w.d.stop() }
    _ = try await chat.w.c.call(SessionHook(id: chat.id, event: "working", hookName: "UserPromptSubmit", at: 1))
    try await chat.reports(nil)
    _ = try await chat.w.c.call(SessionNext(id: chat.id, add: "Then the docs"))
    try await chat.asks("touch a.txt", at: 2)
    try await chat.asks("touch b.txt", at: 3)
    try #require(try await waitFor(10) { try await chat.row()?.status == .waiting })
    let card = try #require(try await chat.row())
    #expect(try await chat.choose("deny", on: card, wordsFollow: wordsFollow))
    guard !wordsFollow else {
        #expect(try await waitFor(10) { try await chat.row()?.summary == "Allow touch b.txt?" })
        #expect(chat.told == ["touch a.txt": told])
        return
    }
    #expect(try await waitFor(10) { chat.told == ["touch a.txt": told, "touch b.txt": "none"] })
    try await chat.reports(nil, else: "idle")
    let row = try #require(try await chat.row())
    #expect(row.status == .idle && row.summary == "Stopped by you")
    #expect(row.next == ["Then the docs"] && row.nextHeld == 1)
}

/// An agent in the background goes on without what it asked for: a No that ends a turn would end that agent. So does
/// every other program with such hooks, whose words for that Kelp doesn't know.
@Test(arguments: [(Session.claudeAgent, "helper"), ("asker", nil)] as [(String, String?)])
func denyIsNoStopForTheRest(agent: String, by helper: String?) async throws {
    let chat = try await AskingChat(agent: agent)
    defer { chat.w.d.stop() }
    _ = chat.live.subagent("helper", kind: "general-purpose", task: nil)
    try await chat.asks("touch s.txt", at: 1, by: helper)
    try await chat.asks("touch a.txt", at: 2)
    #expect(try await chat.choose("deny", on: try #require(try await chat.row())))
    #expect(chat.told == ["touch s.txt": "deny"])
    #expect(try await waitFor(10) { try await chat.row()?.summary == "Allow touch a.txt?" })
}
