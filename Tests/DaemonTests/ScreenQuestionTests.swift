import Core
import Foundation
import Testing
import os

@testable import Agents
@testable import Daemon

// A question no hook tells of, read off the agent's screen and answered with its own keys.

/// An agent that draws `screen`, notes each key it gets, draws `then` after the first that isn't `ends`, and says it is
/// `after` once `ends` is one of them.
func asker(
    _ id: String, _ screen: String, reports: String = "", then: String = "", ends: String, after: String = "working"
) -> AgentManifest {
    let script = """
        stty -icanon -echo; printf '%s' "$1"; printf '\\033[2J\\033[H%s\\n' "$0"
        while IFS= read -rsn1 k; do
          if [ -z "$k" ]; then k=RET; fi
          printf '%s;' "$(printf '%s' "$k" | tr '\\033' 'E')" >> "$2"
          if [ -n "$4" ] && [ "$k" != "$3" ]; then printf '\\033[2J\\033[H%s\\n' "$4"; fi
          if [ "$k" = "$3" ]; then printf '\\033[2J\\033[Hgone\\n'; [ -n "$1" ] && printf '\\033]7501;state=%s\\007' "$5"; fi
        done
        """
    let keys = tmp().path + "-keys"
    return AgentManifest(
        id: id, name: "Asker", command: "/bin/bash", args: ["-c", script, screen, reports, keys, ends, then, after],
        env: ["KEYS": keys])
}

/// A chat with a stand-in agent, what a client was told of its questions, and the keys it got (`KEYS`).
struct Asked {
    let w: (d: Daemon, c: RPCClient, root: URL), id: String, keys: String
    private let heard = OSAllocatedUnfairLock<[Session]>(initialState: [])
    /// The rows a client was told that say it asks, in order.
    var told: [Session] { heard.withLock { $0 } }
    init(_ manifest: AgentManifest) async throws {
        w = try daemon(agents: [manifest])
        w.c.onNotification = { [heard] name, params in
            guard name == Session.name, let row = try? params.decode(Session.self), row.status == .waiting else {
                return
            }
            heard.withLock { $0.append(row) }
        }
        id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: manifest.id)).id
        keys = manifest.env["KEYS"] ?? ""
    }
    /// As if its first prompt was sent, and it asks amid the turn.
    func prompted() { w.d.sessions.existing(id)?.state.withLock { $0.typedYet = true } }
    func row() async throws -> Session? { try await w.c.call(SessionList()).first { $0.id == id } }
    var pressed: String? { FileManager.default.contents(atPath: keys).map { String(decoding: $0, as: UTF8.self) } }
}

func blocked(_ message: String, kind: String = "permission") -> String {
    "\u{1B}]7501;state=blocked:kind=\(kind):app=grok:msg=\(Data(message.utf8).base64EncodedString())\u{07}"
}
private let command = """
      ┃
      ┃  ›  Write down the findings
      ┃  │ touch notes.txt &&·
      ┃  ┆ ls
      ┃
      ┃  Auto-review blocked this action: Not confirmed.
      ┃
      ┃  2 (●) Yes, proceed
      ┃  3 (○) No, reject (type to add feedback)
      ┃
    """
private let trust = """
    Do you trust the contents of this project?

    > Yes, I trust this folder
      No, exit

      ↑/↓ Navigate · enter Confirm
    """

/// A command an agent only reports it asks about is shown whole with the agent's answers, and none but a card that
/// showed it answers.
@Test func aCommandOnTheScreenIsAskedWithItsAnswers() async throws {
    let a = try await Asked(asker("asker", command, reports: blocked("Write down the findings"), ends: "2"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices == ["Yes, proceed", "No, reject"] })
    let row = try #require(try await a.row())
    #expect(row.status == .waiting && row.summary == "Write down the findings")
    #expect(row.asksWhole == "touch notes.txt && ls")
    #expect(row.asksNote == "Auto-review blocked this action: Not confirmed." && row.choiceKeys == ["2", "3"])
    let shown = row.asksWhole
    for (question, whole) in [(row.summary, nil), (row.summary, "touch notes.txt"), ("An older one", shown)] {
        #expect(
            try await !a.w.c.call(
                SessionChoose(id: a.id, answer: "Yes, proceed", question: question, whole: whole)))
    }
    #expect(a.pressed == nil)
    #expect(
        try await a.w.c.call(SessionChoose(id: a.id, answer: "Yes, proceed", question: row.summary, whole: shown)))
    #expect(try await waitFor(10) { a.pressed == "2;" })
    #expect(
        try await waitFor(10) {
            let now = try await a.row()
            return now?.status == .working && now?.choices == nil && now?.choiceKeys == nil && now?.asksWhole == nil
                && now?.asksNote == nil
        })
}

/// The chat says under the step what was picked for it: a no is one in the agent's words too.
@Test func aNoPickedInTheMenuIsNotedAsOne() async throws {
    let never = command.replacing("No, reject (type to add feedback)", with: "Never allow: touch")
    let a = try await Asked(asker("asker", never, reports: blocked("Write down the findings"), ends: "3"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices == ["Yes, proceed", "Never allow: touch"] })
    let row = try #require(try await a.row())
    #expect(
        try await a.w.c.call(
            SessionChoose(id: a.id, answer: "Never allow: touch", question: row.summary, whole: row.asksWhole)))
    let live = try #require(a.w.d.sessions.existing(a.id))
    #expect(live.state.withLock { $0.kept.permissions.map(\.denied) } == [true])
}

/// A question is told once, with its answers: a card or a banner without them would change a moment later.
@Test func aQuestionIsToldWithItsAnswers() async throws {
    let a = try await Asked(asker("asker", command, reports: blocked("Write down the findings"), ends: "2"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { !a.told.isEmpty })
    #expect(a.told.first?.choices == ["Yes, proceed", "No, reject"])
    let live = try #require(a.w.d.sessions.existing(a.id))
    #expect(live.asksSomething)
}

/// Grok that never heard that its reports are taken only says in its title that it asks. Its question is shown with its
/// answers all the same, not as a finished turn.
@Test func aQuestionOnlyTheTitleTellsIsAsked() async throws {
    let asking = command + "\u{1B}]0;⚠ Action required - ⠧ - Write down the findings… - grok\u{07}"
    let a = try await Asked(asker("asker", "ready", then: asking, ends: "2"))
    defer { a.w.d.stop() }
    _ = try await a.w.c.call(SessionSend(id: a.id, text: "x", enter: true))
    try #require(try await waitFor(15) { !a.told.isEmpty })
    let row = try #require(a.told.first)
    #expect(row.choices == ["Yes, proceed", "No, reject"] && row.asksWhole == "touch notes.txt && ls")
    #expect(
        try await a.w.c.call(
            SessionChoose(id: a.id, answer: "Yes, proceed", question: row.summary, whole: row.asksWhole)))
    #expect(try await waitFor(10) { a.pressed == "x;RET;2;" })
}

/// One that is over before its answers were found was none for the user: a sign-in said at every start, until the agent
/// has read its key.
@Test func whatIsOverAtOnceIsntTold() async throws {
    let over = blocked("Sign in required", kind: "auth") + "\u{1B}]7501;state=idle\u{07}"
    let a = try await Asked(asker("asker", "ready", reports: over, ends: "never"))
    defer { a.w.d.stop() }
    let live = try #require(a.w.d.sessions.existing(a.id))
    try #require(try await waitFor(15) { live.statusWhy.contains("reported by") && live.startedUp })
    #expect(a.told.isEmpty)
    #expect(try await a.row()?.status == .idle)
}

/// Claude Code says of a dialog of its own only that one is open. Its title is told with the question, and one with no
/// answers but keys is its terminal's.
@Test func aDialogWithKeysAloneIsToldByItsTitle() async throws {
    let dialog = """
        ⏺ I run them now.

        ────────────────────────────────────────────────────────────
          Auto mode can't check actions in this session

          You can stay in auto mode and approve each action yourself.

          enter to stay in auto mode · esc to cancel
        """
    var claude = asker("asker", dialog, reports: blocked(AgentMenu.claudesReport, kind: "none"), ends: "never")
    claude.hooks = .settingsFlag("--settings")
    let a = try await Asked(claude)
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { !a.told.isEmpty })
    #expect(a.told.first?.summary == "Auto mode can't check actions in this session" && a.told.first?.choices == nil)
}

/// Text sent in the moment a question isn't told yet isn't typed into it, where its Return would be an answer.
@Test func textWaitsForAQuestionNotToldYet() async throws {
    let a = try await Asked(asker("asker", "ready", ends: "never"))
    defer { a.w.d.stop() }
    let live = try #require(a.w.d.sessions.existing(a.id))
    a.prompted()
    live.state.withLock { st in
        st.apply(.init(state: "blocked", kind: "permission", msg: "Write down?", app: "grok"))
        #expect(st.sync()?.status != .waiting && st.record.status != .waiting)
        #expect(!st.readyForText(submits: true))
    }
}

/// An agent that asks before it says anything (Antigravity in a new folder) needs you, and the cursor on the answer is
/// all it takes to pick it.
@Test func trustAskedOnTheScreenIsAnswered() async throws {
    let a = try await Asked(asker("asker", trust, ends: "RET"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices == ["Yes, I trust this folder", "No, exit"] })
    let row = try #require(try await a.row())
    #expect(row.status == .waiting && row.summary == "Do you trust the contents of this project?")
    let chat = try await a.w.c.call(SessionConversation(id: a.id))
    #expect(chat?.asksFirst == true)   // what is sent waits for the answer
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "Yes, I trust this folder", question: row.summary)))
    #expect(a.w.d.sessions.existing(a.id)?.state.withLock { $0.kept.permissions.isEmpty } == true)   // no step asked
    #expect(try await waitFor(10) { a.pressed == "RET;" })
    #expect(try await waitFor(10) { try await a.row()?.status == .idle })
}

private let login = "Please login with your Factory account to continue."

/// An agent with no account shows its sign-in, which only its terminal does. What was sent isn't typed into it: it is
/// held in sight, and stays the user's to send, because the sign-in's next screen looks like any other.
@Test func aSignInOnTheScreenHoldsWhatIsSent() async throws {
    let a = try await Asked(asker("droid", login, ends: "RET"))
    defer { a.w.d.stop() }
    _ = try await a.w.c.call(SessionSend(id: a.id, text: "Fix it", enter: true))
    try #require(try await waitFor(15) { try await a.row()?.next == ["Fix it"] })
    let row = try #require(try await a.row())
    #expect(row.status == .waiting && row.summary == "Not signed in" && row.choices == nil && row.nextHeld == 1)
    let chat = try await a.w.c.call(SessionConversation(id: a.id))
    #expect(chat?.asksFirst == true && chat?.signIn == true)
    #expect(a.pressed == nil)

    try #require(a.w.d.sessions.existing(a.id)).userInput(Data("\r".utf8))
    #expect(try await waitFor(10) { try await a.row()?.status == .idle })
    let after = try await a.row()
    #expect(after?.summary == "" && after?.next == ["Fix it"])
    #expect(try await a.w.c.call(SessionConversation(id: a.id))?.asksFirst == nil)
    #expect(a.pressed == "RET;")
}

/// From the first of its words to the look at its screen nothing is typed.
@Test func nothingIsTypedBeforeTheLook() async throws {
    let a = try await Asked(asker("droid", "ready", ends: "never"))
    defer { a.w.d.stop() }
    let live = try #require(a.w.d.sessions.existing(a.id))
    try #require(try await waitFor(15) { live.state.withLock { $0.readyForText(submits: true) } })
    let ready = live.state.withLock { st in
        st.dialog.saysSignIn = true
        return st.readyForText(submits: true)
    }
    #expect(!ready)
}

/// Its words leave the output that is kept while it draws on: it is over at a key typed there, not before.
@Test func aSignInStandsTillAKeyIsTyped() async throws {
    let a = try await Asked(asker("codex", "  Choose how you want to use Codex.", ends: "never"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.summary == "Not signed in" })
    let looks = try #require(a.w.d.sessions.existing(a.id)).state.withLock { st in
        [false, true].map { typed in
            (st.typedYet, st.logSize) = (typed, st.logSize + 1)
            return st.dialogDue(now: .distantFuture) != nil
        }
    }
    #expect(looks == [false, true])
}

/// A message that went in before the sign-in was drawn doesn't hide it.
@Test func aSignInDrawnAfterAMessageIsSeen() async throws {
    let a = try await Asked(asker("droid", "Loading", then: login, ends: "never"))
    defer { a.w.d.stop() }
    _ = try await a.w.c.call(SessionSend(id: a.id, text: "Go", enter: true))
    #expect(try await waitFor(20) { try await a.row()?.summary == "Not signed in" })
}

/// An update of Kelp's service in the middle of a sign-in still sees its end.
@Test func aSignInGoesOverAnUpdate() async throws {
    let a = try await Asked(asker("droid", login, ends: "RET"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.summary == "Not signed in" })
    let next = try Daemon(root: a.w.root)
    try next.start(adopting: try #require(a.w.d.handOver()) as Handover)
    defer { next.stop() }
    let live = try #require(next.sessions.existing(a.id))
    #expect(try await waitFor(10) { live.signsIn })
    live.userInput(Data("\r".utf8))
    #expect(try await waitFor(10) { live.snapshot.status == .idle && live.snapshot.summary.isEmpty })
}

/// One that reports its sign-in reports the end of it too, and what was held for it goes in by itself.
@Test func whatWaitedForAReportedSignInIsSentAfterIt() async throws {
    let a = try await Asked(
        asker("asker", "ready", reports: blocked("Sign in to it", kind: "auth"), ends: "RET", after: "idle"))
    defer { a.w.d.stop() }
    _ = try await a.w.c.call(SessionSend(id: a.id, text: "Go", enter: true))
    try #require(try await waitFor(15) { try await a.row()?.next == ["Go"] })
    #expect(try await a.w.c.call(SessionConversation(id: a.id))?.signIn == true)
    #expect(a.pressed == nil)
    try #require(a.w.d.sessions.existing(a.id)).userInput(Data("\r".utf8))
    #expect(try await waitFor(15) { a.pressed == "RET;G;o;RET;" })
    let after = try await a.row()
    #expect(after?.next == nil && after?.nextHeld == nil)
}

/// Pi has a prompt with no provider too, and its words stay above it after a sign-in: a key typed there ends the wait.
@Test func aSignInAboveAPromptEndsWithAKeyThere() async throws {
    let words = "Warning: No models available. Use /login to log into a provider."
    let a = try await Asked(asker("pi", words, then: words + "\n> /", ends: "never"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.summary == "Not signed in" })
    try #require(a.w.d.sessions.existing(a.id)).userInput(Data("/".utf8))
    #expect(try await waitFor(10) { try await a.row()?.status == .idle })
}

/// The words in a line of something else hold nothing back.
@Test func whatOnlyMentionsASignInHoldsNothing() async throws {
    let a = try await Asked(asker("droid", "It said: " + login, ends: "never"))
    defer { a.w.d.stop() }
    _ = try await a.w.c.call(SessionSend(id: a.id, text: "Go", enter: true))
    #expect(try await waitFor(15) { a.pressed == "G;o;RET;" })
    #expect(a.told.isEmpty)
}

/// Before its first prompt an agent has no turn to end, so its "idle" after the answer is no finished turn.
@Test func anAnswerBeforeTheFirstPromptFinishesNothing() async throws {
    let a = try await Asked(asker("asker", trust, reports: blocked("Trust this folder?"), ends: "RET", after: "idle"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 2 })
    #expect(try await a.row()?.summary == "Trust this folder?")
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "Yes, I trust this folder")))
    let live = try #require(a.w.d.sessions.existing(a.id))
    try #require(try await waitFor(10) { live.statusWhy.contains("reported by") })
    let row = try await a.row()
    #expect(row?.status == .idle && row?.unread == false && row?.summary.isEmpty == true)
}

/// Crush reports each permission in the same words, so what its dialog says is asked, and a letter answers it.
@Test func crushsPermissionIsAskedInItsDialogsWords() async throws {
    let box = """
          ╭──────────────────────────────────────────────────╮
        I │ Permission Required ╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱ │
          │                                                  │
          │ Tool write                                       │
          │ File notes.md                                    │
          │                                                  │
          │     1 + # Notes                                  │
          │                                                  │
          │         Allow      Allow for Session      Deny   │
          │                                                  │
          │ ←/→ choose • enter confirm • esc deny            │
          ╰──────────────────────────────────────────────────╯
        """
    let a = try await Asked(asker("asker", box, reports: blocked("Permission required"), ends: "s"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { !a.told.isEmpty })
    let row = try #require(a.told.first)
    #expect(row.summary == "Allow writing notes.md?" && row.choices == ["Allow", "Allow for Session", "Deny"])
    #expect(row.asksPermission)   // so the chat looks for the change it would make
    #expect(
        try await a.w.c.call(SessionChoose(id: a.id, answer: "Allow for Session", question: "Allow writing notes.md?")))
    #expect(try await waitFor(10) { a.pressed == "s;" })
}

/// fx reports a question with its answers in it. The row says the question alone, and a number answers it.
@Test func fxsQuestionIsAskedWithoutItsAnswers() async throws {
    let line = String(repeating: "─", count: 60)
    let form = """
        \(line)
          Which order?

            1) Old                 It stays as it was
            2) New
            3) Other

        \(line)
        1–3 choose now    ↑↓ options    enter answer    esc cancel
        """
    let report = blocked("Q1 of 2: Which order? [1] Old [2] New [3] Other", kind: "question")
    let a = try await Asked(asker("fx", form, reports: report, ends: "2"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { !a.told.isEmpty })
    let row = try #require(a.told.first)
    #expect(row.summary == "Which order?" && row.choices == ["Old", "New"])
    #expect(row.choiceNotes == ["It stays as it was", ""])
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "New", question: row.summary)))
    #expect(try await waitFor(10) { a.pressed == "2;" })
}

/// A key the agent didn't take leaves its question open, so it is asked again.
@Test func aLostKeyAsksAgain() async throws {
    let keyed = "  Trust this folder?\n\n    Yes, proceed        y\n    No, quit            n"
    let a = try await Asked(asker("asker", keyed, reports: blocked("Trust this folder?"), ends: "never"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices == ["Yes, proceed", "No, quit"] })
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "Yes, proceed")))
    #expect(try await a.row()?.choices == nil)
    #expect(try await waitFor(10) { try await a.row()?.choices?.count == 2 })
    #expect(try await a.row()?.status == .waiting && a.pressed == "y;")
}

/// Return waits for the cursor to be on the answer. This screen never moves it, so the question is asked again.
@Test func returnWaitsForTheCursor() async throws {
    let a = try await Asked(asker("asker", trust, ends: "never"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 2 })
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "No, exit")))
    #expect(try await a.row()?.choices == nil)
    #expect(try await waitFor(10) { try await a.row()?.choices?.count == 2 })
    #expect(try await a.row()?.status == .waiting)
    #expect(a.pressed == "E;[;B;")
}

/// An answer goes only to the question it was picked for: another with the same answers, come while the cursor moves
/// (this one has it on the answer already), is asked anew.
@Test func anAnswerIsForItsOwnQuestion() async throws {
    let other = trust.replacingOccurrences(of: "contents", with: "tools")
        .replacingOccurrences(of: "> Yes", with: "  Yes").replacingOccurrences(of: "  No", with: "> No")
    let a = try await Asked(asker("asker", trust, then: other, ends: "RET"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 2 })
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "No, exit")))
    #expect(try await waitFor(10) { try await a.row()?.summary == "Do you trust the tools of this project?" })
    #expect(a.pressed == "E;[;B;")
}

/// An agent may report all it asks as one question, and ask one thing after another as it starts: the next comes up once
/// the first is answered.
@Test(arguments: [true, false]) func theNextQuestionNeedsNoReport(_ reports: Bool) async throws {
    func menu(_ what: String) -> String { "Do you trust the \(what) of this project?\n\n❯ 1. Yes, I do\n  2. No, exit" }
    let says = reports ? blocked("Trust it?") : ""
    let a = try await Asked(asker("asker", menu("files"), reports: says, then: menu("tools"), ends: "never"))
    defer { a.w.d.stop() }
    if reports { a.prompted() }
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 2 })
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "Yes, I do")))
    #expect(try await waitFor(10) { try await a.row()?.summary == "Do you trust the tools of this project?" })
    let row = try await a.row()
    #expect(row?.status == .waiting && row?.choices?.count == 2 && a.pressed == "RET;")
}

/// Words of the user's own go into the row a question has for them, or after the "No" to a command.
@Test func ownWordsAnswerTheQuestion() async throws {
    let question = """
          ┃  Which file goes first?
          ┃
          ┃  1 (○) The failed one  It keeps its place
          ┃  2 (○) The next one
          ┃  z (○) Type your answer here
          ┃
        """
    let typing = question.replacingOccurrences(of: "(○) Type your answer here", with: "(●) ❯")
    let agent = asker(
        "asker", question, reports: blocked("Which file goes first?", kind: "question"), then: typing, ends: "RET")
    let a = try await Asked(agent)
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices == ["The failed one", "The next one"] })
    #expect(try await a.row()?.choiceNotes == ["It keeps its place", ""])
    a.prompted()
    // Only the agent's field takes a picture, so words with one are a message, sent once the question is closed.
    let shown = SessionAnswer(id: a.id, answers: ["Which file goes first?": ["/tmp/kelp-1.png both"]])
    #expect(try await !a.w.c.call(shown))
    #expect(try await a.w.c.call(SessionAnswer(id: a.id, answers: ["Which file goes first?": ["both"]])))
    #expect(try await waitFor(10) { a.pressed == "z;b;o;t;h;RET;" })
}

/// An agent may be too slow to open the row for them. Then the question is asked again, and the words are a message,
/// which goes in once it is answered.
@Test func ownWordsThatFindNoRowAreKept() async throws {
    let question = """
          ┃  Which file goes first?
          ┃
          ┃  1 (○) The failed one
          ┃  2 (○) The next one
          ┃  z (○) Type your answer here
          ┃
        """
    let a = try await Asked(
        asker("asker", question, reports: blocked("Which file goes first?", kind: "question"), ends: "1"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 2 })
    a.prompted()
    #expect(try await a.w.c.call(SessionAnswer(id: a.id, answers: ["Which file goes first?": ["both"]])))
    #expect(try await a.row()?.choices == nil)
    try #require(try await waitFor(10) { try await a.row()?.choices?.count == 2 })
    #expect(a.pressed == "z;")
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "The failed one")))
    #expect(try await waitFor(15) { a.pressed == "z;1;b;o;t;h;RET;" })
}

/// Grok's plan over its field, whose frame says what its keys do.
private func groksPlan(_ hint: String, field: String = "plan approval") -> String {
    """
      │3 1. Free the slot                                    │
      │──────────────────────────────────────────────────────│
      │ a approve  |  s request changes  |  c comment        │
      ╰──────────────────────────────────────────────────────╯
        ◆ Waiting for plan approval
      ╭──────────────────────────────────────────────────────╮
      │ ❯                                                    │
      ╰───────────── Grok 4.7 · \(field) · auto-review ─╯
      \(hint)
    """
}
/// Grok's plan is asked as every agent's plan is, whatever its report says. Its letters answer it, and words go to its
/// field for what to change: also in a chat that is gone on with (`amid` no turn), where another question would come
/// first.
@Test(
    arguments: [
        ("Approve", "a;", true), ("Quit plan", "q;", true), (nil, "\t;S;h;o;r;t;RET;", true),
        (nil, "\t;S;h;o;r;t;RET;", false)
    ] as [(String?, String, Bool)])
func groksPlanIsAnsweredWithItsKeys(answer: String?, pressed: String, amid: Bool) async throws {
    let agent = asker(
        "asker", groksPlan("c:comment  │  a:approve"), reports: blocked(AgentMenu.groksPlanReport),
        then: groksPlan("Tab:plan  │  Esc:back"), ends: answer.map { String($0.lowercased().prefix(1)) } ?? "RET")
    let a = try await Asked(agent)
    defer { a.w.d.stop() }
    if amid { a.prompted() }
    try #require(try await waitFor(15) { try await a.row()?.choices == ["Approve", "Quit plan"] })
    #expect(try await a.row()?.summary == PlanAsk.question)
    if let answer {
        #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: answer, question: PlanAsk.question)))
    } else {
        #expect(try await a.w.c.call(SessionAnswer(id: a.id, answers: [PlanAsk.question: ["Short"]])))
    }
    #expect(try await waitFor(10) { a.pressed == pressed })
    #expect(try await waitFor(10) { try await a.row()?.status == .working })
}
/// A letter would go into the comment that is written to a line of the plan. The row says what Grok reported meanwhile,
/// so no card has an answer for it.
@Test func groksPlanIsTheTerminalsWhileItIsCommented() async throws {
    let commenting = groksPlan("Enter:save comment  │  Esc:cancel", field: "commenting L1")
    let a = try await Asked(
        asker(
            "asker", groksPlan("c:comment  │  a:approve"), reports: blocked(AgentMenu.groksPlanReport),
            then: commenting, ends: "a"))
    defer { a.w.d.stop() }
    a.prompted()
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 2 })
    try #require(a.w.d.sessions.existing(a.id)).userInput(Data("c".utf8))
    #expect(try await waitFor(10) { try await a.row()?.choices == nil })
    let row = try await a.row()
    #expect(row?.status == .waiting && row?.summary == AgentMenu.groksPlanReport && row?.asksPermission == false)
}
/// Only Grok says that its plan is answered. Y copies it and the key for Stop does nothing to it, so it is asked on.
/// Neither is a line being written: a command sent from the chat waits for the answer, whose letters are in it.
@Test func groksPlanIsAskedUntilGrokGoesOn() async throws {
    let a = try await Asked(
        asker("asker", groksPlan("c:comment  │  a:approve"), reports: blocked(AgentMenu.groksPlanReport), ends: "a"))
    defer { a.w.d.stop() }
    a.prompted()
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 2 })
    let live = try #require(a.w.d.sessions.existing(a.id))
    live.userInput(Data("y".utf8))
    _ = try await a.w.c.call(SessionStop(id: a.id))
    _ = try await a.w.c.call(SessionSend(id: a.id, text: "/plan it", enter: true))
    #expect(live.snapshot.status == .waiting && live.state.withLock { $0.pendingPrompts.count } == 1)
    live.userInput(Data("a".utf8))
    #expect(try await waitFor(10) { try await a.row()?.status == .working })
    #expect(try await waitFor(10) { a.pressed == "y;E;a;/;p;l;a;n; ;i;t;RET;" })
}
/// A look at the screen that began before the answer comes too late: the question would be back for a moment.
@Test func anAnsweredQuestionStaysAnswered() async throws {
    let a = try await Asked(asker("asker", command, reports: blocked("Write down the findings"), ends: "3"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 2 })
    let live = try #require(a.w.d.sessions.existing(a.id))
    let (back, choices) = live.state.withLock { st in
        let menu = st.dialog.menu
        st.dialogAnswered()
        return (st.show(menu, command: nil), st.record.choices)
    }
    #expect(!back && choices == nil)
}
/// Copilot's report says only that it asks, and its row for own words has no key: the cursor goes there, and up from
/// there to an answer.
@Test(arguments: [
    ("seven", 1, 2, "E;[;B;s;e;v;e;n;RET;"), ("Three", 1, 0, "E;[;A;RET;"), ("Five", 2, 1, "E;[;A;RET;")
])
func copilotsFormIsAnswered(answer: String, from: Int, to: Int, pressed: String) async throws {
    func form(_ cursor: Int) -> String {
        let rows = ["Three", "Five", cursor == 2 ? "Other (type your answer below)" : "Other (type your answer)"]
        let answers = rows.enumerated().map { ($0.offset == cursor ? " ❯ " : "   ") + $0.element }
        let line = String(repeating: "─", count: 56),
            field = cursor == 2 ? "\n\(line)\n❯ Type your answer...\n\(line)" : ""
        return """
            \(line)
             Copilot needs information.
             Which limit should the queue use?

             Limit:
            \(answers.joined(separator: "\n"))

             ↑/↓ select · enter accept · ctrl+d decline · esc cancel
            \(line)\(field)
            """
    }
    let says = blocked(try #require(ProgramStatus.ask("question")), kind: "question")
    let a = try await Asked(asker("asker", form(from), reports: says, then: form(to), ends: "RET"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices == ["Three", "Five"] })
    let asked = "Which limit should the queue use?"
    #expect(try await a.row()?.summary == asked)
    #expect(try await a.row()?.asksNote == "Limit:")
    a.prompted()
    if to == 2 {
        #expect(try await a.w.c.call(SessionAnswer(id: a.id, answers: [asked: [answer]])))
    } else {
        #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: answer, question: asked)))
    }
    #expect(try await waitFor(10) { a.pressed == pressed })
}
/// Copilot says nothing between two pages of its form. One of which several may be ticked is asked like the others, but
/// answered in its terminal: Return there sent the page with nothing ticked.
@Test func aPageToTickIsAskedInItsTerminal() async throws {
    let form = """
         Copilot needs information.
         %@?:
         ❯ %@One
           %@Two

         ↑/↓ select · %@enter accept · esc cancel
        """
    let script = """
        stty -icanon -echo; printf '%s\\033[2J\\033[H%s' "$2" "$0"
        IFS= read -rsn1 k; printf '\\033[2J\\033[H%s' "$1"; sleep 30
        """
    let says = blocked(try #require(ProgramStatus.ask("question")), kind: "question")
    let pages = [
        String(format: form, "Which limit", "", "", ""),
        String(format: form, "What else", "• ", "• ", "space toggle · ")
    ]
    let a = try await Asked(
        AgentManifest(id: "asker", name: "Asker", command: "/bin/bash", args: ["-c", script] + pages + [says]))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices == ["One", "Two"] })
    a.prompted()
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "One", question: "Which limit?")))
    #expect(try await waitFor(10) { try await a.row()?.summary == "What else?" })
    #expect(try await a.row()?.status == .waiting)
    #expect(try await a.row()?.choices == nil)
}
/// The row for words in the menu of Copilot's plan has a number, and Copilot prints words typed there alone, 0.6 s later
/// on a busy Mac. Their Return waits for them.
@Test func copilotsPlanTakesWhatToChange() async throws {
    func plan(_ cursor: Int) -> String {
        let answers = [
            "Accept plan and continue in Interactive execution mode (Manual Approval\n   for this session)",
            "Accept plan and continue in Autopilot execution mode", "Exit without running the plan", "Suggest changes"
        ]
        return "\n Plan Ready for Review\n Uploads that survive a lost connection\n\n"
            + answers.enumerated().map { "\($0.offset == cursor ? " ❯" : "  ") \($0.offset + 1). \($0.element)" }
            .joined(separator: "\n")
    }
    let script = """
        stty -icanon -echo; printf '%s\\033[2J\\033[H%s' "$1" "$0"; at=; words=
        while IFS= read -rsn1 k; do
          printf '%s;' "$(printf '%s' "${k:-RET}" | tr '\\033' 'E')" >> "$KEYS"
          case "$at$k" in
          B) at=there:; printf '\\033[2J\\033[H%s\\033[15D' "$2" ;;
          there:) printf '\\033[2J\\033[Hgone\\n\\033]7501;state=working\\007' ;;
          there:t) sleep 0.6; printf '\\033[K%s' "$words$k" ;;
          there:*) words=$words$k ;;
          esac
        done
        """
    let says = blocked(try #require(ProgramStatus.ask("question")), kind: "question")
    let a = try await Asked(
        AgentManifest(
            id: "asker", name: "Asker", command: "/bin/bash", args: ["-c", script, plan(2), says, plan(3)],
            env: ["KEYS": tmp().path + "-keys"]))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 3 })
    #expect(try await a.row()?.summary == PlanAsk.question)
    a.prompted()
    #expect(try await a.w.c.call(SessionAnswer(id: a.id, answers: [PlanAsk.question: ["Short"]])))
    #expect(try await waitFor(10) { a.pressed == "E;[;B;S;h;o;r;t;RET;" })
    #expect(try await waitFor(10) { try await a.row()?.status == .working })
}
@Test func ownWordsFollowTheNo() async throws {
    let a = try await Asked(asker("asker", command, reports: blocked("Write down the findings"), ends: "3"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 2 })
    a.prompted()
    #expect(try await a.w.c.call(SessionAnswer(id: a.id, answers: ["Write down the findings": ["use b"]])))
    #expect(try await waitFor(10) { a.pressed == "3;u;s;e; ;b;RET;" })
}

/// An agent that starts again has none of the answers its last run asked for.
@Test func anAgentStartedAgainAsksNothing() async throws {
    let a = try await Asked(asker("asker", trust, ends: "RET"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 2 })
    let live = try #require(a.w.d.sessions.existing(a.id))
    let state = live.state.withLock { st in
        LiveSession.State(record: st.record, manifest: st.agent, logSize: 0, callbacks: .init(), trail: st.trail)
    }
    #expect(state.record.choices == nil && state.record.asksNote == nil)
}

/// Before the first prompt, words for the agent wait until its question is answered: they are no answer to it.
@Test func aPromptWaitsForTheStartQuestion() async throws {
    let a = try await Asked(asker("asker", trust, ends: "RET"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices?.count == 2 })
    let question = "Do you trust the contents of this project?"
    #expect(try await a.w.c.call(SessionAnswer(id: a.id, answers: [question: ["hi"]])))
    #expect(try await a.row()?.choices?.count == 2 && a.pressed == nil)
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "Yes, I trust this folder", question: question)))
    #expect(try await waitFor(15) { a.pressed == "RET;h;i;RET;" })
}

/// A turn may end with a question that nothing tells of: Codex, whether to build the plan it made. It is asked while the
/// turn is done, and that turn is no news again once it's answered. A menu that comes of what the user types in the
/// terminal, or sends (/model), is their own.
@Test(arguments: ["", "typed", "sent"]) func whatATurnEndsWithIsAsked(usersOwn: String) async throws {
    let plan = """
        • Proposed Plan

          1. Put the file back before the slot is freed

          Implement this plan?

        › 1. Yes, implement this plan          Switch to Default and start coding
          2. Yes, clear context and implement  Fresh thread with this plan
          3. No, stay in Plan mode             Continue planning with the model

          enter select · esc back
        """
    let a = try await Asked(asker("asker", "ready", then: plan, ends: "RET"))
    defer { a.w.d.stop() }
    let live = try #require(a.w.d.sessions.existing(a.id))
    try #require(try await waitFor(15) { live.startedUp })
    a.prompted()
    for state in ["working", "done"] { _ = try await a.w.c.call(SessionReport(id: a.id, state: state)) }
    try #require(try await waitFor(5) { try await a.row()?.status == .done })
    switch usersOwn {
    case "typed": live.userInput(Data("x".utf8))
    case "sent": _ = try await a.w.c.call(SessionSend(id: a.id, text: "x", enter: true))
    default: live.write(Data("x".utf8))
    }
    try #require(try await waitFor(10) { live.state.withLock { $0.menuOpen() } })
    guard usersOwn.isEmpty else {
        live.readDialog()
        #expect(try await a.row()?.status == .done && a.told.isEmpty)
        return
    }
    try #require(try await waitFor(10) { !a.told.isEmpty })
    let row = try #require(a.told.first)
    #expect(row.summary == "Implement this plan?" && row.choices?.count == 3)
    #expect(row.choiceNotes?.first == "Switch to Default and start coding" && row.asksNote == nil)
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: "Yes, implement this plan", question: row.summary)))
    #expect(try await waitFor(10) { a.pressed == "x;RET;" })
    let answered = try #require(try await a.row())
    #expect(answered.status == .done && !answered.unread)
}

/// Answers aren't offered to a sign-in, which only the terminal does, nor to a command some of which is hidden.
@Test(arguments: [
    (blocked("Sign in required", kind: "auth"), command),
    (blocked("Write down"), command.replacingOccurrences(of: "┆ ls", with: "… Ctrl+F to expand")),
    (
        blocked("Run a command?"),
        trust.replacingOccurrences(of: "the contents of this project", with: "npm run build -…")
    )
])
func whatCantBeShownWholeIsLeftToTheTerminal(_ report: String, screen: String) async throws {
    let a = try await Asked(asker("asker", screen, reports: report, ends: "2"))
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.status == .waiting })
    let live = try #require(a.w.d.sessions.existing(a.id))
    try #require(try await waitFor(15) { live.startedUp })
    live.readDialog()
    #expect(try await a.row()?.choices == nil)
}

/// The file has all of a command its dialog cuts, and that one is shown, not another that runs meanwhile.
@Test(
    arguments: [
        ("mkdir a &&", true, ["sleep 9", "mkdir a && ls"], "mkdir a && ls"), ("mkdir a &&", true, ["sleep 9"], nil),
        ("mkdir a", false, ["sleep 9", "mkdir  a"], "mkdir  a"), ("mkdir a", false, [], "mkdir a"),
        (nil, false, ["mkdir a"], "mkdir a"), (nil, false, ["sleep 9", "ls"], nil), (nil, false, [], nil),
        (nil, false, ["mkdir a", nil], nil), ("mkdir a", false, [nil, "mkdir  a"], "mkdir  a")
    ] as [(String?, Bool, [String?], String?)])
func aCommandIsShownWhole(_ shown: String?, isCut: Bool, open: [String?], whole: String?) {
    let menu = AgentMenu(options: [.init(label: "Yes")], command: shown, isCut: isCut)
    #expect(LiveSession.whole(menu, open) == whole)
    // What only the terminal answers isn't about the command that runs meanwhile.
    #expect(LiveSession.whole(AgentMenu(options: [], question: "Commands"), open) == nil)
    // What is known to ask about something else has none, whatever runs meanwhile.
    #expect(LiveSession.whole(AgentMenu(options: [.init(label: "Yes")], isNoCommand: true), open) == nil)
}
