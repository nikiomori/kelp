import Agents
import Core
import Foundation
import Testing
import os

@testable import Daemon

// Claude Code asks about several calls of one message at once: their hooks all come at the start, and its screen shows
// one dialog after another, in an order of its own. The card asks the one on the screen, which the terminal's report
// names, and an answer goes to that one alone.

private let claude = AgentManifest(
    id: "claude", name: "Claude Code", command: "claude", hooks: .settingsFlag("--settings"))
private let form = JSONValue.obj([
    "questions": .array([
        .obj([
            "question": "Which limit?", "header": "Limit", "multiSelect": false,
            "options": .array([.obj(["label": "Three"]), .obj(["label": "Five"])])
        ])
    ])
])
private func asks(_ tool: String, _ input: JSONValue) -> JSONValue {
    .obj(["notification_type": "permission_request", "tool_name": .string(tool), "tool_input": input])
}
private func report(_ words: String?) -> String {
    let message = words.map { Data($0.utf8).base64EncodedString() }
    return message.map { "\u{1B}]7501;state=blocked:kind=permission:msg=\($0):app=claude-code\u{1B}\\" }
        ?? "\u{1B}]7501;state=working:app=claude-code\u{1B}\\"
}

/// What Kelp hears of a chat with Claude Code, a letter a step, and the letter of what its row asks after it.
private struct Heard {
    var s = LiveSession.State(
        record: Session(cwd: "/", command: "claude", agent: "claude"), manifest: claude, logSize: 0,
        callbacks: .init(), trail: .init(history: tmp(), session: "s"))
    private var hooks = 0.0

    init() {
        s.hook(.working)
        s.record.subagents = ["helper": ""]
    }

    /// - `A` to `D`: the hook of a command, `S`: of one that an agent in the background asks for, `F`: those of a form;
    /// - `a` to `d`, `f`: the report that names it, `x`: one that names what no hook told, `w`: that it works;
    /// - `y`, `Y`: Allow and This Session in Kelp, `k`: Return in the terminal, `z`: the form's answers are in;
    /// - `t`: a moment later, `n`: the notice that a dialog is open, `P`: the tools of the message ran, `p`: a prompt.
    mutating func hears(_ step: Character) -> Character {
        hooks += 1
        switch step {
        case "A"..."D", "S":
            let ask = asks("Bash", .obj(["command": .string("touch \(step.lowercased()).txt")]))
            s.hook(
                .waiting, message: Hooks.permissionAsk(ask), asker: step == "S" ? "helper" : "", asks: ToldAsk(ask),
                at: hooks)
        case "F":
            s.hook(.waiting, question: true, at: hooks)
            let ask = asks("AskUserQuestion", form)
            s.hook(
                .waiting, message: "Which limit?", asker: "", choices: ["Three", "Five"],
                questions: Hooks.questions(ask), asks: ToldAsk(ask), at: hooks + 0.5)
        case "y", "Y": s.answeredInKelp(lasts: step == "Y")
        case "k": if s.answeredOne() { s.detector.override(.working) }
        case "z": s.hook(.working, answered: true, at: hooks)
        case "n": s.hook(.waiting, message: s.record.status == .waiting ? nil : "Claude needs your permission")
        case "P": s.tool("PostToolBatch", agent: nil)
        case "p": s.hook(.working)
        case "t":
            s.namesNextBy = .distantPast
            s.askNext()
        case "f": reads(report("answer: Which limit? (Three · Five)"))
        default: reads(report(step == "w" ? nil : "approve Bash: touch \(step).txt"))
        }
        _ = s.sync()
        guard s.record.status == .waiting else { return "-" }
        return s.record.summary.firstMatch(of: /touch (.)\.txt/)?.1.first
            ?? (s.record.summary == "Which limit?" ? "f" : "?")
    }
    private mutating func reads(_ text: String) {
        _ = s.readReports(text, Data(text.utf8))
        s.dialog.since = .distantPast   // the moment its answers are looked for is over (`defers`)
    }
}

@Test(arguments: [
    // Whichever comes first, a hook or the report: the row asks what the report names.
    ("ABa", "aaa"), ("ABb", "aab"), ("BAa", "bba"), ("aAB", "aaa"), ("bAB", "bbb"), ("ABCc", "aaac"),
    // The next one comes with the report that names it, or after a moment without one.
    ("ABayb", "aaa-b"), ("ABbya", "aab-a"), ("ABaywb", "aaa--b"), ("ABayt", "aaa-b"), ("ABaybyt", "aaa-b--"),
    ("ABCaycyb", "aaaa-c-b"),
    // The same command twice, asked about twice.
    ("AAaya", "aaa-a"), ("AAayt", "aaa-a"), ("AAayayt", "aaa-a--"),
    // Answered in the terminal.
    ("ABak", "aaa-"), ("ABakb", "aaa-b"), ("ABawb", "aaa-b"), ("ABab", "aaab"),
    // An answer for the session may be the one to the others too: they are asked again only if the screen does.
    ("ABaYt", "aaa--"), ("ABaYb", "aaa-b"), ("ASaYt", "aaa-s"),
    // An agent in the background asks beside it. No report names that one.
    ("ASayt", "aaa-s"), ("SAa", "ssa"), ("SAayt", "ssa-s"), ("SAyt", "ssaa"),
    // "working" between two that stand side by side, as a busy Mac may bring it: the first comes again once it is named.
    ("ABawbya", "aaa-b-a"),
    // A form beside a command, and its answers once the next is asked.
    ("AFa", "aaa"), ("FAa", "ffa"), ("FAayf", "ffa-f"), ("FAfza", "fff-a"), ("FAfaz", "fffaa"), ("AFayfzt", "aaa-f--"),
    // A dialog that no hook told of. An open question keeps the row, unless the screen went on from it.
    ("Ax", "aa"), ("Axwt", "aa--"), ("Axkt", "aa--"), ("Aax", "aax"), ("Aaxwt", "aax--"), ("xw", "x-"), ("xv", "xv"),
    ("xAt", "xxx"), ("xAwt", "xx--"),
    // The notice that comes six seconds on, maybe after the answer.
    ("ABan", "aaaa"), ("ABayn", "aaa--"), ("ABaynb", "aaa--b"), ("Aayn", "aa--"), ("xn", "xx"), ("nA", "?a"),
    // Their tools ran, or the next prompt went in: nothing is asked, whoever answered.
    ("ABaP", "aaa-"), ("ABaPt", "aaa--"), ("ASaPt", "aaa-s"), ("ABapt", "aaa--"), ("ABapCt", "aaa--c"),
    // An agent that never reports: one after another, as their hooks came.
    ("AByy", "aab-"), ("ABkk", "aab-")
])
func theRowAsksWhatIsOnTheScreen(steps: String, asks: String) {
    var heard = Heard()
    #expect(String(steps.map { heard.hears($0) }) == asks)
}

/// A key answers what is on the screen, so it is pressed for the row's question only where the report names that one
/// and no other that is open, or where one alone is open and the agent reports nothing.
@Test(arguments: [
    ("A", true), ("AB", false), ("Aa", true), ("ABa", true), ("ABb", true), ("AAa", false), ("Ax", false),
    ("ABx", false), ("ABay", false), ("ASayt", false), ("Aaw", false), ("x", true), ("bA", false)
])
func aKeyIsPressedOnlyForWhatTheReportNames(steps: String, taken: Bool) {
    var heard = Heard()
    for step in steps { _ = heard.hears(step) }
    #expect(heard.s.takesKeys == taken)
}

/// The same command asked about twice: once the first went from the screen, an answer is for the second.
@Test func theSecondOfTwoAlikeIsAskedNext() {
    var heard = Heard()
    for step in "AAawa" { _ = heard.hears(step) }
    #expect(heard.s.front?.at == 2)
}

/// An answer on its way, in keys or as a click, is for what was asked as it was given (`menuID`). It is good for
/// nothing once the screen has another dialog, or none.
@Test(arguments: [
    ("ABa", "b", false), ("ABa", "w", false), ("AB", "y", false), ("x", "v", false), ("x", "a", false),
    ("A", "a", true), ("A", "B", true), ("ABa", "a", true), ("ABa", "n", true)
])
func anAnswerIsForWhatWasAskedAsItWasGiven(before: String, then next: Character, holds: Bool) {
    var heard = Heard()
    for step in before { _ = heard.hears(step) }
    let given = heard.s.menuID
    _ = heard.hears(next)
    #expect((heard.s.menuID == given) == holds)
}

/// What the report said first is its hook's question once that comes, with Kelp's answers, and it ends with it.
@Test func aHookTakesOverWhatTheReportSaid() {
    var heard = Heard()
    for step in "aA" { _ = heard.hears(step) }
    #expect(heard.s.kept.reportAsked == nil && heard.s.asked)
    _ = heard.hears("y")
    #expect(!heard.s.asked)
}

/// The row's answers, and all of a command it cuts, are those of the question it asks, back and forth.
@Test func everyQuestionBringsItsOwnWords() {
    var heard = Heard()
    let first = asks("Bash", .obj(["command": "touch a.txt\ntouch b.txt"]))
    heard.s.hook(
        .waiting, message: Hooks.permissionAsk(first), asker: "", allows: "Yes, for this session",
        whole: Hooks.asksWhole(first), asks: ToldAsk(first), at: 0.5)
    _ = heard.hears("F")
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
    var old = Heard(), new = Heard()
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

/// A chat whose terminal prints what `prints` it, with the hooks of the commands it asks about, and what each was told.
private struct Chat {
    let w: (d: Daemon, c: RPCClient, root: URL), id: String, live: LiveSession, keys = tmp().path + "-keys"
    private let answers = OSAllocatedUnfairLock<[String: String]>(initialState: [:])
    /// What the hooks that wait were told, by command. "none" for one that was let go without an answer.
    var told: [String: String] { answers.withLock { $0 } }
    var pressed: String? { FileManager.default.contents(atPath: keys).map { String(decoding: $0, as: UTF8.self) } }

    init(_ script: String = "stty raw -echo; printf ready; exec cat", _ screen: String = "") async throws {
        w = try daemon(agents: [
            AgentManifest(
                id: "asker", name: "Asker", command: "/bin/bash", args: ["-c", script, screen], env: ["KEYS": keys],
                hooks: .settingsFlag("--settings"))
        ])
        id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "asker")).id
        live = try #require(w.d.sessions.existing(id))
        try await waitFor { try await w.c.call(SessionRead(id: id)).contains("ready") }
    }
    /// The hook of `command` tells it, and waits for the answer unless it is gone.
    func asks(_ command: String, at: Double, by agent: String? = nil, waits: Bool = true) async throws {
        let payload = JSONValue.obj([
            "hook_event_name": "PermissionRequest", "tool_name": "Bash",
            "tool_input": .obj(["command": .string(command)])
        ])
        var hook = SessionHook(
            id: id, event: "waiting", notification: SessionHook.notification(of: payload),
            hookName: "PermissionRequest", at: at)
        hook.agentId = agent
        _ = try await w.c.call(hook)
        if waits { self.waits(command, at: at) }
    }
    func waits(_ command: String, at: Double) {
        w.d.sessions.permissions.listen(id, at: at, within: 60) { [answers] answer in
            answers.withLock { $0[command] = answer ?? "none" }
        }
    }
    func reports(_ words: String?) async throws {
        let before = live.state.withLock(\.logSize), text = Data(report(words).utf8)
        live.write(text)
        try await waitFor { live.state.withLock(\.logSize) >= before + text.count }
    }
    func row() async throws -> Session? { try await w.c.call(SessionList()).first { $0.id == id } }
    func choose(_ answer: String, _ question: String?) async throws -> Bool {
        try await w.c.call(SessionChoose(id: id, answer: answer, question: question))
    }
    func choose(_ answer: String, on card: Session) async throws -> Bool {
        try await w.c.call(SessionChoose(answer, to: card))
    }
}

/// Allow goes to the hook of the command on the card, whichever came last, and never to one that isn't on it any more.
@Test func anAnswerGoesToTheQuestionOnTheCard() async throws {
    let chat = try await Chat()
    defer { chat.w.d.stop() }
    try await chat.asks("touch a.txt", at: 1)
    try await chat.asks("touch b.txt", at: 2)
    #expect(try await chat.row()?.summary == "Allow touch a.txt?")
    try await chat.reports("approve Bash: touch b.txt")
    #expect(try await chat.row()?.summary == "Allow touch b.txt?")
    #expect(try await !chat.choose("allow", "Allow touch a.txt?"))
    #expect(chat.told.isEmpty)
    #expect(try await chat.choose("allow", "Allow touch b.txt?"))
    #expect(try await !chat.choose("allow", "Allow touch b.txt?"))   // a second click
    #expect(chat.told == ["touch b.txt": "allow"])
    try await chat.reports("approve Bash: touch a.txt")
    #expect(try await chat.row()?.summary == "Allow touch a.txt?")
    #expect(try await chat.choose("deny", "Allow touch a.txt?"))
    #expect(chat.told == ["touch b.txt": "allow", "touch a.txt": "deny"])
    let noted = chat.live.state.withLock(\.kept.permissions)
    #expect(noted.map(\.what) == ["Allow touch b.txt?", "Allow touch a.txt?"] && noted.map(\.denied) == [false, true])
}

/// Two in a row may ask in the same words. What was given to the first one's card, a second click or one that came late,
/// isn't for the next.
@Test(arguments: ["allow", "deny", "session", "Yes"])
func anAnswerToOneIsNotForTheNextInTheSameWords(answer: String) async throws {
    let chat = try await Chat()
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
    let chat = try await Chat()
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
    let chat = try await Chat()
    defer { chat.w.d.stop() }
    try await chat.asks("touch a.txt", at: 10)
    _ = try await chat.w.c.call(SessionHook(id: chat.id, event: "waiting", hookName: "Notification", at: 30))
    try await chat.asks("touch b.txt", at: 20)
    #expect(chat.live.state.withLock(\.kept.open.count) == 2)
}

/// `kelp agents` and an older page on the phone answer without saying what: that is for the only question there is.
@Test func anAnswerThatDoesntSayWhatToIsForTheOnlyQuestion() async throws {
    let chat = try await Chat()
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

/// Its hook is gone (after ten minutes, or with the kelpd it waited on): Allow is a key then, and only where the report
/// says that the dialog on the screen is this one.
@Test(arguments: [
    ("touch a.txt", "approve Bash: touch a.txt", "RET;"), ("touch a.txt", "approve Bash: touch x.txt", nil),
    ("touch a.txt", "approve Bash: touch b.txt", nil)
])
func withoutItsHookAKeyAnswers(asked: String, reported: String, pressed: String?) async throws {
    let script = """
        stty -icanon -echo; printf '%b' "$0"; printf 'Do you want to proceed?\\n❯ 1. Yes\\n  2. No\\nready'
        while IFS= read -rsn1 k; do if [ -z "$k" ]; then k=RET; fi; printf '%s;' "$k" >> "$KEYS"; done
        """
    let chat = try await Chat(script)
    defer { chat.w.d.stop() }
    try await chat.asks(asked, at: 1, waits: false)
    try await chat.asks("touch b.txt", at: 2, waits: false)
    chat.live.state.withLock { _ = $0.readReports(report(reported), Data(report(reported).utf8)) }
    #expect(try await chat.choose("allow", "Allow \(asked)?") == (pressed != nil))
    if pressed != nil { try await waitFor(10) { chat.pressed == pressed } } else { #expect(chat.pressed == nil) }
}

/// A question of Kelp's own stands over the agent's, whose words are back once that one is answered.
@Test func theAgentsQuestionComesBackAfterKelps() async throws {
    let chat = try await Chat()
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

/// What an agent in the background asked goes with it, and its hook too.
@Test func aQuestionGoesWithTheAgentThatAskedIt() async throws {
    let chat = try await Chat()
    defer { chat.w.d.stop() }
    _ = chat.live.subagent("helper", kind: "general-purpose", task: nil)
    try await chat.asks("touch s.txt", at: 1, by: "helper")
    #expect(try await chat.row()?.summary == "Allow touch s.txt?")
    _ = chat.live.subagent("helper", kind: nil, task: nil)
    try await waitFor { chat.told == ["touch s.txt": "none"] }
    #expect(try await chat.row()?.status == .working)
}
