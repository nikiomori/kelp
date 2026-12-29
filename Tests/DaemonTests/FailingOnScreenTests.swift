import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon

private func line(_ wait: Int, _ times: Int) -> [String] {
    ["⬝⬝⬝■■■■■ Rate limited [retrying in \(wait)s attempt #\(times)]"]
}

/// The moment a request is sent again stays the same while the agent counts down to it. It goes with the line, and what
/// failed goes once the agent writes, or after a while.
@Test func aFailingRequestIsToldUntilOneGetsThrough() async throws {
    let agent = try await DrawingAgent("kilo"), start = Date()
    defer { agent.w.d.stop() }
    func look(at seconds: TimeInterval, _ said: String? = nil) throws -> ConversationEvent.Failing? {
        try agent.live.failing.look(at: agent.live, said: said, now: start + seconds)
    }
    func fails(_ times: Int, again: TimeInterval?) -> ConversationEvent.Failing {
        .init(why: "Rate limited", times: times, again: again.map { start + $0 })
    }
    try await agent.draw(line(9, 4))
    #expect(try look(at: 0) == nil)   // it stood there before the turn
    try await agent.turn("working")
    try await agent.draw(line(2, 1))
    #expect(try look(at: 1) == nil)   // the next try may get through
    try await agent.print("\u{1B}[1;\(line(2, 1)[0].count + 4)H2")   // OpenCode draws no more than the new digit
    #expect(try look(at: 2) == fails(2, again: 4))
    try await agent.draw(line(25, 5))
    #expect(try look(at: 3) == fails(5, again: 28))
    try await agent.draw(line(20, 5))
    #expect(try look(at: 3.5) == fails(5, again: 28))   // not looked at again so soon
    try await agent.draw(line(24, 5))
    #expect(try look(at: 5) == fails(5, again: 28))
    #expect(try look(at: 7) == fails(5, again: 28))   // Hermes' line has the whole wait until that is over
    try await agent.draw(["Thinking"])
    #expect(try look(at: 8) == fails(5, again: nil))
    try await agent.draw(line(30, 6))
    #expect(try look(at: 10) == fails(6, again: 40))
    try await agent.draw(["Thinking"])
    #expect(try look(at: 14) == fails(6, again: nil))
    #expect(try look(at: 16) == nil)
    try await agent.draw(line(2, 7))
    #expect(try look(at: 18) == fails(7, again: 20))
    #expect(try look(at: 18.2, "The") == nil)   // not left under an answer until the next look
    try await agent.draw(["The queue"])
    #expect(try look(at: 20, "The queue") == nil)
    try await agent.draw(line(9, 8))
    #expect(try look(at: 22, "The queue") == fails(8, again: 31))
    try await agent.turn("done")
    #expect(try look(at: 24, "The queue") == nil)
}
