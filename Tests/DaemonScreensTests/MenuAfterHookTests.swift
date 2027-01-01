import Core
import Foundation
import Testing

@testable import Agents
@testable import Daemon
@testable import DaemonTestKit

// A question an agent's hook tells before its menu comes (Codex, Qwen Code): the row has the hook's words and the
// menu's answers, and an answer goes to the menu.

/// An agent with hooks that draws the next of `screens` at each key that moves it on: an answer's, an arrow, the number
/// of its row for words, and their last letter.
private func asker(_ screens: String...) -> AgentManifest {
    let script = """
        stty -icanon -echo; n=1; draw() { printf '\\033[2J\\033[H%s\\n' "${@:n:1}"; }; draw "$@"
        while IFS= read -rsn1 k; do
          if [ -z "$k" ]; then k=RET; fi
          if [ "$k" = $'\\033' ]; then k=E; if read -rsn2 -t 1; then k=ARROW; fi; fi
          printf '%s;' "$k" >> "$KEYS"
          case "$k" in RET|y|E|ARROW|3|.) n=$((n + 1)); draw "$@";; esac
        done
        """
    return AgentManifest(
        id: "asker", name: "Asker", command: "/bin/bash", args: ["-c", script, "asker"] + screens,
        env: ["KEYS": tmp().path + "-keys"], hooks: .settingsFile(env: "KELP_TEST_HOOKS", replaces: nil))
}

private func command(_ command: String, _ why: String) -> JSONValue {
    .obj(["tool_name": "Bash", "tool_input": .obj(["command": .string(command), "description": .string(why)])])
}
private func menu(_ command: String, _ why: String, before: String = "", starts: String? = nil) -> String {
    """
    \(before)
      Would you like to run the following command?

      Reason: \(why)

      $ \(command)

    › 1. Yes, proceed (y)
      2. Yes, and don't ask again for commands that start with `\(starts ?? command)` (p)
      3. No, and tell Codex what to do differently (esc)

      Press enter to confirm or esc to cancel
    """
}
private let one = ("touch notes.txt", "May I add a notes file?"), two = ("touch notes-2.txt", "And a second one?")

extension Asked {
    fileprivate func hears(
        _ hook: String, _ event: String, _ payload: JSONValue = .object([:]), at: TimeInterval? = nil,
        by agent: String? = nil
    ) async throws {
        guard case .object(var fields) = payload else { return }
        fields["hook_event_name"] = .string(hook)
        let said = JSONValue.object(fields)
        var heard = SessionHook(
            id: id, event: event, notification: SessionHook.notification(of: said), hookName: hook, at: at)
        heard.agentId = agent
        _ = try await w.c.call(heard)
    }
    /// The agent's prompt went in and it is up, so its hooks can come.
    fileprivate func working() async throws {
        prompted()
        try await hears("UserPromptSubmit", "working")
    }
}

/// The question is told once, with its menu's answers and why the agent asks, and Allow presses the menu's own key.
@Test func aToldCommandIsAnsweredInItsMenu() async throws {
    let a = try await Asked(asker(menu(one.0, one.1), "gone"))
    defer { a.w.d.stop() }
    try await a.working()
    try await a.hears("PermissionRequest", "waiting", command(one.0, one.1))
    try #require(try await waitFor(15) { !a.told.isEmpty })
    let row = try #require(a.told.first)
    #expect(row.summary == "Allow touch notes.txt?" && row.asksNote == one.1 && row.asksPermission)
    #expect(
        row.choices == [
            "Yes, proceed", "Yes, and don't ask again for commands that start with touch notes.txt",
            "No, and tell Codex what to do differently"
        ])
    #expect(row.allowsForSession == nil)   // its menu has no such answer
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "allow", question: row.summary)))
    #expect(try await waitFor(10) { a.pressed == "y;" })
    #expect(
        try await waitFor(10) {
            let now = try await a.row()
            return now?.status == .working && now?.choices == nil && now?.asksNote == nil
        })
}

/// What was allowed or denied stands in the chat, also with an answer that is the agent's own.
@Test(arguments: [("Yes, proceed", false), ("No, and tell Codex what to do differently", true)])
func itsOwnAnswerToAPermissionIsNoted(answer: String, denied: Bool) async throws {
    let a = try await Asked(asker(menu(one.0, one.1), "gone"))
    defer { a.w.d.stop() }
    try await a.working()
    try await a.hears("PermissionRequest", "waiting", command(one.0, one.1))
    try #require(try await waitFor(15) { try await a.row()?.choices?.contains(answer) == true })
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: answer, question: "Allow touch notes.txt?")))
    let noted = try #require(a.w.d.sessions.existing(a.id)).state.withLock(\.kept.permissions)
    #expect(noted.map(\.what) == ["Allow touch notes.txt?"] && noted.map(\.denied) == [denied])
}

/// A permission that comes right after a command isn't what that command asks back, though its menu is read before its
/// hook is heard: it starts at its own answer again, and words are a "No" to it and a message.
@Test func aPermissionRightAfterACommandIsTheTurns() async throws {
    let a = try await Asked(asker("Working", menu(one.0, one.1), "gone"))
    defer { a.w.d.stop() }
    try await a.working()
    _ = try await a.w.c.call(SessionSend(id: a.id, text: "/side"))
    try #require(try await waitFor(15) { try await a.row()?.choiceAt == -1 })
    try await a.hears("PermissionRequest", "waiting", command(one.0, one.1))
    try #require(
        try await waitFor(15) {
            let row = try await a.row()
            return row?.summary == "Allow touch notes.txt?" && row?.choices?.count == 3 && row?.choiceAt == nil
        })
    #expect(try await a.w.c.call(SessionAnswer(id: a.id, answers: ["Allow touch notes.txt?": ["Use the log"]])))
    #expect(try await waitFor(10) { a.pressed?.contains("RET;E;") == true })
}

/// Of two commands asked about at once, the row has the one on the screen, whichever hook came last, and an answer for
/// the other isn't taken. A "No" ends the turn, so nothing more is asked.
@Test func twoAtOnceAreAnsweredEachInItsMenu() async throws {
    let first = menu(one.0, one.1, before: "• Running \(two.0)")
    let a = try await Asked(asker(first, menu(two.0, two.1), "■ Conversation interrupted - tell the model what to do"))
    defer { a.w.d.stop() }
    try await a.working()
    try await a.hears("PermissionRequest", "waiting", command(two.0, two.1))
    try await a.hears("PermissionRequest", "waiting", command(one.0, one.1))
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 3 })
    #expect(try await a.row()?.summary == "Allow touch notes.txt?")
    #expect(try await !a.w.c.call(SessionChoose(id: a.id, answer: "allow", question: "Allow touch notes-2.txt?")))
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "allow", question: "Allow touch notes.txt?")))
    try #require(try await waitFor(15) { try await a.row()?.summary == "Allow touch notes-2.txt?" })
    #expect(try await waitFor(10) { try await a.row()?.asksNote == two.1 && a.pressed == "y;" })
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "deny", question: "Allow touch notes-2.txt?")))
    #expect(try await waitFor(10) { try await a.row()?.status == .idle && a.pressed == "y;E;" })
    #expect(try await a.row()?.summary == "Stopped by you")
}

/// Their hooks run side by side, so the second one's may be heard first. The first one's isn't old then: with that
/// dropped, its menu was taken for the second one's. Heard again, it counts once.
@Test func theHooksOfTwoAtOnceComeInAnyOrder() async throws {
    let a = try await Asked(asker(menu(one.0, one.1), menu(two.0, two.1), "gone"))
    defer { a.w.d.stop() }
    try await a.working()
    for (asked, at) in [(two, 2.0), (one, 1), (one, 1)] {
        try await a.hears("PermissionRequest", "waiting", command(asked.0, asked.1), at: at)
    }
    for asked in [one, two] {
        try #require(
            try await waitFor(15) {
                let row = try await a.row()
                return row?.summary == "Allow \(asked.0)?" && row?.choices?.count == 3
            })
        #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "allow", question: "Allow \(asked.0)?")))
    }
    #expect(try await waitFor(10) { try await a.row()?.status == .working && a.pressed == "y;y;" })
}

/// Of two commands that begin alike, longer than the row, the one answered is the one that is over.
@Test func theOneAnsweredIsOver() throws {
    var s = LiveSession.State(
        record: Session(cwd: "/", command: "codex", agent: "asker"), manifest: asker(), logSize: 0, callbacks: .init(),
        trail: .init(history: tmp(), session: "s"))
    let alike = [one.0, two.0].map { "echo " + String(repeating: "a", count: 130) + " && " + $0 }
    for long in alike {
        let hook = JSONValue.obj([
            "hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": .obj(["command": .string(long)])
        ])
        s.hook(.waiting, asker: "", asks: s.toldAsk(SessionHook.notification(of: hook)))
    }
    let told = s.kept.toldAsks
    #expect(told.map(\.whole) == alike && Set(told.map(\.question)).count == 1)
    s.dialog.menu = AgentMenu.read(menu(alike[1], "Why", starts: "echo"), told: told)
    #expect(s.dialog.menu?.command == alike[1])
    let isLast = s.answeredOne()
    #expect(!isLast && s.kept.toldAsks == [told[0]])
}

/// An answer with no key is reached with the arrows, though its question isn't among the open ones by then.
@Test func anAnswerWithNoKeyIsReachedRowByRow() async throws {
    func menu(_ at: Int) -> String {
        let rows = ["Yes, allow once", "Yes, allow always", "No, suggest changes (esc)"].enumerated()
            .map { "   \($0 == at ? "›" : " ") \($0 + 1). \($1)" }
        return " ? WriteFile Writing to notes.txt ←\n\n  1 # Notes\n\n  Apply this change?\n\n"
            + rows.joined(separator: "\n")
    }
    let a = try await Asked(asker(menu(0), menu(1), "gone"))
    defer { a.w.d.stop() }
    try await a.working()
    try await a.hears(
        "PermissionRequest", "waiting",
        .obj(["tool_name": "Write", "tool_input": .obj(["file_path": "notes.txt", "content": "# Notes"])]))
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 3 })
    let choice = SessionChoose(id: a.id, answer: "Yes, allow always", question: "Allow writing notes.txt?")
    #expect(try await a.w.c.call(choice))
    #expect(try await waitFor(10) { a.pressed == "ARROW;RET;" })
    #expect(try await waitFor(10) { try await a.row()?.status == .working })
}

/// A second question told while the first is on the screen, and the notice that comes after each, leave the first one
/// there. A "No" after which the agent says it sits at its prompt is a stop too (Qwen Code sends no Stop).
@Test func whatIsToldLaterLeavesTheMenuAlone() async throws {
    let a = try await Asked(asker(menu(one.0, one.1), "> Type your message"))
    defer { a.w.d.stop() }
    try await a.working()
    try await a.hears("PermissionRequest", "waiting", command(one.0, one.1))
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 3 })
    let asked = try #require(try await a.row())
    try await a.hears(
        "Notification", "waiting",
        .obj(["notification_type": "permission_prompt", "message": "Qwen Code needs your permission to use a tool"]))
    try await a.hears("PermissionRequest", "waiting", command(two.0, two.1))
    let now = try #require(try await a.row())
    #expect(now.summary == asked.summary && now.choices == asked.choices && now.asksNote == asked.asksNote)
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "deny", question: asked.summary)))
    try #require(try await waitFor(10) { a.pressed == "E;" })
    try await a.hears("PostToolBatch", "command")
    try await a.hears(
        "Notification", "waiting", .obj(["notification_type": "idle_prompt", "message": "Waiting for your input"]))
    #expect(try await waitFor(10) { try await a.row()?.status == .idle })
    #expect(try await a.row()?.summary == "Stopped by you")
}

/// What the agent reports of itself, one state after the other.
private func says(_ states: String) -> String {
    states.split(separator: " ").map { "\u{1B}]7501;state=\($0)\u{07}" }.joined()
}

/// Claude Code and Codex report their question beside the hook, so its answers are read off the screen. No hook says
/// that a "No" ended the turn. Their reports do, with an "idle" that no "done" came before: the screen words it by the
/// tool, and shows an older stop again after a Yes. Of others the screen says it, whatever they report: "working" after
/// a "No" too, or "idle" after every turn. The answer is given in the chat, from a notification ("deny") or with a key
/// in the terminal.
@Test(arguments: [
    ("claude", "No", "idle", "⎿ Rejected update to notes.txt", true),
    ("claude", "deny", "idle", "⎿ Rejected write to notes.txt", true),
    ("claude", "3", "idle", "⎿ Rejected update to notes.txt", true),
    ("claude", "Yes", "working", "⎿ Interrupted · What should Claude do instead?", false),
    ("codex", "No", "working idle", "✗ You canceled the request to run touch notes.txt", true),
    ("codex", "Yes", "working", "■ Conversation interrupted", false),
    ("codex", "Yes", "working done idle", "■ Conversation interrupted", false),
    ("asker", "No", "working", "■ Conversation interrupted", true),
    ("asker", "Yes", "working idle", "Wrote notes.txt", false)
])
func aNoInItsMenuEndsTheTurnAndAYesDoesnt(
    agent: String, answer: String, report: String, screen: String, ends: Bool
) async throws {
    let keys = ["3": "3;", "Yes": "RET;"][answer] ?? "ARROW;ARROW;RET;"
    let menus = keys.split(separator: ";").indices.map { at in
        let answers = ["1. Yes", "2. Yes, and don’t ask again for: touch *", "3. No"].enumerated()
        return claudesReport("approve Bash: " + one.0)
            + " Bash command\n\n   touch notes.txt\n\n Do you want to proceed?\n"
            + answers.map { ($0 == at ? " ❯ " : "   ") + $1 }.joined(separator: "\n")
    }
    var asks = asker(says("working") + "ready")
    (asks.id, asks.hooks) = (agent, .settingsFlag("--settings"))
    asks.args += menus + [says(report) + screen]
    let a = try await Asked(asks)
    defer { a.w.d.stop() }
    try await a.working()
    let chat = try #require(a.w.d.sessions.existing(a.id))
    chat.write(Data("\r".utf8))
    try #require(try await waitFor(10) { try await a.row()?.status == .waiting })
    try await a.hears("PermissionRequest", "waiting", command(one.0, one.1))
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 3 })
    if answer == "3" {
        _ = try await a.w.c.call(SessionWrite(id: a.id, base64: Data(answer.utf8).base64EncodedString()))
    } else {
        let asked = try #require(try await a.row())
        #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: answer, question: asked.summary)))
    }
    if ends {
        #expect(try await waitFor(10) { try await a.row()?.status == .idle })
        #expect(try await a.row()?.summary == "Stopped by you")
    } else {
        try #require(
            try await waitFor(10) { chat.state.withLock { $0.interruptArmed?.seen.contains(screen) == true } })
        chat.tick()
        #expect(try await a.row()?.status == .working)
    }
    #expect(a.pressed == "RET;" + keys)
}

/// Words in place of an answer to Codex's own question go in though an agent that it started asks too: the No ended its
/// turn, and its prompt is free. What that agent asks stays on the row, for the terminal to answer. Stop presses
/// nothing then: Esc would take Codex back into what was said.
@Test func wordsGoInWhileAnAgentItStartedAsks() async throws {
    var codex = asker(says("working") + menu(one.0, one.1), says("working idle") + "› Ask Codex to do anything")
    (codex.id, codex.hooks) = (Session.codexAgent, .codexConfig)
    codex.args += CodexHooks.args   // as if it agreed on Kelp's hooks
    let a = try await Asked(codex)
    defer { a.w.d.stop() }
    try await a.working()
    let chat = try #require(a.w.d.sessions.existing(a.id))
    _ = chat.subagent("helper", kind: "", task: "Add the second")
    try await a.hears("PermissionRequest", "waiting", command(two.0, two.1), at: 2, by: "helper")
    try await a.hears("PermissionRequest", "waiting", command(one.0, one.1), at: 3)
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 3 })
    let card = try #require(try await a.row())
    var no = SessionChoose("deny", to: card)
    no.wordsFollow = true
    #expect(try await a.w.c.call(no))
    _ = try await a.w.c.call(SessionSend(id: a.id, text: "Use a folder"))
    #expect(try await waitFor(15) { a.pressed?.replacing(";", with: "") == "EUse a folderRET" })
    let row = try #require(try await a.row())
    #expect(row.status == .waiting && row.summary == "Add the second asks: \(two.0)" && row.choices == nil)
    #expect(row.next == nil)
    _ = try await a.w.c.call(SessionStop(id: a.id))
    _ = try await a.w.c.call(SessionSend(id: a.id, text: "And a date"))
    #expect(try await waitFor(15) { a.pressed?.replacing(";", with: "") == "EUse a folderRETAnd a dateRET" })
}

/// What an agent that Qwen Code started asks is told once a notice says that its dialog is there. Of one that it runs
/// in the background no notice comes, as it turns that down by itself.
@Test func whatAnAgentItStartedAsksWaitsForTheNoticeOfItsDialog() async throws {
    let a = try await Asked(asker("busy", menu(one.0, one.1)))
    defer { a.w.d.stop() }
    try await a.working()
    let chat = try #require(a.w.d.sessions.existing(a.id))
    for (at, (asked, who)) in [(two, "helper"), (one, "helper"), (two, "another")].enumerated() {
        let at = 2 + Double(at) / 2
        try await a.hears("PermissionRequest", "waiting", command(asked.0, asked.1), at: at, by: who)
    }
    #expect(chat.state.withLock { $0.dialog.since } == nil)   // nothing is about to be told
    #expect(try await a.row()?.status == .working && a.told.isEmpty)
    chat.write(Data("\r".utf8))
    try await a.hears(
        "Notification", "waiting", .obj(["notification_type": "permission_prompt", "message": "Permission needed"]),
        at: 4, by: "helper")
    try #require(try await waitFor(15) { !a.told.isEmpty })
    #expect(a.told.first?.summary == "Allow touch notes.txt?" && a.told.first?.choices?.count == 3)
}

/// A report that comes late ends no turn by itself. Stop does then: its key means nothing to an agent at rest.
@Test func stopEndsTheTurnOfAnAgentAtRest() async throws {
    var claude = asker("ready", says("working idle") + "at its prompt", "still there")
    (claude.id, claude.hooks) = ("claude", .settingsFlag("--settings"))
    let a = try await Asked(claude)
    defer { a.w.d.stop() }
    try await a.working()
    let chat = try #require(a.w.d.sessions.existing(a.id))
    chat.write(Data("\r".utf8))
    try #require(try await waitFor(10) { chat.state.withLock { $0.kept.ownTurn == .cut } })
    #expect(try await a.row()?.status == .working)
    _ = try await a.w.c.call(SessionStop(id: a.id))
    #expect(try await waitFor(10) { try await a.row()?.status == .idle })
    #expect(try await a.row()?.summary == "Stopped by you")
}

/// Before its first turn an agent rests after an answer too, whether it trusts the folder. That stops nothing.
@Test func anAnswerBeforeTheFirstTurnIsNoStop() async throws {
    var claude = asker(
        says("blocked:kind=permission") + "Do you trust this folder?\n ❯ 1. Yes\n   2. No", says("idle") + "ready")
    (claude.id, claude.hooks) = ("claude", .settingsFlag("--settings"))
    let a = try await Asked(claude)
    defer { a.w.d.stop() }
    try #require(try await waitFor(10) { try await a.row()?.status == .waiting })
    _ = try await a.w.c.call(SessionWrite(id: a.id, base64: Data("\r".utf8).base64EncodedString()))
    let chat = try #require(a.w.d.sessions.existing(a.id))
    try #require(try await waitFor(10) { chat.state.withLock { $0.interruptArmed != nil && $0.kept.ownTurn == .over } })
    chat.tick()
    #expect(try await a.row()?.status == .idle)
    #expect(try await a.row()?.summary != "Stopped by you")
}

private func form(_ tool: String) -> JSONValue {
    func question(_ words: String, _ options: [(String, String)]) -> JSONValue {
        .obj([
            "question": .string(words),
            "options": .array(options.map { .obj(["label": .string($0.0), "description": .string($0.1)]) })
        ])
    }
    return SessionHook.inClaudesWords(
        .obj([
            "hook_event_name": "PermissionRequest", "tool_name": .string(tool),
            "tool_input": .obj([
                "questions": .array([
                    question("Which limit?", [("Three", "As the server allows"), ("Five", "Faster")]),
                    question("What goes in the notes?", [("The cause", ""), ("The fix", "")])
                ])
            ])
        ]))
}

private let pages = [
    " ▸ Limit   Notes  Submit\n\n Which limit?\n\n ❯ 1. Three\n      As the server allows\n   2. Five\n      Faster\n   3. Type something...",
    " Limit ✓ ▸ Notes  Submit\n\n What goes in the notes?\n\n ❯ 1. The cause\n   2. The fix\n   3. Type something..."
]

extension Asked {
    /// Qwen Code's hooks for a form of its own questions.
    fileprivate func hearsAForm() async throws {
        let asked = form("ask_user_question")
        try await hears("PreToolUse", "waiting", asked)
        try await hears("PreToolUse", "command", asked)
        try await hears("PermissionRequest", "waiting", asked)
    }
}

/// A form is asked page by page, each with its own answers in the hook's words. Its tool's end is the form's. What is
/// sent meanwhile stays over the chat's field from page to page.
@Test func aFormIsAskedPageByPage() async throws {
    let a = try await Asked(asker(pages[0], pages[1], "gone"))
    defer { a.w.d.stop() }
    try await a.working()
    try await a.hearsAForm()
    try #require(try await waitFor(15) { try await a.row()?.choices == ["Three", "Five"] })
    #expect(try await a.row()?.summary == "Which limit?")
    #expect(try await a.row()?.choiceNotes == ["As the server allows", "Faster"])
    _ = try await a.w.c.call(SessionSend(id: a.id, text: "And this"))
    try #require(try await waitFor(10) { try await a.row()?.next == ["And this"] })
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "Three", question: "Which limit?")))
    var stays = true
    try #require(
        try await waitFor(15) {
            let row = try await a.row()
            stays = stays && row?.next == ["And this"]
            return row?.choices == ["The cause", "The fix"]
        })
    #expect(stays)
    #expect(try await a.row()?.summary == "What goes in the notes?" && a.pressed == "RET;")
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "The cause", question: "What goes in the notes?")))
    try #require(try await waitFor(10) { a.pressed == "RET;RET;" })
    try await a.hears("PostToolUse", "working", form("ask_user_question"))
    #expect(try await waitFor(10) { try await a.row()?.status == .working })
    #expect(try await a.row()?.choices == nil)
    #expect(try await waitFor(10) { try await a.row()?.next == nil })
}

/// Words of the user's own are typed into the page's row for them and sent, though the form is still open: as soon as
/// they show there, also a path, which goes between two spaces (`AgentManifest.spaced`).
@Test(arguments: [("At most four.", "At most four."), ("/tmp/four.", " /tmp/four. ")])
func ownWordsAnswerAPage(words: String, typed: String) async throws {
    func typing(_ words: String) -> String {
        pages[0].replacing("❯ 1.", with: "  1.").replacing("  3. Type something...", with: "❯ 3. > \(words)")
    }
    let start = "\u{1B}[?2004h" + pages[0]   // it takes pastes, as the real ones do
    let a = try await Asked(asker(start, typing("Type something..."), typing(words), pages[1]))
    defer { a.w.d.stop() }
    try await a.working()
    try await a.hearsAForm()
    try #require(try await waitFor(15) { try await a.row()?.choices == ["Three", "Five"] })
    #expect(try await a.w.c.call(SessionAnswer(id: a.id, answers: ["Which limit?": [words]])))
    #expect(try await waitFor(10) { a.pressed?.replacing(";", with: "").hasPrefix("3" + typed) == true })
    let shown = Date()
    #expect(try await waitFor(10) { a.pressed?.replacing(";", with: "") == "3\(typed)RET" })
    #expect(Date().timeIntervalSince(shown) < 2 * testSlowness, "it waits 3 s for words it doesn't find")
    #expect(try await waitFor(15) { try await a.row()?.choices == ["The cause", "The fix"] })
}

/// Words for a plan go in after its question's "No". Its turn was over, so nothing is noted as denied.
@Test func wordsForAPlanDenyNothing() async throws {
    func plan(_ at: Int) -> String {
        "  Implement this plan?\n\n"
            + ["Yes, implement this plan", "No, stay in Plan mode"].enumerated()
            .map { "\($0 == at ? "›" : " ") \($0 + 1). \($1)" }.joined(separator: "\n")
            + "\n\n  enter select · esc back"
    }
    let a = try await Asked(asker("ready", plan(0), plan(1), "› Ask Codex to do anything"))
    defer { a.w.d.stop() }
    try await a.working()
    try await a.hears("Stop", "done")
    let live = try #require(a.w.d.sessions.existing(a.id))
    live.write(Data("y".utf8))
    try #require(try await waitFor(15) { try await a.row()?.summary == "Implement this plan?" })
    let answers = ["Implement this plan?": ["Make it shorter."]]
    #expect(try await a.w.c.call(SessionAnswer(id: a.id, answers: answers)))
    #expect(try await waitFor(15) { a.pressed?.replacing(";", with: "") == "yARROWRETMake it shorter.RET" })
    #expect(live.state.withLock { $0.kept.permissions.isEmpty })
}

/// Between two pages the row doesn't say that something is asked which nobody knows yet.
@Test func theNextPageIsWaitedFor() throws {
    var s = LiveSession.State(
        record: Session(cwd: "/", command: "qwen", agent: "asker"), manifest: asker(), logSize: 0, callbacks: .init(),
        trail: .init(history: tmp(), session: "s"))
    s.hook(.waiting, question: true, asks: s.toldAsk(SessionHook.notification(of: form("ask_user_question"))))
    let menu = try #require(AgentMenu.read(pages[0], told: s.kept.toldAsks))
    s.dialog.since = Date(timeIntervalSinceNow: -5)
    let none = s.defers(.waiting)
    s.dialog.since = Date(timeIntervalSinceNow: -5)
    s.dialog.answered = (menu, Date())
    let next = s.defers(.waiting)
    #expect(!none && next, "only a menu of its, answered, has one after it")
}

/// Codex says only that it asks, once for all its questions, and their tool told what.
@Test func codexsQuestionIsInItsToolsWords() async throws {
    let page = """
        \u{1B}]7501;state=blocked:app=codex:kind=question\u{07}  Question 1/2 (2 unanswered)
          Which limit?

          › 1. Three              As the
                                  server allows
            2. Five               Faster
            3. None of the above  Optionally, add details in notes (tab)

          tab to add notes | enter to submit answer
        """
    let next = """
          Question 2/2 (1 unanswered)
          What goes in the notes?

          › 1. The cause
            2. The fix
            3. None of the above  Optionally, add details in notes (tab)

          tab to add notes | enter to submit all
        """
    // A message of the user's own that begins with numbers, once nothing is asked.
    let after = "\u{1B}]7501;state=working:app=codex\u{07}› 1. Look at the queue\n  2. Write it down\n\n• Working"
    let a = try await Asked(asker("ready", page, next, after))
    defer { a.w.d.stop() }
    try await a.working()
    try await a.hears("PreToolUse", "command", form("request_user_input"))
    try #require(a.w.d.sessions.existing(a.id)).write(Data("\r".utf8))
    try #require(try await waitFor(15) { !a.told.isEmpty })
    let row = try #require(a.told.first)
    #expect(row.summary == "Which limit?" && row.choices == ["Three", "Five", "None of the above"])
    #expect(row.choiceNotes == ["As the server allows", "Faster", ""] && row.asksNote == nil)
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "Three", question: "Which limit?")))
    try #require(try await waitFor(15) { try await a.row()?.summary == "What goes in the notes?" })
    #expect(try await a.row()?.choices == ["The cause", "The fix", "None of the above"] && a.pressed == "RET;RET;")
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "The cause", question: "What goes in the notes?")))
    #expect(try await waitFor(10) { a.pressed == "RET;RET;RET;" })
    let live = try #require(a.w.d.sessions.existing(a.id))
    #expect(try await waitFor(10) { live.state.withLock { $0.dialog.answered == nil && $0.kept.reportAsked == nil } })
    let now = try #require(try await a.row())
    #expect(now.status == .working && now.choices == nil)
}

/// A menu that is about something else, or a command nobody told, isn't shown as the question, and its "Yes" isn't
/// pressed for that. Nor is one's that is too long to show: what is cut off could be anything. The row says what is
/// asked, with no answers.
@Test(
    arguments: [
        ("  Select Model\n\n› 1. gpt-6-luna\n  2. gpt-6-terra\n\n  Press enter to confirm or esc to go back", one.0),
        (menu(two.0, two.1, before: "• Running \(one.0)"), one.0), (menu(long, one.1, starts: "echo"), long)
    ])
func anotherMenuIsNotTheQuestions(_ screen: String, asked: String) async throws {
    let a = try await Asked(asker(screen))
    defer { a.w.d.stop() }
    try await a.working()
    try await a.hears("PermissionRequest", "waiting", command(asked, one.1))
    try #require(try await waitFor(15) { try await a.row()?.status == .waiting })
    let row = try #require(try await a.row())
    #expect(
        row.choices == nil && !row.asksPermission && row.summary.hasPrefix("Asker asks: \(asked.prefix(12))"))
    for answer in ["allow", "deny", "Yes, proceed"] {
        #expect(try await !a.w.c.call(SessionChoose(id: a.id, answer: answer, question: row.summary)))
    }
    #expect(a.pressed == nil)
}
private let long = "echo " + String(repeating: "a", count: 9 << 10)

/// The kelpd that takes a chat over shows its question again, with all of the command. Which of two it is, the menu
/// says there too.
@Test func aQuestionTakenOverIsReadAgain() async throws {
    let lines = "touch notes.txt\nls"
    let a = try await Asked(asker(menu(lines, one.1, starts: "touch"), menu(two.0, two.1)))
    defer { a.w.d.stop() }
    try await a.working()
    for asked in [(lines, one.1), two] {
        try await a.hears("PermissionRequest", "waiting", command(asked.0, asked.1))
    }
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 3 })
    let next = try Daemon(root: a.w.root)
    try next.start(adopting: try #require(a.w.d.handOver()) as Handover)
    defer { next.stop() }
    let c = try client(a.w.root)
    func row() async throws -> Session? { try await c.call(SessionList()).first { $0.id == a.id } }
    try #require(try await waitFor(15) { try await row()?.choices?.count == 3 })
    let now = try #require(try await row())
    #expect(now.summary == "Allow touch notes.txt …?" && now.asksWhole == lines && now.asksNote == one.1)
    // A key of its menu typed in the terminal answers it too.
    try #require(next.sessions.existing(a.id)).userInput(Data("y".utf8))
    #expect(try await waitFor(10) { try await row()?.summary == "Allow \(two.0)?" && a.pressed == "y;" })
}

/// Qwen Code sends all of an answer's words each time, and at times an older one after a newer.
@Test func allOfAnAnswersWordsReplaceThoseBefore() {
    var saying = LiveSession.Saying(message: "m")
    for text in ["I look", "I look at the queue", "I look at"] { saying.add(.init(message: "m", index: 0, text: text)) }
    #expect(saying.text() == "I look at the queue")
}
