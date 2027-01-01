import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

// What Crush asks at rest, in place of its field. Only its screen tells of it.

private let plan = "    ?  Ready to start coding?\n\n      Start coding       Code with YOLO       Revise plan"
private let checkpoint = "    ?  Keep this checkpoint?\n\n      Keep       Discard       Redo with notes"

/// A stand-in for Crush that asks `asks` once it gets an "x", its turn over by then, and says "idle" at an "f", as at
/// its terminal's focus. A click on a button answers, and one on the last opens a field for words.
private func crush(_ asks: String) async throws -> (Asked, LiveSession) {
    let script = """
        stty -icanon -echo; at=field; got=
        says() { printf '\\033]7501;state=%s:app=crush\\007' "$1"; }
        draw() { printf '\\033[2J\\033[H%s\\033[?25%s\\033[?2026l' "$1" "$2"; }
        printf '\\033[?2004h'; says idle; draw '   > Ready...' h
        while IFS= read -rsn1 k; do
          if [ -z "$k" ]; then k=RET; fi
          k=$(printf '%s' "$k" | tr '\\033' 'E'); printf '%s' "$k" >> "$KEYS"; got=$got$k
          case "$at:$got" in
          field:x) at=asks; got=; says working; says 'done'; draw "$1" l ;;
          asks:f) says idle; printf '\\033[9;1Hfocused' ;;
          asks:*'<0;47;3m') at=words; got=; draw '    ?  What should change?' h ;;
          asks:*'<0;'*m|words:*RET) at=after; draw '   > Ready...' h; says working; says 'done' ;;
          esac
        done
        """
    let a = try await Asked(
        AgentManifest(
            id: "crush", name: "Crush", command: "/bin/bash", args: ["-c", script, "crush", asks],
            env: ["KEYS": tmp().path + "-keys"]))
    let live = try #require(a.w.d.sessions.existing(a.id))
    try #require(try await waitFor(15) { live.startedUp })
    a.prompted()
    live.write(Data("x".utf8))
    return (a, live)
}
private func click(_ column: Int) -> String { "E[<0;\(column);3ME[<0;\(column);3m" }

/// It is told with its answers. Neither its terminal's focus nor a key typed there ends it, nor a Stop, whose Esc would
/// only take the keys to the chat. A message sent meanwhile waits, and an answer is a click on its button.
@Test(arguments: [
    (plan, PlanAsk.question, ["Start coding", "Code with YOLO"], 7),
    (checkpoint, "Keep this checkpoint?", ["Keep", "Discard"], 18)
])
func whatCrushAsksAtRestIsTold(asks: String, question: String, answers: [String], column: Int) async throws {
    let (a, live) = try await crush(asks)
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.choices == answers })
    let told = try #require(try await a.row())
    #expect(told.status == .waiting && told.summary == question)
    live.write(Data("f".utf8))
    let isFocused = { try await a.w.c.call(SessionRead(id: a.id, screen: true)).contains("focused") }
    #expect(try await waitFor(10) { try await isFocused() })
    live.userInput(Data("n".utf8))
    for _ in 0..<3 { _ = live.tick() }
    #expect(try await a.w.c.call(SessionStop(id: a.id, takes: true)) == nil)
    #expect(try await a.row()?.statusAt == told.statusAt)

    _ = try await a.w.c.call(SessionSend(id: a.id, text: "And this", enter: true))
    #expect(try await waitFor(10) { try await a.row()?.next == ["And this"] })
    #expect(a.pressed == "xfn")
    let answer = answers[column == 7 ? 0 : 1]
    #expect(try await a.w.c.call(SessionChoose(id: a.id, answer: answer, question: question)))
    #expect(try await waitFor(20) { a.pressed == "xfn\(click(column))E[200~And thisE[201~RET" })
}

/// Words of one's own are what should change: they go into the field that the last button opens.
@Test func ownWordsChangeCrushsPlan() async throws {
    let (a, _) = try await crush(plan)
    defer { a.w.d.stop() }
    try #require(try await waitFor(15) { try await a.row()?.summary == PlanAsk.question })
    #expect(try await a.w.c.call(SessionAnswer(id: a.id, answers: [PlanAsk.question: ["Use five slots"]])))
    #expect(try await waitFor(20) { a.pressed == "x\(click(47))Use five slotsRET" })
}
