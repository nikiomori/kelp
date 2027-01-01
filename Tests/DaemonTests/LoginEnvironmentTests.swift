import Agents
import Foundation
import Testing

@testable import Core
@testable import Daemon
@testable import DaemonTestKit

/// An agent started here gets what the login shell exports, under its own variables; a terminal's shell reads the
/// profile itself, so it gets none of it.
@Test func anAgentGetsTheLoginShellsExportsUnderItsOwn() async throws {
    let agent = AgentManifest(
        id: "claude", name: "Claude", command: "/bin/zsh",
        args: ["-c", #"echo "P=$KELP_TEST_FROM_PROFILE O=$KELP_TEST_OWN."; exec cat"#, "x"],
        env: ["KELP_TEST_OWN": "agent"])
    let w = try await world(agents: [agent])
    defer { w.d.stop() }
    let before = LoginPath.exported.withLock { $0 }
    LoginPath.exported.withLock { $0 = ["KELP_TEST_FROM_PROFILE": "yes", "KELP_TEST_OWN": "login"] }
    defer { LoginPath.exported.withLock { $0 = before } }
    let worktree = try #require(try await w.c.call("worktree.list", as: [Worktree].self).first).id
    let chat = try await w.c.call(SessionCreate(worktreeId: worktree, agent: "claude"))
    #expect(try await waitFor(10) { try await w.c.call(SessionRead(id: chat.id)).contains("P=yes O=agent.") })
    let rec = try #require(try w.d.store.session(chat.id))
    let shell = try w.d.sessions.setup.manifest(Session.shellAgent, command: nil)
    #expect(w.d.sessions.setup.launchEnv(shell, rec)["KELP_TEST_FROM_PROFILE"] == nil)
    // What asks the agent's own program, for its models or a copy of a chat, gets what the chat does.
    let asking = w.d.sessions.setup.askingEnv(agent, profile: nil, account: nil)
    #expect(asking["KELP_TEST_FROM_PROFILE"] == "yes" && asking["KELP_TEST_OWN"] == "agent")
}
