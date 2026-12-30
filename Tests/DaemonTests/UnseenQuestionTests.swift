import Core
import Foundation
import Testing

@testable import Agents
@testable import Daemon

// What only the agent's terminal can answer: a question whose menu isn't on the screen, of an agent that is answered in
// its menu, and several at once on a host. The row says who asks what, and no button of Kelp's stands under it that
// would do nothing.

private let codex = AgentManifest(id: "codex", name: "Codex", command: "codex", hooks: .codexConfig)
private let qwen = AgentManifest(
    id: "qwen-code", name: "Qwen Code", command: "qwen", hooks: .settingsFile(env: "KELP_TEST_HOOKS", replaces: nil))

/// What Kelp hears of a chat with such an agent, a letter a step, and what its row asks after it.
private struct HeardMenus {
    var s: LiveSession.State
    private var hooks = 0.0

    init(_ agent: AgentManifest) {
        s = LiveSession.State(
            record: Session(cwd: "/", command: agent.command, agent: agent.id), manifest: agent, logSize: 0,
            callbacks: .init(), trail: .init(history: tmp(), session: "s"))
        s.hook(.working)
        reports("working")
        (s.record.subagents, s.record.subagentTasks) = (["helper": "explorer"], ["helper": "Make s"])
    }

    /// - `A`, `B`: the hook of a command of its own, `S`: of one that an agent it started asks for;
    /// - `N`: the notice that a dialog of that agent's is on the screen;
    /// - `a`, `b`, `s`: the menu of that command is there, `o`: none is;
    /// - `k`: the menu is answered in the terminal, or Return typed at the prompt;
    /// - `t`: the moment is over in which a menu is looked for;
    /// - `w`, `i`: it reports that it works, that it is idle, `e`: the agent it started is through;
    /// - `K`: a command of its own waits for an answer to Kelp's question;
    /// - `q`: nothing is heard of it for long, and its screen says that the turn was cut short.
    ///
    /// Returns the letter of the command the row asks about, a capital where only the terminal answers. "-": it works,
    /// ".": it was stopped, "!": it asks nothing and says a question all the same.
    mutating func hears(_ step: Character) -> Character {
        hooks += 1
        switch step {
        case "A", "B", "S":
            let ask = permissionHook("Bash", .obj(["command": .string("touch \(step.lowercased()).txt")]))
            s.hook(.waiting, asker: step == "S" ? "helper" : "", asks: ToldAsk(ask), at: hooks)
        case "N":
            s.dialogCame(for: "helper")
            s.hook(.waiting)
        case "o": for _ in 0..<2 { _ = s.show(nil, command: nil) }
        case "k":
            s.interruptArmed = (Date(), "")
            if s.answeredOne() { s.detector.override(.working) }
        case "t": s.dialog.since = s.dialog.since.map { _ in .distantPast }
        case "w", "i": reports(step == "w" ? "working" : "idle")
        case "K": s.kelpQuestions.append(("Change the database?", UUID()))
        case "q":
            s.ring = Data("\r\n■ Conversation interrupted - tell the model what to do differently.\r\n › \r\n".utf8)
            s.releaseStale(at: s.lastLifeUp + 5000)
        case "e":
            (s.record.subagents, s.record.subagentTasks) = (nil, nil)
            s.tool("PostToolBatch", agent: "helper")
        default:
            var menu = AgentMenu(options: ["Yes", "No"].map { .init(label: $0) })
            menu.question = "Allow touch \(step).txt?"
            _ = s.show(menu, command: nil)
        }
        _ = s.sync()
        let named = s.record.summary.firstMatch(of: /touch (.)\.txt/)?.1.first
        guard s.record.status == .waiting else {
            return named != nil ? "!" : s.record.summary == "Stopped by you" ? "." : "-"
        }
        return named.map { s.record.choices == nil ? Character($0.uppercased()) : $0 } ?? "?"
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
/// is there.
@Test(
    arguments: [
        (codex, "Aa", "-a"), (codex, "Ata", "-Aa"), (codex, "Aaoa", "-aAa"), (codex, "Aakt", "-a--"),
        (codex, "ASakosk", "--aaSs-"), (codex, "ASakwite", "--aaa-S."), (codex, "ASaitkq", "--a-SSS"),
        (codex, "AtK", "-A?"), (codex, "StAa", "-S-a"), (codex, "StAt", "-S-A"), (codex, "StSs", "-SSs"),
        (codex, "Sswk", "-ss-"),
        (qwen, "StA", "---"), (qwen, "SNt", "--S"), (qwen, "SNs", "--s"), (qwen, "ASaNk", "--aaa"),
        (qwen, "ABakb", "--aab")
    ] as [(AgentManifest, String, String)])
func theRowAsksWhatItsMenuCanAnswer(agent: AgentManifest, steps: String, rows: String) {
    var heard = HeardMenus(agent)
    #expect(String(steps.map { heard.hears($0) }) == rows)
}

/// Without a menu the row says who asks what, and not as a permission: that would have Allow and Deny. What is written
/// goes in where only an agent it started asks, as its own prompt is free.
@Test func whoAsksWhatIsSaidWithoutAMenu() {
    var heard = HeardMenus(codex)
    for step in "At" { _ = heard.hears(step) }
    #expect(heard.s.record.summary == "Codex asks: touch a.txt" && !heard.s.record.asksPermission)
    #expect(heard.s.saysWhatItAsks && heard.s.asks)
    for step in "Sakwi" { _ = heard.hears(step) }
    #expect(heard.s.asks)   // its dialog may be about to come
    _ = heard.hears("t")
    #expect(heard.s.record.summary == "Make s asks: touch s.txt" && !heard.s.record.asksPermission)
    #expect(heard.s.saysWhatItAsks && !heard.s.asks)
    let asked = heard.s.record.questionId
    heard.s.stoppedByUser()   // Esc at its prompt
    _ = heard.s.sync()
    #expect(heard.s.record.questionId == asked)
    heard.s.record.subagentTasks = nil
    _ = heard.s.sync()
    #expect(heard.s.record.summary == "explorer asks: touch s.txt")
}

/// Which of several questions of a host's agent is on its screen nobody says: the row has them all. The turn going on
/// ends them.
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
    for command in ["rm -rf build", "touch a.txt", "touch a.txt"] { asks(command) }
    #expect(s.record.summary == "Claude Code asks: rm -rf build, touch a.txt")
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
    #expect(s.record.summary == "Allow rm -rf build?" && s.record.choices == ["Yes", "No"])
    for _ in 0..<2 { _ = s.show(nil, command: nil) }
    #expect(s.record.summary == "Claude Code asks: rm -rf build, touch a.txt" && s.record.choices == nil)
    s.apply(.init(state: "working"))
    asks("ls")
    #expect(s.record.summary == "Allow ls?" && s.takesKeys && !s.asksSeveral)
}
