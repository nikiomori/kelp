import AppKit
import Core
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

extension OneAtATime {
    /// No key ends the agents that only their own agent can stop. The banner that says so offers to ask it, and only
    /// that click sends a message. The banner goes with the agents.
    @MainActor @Test(arguments: [true, false]) func aStopThatOnlyTheAgentCanMakeIsAskedForByAClick(asks: Bool)
        async throws
    {
        let rig = try await AppRig(files: [:]),
            window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered,
                defer: false)
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        defer {
            window.orderOut(nil)
            rig.done()
        }
        let agent = try await rig.client.call(SessionCreate(worktreeId: rig.workspace.id, command: "cat")),
            id = agent.id
        let model = ChatModel(id: id, app: rig.app)
        func hook(_ event: String, _ name: String, _ change: (inout SessionHook) -> Void = { _ in }) async throws {
            var hook = SessionHook(id: id, event: event, hookName: name)
            change(&hook)
            _ = try await rig.client.call(hook)
        }
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        func card() -> [NSView]? {
            NSApp.windows.compactMap { $0.contentView?.superview ?? $0.contentView }.flatMap(views).map(views).first {
                "\(type(of: $0[0]))" == "BannerCard"
                    && $0.contains {
                        ($0 as? NSTextField)?.stringValue.contains("can stop the agents it started.") == true
                    }
            }
        }
        try await hook("working", "UserPromptSubmit")
        try await hook("subagent", "SubagentStart") {
            ($0.agentId, $0.agentType, $0.agentTask) = ("b", "general", "Look")
        }
        try await hook("done", "Stop")
        #expect(try await waitFor { rig.app.session(id)?.runningSubagents.count == 1 })
        #expect(await model.stop() == nil)
        let button = try #require(card()?.lazy.compactMap { $0 as? NSButton }.first { $0.title.hasPrefix("Ask ") })
        func heard() async throws -> Bool {
            try await rig.client.call(SessionRead(id: id)).contains("Stop the agents you started.")
        }
        #expect(try await !heard())
        if asks {
            click(button)
            #expect(try await waitFor { try await heard() })
        } else {
            try await hook("subagent", "SubagentStop") { $0.agentId = "b" }
            #expect(try await waitFor { card() == nil })
        }
    }
}
