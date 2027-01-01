import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// Claude Code asks about several calls of one message at once: their hooks all come at the start, and its screen shows
// one dialog after another, in an order of its own. The card asks the one on the screen, which the terminal's report
// names, and an answer goes to that one alone.

@Test(arguments: [
    // Whichever comes first, a hook or the report: the row asks what the report names, and nothing before that.
    ("ABa", "--a"), ("ABb", "--b"), ("BAa", "--a"), ("aAB", "aaa"), ("bAB", "bbb"), ("ABCc", "---c"), ("AbB", "-bb"),
    // The next one comes with the report that names it, or after a moment without one, as the first does.
    ("ABayb", "--a-b"), ("ABbya", "--b-a"), ("ABaywb", "--a--b"), ("ABayt", "--a-b"), ("ABaybyt", "--a-b--"),
    ("ABCaycyb", "---a-c-b"), ("At", "-a"), ("ABtb", "--ab"), ("ABtytyt", "--a-b--"),
    // The same command twice, asked about twice.
    ("AAaya", "--a-a"), ("AAayt", "--a-a"), ("AAayayt", "--a-a--"),
    // Answered in the terminal.
    ("ABak", "--a-"), ("ABakb", "--a-b"), ("ABawb", "--a-b"), ("ABab", "--ab"),
    // An answer for the session may be the one to the others too: they are asked again only if the screen does.
    ("ABaYt", "--a--"), ("ABaYb", "--a-b"), ("ASaYt", "--a-s"),
    // An agent in the background asks beside it. No report names that one.
    ("ASayt", "--a-s"), ("StAa", "-ssa"), ("StAayt", "-ssa-s"), ("StAyt", "-ss-a"),
    // "working" between two that stand side by side, as a busy Mac may bring it: the first comes again once it is named.
    ("ABawbya", "--a-b-a"),
    // A form beside a command, and its answers once the next is asked.
    ("AFa", "--a"), ("FAa", "--a"), ("FAayf", "--a-f"), ("FAfza", "--f-a"), ("FAfaz", "--faa"), ("AFayfzt", "--a-f--"),
    // A dialog that no hook told of, or the open question in words that Kelp doesn't know.
    ("Ax", "-x"), ("Axwt", "-x--"), ("Aax", "-ax"), ("Aaxwt", "-ax--"), ("xw", "x-"), ("xv", "xv"),
    ("xAt", "xxx"), ("xAwt", "xx--"),
    // The notice that comes six seconds on, maybe after the answer.
    ("ABan", "--aa"), ("ABayn", "--a--"), ("ABaynb", "--a--b"), ("Aayn", "-a--"), ("xn", "xx"), ("nAa", "??a"),
    // Their tools ran, or the next prompt went in: nothing is asked, whoever answered.
    ("ABaP", "--a-"), ("ABaPt", "--a--"), ("ASaPt", "--a-s"), ("ABapt", "--a--"), ("ABapCt", "--a--c"),
    // Esc or a No in the terminal, or anywhere else, and an agent in the background that is stopped: no hook says so.
    ("Aai", "-a-"), ("ABait", "--a--"), ("StAet", "-ss-a"), ("ASayet", "--a---"), ("ASae", "--aa"),
    // An agent that never reports: one after another, as their hooks came.
    ("0AByy", "-aab-"), ("0ABkk", "-aab-")
])
func theRowAsksWhatIsOnTheScreen(steps: String, asks: String) {
    var heard = HeardAsks()
    #expect(String(steps.map { heard.hears($0) }) == asks)
}

/// A key answers what is on the screen, so it is pressed for the row's question only where the report names that one
/// and no other that is open, or where one alone is open and the agent reports nothing. The agent's own answers are
/// read off the screen in the first case only.
@Test(arguments: [
    ("At", true, false), ("ABt", false, false), ("Aa", true, true), ("ABa", true, true), ("ABb", true, true),
    ("AAa", false, false), ("Ax", false, false), ("ABx", false, false), ("ABay", false, false),
    ("ASayt", false, false), ("Aaw", false, false), ("x", true, false), ("bA", false, false)
])
func aKeyIsPressedOnlyForWhatTheReportNames(steps: String, taken: Bool, own: Bool) {
    var heard = HeardAsks()
    for step in steps { _ = heard.hears(step) }
    #expect(heard.s.takesKeys == taken && heard.s.isNamedAlone == own)
}

/// The same command asked about twice: once the first went from the screen, an answer is for the second.
@Test func theSecondOfTwoAlikeIsAskedNext() {
    var heard = HeardAsks()
    for step in "AAawa" { _ = heard.hears(step) }
    #expect(heard.s.front?.at == 2)
}

/// An answer on its way, in keys or as a click, is for what was asked as it was given (`menuID`). It is good for
/// nothing once the screen has another dialog, or none.
@Test(arguments: [
    ("ABa", "b", false), ("ABa", "w", false), ("0AB", "y", false), ("x", "v", false), ("x", "a", false),
    ("At", "a", true), ("At", "B", true), ("ABa", "a", true), ("ABa", "n", true)
])
func anAnswerIsForWhatWasAskedAsItWasGiven(before: String, then next: Character, holds: Bool) {
    var heard = HeardAsks()
    for step in before { _ = heard.hears(step) }
    let given = heard.s.menuID
    _ = heard.hears(next)
    #expect((heard.s.menuID == given) == holds)
}

/// What the report said first is its hook's question once that comes, with Kelp's answers, and it ends with it.
@Test func aHookTakesOverWhatTheReportSaid() {
    var heard = HeardAsks()
    for step in "aA" { _ = heard.hears(step) }
    #expect(heard.s.kept.reportAsked == nil && heard.s.asked)
    _ = heard.hears("y")
    #expect(!heard.s.asked)
}

/// The row's answers, and all of a command it cuts, are those of the question it asks, back and forth.
@Test func everyQuestionBringsItsOwnWords() {
    var heard = HeardAsks()
    let first = permissionHook("Bash", .obj(["command": "touch a.txt\ntouch b.txt"]))
    heard.s.hook(
        .waiting, message: Hooks.permissionAsk(first), asker: "", allows: "Yes, for this session",
        whole: Hooks.asksWhole(first), asks: ToldAsk(first), at: 0.5)
    for step in "tF" { _ = heard.hears(step) }
    func row() -> [String?] {
        let row = heard.s.record
        return [row.summary, row.asksWhole, row.allowsForSession, row.choices?.joined(separator: ", ")]
    }
    let command = ["Allow touch a.txt …?", "touch a.txt\ntouch b.txt", "Yes, for this session", nil]
    #expect(row() == command)
    _ = heard.hears("f")
    #expect(row() == ["Which limit?", nil, nil, "Three, Five"] && heard.s.record.questions?.count == 1)
    _ = heard.hears("z")
    _ = heard.hears("t")
    #expect(row() == command)
}

/// The open questions go over an update of Kelp, with the one that is on the screen. A hook that says again what it told
/// the kelpd before tells nothing new.
@Test func openQuestionsGoOverAnUpdate() throws {
    var old = HeardAsks(), new = HeardAsks()
    for step in "ABb" { _ = old.hears(step) }
    new.s.kept = try JSONDecoder().decode(LiveSession.Kept.self, from: JSONEncoder().encode(old.s.kept))
    new.s.record = old.s.record
    new.s.detector.adopted(.waiting, screen: "", hooked: true)
    #expect(new.s.front?.told == old.s.front?.told && new.s.takesKeys)
    let last = try #require(old.s.front)
    new.s.hook(.waiting, message: last.says.summary, asker: "", asks: last.told, at: last.at)
    #expect(new.s.kept.open.count == 2)
    #expect(new.hears("y") == "-" && new.hears("a") == "a")
}

// MARK: - The answer's way

/// Allow goes to the hook of the command on the card, whichever came last, and never to one that isn't on it any more.
@Test func anAnswerGoesToTheQuestionOnTheCard() async throws {
    let chat = try await AskingChat()
    defer { chat.w.d.stop() }
    try await chat.asks("touch a.txt", at: 1)
    try await chat.asks("touch b.txt", at: 2)
    #expect(try await chat.row()?.summary == "Allow touch a.txt?")
    try await chat.reports("approve Bash: touch b.txt")
    #expect(try await waitFor { try await chat.row()?.summary == "Allow touch b.txt?" })   // once its menu was looked for
    #expect(try await !chat.choose("allow", "Allow touch a.txt?"))
    #expect(chat.told.isEmpty)
    #expect(try await chat.choose("allow", "Allow touch b.txt?"))
    #expect(try await !chat.choose("allow", "Allow touch b.txt?"))   // a second click
    #expect(chat.told == ["touch b.txt": "allow"])
    try await chat.reports("approve Bash: touch a.txt")
    #expect(try await waitFor { try await chat.row()?.summary == "Allow touch a.txt?" })
    #expect(try await chat.choose("deny", "Allow touch a.txt?"))
    #expect(chat.told == ["touch b.txt": "allow", "touch a.txt": "deny"])
    let noted = chat.live.state.withLock(\.kept.permissions)
    #expect(noted.map(\.what) == ["Allow touch b.txt?", "Allow touch a.txt?"] && noted.map(\.denied) == [false, true])
}

/// Two in a row may ask in the same words. What was given to the first one's card, a second click or one that came late,
/// isn't for the next.
@Test(arguments: ["allow", "deny", "session", "Yes"])
func anAnswerToOneIsNotForTheNextInTheSameWords(answer: String) async throws {
    let chat = try await AskingChat()
    defer { chat.w.d.stop() }
    var cards: [Session] = []
    for at in [1.0, 2] {
        try await chat.asks("touch a.txt", at: at)
        let card = try #require(try await chat.row())
        for old in cards { #expect(try await !chat.choose(answer, on: old)) }
        #expect(try await chat.row()?.status == .waiting && card.summary == "Allow touch a.txt?")
        #expect(try await chat.choose(answer == "Yes" ? "allow" : answer, on: card))
        cards.append(card)
    }
    #expect(Set(cards.map(\.questionId)).count == 2 && cards.allSatisfy { $0.questionId != nil })
    #expect(try await chat.row()?.questionId == nil)
}

/// The hook whose question was answered in the terminal goes without an answer, also when it comes only then. The other
/// waits on, and its question is asked a moment later, though no report names it.
@Test func aHookGoesWithItsQuestion() async throws {
    let chat = try await AskingChat()
    defer { chat.w.d.stop() }
    try await chat.asks("touch a.txt", at: 1)
    try await chat.asks("touch b.txt", at: 2)
    try await chat.reports("approve Bash: touch a.txt")
    chat.live.userInput(Data("\r".utf8))
    try await waitFor { chat.told == ["touch a.txt": "none"] }
    chat.waits("late", at: 1)
    #expect(chat.told["late"] == "none")
    try await waitFor { try await chat.row()?.summary == "Allow touch b.txt?" }
    #expect(try await chat.choose("allow", "Allow touch b.txt?"))
    #expect(chat.told == ["touch a.txt": "none", "late": "none", "touch b.txt": "allow"])
}

/// The notice of one dialog doesn't make another's hook old, which is heard after it. Qwen Code sends one for each of
/// several, and the third was asked nowhere.
@Test func aNoticeLeavesTheOtherQuestionsOpen() async throws {
    let chat = try await AskingChat()
    defer { chat.w.d.stop() }
    try await chat.asks("touch a.txt", at: 10)
    _ = try await chat.w.c.call(SessionHook(id: chat.id, event: "waiting", hookName: "Notification", at: 30))
    try await chat.asks("touch b.txt", at: 20)
    #expect(chat.live.state.withLock(\.kept.open.count) == 2)
}

/// `kelp agents` and an older page on the phone answer without saying what: that is for the only question there is.
@Test func anAnswerThatDoesntSayWhatToIsForTheOnlyQuestion() async throws {
    let chat = try await AskingChat()
    defer { chat.w.d.stop() }
    try await chat.asks("touch a.txt", at: 1)
    try await chat.asks("touch b.txt", at: 2)
    await #expect(throws: RPCError.self) { try await chat.choose("allow", nil) }
    #expect(chat.told.isEmpty)
    #expect(try await chat.choose("allow", "Allow touch a.txt?"))
    try await waitFor { try await chat.row()?.summary == "Allow touch b.txt?" }
    #expect(try await chat.choose("allow", nil))
    #expect(chat.told == ["touch a.txt": "allow", "touch b.txt": "allow"])
}

/// Words typed on the phone answer what its page showed, if that is still asked: a permission with a No, after which
/// they come next in the same turn, and the agent's own question in the user's words. A question that the page didn't
/// show has no answer in them: it showed none (""), as one came while they were on their way, or another. Then they
/// wait. A page from before doesn't say which it showed.
@Test(arguments: ["", "another", "this", nil] as [String?], [true, false])
func wordsFromThePhoneAnswerOnlyWhatItsPageShowed(shown: String?, isForm: Bool) async throws {
    let chat = try await AskingChat(agent: Session.claudeAgent), words = "Use a folder"
    defer { chat.w.d.stop() }
    if isForm {
        let ask = permissionHook("AskUserQuestion", whichLimit)
        _ = try await chat.w.c.call(
            SessionHook(id: chat.id, event: "waiting", notification: ask, hookName: "PermissionRequest", at: 1))
        chat.waits("limit", at: 1)
    } else {
        for (at, name) in ["a", "b"].enumerated() { try await chat.asks("touch \(name).txt", at: Double(at + 1)) }
    }
    let row = try #require(try await chat.row()), id = shown == "this" ? row.questionId : shown
    let sent = ["text": words, "questionId": id].compactMapValues { $0.map(JSONValue.string) }
    let asked = PhoneBridge.Ask(n: 1, method: "POST", path: "agents/\(chat.id)/reply", body: .object(sent))
    #expect(await chat.w.d.sessions.phone.answer(asked, from: "phone").status == 204)
    let answers = shown == nil || shown == "this", waiting = chat.live.state.withLock(\.pendingPrompts).map(\.text)
    if isForm {
        #expect(answers == (chat.told["limit"]?.contains(words) == true) && waiting == (answers ? [] : [words]))
    } else {
        #expect(chat.told == (answers ? ["touch a.txt": "deny"] : [:]) && waiting == [words])
        #expect(try await waitFor(10) { try await chat.row()?.summary == "Allow touch \(answers ? "b" : "a").txt?" })
    }
}

/// Its hook is gone (after ten minutes, or with the kelpd it waited on): Allow is a key then, and only where the report
/// says that the dialog on the screen is this one.
@Test(arguments: [
    ("touch a.txt", "approve Bash: touch a.txt", "RET;"), ("touch a.txt", "approve Bash: touch x.txt", nil),
    ("touch a.txt", "approve Bash: touch b.txt", nil)
])
func withoutItsHookAKeyAnswers(asked: String, reported: String, pressed: String?) async throws {
    let chat = try await AskingChat(screens: ["Do you want to proceed?\n❯ 1. Yes\n  2. No\nready"])
    defer { chat.w.d.stop() }
    try await chat.asks(asked, at: 1, waits: false)
    try await chat.asks("touch b.txt", at: 2, waits: false)
    let report = claudesReport(reported)
    chat.live.state.withLock { _ = $0.readReports(report, Data(report.utf8)) }
    #expect(try await chat.choose("allow", "Allow \(asked)?") == (pressed != nil))
    if pressed != nil { try await waitFor(10) { chat.pressed == pressed } } else { #expect(chat.pressed == nil) }
}

/// The agent's own question is told whole as its tool starts, and its permission's hook says it again: that is the same
/// one. What the agent said before is the row's only until then.
@Test func theAgentsOwnQuestionKeepsItsWords() async throws {
    let chat = try await AskingChat()
    defer { chat.w.d.stop() }
    func hears(_ hook: String, at: Double) async throws -> Session? {
        let said = JSONValue.obj([
            "hook_event_name": .string(hook), "tool_name": "AskUserQuestion", "tool_input": whichLimit
        ])
        let words = SessionHook.notification(of: said)
        _ = try await chat.w.c.call(
            SessionHook(id: chat.id, event: "waiting", notification: words, hookName: hook, at: at))
        _ = try await chat.w.c.call(SessionAnnotate(id: chat.id, summary: "I read the queue", ifStatus: "waiting"))
        return try await chat.row()
    }
    #expect(try await hears("Notification", at: 1)?.summary == "I read the queue")
    let first = try #require(try await hears("PreToolUse", at: 2))
    #expect(first.summary == "Which limit?" && first.choices == ["Three", "Five"] && first.questions?.count == 1)
    #expect(chat.live.state.withLock { $0.front?.told }?.isForm == true)
    var again = try #require(try await hears("PermissionRequest", at: 3))
    again.revision = first.revision
    #expect(again == first)
}

/// A question of Kelp's own stands over the agent's, whose words are back once that one is answered.
@Test func theAgentsQuestionComesBackAfterKelps() async throws {
    let chat = try await AskingChat()
    defer { chat.w.d.stop() }
    try await chat.asks("touch a.txt", at: 1)
    let permissions = chat.w.d.sessions.permissions, live = chat.live, card = try #require(try await chat.row())
    let own = Task { await permissions.waitForKelp(live, question: "Allow the change?", within: 20) }
    try await waitFor { try await chat.row()?.summary == "Allow the change?" }
    #expect(try await !chat.choose("allow", on: card))
    #expect(try await chat.choose("allow", on: try #require(try await chat.row())))
    #expect(await own.value == "allow")
    try await waitFor { try await chat.row()?.summary == "Allow touch a.txt?" }
    #expect(chat.told.isEmpty)
    #expect(try await chat.choose("deny", "Allow touch a.txt?"))
    #expect(chat.told == ["touch a.txt": "deny"])
}

/// What an agent in the background asked goes with it, and its hook too, also where the row doesn't have that agent.
@Test(arguments: [true, false]) func aQuestionGoesWithTheAgentThatAskedIt(onTheRow: Bool) async throws {
    let chat = try await AskingChat()
    defer { chat.w.d.stop() }
    if onTheRow { _ = chat.live.subagent("helper", kind: "general-purpose", task: nil) }
    try await chat.asks("touch s.txt", at: 1, by: "helper")
    #expect(try await chat.row()?.summary == "Allow touch s.txt?")
    _ = chat.live.subagent("helper", kind: nil, task: nil)
    try await waitFor { chat.told == ["touch s.txt": "none"] }
    #expect(try await chat.row()?.status == .working)
}
