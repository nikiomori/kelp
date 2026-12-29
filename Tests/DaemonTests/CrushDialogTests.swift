import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon

// What Crush has of its own over its field. Only its screen tells of it.

/// A stand-in for Crush. A "/" in its field opens the list of commands, and Return there a dialog that asks for more, a
/// moment later. Esc closes both. At a "w" it works, and its turn is over at an "f", whatever it shows.
private func crush() async throws -> (Asked, LiveSession) {
    let script = """
        stty -icanon -echo; at=field; got=
        says() { printf '\\033]7501;state=%s:app=crush\\007' "$1"; }
        draw() { printf '\\033[2J\\033[H%s\\n   > Ready...\\n ::: \\n ::: \\033[?25h\\033[?2026l' "$1"; }
        box() { draw "   ╭──────────────────────────────╮
           │ $1 ╱╱╱ │
           │ > Type something             │"; }
        printf '\\033[?2004h'; says idle; draw
        while IFS= read -rsn1 k; do
          if [ -z "$k" ]; then k=RET; fi
          k=$(printf '%s' "$k" | tr '\\033' 'E'); printf '%s' "$k" >> "$KEYS"; got=$got$k
          case "$at:$got" in
          *:*w) got=; says working ;;
          *:*f) got=; says 'done' ;;
          field:/) at=list; box Commands ;;
          field:*RET) got= ;;
          list:*RET) at=dialog; got=; sleep 0.1; box 'Compact (Preview First)' ;;
          list:*E|dialog:*E) at=field; got=; draw ;;
          esac
        done
        """
    let a = try await Asked(
        AgentManifest(
            id: "crush", name: "Crush", command: "/bin/bash", args: ["-c", script], env: ["KEYS": tmp().path + "-keys"])
    )
    let live = try #require(a.w.d.sessions.existing(a.id))
    try #require(try await waitFor(15) { live.startedUp })
    a.prompted()
    return (a, live)
}
private let next = "And this", pasted = "E[200~And thisE[201~RET"
extension Asked {
    fileprivate func send(_ text: String) async throws { _ = try await w.c.call(SessionSend(id: id, text: text)) }
    fileprivate func shows(_ text: String) async throws -> Bool {
        try await w.c.call(SessionRead(id: id, screen: true)).contains(text)
    }
}

/// What "/compact" opens is told by its title, but not the list that the command goes through. A message sent meanwhile
/// isn't typed into it, told or not: it waits over the chat's field until the dialog is closed. What the user types in
/// the dialog is no line of theirs in the field.
@Test(arguments: ["right behind", "once it is there", "never"])
func aDialogOfCrushsTakesNoMessage(isSent: String) async throws {
    let (a, live) = try await crush()
    defer { a.w.d.stop() }
    try await a.send("/compact")
    if isSent == "once it is there" { #expect(try await waitFor(10) { try await a.shows("Compact (Preview") }) }
    if isSent != "never" { try await a.send(next) }
    #expect(try await waitFor(10) { try await a.row()?.status == .waiting })
    #expect(try await waitFor(10) { try await a.row()?.next == (isSent == "never" ? nil : [next]) })
    let row = try #require(try await a.row())
    #expect(row.summary == "Compact (Preview First)" && row.choices == nil && a.pressed == "/compactRET")
    #expect(Set(a.told.map(\.summary)) == [row.summary])
    if isSent == "never" { try await a.send(next) }
    live.userInput(Data("x".utf8))
    live.userInput(Data([0x1B]))
    #expect(try await waitFor(20) { a.pressed == "/compactRETxE\(pasted)" })
}

/// A dialog that is open as the agent works is told once words wait for it, and stays told as the turn ends under it.
@Test func aTurnThatEndsUnderADialogOfCrushsLeavesItTold() async throws {
    let (a, live) = try await crush()
    defer { a.w.d.stop() }
    live.write(Data("w/".utf8))
    #expect(try await waitFor(10) { try await a.shows("Commands") })
    #expect(live.snapshot.status == .working)
    try await a.send(next)
    #expect(try await waitFor(10) { live.snapshot.status == .waiting && live.snapshot.summary == "Commands" })
    live.write(Data("f".utf8))
    #expect(try await waitFor(10) { live.state.withLock(\.dialog.before) == .done })
    #expect(live.snapshot.status == .waiting && a.pressed == "w/f")
    live.userInput(Data([0x1B]))
    #expect(try await waitFor(20) { a.pressed == "w/fE\(pasted)" })
}

/// Words sent in the chat close the dialog first, with one Esc, and go in once. The turn that it is over never gets
/// that: it goes on, and they wait for its end, as they do without a dialog.
@Test(arguments: [false, true]) func aDialogOfCrushsClosesForWordsOfTheChats(atWork: Bool) async throws {
    let (a, live) = try await crush()
    defer { a.w.d.stop() }
    live.write(Data((atWork ? "w/" : "/").utf8))
    #expect(try await waitFor(10) { try await a.shows("Commands") })
    try await a.send("And then")   // the dialog is told once words wait
    #expect(try await waitFor(10) { live.snapshot.status == .waiting })
    _ = try await a.w.c.call(SessionStop(id: a.id, takes: true))
    try await a.send(next)
    let now = "\(atWork ? "w/" : "/")EE[200~And thenE[201~RET"
    if atWork {
        #expect(try await waitFor(20) { a.pressed == now && live.snapshot.next == [next] })
        #expect(live.snapshot.status == .working)
        live.write(Data("f".utf8))
    }
    #expect(try await waitFor(20) { a.pressed == now + (atWork ? "f" : "") + pasted })
}

/// A Stop as Crush works closes the dialog that is over it first. Once a dialog that was told is gone, a Stop presses
/// nothing: its Esc would reach the turn, or empty what Crush keeps for later.
@Test func aStopLooksForADialogOfCrushsFirst() async throws {
    let (a, live) = try await crush()
    defer { a.w.d.stop() }
    live.write(Data("w/".utf8))
    #expect(try await waitFor(10) { try await a.shows("Commands") })
    try await a.send(next)
    #expect(try await waitFor(10) { live.snapshot.status == .waiting })
    live.state.withLock { $0.dialog.next = .distantFuture }   // nothing has seen yet that it closes
    live.write(Data([0x1B]))
    #expect(try await waitFor(10) { try await !a.shows("Commands") })
    _ = try await a.w.c.call(SessionStop(id: a.id))
    live.state.withLock { ($0.dialog.next, $0.stopKeyAt) = (.distantPast, .distantPast) }
    #expect(try await waitFor(20) { a.pressed == "w/E\(pasted)" })

    live.write(Data("/".utf8))
    #expect(try await waitFor(10) { try await a.shows("Commands") })
    #expect(live.snapshot.status == .working)
    _ = try await a.w.c.call(SessionStop(id: a.id))
    #expect(try await waitFor(10) { a.pressed == "w/E\(pasted)/EEE" })
}

/// Words that wait make Kelp look at Crush's screen, but not for what a command opens on its way.
@Test func aCommandIsNoQuestionAsItIsTyped() async throws {
    let (a, live) = try await crush(), gate = DispatchSemaphore(value: 0)
    defer { a.w.d.stop() }
    live.sends.async { gate.wait() }
    try await a.send("/compact")
    let mayAsk = {
        live.state.withLock { state in
            let waiting = state.pendingPrompts
            defer { state.pendingPrompts = waiting }
            state.pendingPrompts = [(next, false, false)]
            return state.crushMayAsk
        }
    }
    #expect(!mayAsk())
    gate.signal()
    #expect(try await waitFor(10) { mayAsk() })
}
