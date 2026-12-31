import Core
import Foundation
import TestSupport
import Testing
import os

@testable import Daemon

extension DrawingAgent {
    /// Kilo's line, under its field.
    func fails(_ times: Int, in wait: Int? = nil, _ why: String = "Rate limited") async throws {
        let again = wait.map { " in \($0)s" } ?? ""
        try await print(Self.begin + "  ╹▀▀▀\r\n   ⬝⬝⬝■■■■■ \(why) [retrying\(again) attempt #\(times)]" + Self.end)
    }
}

/// The moment a request is sent again stays the same while the agent counts down to it. It goes with the line, and what
/// failed goes once the agent writes, or after a while.
@Test func aFailingRequestIsToldUntilOneGetsThrough() async throws {
    // kelpd looks by itself meanwhile: this one is by a clock an hour ahead.
    let agent = try await DrawingAgent("kilo"), screen = FailingOnScreen(), start = Date() + 3600
    defer { agent.w.d.stop() }
    func look(at seconds: TimeInterval, _ said: String? = nil) throws -> ConversationEvent.Failing? {
        try screen.look(at: agent.live, said: said, now: start + seconds)
    }
    func fails(_ times: Int, again: TimeInterval?) -> ConversationEvent.Failing {
        .init(why: "Rate limited", times: times, again: again.map { start + $0 })
    }
    try await agent.fails(4, in: 9)
    #expect(try look(at: 0) == nil)   // it stood there before the turn
    try await agent.turn("working")
    try await agent.draw(["⬝⬝⬝■■■■■ Rate limited [retrying in 9s attempt #4]"])
    #expect(try look(at: 1) == nil)   // its own words, about such a line
    try await agent.fails(1, in: 2)
    #expect(try look(at: 2) == nil)   // the next try may get through
    try await agent.print("\u{1B}[2;51H2")   // OpenCode draws no more than the new digit
    #expect(try look(at: 3) == fails(2, again: 5))
    try await agent.fails(5, in: 25)
    #expect(try look(at: 4) == fails(5, again: 29))
    try await agent.fails(5, in: 20)
    #expect(try look(at: 4.5) == fails(5, again: 29))   // not looked at again so soon
    try await agent.fails(5, in: 24)
    #expect(try look(at: 6) == fails(5, again: 29))
    #expect(try look(at: 8) == fails(5, again: 29))   // Hermes' line has the whole wait until that is over
    try await agent.draw(["Thinking"])
    #expect(try look(at: 9) == fails(5, again: nil))
    try await agent.fails(6, in: 30)
    #expect(try look(at: 11) == fails(6, again: 41))
    try await agent.draw(["Thinking"])
    #expect(try look(at: 15) == fails(6, again: nil))
    #expect(try look(at: 17) == nil)
    try await agent.fails(7, in: 2)
    #expect(try look(at: 19) == fails(7, again: 21))
    #expect(try look(at: 19.2, "The") == nil)   // not left under an answer until the next look
    try await agent.draw(["The queue"])
    #expect(try look(at: 21, "The queue") == nil)
    try await agent.fails(8, in: 9)
    #expect(try look(at: 23, "The queue") == fails(8, again: 32))
    try await agent.turn("done")
    #expect(try look(at: 25, "The queue") == nil)
}

/// The agent's next step ends it at once. A subagent asks the model by itself, so not one of those.
@Test func aStepEndsAFailingRequest() async throws {
    let agent = try await DrawingAgent("kilo"), screen = FailingOnScreen()
    defer { agent.w.d.stop() }
    try await agent.turn("working")
    try await agent.fails(3, in: 9)
    let now = Date()
    func fails() throws -> Bool { try screen.look(at: agent.live, said: nil, now: now) != nil }
    #expect(try fails())
    agent.live.tool("PreToolUse", agent: "a1")
    #expect(try fails())
    agent.live.tool("PreToolUse", agent: nil)
    #expect(try !fails())
}

/// What lies over its line hides it: nothing is read there, and what was told counts no further down and goes.
@Test(arguments: [
    DrawingAgent.begin + "  Which branch?\r\n  ❯ 1. main\r\n    2. next\u{1B}[?2026l",   // a question of its own
    "\u{1B}[2;1H\u{1B}[J  Settings\r\n  Theme  Dark",   // a page in its field's place
    "\u{1B}[?1049h\u{1B}[Htop - 10:00\r\nCPU 12%"   // a command with a screen of its own
])
func aFailingRequestBehindAPageGoes(page: String) async throws {
    let agent = try await DrawingAgent("kilo"), screen = FailingOnScreen(), start = Date() + 3600
    defer { agent.w.d.stop() }
    func look(at seconds: TimeInterval) throws -> ConversationEvent.Failing? {
        try screen.look(at: agent.live, said: nil, now: start + seconds)
    }
    try await agent.turn("working")
    try await agent.fails(3, in: 30)
    #expect(try look(at: 0) == .init(why: "Rate limited", times: 3, again: start + 30))
    try await agent.print(page)
    #expect(try look(at: 1) == .init(why: "Rate limited", times: 3))
    #expect(try look(at: 6) == nil)
    #expect(try look(at: 20) == nil)
    try await agent.print("\u{1B}[?1049l")
    try await agent.fails(4, in: 9)
    #expect(try look(at: 22) == .init(why: "Rate limited", times: 4, again: start + 31))
}

/// tmux doesn't say where an agent's frame ends. Its line is told once two looks read the same, never half of one over
/// half of another.
@Test func aLineThroughTmuxIsToldOnceItIsWhole() async throws {
    let agent = try await DrawingAgent("kilo"), screen = FailingOnScreen(), start = Date() + 3600
    defer { agent.w.d.stop() }
    _ = agent.live.update { $0.tmux = "kelp_agent" }
    try await agent.turn("working")
    for (second, times, wait, why, told) in [
        (0, 3, 9, "Rate limited", nil), (1, 3, 8, "Rate limited", "Rate limited"),
        (2, 4, 30, "Connlimited", "Rate limited"), (3, 4, 29, "Connection lost", "Rate limited"),
        (4, 4, 28, "Connection lost", "Connection lost")
    ] as [(TimeInterval, Int, Int, String, String?)] {
        try await agent.fails(times, in: wait, why)
        #expect(try screen.look(at: agent.live, said: nil, now: start + second)?.why == told)
    }
}

/// Its row says so by the look that kelpd takes at each agent at work: a change for a try that fails, and none while
/// the wait counts down. It isn't stored, and goes with the turn.
@Test func aRowSaysThatARequestFails() async throws {
    let agent = try await DrawingAgent("kilo"), heard = OSAllocatedUnfairLock<[Session]>(initialState: [])
    defer { agent.w.d.stop() }
    agent.w.c.onNotification = { [id = agent.id] name, params in
        guard name == Session.name, let row = try? params.decode(Session.self), row.id == id else { return }
        heard.withLock { $0.append(row) }
    }
    var told: Session? { heard.withLock { $0.last } }
    func row() async throws -> Session? { try await agent.w.c.call(SessionList()).first { $0.id == agent.id } }
    try await agent.turn("working")
    try await agent.fails(3, in: 30)
    #expect(try await waitFor { told?.failing?.times == 3 })
    #expect(try await row()?.failing == told?.failing)
    #expect(try agent.w.d.store.session(agent.id)?.failing == nil)
    try await agent.fails(3, in: 29)
    try await agent.fails(4)
    #expect(try await waitFor { told?.failing == .init(why: "Rate limited", times: 4) })
    try await agent.turn("done")
    #expect(try await waitFor { told?.status == .done })
    #expect(told?.failing == nil)
    let rows = heard.withLock { $0 }
    for (before, after) in zip(rows, rows.dropFirst()) {
        var same = before
        same.revision = after.revision
        #expect(same != after)
    }
}
