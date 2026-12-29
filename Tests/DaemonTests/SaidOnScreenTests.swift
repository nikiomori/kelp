import Core
import Foundation
import TestSupport
import Testing
import os

@testable import Daemon

/// An agent that shows what is written into its file, as Grok draws: whole frames, each between two marks.
struct DrawingAgent {
    let w: World, id: String, live: LiveSession
    private let file: URL

    /// `args`: what its command says beside that.
    init(_ agent: String = "grok", args: [String] = []) async throws {
        file = tmp().appending(path: UUID().uuidString)
        try Data().write(to: file)
        w = try await world(agents: [
            .init(
                id: agent, name: agent, command: "/bin/sh",
                args: ["-c", "stty raw -echo; printf .; exec tail -n +1 -f '\(file.path)'"] + args)
        ])
        id = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, agent: agent)).id
        live = try #require(w.d.sessions.existing(id))
        try await waitFor(10) { printed == 1 }
    }
    private var printed: Int { live.state.withLock { $0.logSize } }

    /// Returns once the session has all of it.
    func print(_ text: String) async throws {
        let all = printed + text.utf8.count, handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try await waitFor(10) { printed == all }
    }

    /// Draws `rows` over its field.
    func draw(_ rows: [String], first: Bool = true) async throws { try await print(Self.frame(rows, first: first)) }

    /// `first`: a message begins in the first of `rows`, so that one has the time beside it.
    static func frame(_ rows: [String], first: Bool = true) -> String {
        let time = first ? "\u{1B}[60G10:00" : ""
        return begin + ([rows[0] + time] + rows.dropFirst()).map { "     \($0)" }.joined(separator: "\r\n") + end
    }
    static let begin = "\u{1B}[?2026h\u{1B}[H\u{1B}[2J"
    static let end = "\r\n\r\n    ⠹ Working…\r\n\r\n  ╭────\r\n  │ ❯\r\n  ╰────\u{1B}[?2026l"

    /// Returns once its turn has begun or is over: a hook's answer comes before that.
    func turn(_ event: String) async throws {
        let begins = event == "working"
        _ = try await w.c.call(SessionHook(id: id, event: event, hookName: begins ? "UserPromptSubmit" : "Stop"))
        try await waitFor(10) { (live.turnStarted != nil) == begins }
    }
}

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
