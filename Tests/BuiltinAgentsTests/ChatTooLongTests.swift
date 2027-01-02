import AppKit
import Core
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import Daemon
@_spi(Window) @testable import KelpKit

/// The button that helps depends on what ended the turn, and on what the agent can do about it.
@Test(
    arguments: [
        ("claude", "Prompt is too long", WayOn.shorten("/compact")),
        ("qwen", "400 context length", .shorten("/compress")),
        ("cursor", "context limit", .shorten("/summarize")), ("crush", "context window", .newChat),
        ("claude", "API Error: Overloaded", nil), ("openbot:ada", "Prompt is too long", nil)
    ] as [(String, String, WayOn?)])
@MainActor func aChatGrownTooLongGoesOn(agent: String, reason: String, way: WayOn?) {
    let app = BareApp().app
    app.sessions = [Session(id: "a", worktreeId: "w", cwd: "/p", command: agent, agent: agent, status: .error)]
    let model = ChatModel(id: "a", app: app)
    #expect(model.wayOn(after: reason) == nil)   // nothing to send again
    model.show(.init(turns: [.init(id: "q", role: .user, text: "Go on")], more: false, known: true))
    #expect(model.wayOn(after: reason) == way)
}

extension OneAtATime {
    /// The agent shortens the chat, and the message goes once it has, however often the button is pressed.
    @Test @MainActor func aShortenedChatGetsItsMessageAgain() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let chat = try await rig.client.call(SessionCreate(cwd: rig.repo, command: "/bin/cat")), id = chat.id
        rig.app.sessions = [chat]
        rig.app.sessions[0].agent = "claude"
        let model = ChatModel(id: id, app: rig.app)
        // The command came to nothing once: it isn't the message.
        let said = [("q", "Now the downloads"), ("c", "/compact")].map {
            SessionConversation.Turn(id: $0.0, role: .user, text: $0.1)
        }
        model.show(.init(turns: said, more: false, known: true))
        let row = { try await rig.client.call(SessionList()).first { $0.id == id } }
        let screen = { try await rig.client.call(SessionRead(id: id)) }
        for _ in 0..<2 {
            await model.goOn(.shorten("/compact"))
            rig.app.sessions[0].next = try await row()?.next
        }
        #expect(try await waitFor(10) { try await screen().contains("/compact") })
        #expect(try await row()?.next == ["Now the downloads"])
        #expect(try await !screen().contains("downloads"))
        // The shortening failed, which leaves what waits to the user: the next one has it go again.
        let live = try #require(rig.daemon.sessions.live[id])
        live.state.withLock { $0.record.nextHeld = 1 }
        rig.app.sessions[0].nextHeld = 1
        await model.goOn(.shorten("/compact"))
        #expect(try await row()?.next == ["Now the downloads"])
        #expect(try await row()?.nextHeld == nil)
        for event in ["compacting", "compacted"] {
            _ = try await rig.client.call(
                "session.hook", .object(["id": .string(id), "event": .string(event), "trigger": "manual"]))
        }
        #expect(try await waitFor(10) { try await screen().contains("Now the downloads") })
        #expect(try await row()?.next == nil)
    }
}
