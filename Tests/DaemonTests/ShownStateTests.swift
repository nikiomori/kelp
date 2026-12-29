import Core
import Foundation
import Testing

@testable import Daemon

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

extension LiveSession {
    /// Whether its state is another one after a look at a screen half drawn.
    fileprivate func tickedToRest() -> Bool {
        readState()
        return snapshot.status != .working
    }
}
