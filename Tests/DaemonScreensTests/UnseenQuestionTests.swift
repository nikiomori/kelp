import Core
import Foundation
import Testing

@testable import Agents
@testable import Daemon
@testable import DaemonTestKit

// What only the agent's terminal can answer: a question whose menu isn't on the screen, of an agent that is answered in
// its menu, and several at once on a host. The row says who asks what, and no button of Kelp's stands under it that
// would do nothing.

private let codex = AgentManifest(id: "codex", name: "Codex", command: "codex", hooks: .codexConfig)
private let qwen = AgentManifest(
    id: "qwen-code", name: "Qwen Code", command: "qwen", hooks: .settingsFile(env: "KELP_TEST_HOOKS", replaces: nil))

/// What Kelp hears of a chat with such an agent, a letter a step, and what its row asks after it.
private struct HeardMenus {
    var s: LiveSession.State
    private var hooks = 0.0, last: (card: Character, id: String?) = ("-", nil)

    init(_ agent: AgentManifest) {
        s = LiveSession.State(
            record: Session(cwd: "/", command: agent.command, agent: agent.id), manifest: agent, logSize: 0,
            callbacks: .init(), trail: .init(history: tmp(), session: "s"))
        s.hook(.working)
        reports("working")
        (s.record.subagents, s.record.subagentTasks) = (["helper": "explorer", "o": ""], ["helper": "Make s"])
        _ = s.sync()
    }

    /// - `A`, `B`: the hook of a command of its own, `F`: of a question of its own;
    /// - `S`, `T`: of commands that an agent it started asks for, `O`: of one that another of those does;
    /// - `N`: the notice that a dialog of the first one's is on the screen;
    /// - `a`, `b`, `s`: the menu of that command is there, `o`: none is;
    /// - `k`: the menu is answered in the terminal, or Return typed at the prompt;
    /// - `t`: the moment is over in which a menu is looked for;
    /// - `w`, `i`: it reports that it works, that it is idle, `d`: its turn is over, `e`: the agents it started are;
    /// - `x`: Esc is typed at its prompt;
    /// - `K`: a command of its own waits for an answer to Kelp's question;
    /// - `q`: nothing is heard of it for long, and its screen says that the turn was cut short.
    ///
    /// Returns the letter of the command the row asks about, a capital where only the terminal answers. "-": it works,
    /// "_": it rests, ".": it was stopped, "!": the row says what isn't asked, "=": a new card passes for the old one,
    /// or nobody is told of it.
    mutating func hears(_ step: Character) -> Character {
        hooks += 1
        switch step {
        case "A", "B", "S", "T", "O":
            let ask = permissionHook("Bash", .obj(["command": .string("touch allow/\(step.lowercased()).txt")]))
            let asker = ["S": "helper", "T": "helper", "O": "o"][step] ?? ""
            s.hook(.waiting, asker: asker, asks: ToldAsk(ask), at: hooks)
        case "F": s.hook(.waiting, question: true, asks: ToldAsk(permissionHook("AskUserQuestion", whichLimit)))
        case "x": s.stoppedByUser()
        case "N":
            s.dialogCame(for: "helper")
            s.hook(.waiting)
        case "o": for _ in 0..<2 { _ = s.show(nil, command: nil) }
        case "k":
            s.interruptArmed = (Date(), "")
            if s.answeredOne() { s.detector.override(.working) }
        case "t": s.dialog.since = s.dialog.since.map { _ in .distantPast }
        case "w", "i": reports(step == "w" ? "working" : "idle")
        case "d": s.hook(.done)
        case "K": s.kelpQuestions.append(("Change the database?", UUID()))
        case "q":
            s.ring = Data("\r\n■ Conversation interrupted - tell the model what to do differently.\r\n › \r\n".utf8)
            s.releaseStale(at: s.lastLifeUp + 5000)
        case "e":
            (s.record.subagents, s.record.subagentTasks) = (nil, nil)
            s.tool("PostToolBatch", agent: "helper")
        default:
            var menu = AgentMenu(options: ["Yes", "No"].map { .init(label: $0) })
            menu.question = "Allow touch allow/\(step).txt?"
            _ = s.show(menu, command: "touch allow/\(step).txt &&\nls")
        }
        let isTold = s.sync() != nil
        let row = s.record, named = row.summary.firstMatch(of: /allow\/(.)\.txt/)?.1.first
        guard row.status == .waiting else {
            let rests = row.status == .working ? "-" : "_" as Character
            return named != nil ? "!" : row.summary == "Stopped by you" ? "." : rests
        }
        guard let named else { return row.questionId == "" ? "!" : "?" }
        let isAnswered = row.choices != nil, card = isAnswered ? named : Character(named.uppercased())
        defer { last = (card, row.questionId) }
        // Without a menu nothing on the row may bring Allow and Deny, whatever the command says.
        if !isAnswered, row.asksPermission || row.asksWhole != nil { return "!" }
        if isAnswered == (row.questionId == "") { return "!" }
        return card != last.card && (isAnswered && row.questionId == last.id || !isTold) ? "=" : card
    }
    private mutating func reports(_ state: String) {
        let text = "\u{1B}]7501;state=\(state):app=codex\u{07}"
        _ = s.readReports(text, Data(text.utf8))
    }
}

/// The row asks once it knows how: with the menu's answers, or a moment later with the terminal alone. A menu that
/// comes or goes after that changes it. A No to Codex ends its turn and not what an agent it started asks, and a key at
/// its prompt doesn't answer that. The next question takes the row, but another of such an agent's waits its turn. Qwen
/// Code turns down what an agent asks that it runs in the background, so nobody is called until it says that a dialog
/// is there, and for whom. A No to it ends all.
@Test(
    arguments: [
        (codex, "Aa", "-a"), (codex, "Ata", "-Aa"), (codex, "Aaoa", "-aAa"), (codex, "Aakt", "-a--"),
        (codex, "Atk", "-A-"), (codex, "dSt", "__S"),
        (codex, "ASakosk", "--aaSs-"), (codex, "ASakwite", "--aaa-S."), (codex, "ASaitkq", "--a-SSS"),
        (codex, "AtK", "-A?"), (codex, "StAa", "-S-a"), (codex, "StAt", "-S-A"), (codex, "StSs", "-SSs"),
        (codex, "Sswk", "-ss-"),
        (qwen, "StA", "---"), (qwen, "SNt", "--S"), (qwen, "SNs", "--s"), (qwen, "ASaNk", "--aaa"),
        (qwen, "ABakb", "--aab"), (qwen, "SONt", "---S"), (qwen, "STNt", "---T"), (qwen, "SNsx", "--s."),
        (qwen, "SxNt", "-.??"), (qwen, "AaF", "-aa")
    ] as [(AgentManifest, String, String)])
func theRowAsksWhatItsMenuCanAnswer(agent: AgentManifest, steps: String, rows: String) {
    var heard = HeardMenus(agent)
    #expect(String(steps.map { heard.hears($0) }) == rows)
}

/// Without a menu the row says who asks what. What is written goes in where only an agent it started asks, as its own
/// prompt is free.
@Test func whoAsksWhatIsSaidWithoutAMenu() {
    var heard = HeardMenus(codex)
    for step in "At" { _ = heard.hears(step) }
    #expect(heard.s.record.summary == "Codex asks: touch allow/a.txt")
    #expect(heard.s.saysWhatItAsks && heard.s.asks)
    for step in "Sakwi" { _ = heard.hears(step) }
    #expect(heard.s.asks)   // its dialog may be about to come
    _ = heard.hears("t")
    #expect(heard.s.record.summary == "Make s asks: touch allow/s.txt")
    #expect(heard.s.saysWhatItAsks && !heard.s.asks)
    let asked = heard.s.record.questionId
    _ = heard.hears("x")
    #expect(heard.s.record.questionId == asked)
    heard.s.record.subagentTasks = ["helper": ""]
    #expect(heard.s.sync()?.summary == "explorer asks: touch allow/s.txt")
}

/// The prompt takes text while only an agent it started asks. Not in a turn of its own, or where nothing says that it
/// is over: that agent's dialog comes over the prompt then.
@Test(
    arguments: [
        ("S", .cut, false), ("S", .over, false), ("S", .runs, true), ("S", nil, true), ("A", .over, true)
    ] as [(Character, LiveSession.OwnTurn?, Bool)])
func thePromptTakesTextWhileOnlyAnotherAgentAsks(asker: Character, turn: LiveSession.OwnTurn?, waits: Bool) {
    var heard = HeardMenus(codex)
    for step in [asker, "t"] { _ = heard.hears(step) }
    heard.s.kept.ownTurn = turn
    #expect(heard.s.asks == waits)
}

/// Words sent while the agent itself asks wait over the chat's field. They go in once only what another agent asks is
/// left, and none wait for that.
@Test func wordsWaitOnlyForWhatTheAgentAsksItself() {
    var heard = HeardMenus(codex)
    for step in "ASa" { _ = heard.hears(step) }
    (heard.s.typedYet, heard.s.pendingPrompts) = (true, [("Use a folder", false, false)])
    let held = heard.s.holdForAnswer()
    #expect(held && heard.s.record.next == ["Use a folder"])
    for step in "kwit" { _ = heard.hears(step) }   // a No in its terminal
    let given = heard.s.holdForAnswer(), again = heard.s.holdForAnswer()
    #expect(given && !again && heard.s.record.next == nil && heard.s.pendingPrompts.count == 1)
}

/// Which of several questions of a host's agent is on its screen nobody says: the row has them all. The turn going on
/// ends them, and so does a stop.
@Test func severalQuestionsOnAHostAreSaidTogether() throws {
    var row = Session(cwd: "/", command: "claude", agent: "claude")
    row.tmux = "kelp_agent"
    var s = LiveSession.State(
        record: row, manifest: AgentManifest(id: "claude", name: "Claude Code", command: "claude"), logSize: 0,
        callbacks: .init(), trail: .init(history: tmp(), session: "s"))
    func asks(_ command: String) {
        let hook = JSONValue.obj(["tool_name": "Bash", "tool_input": .obj(["command": .string(command)])])
        s.apply(.init(state: "blocked", kind: "permission", hook: hook))
        _ = s.sync()
    }
    for command in ["rm -rf build", "touch allow.txt", "touch allow.txt"] { asks(command) }
    #expect(s.record.summary == "Claude Code asks: rm -rf build, touch allow.txt")
    #expect(!s.record.asksPermission && s.record.choices == nil && s.saysWhatItAsks)
    #expect(s.asksSeveral && !s.takesKeys)
    let kept = try JSONDecoder().decode(LiveSession.Kept.self, from: JSONEncoder().encode(s.kept))
    #expect(kept.hostAsks == s.kept.hostAsks)   // over an update of Kelp
    let over = s.answeredOne()   // by a key in the terminal
    #expect(!over)
    // Its screen says which one that is, where Kelp reads it (a dev container's).
    var menu = AgentMenu(options: ["Yes", "No"].map { .init(label: $0) })
    menu.question = "Allow rm -rf build?"
    _ = s.show(menu, command: nil)
    _ = s.sync()
    #expect(s.record.summary == "Allow rm -rf build?" && s.record.choices == ["Yes", "No"] && s.record.questionId != "")
    for _ in 0..<2 { _ = s.show(nil, command: nil) }
    _ = s.sync()
    #expect(s.record.summary == "Claude Code asks: rm -rf build, touch allow.txt" && !s.record.asksPermission)
    for isStop in [false, true] {
        if isStop { s.stoppedByUser() } else { s.apply(.init(state: "working")) }
        asks("ls")
        #expect(s.record.summary == "Allow ls?" && s.record.asksPermission && s.takesKeys && !s.asksSeveral)
    }
}

/// An answer to a host's agent is typed without a look at its screen, so Allow is there only for a question that is
/// certainly alone. The host says its last question again to a new connection and not those before it, a tool of Codex's
/// may be over beside an open question, and a permission may come in no words. All of that goes over an update.
/// `A`, `B`, `C`: that command is asked about; `a`, `b`, `c`: that is said again to a new connection; `p`: a permission
/// in no words; `f`: a question of its own; `w`: a tool is over; `t`: a new turn, `d`: the turn's end; `k`: a key in
/// Kelp's terminal.
@Test(
    arguments: [
        ("codex", "A", "Allow touch allow/a?", true), ("codex", "a", "Codex asks: touch allow/a", false),
        ("codex", "AB", "Codex asks: touch allow/a, touch allow/b", false),
        ("codex", "ABCc", "Codex asks: touch allow/c", false), ("codex", "ABCck", "Codex asks: touch allow/c", false),
        ("codex", "ABCcw", "", false), ("codex", "ABCcwA", "Codex asks: touch allow/a", false),
        ("codex", "ABCcwtA", "Allow touch allow/a?", true), ("codex", "ABCcdA", "Allow touch allow/a?", true),
        ("codex", "AwB", "Codex asks: touch allow/b", false), ("codex", "AkwB", "Allow touch allow/b?", true),
        ("codex", "AA", "Codex asks: touch allow/a", false),
        ("claude", "a", "Claude Code asks: touch allow/a", false), ("claude", "awB", "Allow touch allow/b?", true),
        ("claude", "ff", "Which limit?", false), ("copilot", "p", "Needs your permission", false),
        ("copilot", "pwp", "Needs your permission", false)
    ] as [(String, String, String, Bool)])
func onlyAQuestionThatIsAloneOnAHostHasAllow(agent: String, steps: String, asks: String, allows: Bool) throws {
    let names = ["codex": "Codex", "claude": "Claude Code", "copilot": "GitHub Copilot"]
    var row = Session(cwd: "/", command: agent, agent: agent)
    row.tmux = "kelp_agent"
    var s = LiveSession.State(
        record: row, manifest: AgentManifest(id: agent, name: names[agent] ?? "", command: agent), logSize: 0,
        callbacks: .init(), trail: .init(history: tmp(), session: "s"))
    for step in steps {
        let command = JSONValue.obj(["command": .string("touch allow/\(step.lowercased())")])
        let form = JSONValue.obj(["tool_name": "AskUserQuestion", "tool_input": whichLimit])
        let hook = step == "f" ? form : .obj(["tool_name": "Bash", "tool_input": command])
        let payload = try JSONEncoder().encode(hook).base64EncodedString()
        let said =
            switch step {
            case "A", "B", "C", "f": "blocked:kind=permission:hook=" + payload
            case "a", "b", "c": "blocked:kind=permission:hook=\(payload):again=1"
            case "p": "blocked:kind=permission"
            case "d": "done"
            default: "working" + (step == "t" ? ":conv=\(UUID().uuidString)" : "")
            }
        if step == "k" {
            if s.answeredOne() { s.detector.override(.working) }
        } else if case .report(let report)? = ProgramStatus.parse("state=" + said) {
            s.apply(report)
        }
        _ = s.sync()
        s.kept = try JSONDecoder().decode(LiveSession.Kept.self, from: JSONEncoder().encode(s.kept))
    }
    #expect(s.record.summary == asks)
    #expect(
        s.record.asksPermission == allows && (s.record.status != .waiting || s.takesKeys == (allows || steps == "ff")))
}

/// A question that a host's hook told is asked in a turn, though the connection is new: its page doesn't say that the
/// agent asks before it starts.
@Test func whatAHostAsksAgainIsNoStart() async throws {
    let chat = try await AskingChat(agent: Session.claudeAgent)
    defer { chat.w.d.stop() }
    for isHosts in [false, true] {
        chat.live.state.withLock { state in
            let hook = JSONValue.obj(["tool_name": "Bash", "tool_input": .obj(["command": "ls"])])
            state.apply(.init(state: "blocked", kind: "permission", hook: isHosts ? hook : nil))
            _ = state.sync()
        }
        let shown = try await chat.w.c.call(SessionConversation(id: chat.id))
        #expect((shown?.asksFirst == true) == !isHosts)
    }
}
