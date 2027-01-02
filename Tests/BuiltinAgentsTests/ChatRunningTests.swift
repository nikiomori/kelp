import AppKit
import Core
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

@Test func aServersAddressIsAPageUnlessItIsNone() {
    func command(_ ports: [(Int, String)]) -> ChatCommand {
        .init(
            pid: 9, command: "npm run dev", since: Date(),
            ports: ports.map { .init(port: $0.0, pid: 9, command: $0.1, session: "a") })
    }
    #expect(command([(24678, "postgres"), (5173, "node")]).page?.address == "localhost:5173")
    #expect(command([(5432, "postgres")]).page?.isWeb == false)
    #expect(command([(51234, "node")]).page == nil)   // one the system gave it, for itself
    #expect(command([]).page == nil)
}

/// The page keeps up with the agent's commands only while there are any: a chat that left none is never asked about.
extension OneAtATime {
    @MainActor @Test func aChatsCommandsAreFollowedWhileItHasSome() async throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        func says(_ background: [String]?) {
            var chat = Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude", status: .idle)
            chat.background = background
            app.sessions = [chat]
        }
        func followed() -> Bool { app.watching[WatchStart(.running, "a")] != nil }
        says(nil)
        let page = NSHostingView(rootView: Color.clear.modifier(ChatFollowsRunning(model: model)))
        let window = NSWindow(contentRect: page.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = page
        page.layoutSubtreeIfNeeded()
        #expect(!followed())
        says(["npm run dev"])
        #expect(try await waitFor(10) { followed() })
        app.land(RunningEvent(session: "a", commands: [.init(pid: 9, command: "npm run dev", since: Date())]))
        #expect(model.leftRunning.map(\.command) == ["npm run dev"])
        // Nobody asks while its tab is behind another, and the line is there at once when it is shown again.
        window.contentView = nil
        #expect(try await waitFor(10) { !followed() })
        #expect(model.leftRunning.map(\.command) == ["npm run dev"])
        window.contentView = page
        #expect(try await waitFor(10) { followed() })
        says(nil)
        #expect(try await waitFor(10) { !followed() && model.leftRunning.isEmpty })
    }
}
