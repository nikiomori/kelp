import Agents
import Core
import Foundation
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

// A chat whose agent asks about several calls at once: what Kelp hears of it, and one with a terminal and its hooks.

private let claude = AgentManifest(
    id: "claude", name: "Claude Code", command: "claude", hooks: .settingsFlag("--settings"))
/// What Claude Code's own question asks, with its answers.
let whichLimit = JSONValue.obj([
    "questions": .array([
        .obj([
            "question": "Which limit?", "header": "Limit", "multiSelect": false,
            "options": .array([.obj(["label": "Three"]), .obj(["label": "Five"])])
        ])
    ])
])
func permissionHook(_ tool: String, _ input: JSONValue) -> JSONValue {
    .obj(["notification_type": "permission_request", "tool_name": .string(tool), "tool_input": input])
}
/// What Claude Code reports of itself in its terminal: the words of the dialog that is there, or else what it does.
func claudesReport(_ words: String?, else state: String = "working") -> String {
    let dialog = words.map { "blocked:kind=permission:msg=\(Data($0.utf8).base64EncodedString())" }
    return "\u{1B}]7501;state=\(dialog ?? state):app=claude-code\u{1B}\\"
}

/// What Kelp hears of a chat with Claude Code, a letter a step, and the letter of what its row asks after it. The
/// moment in which a question's answers are looked for (`defers`) is over at once, unless it `holds`.
struct HeardAsks {
    var s = LiveSession.State(
        record: Session(cwd: "/", command: "claude", agent: "claude"), manifest: claude, logSize: 0,
        callbacks: .init(), trail: .init(history: tmp(), session: "s"))
    private var hooks = 0.0, holds: Bool

    init(holds: Bool = false) {
        self.holds = holds
        s.hook(.working)
        reads(claudesReport(nil))
        _ = s.sync()
        s.record.subagents = ["helper": ""]
    }

    /// - `A` to `D`: the hook of a command, `S`: of one that an agent in the background asks for, `F`: those of a form;
    /// - `a` to `d`, `f`: the report that names it, `x`: one that names what no hook told, `w`: that it works,
    ///   `i`: that it is idle, `e`: that the agent in the background is gone, `0`: it never reports anything;
    /// - `y`, `Y`: Allow and This Session in Kelp, `k`: Return in the terminal, `z`: the form's answers are in;
    /// - `t`: a moment later, `n`: the notice that a dialog is open, `P`: the tools of the message ran, `p`: a prompt.
    mutating func hears(_ step: Character) -> Character {
        hooks += 1
        switch step {
        case "A"..."D", "S":
            let ask = permissionHook("Bash", .obj(["command": .string("touch \(step.lowercased()).txt")]))
            s.hook(
                .waiting, message: Hooks.permissionAsk(ask), asker: step == "S" ? "helper" : "", asks: ToldAsk(ask),
                at: hooks)
        case "F":
            s.hook(.waiting, question: true, at: hooks)
            let ask = permissionHook("AskUserQuestion", whichLimit)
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
        case "0": s.kept.ownTurn = nil
        case "i": reads(claudesReport(nil, else: "idle"))
        case "e": reads("\u{1B}]7501;state=clear:id=helper\u{1B}\\")
        case "f": reads(claudesReport("answer: Which limit? (Three · Five)"))
        default: reads(claudesReport(step == "w" ? nil : "approve Bash: touch \(step).txt"))
        }
        _ = s.sync()
        guard s.record.status == .waiting else { return "-" }
        return s.record.summary.firstMatch(of: /touch (.)\.txt/)?.1.first
            ?? (s.record.summary == "Which limit?" ? "f" : "?")
    }
    private mutating func reads(_ text: String) {
        _ = s.readReports(text, Data(text.utf8))
        if !holds { s.dialog.since = .distantPast }
    }
}

/// A chat whose terminal prints what `prints` it, with the hooks of the commands it asks about, and what each was told.
struct AskingChat {
    let w: (d: Daemon, c: RPCClient, root: URL), id: String, live: LiveSession, keys = tmp().path + "-keys"
    private let answers = OSAllocatedUnfairLock<[String: String]>(initialState: [:])
    private let rows = OSAllocatedUnfairLock<[Session]>(initialState: [])
    /// What the hooks that wait were told, by command. "none" for one that was let go without an answer.
    var told: [String: String] { answers.withLock { $0 } }
    /// Every question as the app was told it, one after another: the row's words and answers.
    var asked: [String] {
        rows.withLock { $0 }.filter { $0.status == .waiting || $0.summary.contains("touch") }
            .map { ([$0.status.rawValue, $0.summary] + ($0.choices ?? [])).joined(separator: " | ") }
            .reduce(into: []) { if $0.last != $1 { $0.append($1) } }
    }
    var pressed: String? { FileManager.default.contents(atPath: keys).map { String(decoding: $0, as: UTF8.self) } }

    /// `screens`: draws the next of them at each key instead, and notes the key.
    init(agent: String = "asker", screens: [String] = []) async throws {
        let draws = """
            stty -icanon -echo; n=1; draw() { printf '\\033[2J\\033[H%s\\n' "${@:n:1}"; }; draw "$@"
            while IFS= read -rsn1 k; do
              if [ -z "$k" ]; then k=RET; fi
              if [ "$k" = $'\\033' ]; then k=E; if read -rsn2 -t 1; then k=ARROW; fi; fi
              printf '%s;' "$k" >> "$KEYS"; n=$((n + 1)); draw "$@"
            done
            """
        let script = screens.isEmpty ? "stty raw -echo; printf ready; exec cat" : draws
        w = try daemon(agents: [
            AgentManifest(
                id: agent, name: "Asker", command: "/bin/bash", args: ["-c", script, "asker"] + screens,
                env: ["KEYS": keys], hooks: .settingsFlag("--settings"))
        ])
        w.c.onNotification = { [rows] name, params in
            guard name == Session.name, let row = try? params.decode(Session.self) else { return }
            rows.withLock { $0.append(row) }
        }
        id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: agent)).id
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
    func reports(_ words: String?, else state: String = "working") async throws {
        let before = live.state.withLock(\.logSize), text = Data(claudesReport(words, else: state).utf8)
        live.write(text)
        try await waitFor { live.state.withLock(\.logSize) >= before + text.count }
    }
    func row() async throws -> Session? { try await w.c.call(SessionList()).first { $0.id == id } }
    func choose(_ answer: String, _ question: String?) async throws -> Bool {
        try await w.c.call(SessionChoose(id: id, answer: answer, question: question))
    }
    func choose(_ answer: String, on card: Session, wordsFollow: Bool? = nil) async throws -> Bool {
        var choice = SessionChoose(answer, to: card, whole: card.asksWhole)
        choice.wordsFollow = wordsFollow
        return try await w.c.call(choice)
    }
}
