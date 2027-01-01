import Agents
import Core
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A message from the chat's field names the chat as one typed in its terminal does, also while the agent starts: the
/// first that says something of the work.
@Test(arguments: [true, false])
func theFirstMessageSentNamesTheChat(starting: Bool) async throws {
    let agent = AgentManifest(id: "codex", name: "Codex", command: "/bin/bash", args: ["-c", "echo up; cat"])
    let w = try daemon(agents: [agent])
    defer { w.d.stop() }
    let chat = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "codex"))
    if !starting {
        #expect(try await waitFor { w.d.sessions.existing(chat.id)?.state.withLock(\.startedUp) == true })
    }
    for text in ["/compact", "Hello", "Fix the upload queue", "Write the release notes"] {
        _ = try await w.c.call(SessionSend(id: chat.id, text: text))
    }
    #expect(try await waitFor { w.d.sessions.existing(chat.id)?.snapshot.title == "Fix the upload queue" })
}
