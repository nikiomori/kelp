import Core
import Foundation
import TestSupport
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

/// The words of a turn are read off the screen frame by frame, with the rows that scrolled away. What stood there
/// before isn't among them, and they stay until the next turn.
@Test func anAgentsWordsAreReadOffItsScreen() async throws {
    let agent = try await DrawingAgent(), said = SaidOnScreen(), live = agent.live
    defer { agent.w.d.stop() }
    try await agent.draw(["An old answer."])
    #expect(try said.texts(of: live).isEmpty)
    try await agent.turn("working")
    try await agent.draw(["An old answer."])
    #expect(try said.texts(of: live).isEmpty)
    try await agent.draw(["I read"])
    #expect(try said.texts(of: live) == ["I read"])
    try await agent.print(DrawingAgent.begin + "     I read half a frame")
    #expect(try said.texts(of: live) == ["I read"])
    try await agent.print(DrawingAgent.end)
    try await agent.draw(["I read the queue. It is one that forgets"])
    #expect(try said.texts(of: live) == ["I read the queue. It is one that forgets"])
    try await agent.draw(["the queue. It is one that forgets", "a file whose connection drops."], first: false)
    let whole = "I read the queue. It is one that forgets\na file whose connection drops."
    #expect(try said.texts(of: live) == [whole])
    try await agent.draw(["Now the tests."])
    #expect(try said.texts(of: live) == [whole, "Now the tests."])
    // A chat that is opened only now has the last of them.
    #expect(try SaidOnScreen().texts(of: live).last == "Now the tests.")

    try await agent.turn("done")
    try await agent.draw(["Not of the turn."])
    #expect(try said.texts(of: live) == [whole, "Now the tests."])
    try await agent.turn("working")
    #expect(try said.texts(of: live).isEmpty)
}

/// More was drawn since the last look than a session keeps, and the screen is drawn from what it has.
@Test func aLongTurnsWordsAreReadOffWhatIsLeftOfIt() async throws {
    let agent = try await DrawingAgent(), said = SaidOnScreen(), live = agent.live
    defer { agent.w.d.stop() }
    try await agent.turn("working")
    try await agent.draw(["The first message."])
    #expect(try said.texts(of: live) == ["The first message."])
    let frame = DrawingAgent.frame(["The next one."])
    try await agent.print(String(repeating: frame, count: 2 * LiveSession.ringLimit / frame.utf8.count + 100))
    #expect(try said.texts(of: live) == ["The next one."])
    try await agent.draw(["The next one goes on."])
    #expect(try said.texts(of: live) == ["The next one goes on."])
    // The turn after it began amid a look.
    live.state.withLock { $0.turnDrawn = 0 }
    #expect(try said.texts(of: live).isEmpty)
}

/// Who watches its chat hears them, and that they are a screen's.
@Test func aChatHearsWhatItsAgentDraws() async throws {
    let agent = try await DrawingAgent(), last = OSAllocatedUnfairLock<ConversationEvent?>(initialState: nil)
    defer { agent.w.d.stop() }
    agent.w.c.onNotification = { method, params in
        guard method == ConversationEvent.name, let event = try? params.decode(ConversationEvent.self) else { return }
        last.withLock { $0 = event }
    }
    let heard = { last.withLock { $0 } }
    agent.w.c.notify(WatchStart(.conversation, agent.id))
    try await agent.turn("working")
    try await agent.draw(["I read the queue."])
    #expect(try await waitFor(10) { heard()?.saying == "I read the queue." })
    try await agent.draw(["Now the tests."])
    #expect(try await waitFor(10) { heard()?.saying == "Now the tests." })
    #expect(heard()?.earlier == ["I read the queue."] && heard()?.drawn == true)
}
