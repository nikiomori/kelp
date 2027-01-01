import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

// What Crush asks right after another question: its turn's next, or one of an agent it sent. It reports that it waits,
// and waits still, so only its screen tells of it.

/// Its dialog over the chat.
private func box(_ tool: String, _ fields: String, _ body: String) -> String {
    let line = String(repeating: "─", count: 56)
    let rows = [
        "Permission Required ╱╱╱╱", "", "Tool \(tool)", fields, "", "  " + body, "",
        "      Allow      Allow for Session      Deny", "", "←/→ choose • enter confirm • esc deny"
    ]
    let inside = rows.map { "│ " + $0.padding(toLength: 55, withPad: " ", startingAt: 0) + "│" }
    return (["╭\(line)╮"] + inside + ["╰\(line)╯"]).joined(separator: "\n")
}
private let first = box("bash", "Desc Make the note a", "touch a.txt")
private let itsAgents = box("bash", "Desc Make the note s", "touch s.txt")
private let file = box("write", "File b.txt", "1 + # Notes")
private let unknown = box("bash", "Path .", "make test")
private let form =
    "  ?  Which limit?\n\n ┃ Three\n\n   Five\n\n   > Something else?\n\n  ▼ NORMAL   ↓ down • enter select"
private let yesNo =
    "  ?  Delete the old files?\n\n    Yes       No\n\n  ▼ NORMAL   ←/→ switch • enter confirm • y yes • n no"
private let calls = [
    ("agent", #"{"prompt":"Make the note s"}"#), ("bash", #"{"command":"touch a.txt"}"#),
    (
        "question",
        #"""
        {"questions":[{"type":"single_choice","question":"Which limit?","choices":[{"label":"Three"},{"label":"Five"}]},
        {"type":"yes_no","question":"Delete the old files?"}]}
        """#
    )
]

/// A stand-in for Crush, which reports that it asks and then shows `asks` one after the other, each at the first key
/// for the one before. The last is followed by its field, and the report that it is at work, or what `ends` says.
private func crush(_ asks: [String], ends: String = "working") async throws -> (Asked, LiveSession, chat: String) {
    let script = """
        stty -icanon -echo; at=0; asks=("$@"); last=$(($# - 2))
        while [ ! -e .crush/crush.db ]; do sleep 0.1; done
        draw() { printf '\\033[2J\\033[H%s' "${asks[$at]}"; }
        printf '\\033[?2004h\\033]7501;state=blocked:kind=permission:app=crush:msg=%s\\007' "$SAYS"; draw
        while IFS= read -rsn1 k; do
          if [ -z "$k" ]; then k=RET; fi
          printf '%s' "$(printf '%s' "$k" | tr '\\033' 'E')" >> "$KEYS"
          at=$((at + 1))
          if [ $at -lt $last ]; then draw; elif [ $at -eq $last ]; then
            printf '\\033[2J\\033[H   > Working...\\n ::: \\n\\033]7501;state=%s\\007' "$ENDS"
          fi
        done
        """
    let chat = UUID().uuidString, own = try #require(AgentManifest.presets.first { $0.id == "crush" })
    let env = [
        "KEYS": tmp().path + "-keys", "SAYS": Data(AgentMenu.crushsReport.utf8).base64EncodedString(), "ENDS": ends
    ]
    let a = try await Asked(
        AgentManifest(
            id: own.id, name: own.name, command: "/bin/bash",
            args: ["-c", script, "crush"] + asks + ["--session", chat],
            env: env, stopKeys: own.stopKeys))
    a.prompted()
    try crushsFile(in: a.w.root, chat, calls: calls, ofItsAgent: [("bash", #"{"command":"touch s.txt"}"#)])
    return (a, try #require(a.w.d.sessions.existing(a.id)), chat)
}

extension LiveSession {
    /// Looks at the screen again, as it does when Crush goes on drawing.
    fileprivate func looks(_ times: Int = 1) {
        for _ in 0..<times {
            state.withLock { ($0.dialog.read, $0.dialog.next) = (-1, .distantPast) }
            readDialog()
        }
    }
    /// Keeps it from looking by itself. The answer to a question is over then.
    fileprivate func looksNoMore() async throws {
        state.withLock { $0.dialog.next = .distantFuture }
        try #require(try await waitFor(10) { self.state.withLock { !$0.dialog.isClosing } })
    }
}
extension Asked {
    fileprivate func answers(_ answer: String) async throws -> Bool {
        let row = try #require(try await row())
        return try await w.c.call(SessionChoose(id: id, answer: answer, question: row.summary, whole: row.asksWhole))
    }
}

/// Each stands until it is answered, whoever draws meanwhile: with the whole of its own command, which is in the file of
/// the agent that asks, and with no other's.
@Test func whatCrushAsksRightAfterAnotherIsAskedToo() async throws {
    let (a, live, _) = try await crush([first, itsAgents, file])
    defer { a.w.d.stop() }
    let asked = [
        ("Make the note a", "touch a.txt", "Allow"), ("Make the note s", "touch s.txt", "Deny"),
        ("Allow writing b.txt?", nil, "Allow for Session")
    ]
    for (question, whole, answer) in asked {
        #expect(try await waitFor(10) { live.snapshot.summary == question && live.snapshot.choices != nil })
        live.looks(3)
        let row = live.snapshot
        #expect(row.status == .waiting && row.summary == question && row.asksWhole == whole)
        #expect(row.choices == ["Allow", "Allow for Session", "Deny"])
        #expect(try await a.answers(answer))
    }
    #expect(try await waitFor(10) { a.pressed == "ads" && live.snapshot.status == .working })
}

/// A Stop turns it down, as it does the first.
@Test(arguments: [itsAgents, form]) func aStopTurnsDownWhatCrushAsksRightAfterAnother(_ next: String) async throws {
    let (a, live, _) = try await crush([first, next])
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { live.snapshot.choices != nil })
    #expect(try await a.answers("Allow"))
    let answers = next == form ? ["Three", "Five"] : ["Allow", "Allow for Session", "Deny"]
    #expect(try await waitFor(10) { live.snapshot.choices == answers })
    live.looks(3)
    #expect(live.snapshot.status == .waiting && live.snapshot.choices == answers)
    _ = try await a.w.c.call(SessionStop(id: a.id))
    #expect(try await waitFor(10) { a.pressed == "aE" })
}

/// A "No" ends the turn, as one to the first does, whether the card said it or its key in the terminal: what waits is
/// the user's to send then. It goes in after an "Allow", and after a "No" in a form, which is an answer.
@Test(
    arguments: [
        (itsAgents, "Deny", true), (itsAgents, "d", true), (itsAgents, "Allow", false), (yesNo, "No", false)
    ])
func aNoToWhatCrushAsksRightAfterAnotherSendsNothing(_ next: String, answer: String, holds: Bool) async throws {
    let (a, live, _) = try await crush([first, next], ends: "done")
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { live.snapshot.choices != nil })
    #expect(try await a.answers("Allow"))
    _ = try await a.w.c.call(SessionNext(id: a.id, add: "And this"))
    let asks = next == yesNo ? "Delete the old files?" : "Make the note s"
    try #require(try await waitFor(10) { live.snapshot.summary == asks && live.snapshot.choices != nil })
    if answer == "d" { live.userInput(Data(answer.utf8)) } else { #expect(try await a.answers(answer)) }
    #expect(try await waitFor(10) { live.snapshot.status == (holds ? .idle : .done) })
    #expect(live.snapshot.nextHeld == (holds ? 1 : nil))
}

/// A command that Crush's file doesn't have may go on where its dialog ends. The row says that there is more and has no
/// answers, and nothing answers it from outside.
@Test(arguments: [[], [first]]) func whatCantBeShownWholeOfCrushsHasNoAnswers(before: [String]) async throws {
    let (a, live, _) = try await crush(before + [unknown])
    defer { a.w.d.stop() }
    if !before.isEmpty {
        try #require(try await waitFor(15) { live.snapshot.choices != nil })
        #expect(try await a.answers("Allow"))
    }
    #expect(try await waitFor(10) { live.snapshot.summary == "Allow make test …?" })
    live.looks(3)
    let row = live.snapshot
    #expect(row.status == .waiting && row.choices == nil && row.asksWhole == nil && !row.asksPermission)
    for answer in ["allow", "Allow"] { #expect(try await !a.answers(answer)) }
    #expect((a.pressed ?? "") == (before.isEmpty ? "" : "a"))
}

/// Its file may have the command a moment after the dialog is there, so one look without it says nothing.
@Test func aCommandComesIntoCrushsFileAMomentLater() async throws {
    let (a, live, chat) = try await crush([first, unknown])
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { live.snapshot.choices != nil })
    #expect(try await a.answers("Allow"))
    try await live.looksNoMore()
    live.looks()
    #expect(live.snapshot.status == .working)
    try crushsFile(in: a.w.root, chat, calls: [("bash", #"{"command":"make test && ls"}"#)])
    live.looks()
    #expect(live.snapshot.asksWhole == "make test && ls" && live.snapshot.choices?.count == 3)
}

/// A message sent before Kelp has seen the dialog waits too: its Return would allow what that asks.
@Test func aMessageIsNotTypedOverWhatCrushAsks() async throws {
    let (a, live, _) = try await crush([first, itsAgents]), next = "And this"
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { live.snapshot.choices != nil })
    #expect(try await a.answers("Allow"))
    try await live.looksNoMore()
    _ = try await a.w.c.call(SessionSend(id: a.id, text: next))
    #expect(try await waitFor(10) { live.state.withLock { $0.inputsInFlight == 0 && $0.pendingPrompts.count == 1 } })
    #expect(a.pressed == "a")
    live.looks()
    #expect(try await waitFor(10) { live.snapshot.asksWhole == "touch s.txt" })
    #expect(try await a.answers("Deny"))
    #expect(try await waitFor(20) { a.pressed == "adE[200~\(next)E[201~RET" })
}

/// One command may begin as another does.
@Test func theCommandAskedAboutIsTheOneShown() {
    let menu = AgentMenu.read(box("bash", "Path .", "make test"))
    #expect(menu.map { LiveSession.whole($0, ["make test", "make test-all"]) } == "make test")
}
