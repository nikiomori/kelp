import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// Hermes over its field, which is `sign` and what is typed. Its cursor is there again once all of it is drawn.
private func hermes(_ rows: [String], _ sign: String) -> String {
    let line = String(repeating: "─", count: 80)
    return "\u{1B}[?25l\u{1B}[H\u{1B}[2J"
        + (rows + ["", line, "\(sign) ", line, " ☤ stand-in · 1s"]).joined(separator: "\r\n") + "\u{1B}[?25h"
}
private let name = [String(repeating: "─", count: 40), "\u{1B}[1m☤ Hermes\u{1B}[0m"]
private let box = [
    "╭────────────────────────────╮", "│ ⚠  Dangerous Command       │", "│                            │",
    "│ rm notes.txt               │", "│                            │", "│ ❯ 1. Allow once            │",
    "│   2. Deny                  │", "│                            │", "│ recursive delete           │",
    "╰────────────────────────────╯"
]

/// Hermes tells the terminal nothing: whether it works, asks or rests is what its screen shows, and so is what it says.
@Test func whatHermesDoesIsReadOffItsScreen() async throws {
    let agent = try await DrawingAgent("hermes"), live = agent.live, said = SaidOnScreen()
    defer { agent.w.d.stop() }
    try await agent.print("Welcome to Hermes Agent!\r\n" + hermes([], "❯"))
    #expect(try await waitFor(10) { live.state.withLock { $0.shown.state?.state } == "idle" })
    #expect(live.snapshot.status == .idle)

    try await agent.print(hermes(name, "☤ ❯"))
    #expect(try await waitFor(10) { live.snapshot.status == .working && live.turnStarted != nil })
    let long = "The queue forgets a file whose connection drops, and a line that is this long goes on in the next row."
    try await agent.print(hermes(name + [long, "", "- One"], "☤ ❯"))
    #expect(try said.texts(of: live) == [long + "\n\n- One"])
    // While it prints, its field is gone.
    try await agent.print(
        "\u{1B}[?25l\u{1B}[H\u{1B}[2J" + (name + [long, "", "- One", "- Tw"]).joined(separator: "\r\n"))
    #expect(try said.texts(of: live) == [long + "\n\n- One"])
    #expect(!live.tickedToRest())

    try await agent.print(hermes(name + [long] + box, "⚠ ❯"))
    #expect(try await waitFor(10) { live.snapshot.choices == ["Allow once", "Deny"] })
    let asked = live.snapshot
    #expect(asked.status == .waiting && asked.summary == "Dangerous Command" && asked.asksWhole == "rm notes.txt")

    // Answered, it goes on.
    try await agent.print(hermes(name + ["It is over."], "☤ ❯"))
    #expect(try await waitFor(10) { live.snapshot.status == .working && live.snapshot.choices == nil })
    try await agent.print(hermes(name + ["It is over."], "❯"))
    #expect(try await waitFor(10) { live.snapshot.status == .done })
}

/// It draws again only what changed. The line over its field isn't in the history any more once a tool ran for long, and
/// the end of that turn is seen all the same.
@Test func theEndOfALongTurnOfHermesIsSeen() async throws {
    let agent = try await DrawingAgent("hermes"), live = agent.live
    defer { agent.w.d.stop() }
    try await agent.print("Welcome to Hermes Agent!\r\n" + hermes(name, "☤ ❯"))
    #expect(try await waitFor(10) { live.snapshot.status == .working })
    let turns = "\u{1B}[1;60H⠋\u{1B}[1;60H⠙"
    try await agent.print(String(repeating: turns, count: LiveSession.ringLimit / turns.utf8.count + 1))
    try await agent.print("\u{1B}[5;1H\u{1B}[2K❯ ")
    #expect(try await waitFor(10) { live.snapshot.status == .done })
}

/// Told more while it works, Hermes breaks off its answer, and drops a message unread whose turn only begins. So the
/// second of two waits for the end of the first one's turn, whether both came before it was up or one right after the
/// other, also while the turn before is held for the agents it sent.
@Test(arguments: ["as it starts", "at rest", "held"]) func aSecondMessageWaitsForHermes(when: String) async throws {
    let atStart = when == "as it starts"
    let agent = try await DrawingAgent("hermes"), live = agent.live
    defer { agent.w.d.stop() }
    let waiting = { @Sendable in live.state.withLock { $0.pendingPrompts.map(\.text) } }
    let told = { @Sendable in live.state.withLock { $0.kept.unheard.map(\.text) } }
    if atStart { for text in ["one", "two"] { try live.submit(text, enter: true) } }
    try await agent.print(hermes(name, "❯"))
    try #require(try await waitFor(15) { live.state.withLock(\.startedUp) })
    if when == "held" {
        try await agent.print(hermes(name, "☤ ❯"))
        #expect(try await waitFor(10) { live.snapshot.status == .working })
        _ = live.subagent("a", kind: "", task: nil)
        try await agent.print(hermes(name, "❯"))
        #expect(try await waitFor(10) { live.snapshot.answered == true })
    }
    if !atStart { for text in ["one", "two"] { try live.submit(text, enter: true) } }
    #expect(try await waitFor(10) { told() == ["one"] })
    live.looksTwice()   // and its turn isn't seen yet
    #expect(waiting() == ["two"])
    try await agent.print(hermes(name, "☤ ❯"))
    #expect(try await waitFor(10) { live.snapshot.status == .working })
    live.looksTwice()
    #expect(waiting() == ["two"])
    try await agent.print(hermes(name + ["Done."], "❯"))
    #expect(try await waitFor(10) { told() == ["two"] } && waiting().isEmpty)

    // A turn nobody saw doesn't hold the next one back for good.
    try live.submit("three", enter: true)
    #expect(waiting() == ["three"])
    live.state.withLock { $0.lastSentAt = .distantPast }
    #expect(try await waitFor(10) { told() == ["two", "three"] })
}

/// Hermes may go on toward its goal a moment after a turn, and told more then it would end that turn too. So what waits
/// goes in as soon as it rests, and amid no turn.
@Test func whatWaitsEndsNoTurnOfHermes() async throws {
    let agent = try await DrawingAgent("hermes"), live = agent.live
    defer { agent.w.d.stop() }
    try await agent.print(hermes(name, "☤ ❯"))
    #expect(try await waitFor(10) { live.snapshot.status == .working })
    _ = try await agent.w.c.call(SessionNext(id: agent.id, add: "later"))
    let isDue = live.state.withLock { st in
        st.nextDue = st.firstNext   // it rested before, too shortly to be told
        return st.nextIsDue
    }
    live.looksTwice()
    #expect(!isDue && live.snapshot.next == ["later"])
    try await agent.print(hermes(name + ["Done."], "❯"))
    #expect(
        try await waitFor(10) {
            live.state.withLock { $0.lastOutputAt = Date() }   // it doesn't rest for long
            return live.snapshot.next == nil
        })
}

extension LiveSession {
    /// Whether it is taken to do something else after a look at a screen half drawn.
    fileprivate func tickedToRest() -> Bool {
        readState()
        return state.withLock { $0.shown.state?.state != "working" }
    }

    /// Two looks at a screen that has been silent for a while, when what waits is typed.
    fileprivate func looksTwice() {
        state.withLock { $0.lastOutputAt = Date(timeIntervalSinceNow: -2) }
        for _ in 0..<2 { tick() }
    }
}
